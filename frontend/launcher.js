import { h, render } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";

const html = htm.bind(h);
const config = window.__SOURCEBOOKS__ || {};
const authToken = config.token || new URLSearchParams(location.search).get("token") || "";
const STARTER_SHEETS = "summary, inputs, calculations";

async function requestJSON(url, options = {}) {
  const headers = new Headers(options.headers || {});
  if (authToken) headers.set("Authorization", `Bearer ${authToken}`);
  if (options.body) headers.set("Content-Type", "application/json");

  const response = await fetch(url, { ...options, headers, credentials: "same-origin" });
  const text = await response.text();
  let data = {};
  if (text) {
    try {
      data = JSON.parse(text);
    } catch {
      data = { error: text };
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

function StatusDot({ status }) {
  return html`<span class="status-dot ${status}" title=${status}></span>`;
}

function RecentProjects({ recent, onOpen, busy }) {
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
            <button
              class="secondary"
              disabled=${busy !== ""}
              onClick=${() => onOpen(entry.root)}
            >
              Open
            </button>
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
                <${StatusDot} status=${session.status} />
                ${session.name}
                <span class="badge">${session.status}</span>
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
                onClick=${() => onReopen(session.root)}
              >
                Reopen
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

function OpenProject({ onOpened, busy, setBusy, setError }) {
  const [path, setPath] = useState("");
  const [suggestions, setSuggestions] = useState([]);
  const timer = useRef(null);

  function changed(value) {
    setPath(value);
    clearTimeout(timer.current);
    timer.current = setTimeout(async () => {
      try {
        const result = await requestJSON(`/api/paths?path=${encodeURIComponent(value)}`);
        setSuggestions(result.matches || []);
      } catch {
        setSuggestions([]);
      }
    }, 120);
  }

  async function submit(event) {
    event.preventDefault();
    setBusy("open");
    setError("");
    try {
      const result = await requestJSON("/api/open", {
        method: "POST",
        body: JSON.stringify({ path }),
      });
      onOpened(result.session);
      setPath("");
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
        <input
          id="open-path"
          list="path-suggestions"
          placeholder="/path/to/MyWorkbook"
          value=${path}
          onInput=${(event) => changed(event.currentTarget.value)}
          autocomplete="off"
        />
        <button type="submit" disabled=${busy !== "" || !path.trim()}>Open project</button>
      </div>
      <datalist id="path-suggestions">
        ${suggestions.map((match) => html`<option value=${match} key=${match}></option>`)}
      </datalist>
      <p class="hint">The directory must hold a Sourcebooks package with Project.toml.</p>
    </form>
  `;
}

function NewProject({ home, onOpened, busy, setBusy, setError }) {
  const [name, setName] = useState("");
  const [root, setRoot] = useState(home?.default_root || "");
  const [sheets, setSheets] = useState(STARTER_SHEETS);
  const [starter, setStarter] = useState(true);

  useEffect(() => {
    if (!root && home?.default_root) setRoot(home.default_root);
  }, [home]);

  function specs() {
    return sheets
      .split(",")
      .map((sheet) => sheet.trim())
      .filter(Boolean)
      .map((sheet) => ({
        name: sheet,
        kind: starter && sheet === "summary" ? "summary" : "calculation",
      }));
  }

  async function submit(event) {
    event.preventDefault();
    setBusy("new");
    setError("");
    try {
      const result = await requestJSON("/api/new", {
        method: "POST",
        body: JSON.stringify({ name, root, sheets: specs() }),
      });
      onOpened(result.session);
      setName("");
    } catch (error) {
      setError(error.message);
    } finally {
      setBusy("");
    }
  }

  return html`
    <form class="stack" onSubmit=${submit}>
      <label for="project-name">New project</label>
      <div class="grid-two">
        <input
          id="project-name"
          placeholder="Project name, for example MyWorkbook"
          value=${name}
          onInput=${(event) => setName(event.currentTarget.value)}
          autocomplete="off"
        />
        <input
          placeholder="Target directory"
          value=${root}
          onInput=${(event) => setRoot(event.currentTarget.value)}
          autocomplete="off"
        />
      </div>
      <input
        placeholder="Sheet tabs, separated by commas"
        value=${sheets}
        onInput=${(event) => setSheets(event.currentTarget.value)}
        autocomplete="off"
      />
      <label class="check">
        <input
          type="checkbox"
          checked=${starter}
          onChange=${(event) => setStarter(event.currentTarget.checked)}
        />
        Starter layout: a summary sheet named summary, plus inputs and calculations
      </label>
      <p class="hint">A sheet named summary becomes a Summary Sheet when the starter layout is on.</p>
      <button type="submit" disabled=${busy !== "" || !name.trim() || !root.trim()}>
        Create project
      </button>
    </form>
  `;
}

function Home() {
  const [home, setHome] = useState(null);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState("");
  const [live, setLive] = useState(false);

  async function refresh() {
    try {
      setHome(await requestJSON("/api/home"));
    } catch (failure) {
      setError(failure.message);
    }
  }

  useEffect(() => {
    refresh();
  }, []);

  useEffect(() => {
    const scheme = location.protocol === "https:" ? "wss" : "ws";
    const url = `${scheme}://${location.host}/ws?token=${encodeURIComponent(authToken)}`;
    let socket = null;
    try {
      socket = new WebSocket(url);
    } catch {
      return undefined;
    }
    socket.onopen = () => setLive(true);
    socket.onclose = () => setLive(false);
    socket.onmessage = (event) => {
      try {
        const message = JSON.parse(event.data);
        if (message.type === "home" && message.home) setHome(message.home);
      } catch {
        // Ignore messages that do not come from this server.
      }
    };
    return () => socket.close();
  }, []);

  function opened(session) {
    setError("");
    setNotice(`Opened ${session.name}. The editor arrives in U02.`);
    setBusy("");
    refresh();
  }

  async function openRecent(path) {
    setBusy("recent");
    setError("");
    try {
      const result = await requestJSON("/api/open", {
        method: "POST",
        body: JSON.stringify({ path }),
      });
      opened(result.session);
    } catch (failure) {
      setError(failure.message);
      setBusy("");
    }
  }

  async function closeSession(id) {
    setBusy(id);
    setError("");
    try {
      await requestJSON(`/api/sessions/${id}/close`, { method: "POST" });
      setNotice("Session shut down.");
      await refresh();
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
        <span class="live ${live ? "on" : "off"}">${live ? "Live" : "Connecting"}</span>
        <span class="muted">v${config.version || "unknown"}</span>
      </div>
    </header>

    ${error ? html`<div class="banner error">${error}</div>` : null}
    ${notice ? html`<div class="banner notice">${notice}</div>` : null}

    ${home === null
      ? html`<p class="loading">Loading the launcher...</p>`
      : html`
          <main class="layout">
            <section class="panel">
              <h2>Recent projects</h2>
              <${RecentProjects} recent=${home.recent} onOpen=${openRecent} busy=${busy} />
            </section>

            <section class="panel">
              <h2>Running sessions</h2>
              <${RunningSessions}
                sessions=${home.sessions}
                onClose=${closeSession}
                onReopen=${openRecent}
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

render(html`<${Home} />`, document.getElementById("app"));
