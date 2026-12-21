import { h, render } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { pack, unpack } from "./msgpack.js";
import { getThemePayload, initTheme, subscribeTheme } from "./theme.js";
import { ThemePicker } from "./components/ThemePicker.js";

const html = htm.bind(h);

// Remove the one-time token parameter once the HttpOnly cookie is set.
if (new URLSearchParams(location.search).has("token")) {
  const clean = new URL(location.href);
  clean.searchParams.delete("token");
  history.replaceState(null, "", clean.pathname + clean.search + clean.hash);
}

async function requestMsgPack(url, options = {}) {
  const headers = new Headers(options.headers || {});
  const init = { ...options, headers, credentials: "same-origin" };
  if (options.payload !== undefined) {
    headers.set("Content-Type", "application/msgpack");
    init.body = pack(options.payload);
    delete init.payload;
  }

  const response = await fetch(url, init);
  const buffer = await response.arrayBuffer();
  let data = {};
  if (buffer.byteLength > 0) {
    const contentType = response.headers.get("content-type") || "";
    if (contentType.includes("application/msgpack")) {
      try {
        data = unpack(new Uint8Array(buffer));
      } catch {
        data = { error: "Could not decode server response." };
      }
    } else {
      data = { error: new TextDecoder().decode(buffer) };
    }
  }
  if (!response.ok) {
    throw new Error(data.error || `Request failed with ${response.status}.`);
  }
  return data;
}

function formatTime(value) {
  if (!value) return "never";
  return value.replace("T", " ");
}

// Mirror normalize_module_name in the backend so the preview matches what the
// server will build. Julia \w covers Unicode letters, digits, and underscore.
function normalizeModule(folder) {
  const words = String(folder)
    .trim()
    .split(/[^\p{L}\p{N}_]+/u)
    .filter(Boolean);
  return words.map((word) => word[0].toUpperCase() + word.slice(1)).join("");
}

function previewPath(root, folder) {
  const base = String(root).trim();
  const name = String(folder).trim();
  if (!base || !name) return "";
  // Follow the separator the user typed so a Windows path does not mix styles.
  const separator = base.includes("\\") && !base.includes("/") ? "\\" : "/";
  const trimmed = base.replace(/[\\/]+$/, "");
  return trimmed ? `${trimmed}${separator}${name}` : `${base}${name}`;
}

function statusLabel(status) {
  return status === "hydrating" ? "loading workspace" : status;
}

function StatusDot({ status }) {
  return html`<span class="status-dot ${status}" title=${statusLabel(status)}></span>`;
}

function RecentProjects({ recent, onOpen, onOpenPaused, onForget, busy }) {
  if (!recent.length) {
    return html`<p class="empty">No recent projects yet. Open one below.</p>`;
  }
  return html`
    <ul class="project-list">
      ${recent.map(
        (entry) => html`
          <li class="project-row" key=${entry.root}>
            <div class="project-main">
              <strong>${entry.name}</strong>
              <code class="path">${entry.root}</code>
              <span class="muted">Last opened ${formatTime(entry.last_opened)}</span>
            </div>
            <div class="row-actions">
              <button
                class="secondary"
                disabled=${busy !== ""}
                onClick=${() => onOpen(entry.root)}
              >
                Open
              </button>
              <button
                class="secondary"
                disabled=${busy !== ""}
                title="Open from the stored snapshot without starting Julia"
                onClick=${() => onOpenPaused(entry.root)}
              >
                Open paused
              </button>
              <button
                class="secondary project-forget"
                title=${`Forget ${entry.name}`}
                aria-label=${`Forget ${entry.name}`}
                disabled=${busy !== ""}
                onClick=${() => onForget(entry.root)}
              >
                Forget
              </button>
            </div>
          </li>
        `,
      )}
    </ul>
  `;
}

function RunningSessions({ sessions, onClose, onReopen, busy }) {
  if (!sessions.length) {
    return html`<p class="empty">No project is open in this Julia process.</p>`;
  }
  return html`
    <ul class="project-list">
      ${sessions.map(
        (session) => html`
          <li class="project-row" key=${session.id}>
            <div class="project-main">
              <strong>
                <${StatusDot} status=${session.runner_status && session.runner_status !== "ready" ? session.runner_status : session.status} />
                ${session.name}
                <span class="badge">${statusLabel(session.runner_status && session.runner_status !== "ready" ? session.runner_status : session.status)}</span>
              </strong>
              <code class="path">${session.root}</code>
              <span class="muted">
                ${session.sheets} sheets, ${session.cells} cells, opened ${formatTime(session.opened_at)}
              </span>
            </div>
            <div class="row-actions">
              <button
                class="secondary"
                disabled=${busy !== ""}
                onClick=${() => onReopen(session)}
              >
                Open editor
              </button>
              <button
                class="danger"
                disabled=${busy !== ""}
                onClick=${() => onClose(session.id)}
              >
                Shut down
              </button>
            </div>
          </li>
        `,
      )}
    </ul>
  `;
}

