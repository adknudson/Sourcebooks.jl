import { h } from "preact";
import htm from "htm";

const html = htm.bind(h);

/**
 * Sheet list for the Explorer tool window.
 *
 * @param {{
 *   sheets: Array<{ name: string, kind: "calculation" | "summary", status: string, display_order: string[] }>,
 *   activeSheet: string | null,
 *   onSelect: (name: string) => void,
 * }} props
 */
export function ExplorerPanel({ sheets, activeSheet, onSelect }) {
  return html`
    <div class="sb-explorer-panel">
      <div class="sb-explorer-section">
        <h3>Sheets</h3>
        ${sheets.length === 0
          ? html`<p class="muted">No sheets yet.</p>`
          : html`
              <ul class="sb-explorer-sheet-list">
                ${sheets.map((sheet) => {
                  const isSummary = sheet.kind === "summary";
                  const hasProblem = sheet.status === "error" || sheet.status === "blocked";
                  return html`
                    <li key=${sheet.name}>
                      <button
                        type="button"
                        class="sb-explorer-sheet ${sheet.name === activeSheet ? "active" : ""}"
                        aria-current=${sheet.name === activeSheet ? "page" : undefined}
                        title=${`${sheet.name} (${isSummary ? "Summary" : "Calculation"} sheet)`}
                        onClick=${() => onSelect(sheet.name)}
                      >
                        <span class="sb-tab-kind-icon ${isSummary ? "" : "calc"}" aria-hidden="true">
                          ${isSummary ? "▤" : "ƒ"}
                        </span>
                        <span class="sb-explorer-sheet-name">${sheet.name}</span>
                        ${hasProblem
                          ? html`<span class="sb-tab-dot ${sheet.status}" title=${`Sheet has ${sheet.status} cells`}></span>`
                          : null}
                      </button>
                    </li>
                  `;
                })}
              </ul>
            `}
      </div>
    </div>
  `;
}
