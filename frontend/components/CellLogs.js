import { h } from "preact";
import { useState } from "preact/hooks";
import htm from "htm";
import { formatLogTime, hasLogAlert, logSummary } from "../common/Logs.js";

const html = htm.bind(h);

/**
 * Collapsed log strip for one cell. A warning or error stays visible in the
 * summary line even while the list is closed.
 *
 * @param {{ logs?: Array<{ level: string, message: string, time: number }> }} props
 */
export function CellLogs({ logs }) {
  const [open, setOpen] = useState(false);
  if (!Array.isArray(logs) || logs.length === 0) return null;

  const alert = hasLogAlert(logs);
  return html`
    <div class=${`sb-cell-logs ${alert ? "has-alert" : ""}`}>
      <button
        type="button"
        class="sb-logs-toggle"
        aria-expanded=${open}
        onClick=${() => setOpen(!open)}
      >
        <span class="sb-logs-label">Logs</span>
        <span class="sb-logs-count">${logs.length}</span>
        ${open ? null : html`<span class="sb-logs-summary">${logSummary(logs)}</span>`}
        <span class="sb-logs-chevron" aria-hidden="true">${open ? "▾" : "▸"}</span>
      </button>
      ${open
        ? html`
            <ol class="sb-logs-list">
              ${logs.map(
                (log, index) => html`
                  <li key=${index} class=${`sb-log sb-log-${log.level}`}>
                    <span class="sb-log-level">${log.level}</span>
                    <span class="sb-log-time">${formatLogTime(log.time)}</span>
                    <pre class="sb-log-message">${log.message}</pre>
                  </li>
                `,
              )}
            </ol>
          `
        : null}
    </div>
  `;
}