function pathSuggestionName(path) {
  const trimmed = String(path).replace(/[\\/]+$/, "");
  const parts = trimmed.split(/[\\/]/).filter(Boolean);
  const name = parts[parts.length - 1];
  return name ? `${name}/` : String(path);
}

function PathField({ id, value, onChange, placeholder }) {
  const [suggestions, setSuggestions] = useState([]);
  const [open, setOpen] = useState(false);
  const [activeIndex, setActiveIndex] = useState(-1);
  const timer = useRef(null);
  const requestSeq = useRef(0);
  const fieldRef = useRef(null);
  const listId = `${id}-suggestions`;

  useEffect(() => {
    return () => clearTimeout(timer.current);
  }, []);

  useEffect(() => {
    function onOutside(event) {
      if (fieldRef.current && !fieldRef.current.contains(event.target)) setOpen(false);
    }
    document.addEventListener("mousedown", onOutside);
    return () => document.removeEventListener("mousedown", onOutside);
  }, []);

  async function loadSuggestions(nextValue) {
    const seq = ++requestSeq.current;
    try {
      const result = await requestMsgPack(`/api/paths?path=${encodeURIComponent(nextValue)}`);
      if (seq === requestSeq.current) {
        setSuggestions(result.matches || []);
        setActiveIndex(-1);
      }
    } catch {
      if (seq === requestSeq.current) {
        setSuggestions([]);
        setActiveIndex(-1);
      }
    }
  }

  function changed(nextValue) {
    onChange(nextValue);
    setOpen(true);
    clearTimeout(timer.current);
    timer.current = setTimeout(() => loadSuggestions(nextValue), 120);
  }

  function choose(suggestion) {
    clearTimeout(timer.current);
    onChange(suggestion);
    setOpen(true);
    setActiveIndex(-1);
    loadSuggestions(suggestion);
  }

  function onKeyDown(event) {
    if (!open) {
      if (event.key === "ArrowDown" && suggestions.length) setOpen(true);
      return;
    }
    if (event.key === "ArrowDown") {
      event.preventDefault();
      setActiveIndex((index) => suggestions.length ? (index + 1) % suggestions.length : -1);
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      setActiveIndex((index) => suggestions.length ? (index <= 0 ? suggestions.length - 1 : index - 1) : -1);
    } else if (event.key === "Escape") {
      setOpen(false);
      setActiveIndex(-1);
    } else if (event.key === "Enter" && activeIndex >= 0 && suggestions[activeIndex]) {
      event.preventDefault();
      choose(suggestions[activeIndex]);
    }
  }

  return html`
    <div
      class="path-field"
      ref=${fieldRef}
      onFocusOut=${(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setOpen(false);
      }}
    >
      <input
        id=${id}
        role="combobox"
        aria-autocomplete="list"
        aria-expanded=${open && suggestions.length > 0}
        aria-controls=${listId}
        placeholder=${placeholder}
        value=${value}
        onInput=${(event) => changed(event.currentTarget.value)}
        onFocus=${() => {
          setOpen(true);
          loadSuggestions(value);
        }}
        onKeyDown=${onKeyDown}
        autocomplete="off"
      />
      ${open && suggestions.length > 0
        ? html`
            <ul class="path-suggestions" id=${listId} role="listbox">
              ${suggestions.map(
                (match, index) => html`
                  <li key=${match} role="none">
                    <button
                      type="button"
                      role="option"
                      aria-selected=${index === activeIndex}
                      tabIndex=${-1}
                      class=${`path-suggestion ${index === activeIndex ? "active" : ""}`}
                      title=${match}
                      onMouseDown=${(event) => event.preventDefault()}
                      onClick=${() => choose(match)}
                    >
                      <span class="path-suggestion-icon" aria-hidden="true">📁</span>
                      <span class="path-suggestion-name">${pathSuggestionName(match)}</span>
                    </button>
                  </li>
                `,
              )}
            </ul>
          `
        : null}
    </div>
  `;
}

