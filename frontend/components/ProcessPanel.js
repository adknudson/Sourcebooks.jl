import { h } from "preact";
import htm from "htm";
import { PackageTerminal } from "./PackageTerminal.js";

const html = htm.bind(h);

const STATUS_LABELS = {
  idle: "Idle",
  running: "Running",
  ok: "Done",
  error: "Failed",
  interrupted: "Stopped",
};

/**
 * Package terminal with a status line and the controls that act on it. The
 * Imports tool and the full-screen dialog share this component.
 *
 * @param {{
 *   pkg: { label: string, status: string, lines: string[] },
 *   onCancel: () => void,
 *   onExpand?: (() => void) | null,
 * }} props
 */
export function ProcessPanel({ pkg, onCancel, onExpand = null }) {
  const status = pkg?.status || "idle";
  const running = status === "running";
  return html`
    <div class="sb-process-panel">
      <div class="sb-process-toolbar">
        <span class="sb-process-status ${status}" role="status">${STATUS_LABELS[status] || status}</span>
        <code class="sb-process-label" title=${pkg?.label || ""}>${pkg?.label || "package operations"}</code>
        ${running
          ? html`<button type="button" class="secondary" onClick=${onCancel}>Stop</button>`
          : null}
        ${onExpand
          ? html`
              <button type="button" class="secondary sb-process-expand" onClick=${onExpand}
                title="Expand" aria-label="Expand package output">⤢</button>
            `
          : null}
      </div>
      <${PackageTerminal} lines=${pkg?.lines || []} status=${status} />
    </div>
  `;
}
