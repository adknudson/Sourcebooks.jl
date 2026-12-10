import { pack, unpack } from "../msgpack.js";

const RECONNECT_INITIAL_MS = 500;
const RECONNECT_MAX_MS = 5000;
const REQUEST_TIMEOUT_MS = 30000;

function uniqueRequestId() {
  const bytes = new Uint32Array(2);
  crypto.getRandomValues(bytes);
  return `${bytes[0].toString(36)}-${bytes[1].toString(36)}`;
}

/**
 * Create a reconnecting MessagePack WebSocket connection for one editor session.
 * Incoming frames process in arrival order through a promise queue, matching PlutoConnection.
 *
 * @param {{
 *   sessionId: string,
 *   onSession: (session: any, frame: any) => void,
 *   onSessionClosed: (sessionId: string) => void,
 *   onError: (error: any) => void,
 *   onConnectionChange: (connected: boolean) => void,
 *   onLayout?: (layout: string, version: number) => void,
 *   onHello?: (message: any) => void,
 * }} options
 */
export function createSessionConnection({
  sessionId,
  onSession,
  onSessionClosed,
  onError,
  onConnectionChange,
  onLayout,
  onHello,
}) {
  const scheme = location.protocol === "https:" ? "wss" : "ws";

  /** @type {WebSocket | null} */
  let socket = null;
  let stopped = false;
  let retryDelay = RECONNECT_INITIAL_MS;
  /** @type {number | null} */
  let reconnectTimer = null;
  let messageQueue = Promise.resolve();
  let lastSeq = /** @type {number | null} */ (null);
  let lastVersion = /** @type {number | null} */ (null);

  /** @type {Map<string, { resolve: (value: any) => void, reject: (err: any) => void, timer: number }>} */
  const pending = new Map();

  function rejectPending(reason) {
    for (const [id, entry] of pending.entries()) {
      clearTimeout(entry.timer);
      entry.reject(reason);
      pending.delete(id);
    }
  }

  function trackRevision(message) {
    if (typeof message.version === "number") lastVersion = message.version;
    if (typeof message.seq !== "number") return;
    const gap =
      lastSeq !== null &&
      message.kind !== "structural" &&
      message.seq > lastSeq + 1;
    lastSeq = lastSeq === null ? message.seq : Math.max(lastSeq, message.seq);
    if (gap) {
      // A revision went missing, so a patch cannot bring the page back in step.
      // Ask for a structural snapshot and let it reconcile.
      send("subscribe").catch(() => {});
    }
  }

  function handleMessage(message) {
    if (!message || typeof message !== "object") return;

    trackRevision(message);

    const reqId = message.request_id;
    if (reqId && pending.has(reqId)) {
      const entry = pending.get(reqId);
      pending.delete(reqId);
      clearTimeout(entry.timer);
      if (message.type === "error") {
        const err = Object.assign(new Error(message.message || "Request failed."), message);
        entry.reject(err);
      } else {
        if (message.session) onSession(message.session, message);
        entry.resolve(message);
      }
      return;
    }

    if (message.type === "hello") {
      onHello?.(message);
    } else if (message.type === "session" && message.session) {
      onSession(message.session, message);
    } else if (message.type === "layout" && typeof message.layout === "string") {
      onLayout?.(message.layout, message.layout_version ?? 0);
    } else if (message.type === "session_closed") {
      onSessionClosed(message.session_id || sessionId);
    } else if (message.type === "error") {
      onError(message);
    }
  }

  function connect() {
    if (stopped) return;
    const params = new URLSearchParams({ session_id: sessionId });
    if (lastSeq !== null) params.set("since_seq", String(lastSeq));
    if (lastVersion !== null) params.set("since_version", String(lastVersion));
    const wsUrl = `${scheme}://${location.host}/ws?${params.toString()}`;
    try {
      socket = new WebSocket(wsUrl);
      socket.binaryType = "arraybuffer";
    } catch {
      scheduleReconnect();
      return;
    }

    socket.onopen = () => {
      retryDelay = RECONNECT_INITIAL_MS;
      onConnectionChange(true);
    };

    socket.onmessage = (event) => {
      messageQueue = messageQueue.then(async () => {
        try {
          const buffer =
            event.data instanceof ArrayBuffer
              ? event.data
              : event.data instanceof Blob
                ? await event.data.arrayBuffer()
                : null;
          if (!buffer) return;
          const message = unpack(new Uint8Array(buffer));
          handleMessage(message);
        } catch (err) {
          console.error("Failed to unpack WebSocket message:", err);
        }
      });
    };

    socket.onclose = () => {
      onConnectionChange(false);
      rejectPending(new Error("Connection to the Sourcebooks server closed."));
      if (!stopped) scheduleReconnect();
    };
  }

  function scheduleReconnect() {
    clearTimeout(reconnectTimer);
    reconnectTimer = setTimeout(() => {
      retryDelay = Math.min(retryDelay * 2, RECONNECT_MAX_MS);
      connect();
    }, retryDelay);
  }

  /**
   * Send one editor action and await the matching server response.
   * @param {string} type
   * @param {Record<string, any>} [payload]
   */
  function send(type, payload = {}) {
    if (!socket || socket.readyState !== WebSocket.OPEN) {
      return Promise.reject(new Error("Not connected to the Sourcebooks server."));
    }
    const request_id = uniqueRequestId();
    const frame = pack({ type, request_id, session_id: sessionId, ...payload });
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        pending.delete(request_id);
        reject(new Error(`Timed out waiting for ${type}.`));
      }, REQUEST_TIMEOUT_MS);
      pending.set(request_id, { resolve, reject, timer });
      try {
        socket.send(frame);
      } catch (err) {
        clearTimeout(timer);
        pending.delete(request_id);
        reject(err);
      }
    });
  }

  function close() {
    stopped = true;
    clearTimeout(reconnectTimer);
    rejectPending(new Error("Connection closed."));
    if (socket) {
      socket.onclose = null;
      socket.close();
      socket = null;
    }
  }

  connect();
  return { send, close };
}