function OpenProject({ onOpened, busy, setBusy, setError }) {
  const [path, setPath] = useState("");
  const [paused, setPaused] = useState(false);

  async function submit(event) {
    event.preventDefault();
    setBusy("open");
    setError("");
    try {
      const result = await requestMsgPack("/api/open", {
        method: "POST",
        payload: { path, paused },
      });
      onOpened(result.session, result.home);
      setPath("");
      setPaused(false);
    } catch (error) {
      setError(error.message);
    } finally {
      setBusy("");
    }
  }

  return html`
    <form class="stack" onSubmit=${submit}>
      <label for="open-path">Open a project directory</label>
      <div class="input-row">
        <${PathField}
          id="open-path"
          value=${path}
          onChange=${setPath}
          placeholder="/path/to/MyWorkbook"
        />
        <button type="submit" disabled=${busy !== "" || !path.trim()}>Open project</button>
      </div>
      <label class="checkbox-row">
        <input
          type="checkbox"
          checked=${paused}
          onChange=${(event) => setPaused(event.currentTarget.checked)}
        />
        <span>Open paused (show the stored snapshot, start Julia only when asked)</span>
      </label>
      <p class="hint">The directory must hold a Sourcebooks package with Project.toml.</p>
    </form>
  `;
}

function NewProject({ home, onOpened, busy, setBusy, setError }) {
  const [folder, setFolder] = useState("");
  // The module field tracks whether the user typed a name of their own.
  const [module, setModule] = useState("");
  const [moduleEdited, setModuleEdited] = useState(false);
  const [root, setRoot] = useState(home?.default_root || "");

  useEffect(() => {
    if (!root && home?.default_root) setRoot(home.default_root);
  }, [home]);

  const derivedModule = normalizeModule(folder);
  const target = previewPath(root, folder);

  async function submit(event) {
    event.preventDefault();
    setBusy("new");
    setError("");
    try {
      // Leave module empty unless the user edited it, so the backend runs
      // normalize_module_name and rejects bare keywords.
      const result = await requestMsgPack("/api/new", {
        method: "POST",
        payload: {
          folder,
          module: moduleEdited ? module.trim() : "",
          root,
        },
      });
      onOpened(result.session, result.home);
      setFolder("");
      setModule("");
      setModuleEdited(false);
    } catch (error) {
      setError(error.message);
    } finally {
      setBusy("");
    }
  }

  return html`
    <form class="stack" onSubmit=${submit}>
      <div class="form-grid">
        <label for="project-folder">Project folder</label>
        <input
          id="project-folder"
          placeholder="My Workbook"
          value=${folder}
          onInput=${(event) => setFolder(event.currentTarget.value)}
          autocomplete="off"
        />
        <label for="project-module">Module name</label>
        <input
          id="project-module"
          placeholder="MyWorkbook (derived from the folder name)"
          value=${moduleEdited ? module : derivedModule}
          onInput=${(event) => {
            setModule(event.currentTarget.value);
            setModuleEdited(true);
          }}
          autocomplete="off"
        />
        <label for="project-root">Parent directory</label>
        <${PathField}
          id="project-root"
          value=${root}
          onChange=${setRoot}
          placeholder="/path/to/dir"
        />
        ${target ? html`<p class="hint">The project will be created in '${target}'.</p>` : null}
        <p class="hint">The project starts with one calculation sheet, <code>sheet1.jl</code>.</p>
        <button class="form-submit" type="submit" disabled=${busy !== "" || !folder.trim() || !root.trim()}>
          Create project
        </button>
      </div>
    </form>
  `;
}

