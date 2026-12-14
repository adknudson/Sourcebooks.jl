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
 *   onPackage?: (message: any) => void,
 *   onTest?: (message: any) => void,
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
  onPackage,
  onTest,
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
  let missedSeq = 0;
  let resyncing = false;

  /** @type {Map<string, { resolve: (value: any) => void, reject: (err: any) => void, timer: number }>} */
  const pending = new Map();

  function rejectPending(reason) {
    for (const [id, entry] of pending.entries()) {
      clearTimeout(entry.timer);
      entry.reject(reason);
      pending.delete(id);
    }
  }

  function requestSnapshot() {
    if (resyncing) return;
    resyncing = true;
    const ws = socket;
    send("subscribe").then(() => {
      if (socket !== ws) return;
      resyncing = false;
      if (missedSeq > (lastSeq ?? -1)) requestSnapshot();
    }).catch(() => {
      if (socket === ws) ws?.close();
    });
  }

  function applyRevision(message) {
    if (message.session.id !== sessionId) return;
    const { seq, version, kind } = message;
    if (lastSeq !== null && seq < lastSeq) return;
    if (kind !== "structural") {
      if (seq === lastSeq) return;
      if (lastSeq === null || seq !== lastSeq + 1 || version !== lastVersion) {
        // Reconnect must advertise the last applied revision, even during recovery.
        missedSeq = Math.max(missedSeq, seq);
        requestSnapshot();
        return;
      }
    }
    onSession(message.session, message);
    lastSeq = seq;
    lastVersion = version;
  }

  function handleMessage(message) {
    if (!message || typeof message !== "object") return;

    if ((message.type === "session" || message.type === "ack") && message.session) {
      applyRevision(message);
    }

    const reqId = message.request_id;
    if (reqId && pending.has(reqId)) {
      const entry = pending.get(reqId);
      pending.delete(reqId);
      clearTimeout(entry.timer);
      if (message.type === "error") {
        const err = Object.assign(new Error(message.message || "Request failed."), message);
        entry.reject(err);
      } else {
        entry.resolve(message);
      }
      return;
    }

    if (message.type === "hello") {
      onHello?.(message);
    } else if ((message.type === "layout" || message.type === "session_synced") &&
      typeof message.layout === "string") {
      onLayout?.(message.layout, message.layout_version ?? 0);
    } else if (message.type === "pkg_output" || message.type === "pkg_done") {
      onPackage?.(message);
    } else if (message.type === "test_event" || message.type === "test_done" ||
      message.type === "test_output" || message.type === "tests" ||
      message.type === "test_state") {
      onTest?.(message);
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

    const ws = socket;
    ws.onopen = () => {
      retryDelay = RECONNECT_INITIAL_MS;
      onConnectionChange(true);
    };

    ws.onmessage = (event) => {
      messageQueue = messageQueue.then(async () => {
        try {
          const buffer =
            event.data instanceof ArrayBuffer
              ? event.data
              : event.data instanceof Blob
                ? await event.data.arrayBuffer()
                : null;
          if (!buffer || socket !== ws) return;
          const message = unpack(new Uint8Array(buffer));
          handleMessage(message);
        } catch (err) {
          console.error("Failed to unpack WebSocket message:", err);
        }
      });
    };

    ws.onclose = () => {
      socket = null;
      resyncing = false;
      missedSeq = 0;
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
