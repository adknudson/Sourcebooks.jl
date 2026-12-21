import { h } from "preact";
import { useState } from "preact/hooks";
import htm from "htm";
import { dependencyLabels } from "../common/Dependencies.js";
import { visualEditState } from "../common/ValueEdit.js";

const html = htm.bind(h);
const layers = ["calculation", "summary"];

/**
 * @typedef {{ name: string, cell: string, sheet: string, layer: string,
 *   status: string, value_type: string | null, preview: string | null,
 *   visual_editor?: { kind: string, options: Record<string, any> } | null,
 *   editable?: boolean, edit_reason?: string | null }} CatalogEntry
 * @param {{ entries: CatalogEntry[], activeSheet: { name: string, kind: "calculation" | "summary" } | null,
 *   marks: Map<string, import("../common/Dependencies.js").DependencyRole>, tracedCell: string | null,
 *   onJump: (id: string) => void, onTrace: (id: string | null) => void,
 *   onEditValue: (entry: CatalogEntry, anchor: Element) => void }} props
 */
export function VariableExplorer({ entries, activeSheet, marks, tracedCell, onJump, onTrace, onEditValue }) {
  const [query, setQuery] = useState("");
  const [scope, setScope] = useState("project");
  const [projectLayer, setProjectLayer] = useState("all");
  const [status, setStatus] = useState("all");
  const thisSheet = scope === "sheet";
  const layer = thisSheet ? (activeSheet?.kind ?? "all") : projectLayer;
  const search = query.trim().toLowerCase();
  const visible = entries.filter((entry) =>
    (!thisSheet || entry.sheet === activeSheet?.name) &&
    (layer === "all" || entry.layer === layer) &&
    (status === "all" || entry.status === "error" || entry.status === "blocked") &&
    entry.name.toLowerCase().includes(search)
  );

  return html`
    <aside id="sb-variable-explorer" class="sb-variable-explorer" aria-labelledby="sb-explorer-title">
      <div class="sb-explorer-controls">
        <h2 id="sb-explorer-title">Variable Explorer</h2>
        <input type="search" aria-label="Search symbols" placeholder="Search symbols…"
          value=${query} onInput=${(event) => setQuery(event.currentTarget.value)} />
        <div class="sb-explorer-filters">
          <label>Scope
            <select value=${scope} onChange=${(event) => setScope(event.currentTarget.value)}>
              <option value="project">All sheets</option>
              <option value="sheet">This sheet</option>
            </select>
          </label>
          <label>Layer
            <select value=${layer} disabled=${thisSheet} onChange=${(event) => setProjectLayer(event.currentTarget.value)}>
              <option value="all">All layers</option>
              <option value="calculation">Calculation</option>
              <option value="summary">Summary</option>
            </select>
          </label>
          <label>Status
            <select value=${status} onChange=${(event) => setStatus(event.currentTarget.value)}>
              <option value="all">All statuses</option>
              <option value="issues">Error or blocked</option>
            </select>
          </label>
        </div>
        ${tracedCell ? html`
          <div class="sb-explorer-trace">
            <span class="sb-trace-tag" data-dependency="upstream">Upstream</span>
            <span class="sb-trace-tag" data-dependency="downstream">Downstream</span>
            <button type="button" class="secondary" onClick=${() => onTrace(null)}>Clear trace</button>
          </div>
        ` : null}
      </div>

      <div class="sb-explorer-results">
        ${visible.length === 0 ? html`<p class="muted">${entries.length ? "No matching symbols." : "No symbols yet."}</p>` : null}
        ${layers.map((kind) => {
          const group = visible.filter((entry) => entry.layer === kind);
          if (group.length === 0) return null;
          return html`
            <section key=${kind} class="sb-explorer-group">
              <h3>${kind === "calculation" ? "Calculation" : "Summary"}</h3>
              <ul>
                ${group.map((entry) => {
                  const mark = marks.get(entry.cell);
                  const editState = visualEditState(entry);
                  return html`
                    <li key=${entry.name} class="sb-explorer-entry" data-dependency=${mark}>
                      <button type="button" class="secondary sb-explorer-target" onClick=${() => onJump(entry.cell)}>
                        <span class="sb-explorer-symbol">
                          <span class="sb-explorer-status ${entry.status}" role="img" aria-label=${entry.status} title=${entry.status}></span>
                          <code title=${entry.name}>${entry.name}</code>
                        </span>
                        <span class="sb-explorer-meta" title=${[entry.sheet, entry.value_type].filter(Boolean).join(" · ")}>
                          ${entry.sheet}${entry.value_type ? ` · ${entry.value_type}` : ""}
                        </span>
                        ${entry.preview !== null ? html`<code class="sb-explorer-preview" title=${entry.preview}>${entry.preview}</code>` : null}
                        ${mark ? html`<span class="sb-trace-tag">${dependencyLabels[mark]}</span>` : null}
                      </button>
                      ${editState
                        ? html`
                            <button type="button" class="secondary sb-explorer-edit-btn"
                              disabled=${editState.disabled}
                              title=${editState.title}
                              onClick=${(event) => onEditValue?.(entry, event.currentTarget)}>
                              Edit Value
                            </button>
                          `
                        : null}
                      <button type="button" class="secondary sb-explorer-trace-btn"
                        aria-label=${`Trace ${entry.name}`} aria-pressed=${tracedCell === entry.cell}
                        onClick=${() => onTrace(tracedCell === entry.cell ? null : entry.cell)}>Trace</button>
                      ${editState?.reason
                        ? html`<p class="sb-explorer-edit-reason">${editState.reason}</p>`
                        : null}
                    </li>
                  `;
                })}
              </ul>
            </section>
          `;
        })}
      </div>
    </aside>
  `;
}