function Home() {
  const [home, setHome] = useState(null);
  const [version, setVersion] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState("");
  const [live, setLive] = useState(false);
  const [themeError, setThemeError] = useState(() => getThemePayload()?.error || "");

  useEffect(() => {
    const unsubscribe = subscribeTheme((dark, next) => setThemeError(next?.error || ""));
    return () => {
      unsubscribe();
    };
  }, []);

  async function refresh() {
    try {
      const data = await requestMsgPack("/api/home");
      setHome(data);
      if (data.version) setVersion(data.version);
    } catch (failure) {
      setError(failure.message);
    }
  }

  useEffect(() => {
    refresh();
  }, []);

  useEffect(() => {
    const scheme = location.protocol === "https:" ? "wss" : "ws";
    const url = `${scheme}://${location.host}/ws`;
    let socket = null;
    let reconnectTimer = null;
    let retryDelay = 500;
    let stopped = false;

    function connect() {
      if (stopped) return;
      try {
        socket = new WebSocket(url);
        socket.binaryType = "arraybuffer";
      } catch {
        return;
      }
      socket.onopen = () => {
        const reconnected = retryDelay > 500;
        retryDelay = 500;
        setLive(true);
        if (reconnected) {
          socket.send(pack({ type: "refresh" }));
        }
      };
      socket.onclose = () => {
        setLive(false);
        if (stopped) return;
        reconnectTimer = setTimeout(() => {
          retryDelay = Math.min(retryDelay * 2, 5000);
          connect();
        }, retryDelay);
      };
      socket.onmessage = (event) => {
        try {
          if (!(event.data instanceof ArrayBuffer)) return;
          const message = unpack(new Uint8Array(event.data));
          if (message.type === "hello" && message.version) {
            setVersion(message.version);
          } else if (message.type === "home" && message.home) {
            setHome(message.home);
            if (message.home.version) setVersion(message.home.version);
          }
        } catch {
          // Ignore messages that do not come from this server.
        }
      };
    }

    connect();
    return () => {
      stopped = true;
      clearTimeout(reconnectTimer);
      if (socket) socket.close();
    };
  }, []);

  function openEditor(sessionId) {
    location.assign(`/edit?id=${encodeURIComponent(sessionId)}`);
  }

  function opened(session) {
    setError("");
    setBusy("");
    openEditor(session.id);
  }

  function reopenSession(session) {
    openEditor(session.id);
  }

  async function openRecent(path, paused = false) {
    setBusy("recent");
    setError("");
    try {
      const result = await requestMsgPack("/api/open", {
        method: "POST",
        payload: { path, paused },
      });
      opened(result.session, result.home);
    } catch (failure) {
      setError(failure.message);
      setBusy("");
    }
  }

  async function clearRecent() {
    if (!window.confirm("Clear the recent projects list? Open sessions are not affected.")) {
      return;
    }
    setBusy("recent-clear");
    setError("");
    setNotice("");
    try {
      const result = await requestMsgPack("/api/recent/clear", { method: "POST" });
      if (result.home) setHome(result.home);
      setNotice("Recent projects cleared.");
    } catch (failure) {
      setError(failure.message);
    } finally {
      setBusy("");
    }
  }

  async function forgetRecent(root) {
    setBusy(`forget:${root}`);
    setError("");
    setNotice("");
    try {
      const result = await requestMsgPack("/api/recent/forget", {
        method: "POST",
        payload: { root },
      });
      if (result.home) setHome(result.home);
    } catch (failure) {
      setError(failure.message);
    } finally {
      setBusy("");
    }
  }

  async function closeSession(id) {
    setBusy(id);
    setError("");
    try {
      const result = await requestMsgPack(`/api/sessions/${id}/close`, { method: "POST" });
      setNotice("Session shut down.");
      if (result.home) {
        setHome(result.home);
      } else {
        await refresh();
      }
    } catch (failure) {
      setError(failure.message);
    } finally {
      setBusy("");
    }
  }

  return html`
    <header class="topbar">
      <div class="brand">
        <span class="mark">SB</span>
        <div>
          <h1>Sourcebooks</h1>
          <p>Reactive Julia workbooks</p>
        </div>
      </div>
      <div class="server-state">
        <${ThemePicker} buttonClass="secondary" />
        <span class="live ${live ? "on" : "off"}">${live ? "Live" : "Connecting"}</span>
        <span class="muted">v${version || "..."}</span>
      </div>
    </header>

    ${error ? html`<div class="banner error">${error}</div>` : null}
    ${themeError ? html`<div class="banner error">Theme error: ${themeError}</div>` : null}
    ${notice ? html`<div class="banner notice">${notice}</div>` : null}

    ${home === null
      ? html`<p class="loading">Loading the launcher...</p>`
      : html`
          <main class="layout">
            <section class="panel">
              <div class="panel-heading">
                <h2>Recent projects</h2>
                ${home.recent.length
                  ? html`
                      <button
                        type="button"
                        class="secondary"
                        disabled=${busy !== ""}
                        title="Clear the recent projects list"
                        onClick=${clearRecent}
                      >
                        Clear
                      </button>
                    `
                  : null}
              </div>
              <${RecentProjects}
                recent=${home.recent}
                onOpen=${(path) => openRecent(path, false)}
                onOpenPaused=${(path) => openRecent(path, true)}
                onForget=${forgetRecent}
                busy=${busy}
              />
            </section>

            <section class="panel">
              <h2>Running sessions</h2>
              <${RunningSessions}
                sessions=${home.sessions}
                onClose=${closeSession}
                onReopen=${reopenSession}
                busy=${busy}
              />
            </section>

            <section class="panel">
              <h2>Open project</h2>
              <${OpenProject}
                onOpened=${opened}
                busy=${busy}
                setBusy=${setBusy}
                setError=${setError}
              />
            </section>

            <section class="panel">
              <h2>New project</h2>
              <${NewProject}
                home=${home}
                onOpened=${opened}
                busy=${busy}
                setBusy=${setBusy}
                setError=${setError}
              />
            </section>
          </main>
        `}
  `;
}

initTheme().finally(() => {
  render(html`<${Home} />`, document.getElementById("app"));
});
