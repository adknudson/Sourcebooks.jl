import { h, render } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { createSessionConnection } from "./common/Connection.js";
import { CellOutput } from "./components/CellOutput.js";
import { summaryTitle, summaryWidth } from "./common/Summary.js";

const html = htm.bind(h);

const params = new URLSearchParams(location.search);
const requestedSheet = params.get("sheet") || "";

// Remove the one-time token parameter while keeping the sheet in the URL.
if (params.has("token")) {
  const clean = new URL(location.href);
  clean.searchParams.delete("token");
  history.replaceState(null, "", clean.pathname + clean.search + clean.hash);
}

const sessionId = (location.pathname.match(/^\/print\/([0-9a-fA-F-]+)$/) || [])[1] || "";

/**
 * Fetch the remaining pages of every table output, so a table prints in full.
 * A failed page load keeps the rows that were already fetched.
 *
 * @param {any} session
 * @param {{ send: (type: string, payload?: object) => Promise<any> }} conn
 */
async function expandTables(session, conn) {
  const cells = { ...session.cells };
  for (const [id, cell] of Object.entries(cells)) {
    const output = cell.output;
    if (!output || output.mime !== "application/vnd.sourcebooks.table") continue;
    if (!output.body || !output.body.has_more) continue;

    let rows = [...output.body.rows];
    let page = output.body.page;
    let hasMore = true;
    for (let guard = 0; hasMore && guard < 500; guard += 1) {
      try {
        const reply = await conn.send("get_output_page", { cell_id: id, page: page + 1 });
        const next = reply.output.body;
        rows = rows.concat(next.rows);
        page = next.page;
        hasMore = next.has_more;
      } catch {
        break;
      }
    }
    cells[id] = {
      ...cell,
      output: {
        ...output,
        body: { ...output.body, rows, page: 0, has_more: false },
      },
    };
  }
  return { ...session, cells };
}

function PrintReport({ session, error }) {
  if (error) return html`<p class="print-error">${error}</p>`;
  if (!session) return html`<p class="print-boot">Loading report…</p>`;

  const sheets = (session.sheets || [])
    .filter((sheet) => sheet.kind === "summary")
    .filter((sheet) => !requestedSheet || sheet.name === requestedSheet);
  if (sheets.length === 0) return html`<p class="print-error">No summary sheet to print.</p>`;

  return html`
    ${sheets.map((sheet) => {
      const cells = (sheet.display_order || [])
        .map((id) => session.cells?.[id])
        .filter(Boolean);
      return html`
        <section class="print-sheet" key=${sheet.name}>
          <header class="print-sheet-header">
            <h1>${sheet.name}</h1>
          </header>

          <div class="print-cards">
            ${cells.map(
              (cell) => html`
                <article class="print-card" key=${cell.id} data-width=${summaryWidth(cell.metadata)}>
                  <h2 class="print-card-title">${summaryTitle(cell)}</h2>
                  ${cell.output
                    ? html`<div class="print-card-output">
                        <${CellOutput} output=${cell.output} />
                      </div>`
                    : cell.error
                      ? html`<p class="print-card-error">
                          ${cell.error.type}: ${cell.error.message}
                        </p>`
                      : html`<p class="print-empty">No output.</p>`}
                </article>
              `,
            )}
          </div>

          <footer class="print-footer">
            <span>${session.name} · ${sheet.name}</span>
            <span>Printed ${new Date().toLocaleString()}</span>
          </footer>
        </section>
      `;
    })}
  `;
}

function PrintApp() {
  const [session, setSession] = useState(null);
  const [error, setError] = useState("");
  const [ready, setReady] = useState(false);
  const connectionRef = useRef(null);
  const expandedRef = useRef(false);

  useEffect(() => {
    if (!sessionId) {
      setError("Missing session id in the print URL.");
      return;
    }
    const conn = createSessionConnection({
      sessionId,
      onSession: setSession,
      onSessionClosed: () => setError("This session is closed."),
      onError: (err) => setError(err.message || "Could not load this session."),
      onConnectionChange: () => {},
    });
    connectionRef.current = conn;
    return () => conn.close();
  }, []);

  useEffect(() => {
    if (!session || expandedRef.current) return;
    expandedRef.current = true;
    let cancelled = false;
    expandTables(session, connectionRef.current)
      .then((next) => {
        if (cancelled) return;
        setSession(next);
        setReady(true);
      })
      .catch((err) => {
        if (cancelled) return;
        setError(err.message || "Could not load the report.");
      });
    return () => {
      cancelled = true;
    };
  }, [session]);

  useEffect(() => {
    if (!ready) return;
    let cancelled = false;
    (async () => {
      try {
        await document.fonts?.ready;
      } catch {
        // Font loading is best effort. Print anyway.
      }
      await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      if (cancelled) return;
      window.print();
      connectionRef.current?.close();
    })();
    return () => {
      cancelled = true;
    };
  }, [ready]);

  return html`
    <main class="print-app">
      <${PrintReport} session=${session} error=${error} />
    </main>
  `;
}

const host = document.getElementById("print-app");
host.replaceChildren();
render(html`<${PrintApp} />`, host);
