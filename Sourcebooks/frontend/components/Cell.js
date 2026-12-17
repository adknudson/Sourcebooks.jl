import { h } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { CellInput } from "./CellInput.js";
import { CellLogs } from "./CellLogs.js";
import { CellOutput } from "./CellOutput.js";
import { DiagnosticLinks } from "./DiagnosticLinks.js";
import { RunArea } from "./RunArea.js";
import { dependencyLabels } from "../common/Dependencies.js";
import { usePopoverPosition } from "../common/Popover.js";
import { cellResult } from "../common/Session.js";
import { SUMMARY_WIDTHS, summaryTitle, summaryWidth } from "../common/Summary.js";

const html = htm.bind(h);

/**
 * One Pluto-style reactive cell card on the active sheet.
 *
 * @param {{
 *   group?: string,
 *   cell: any,
 *   cells: Record<string, any>,
 *   compatibleSheets: Array<{ name: string, kind: string }>,
 *   localCode: string,
 *   running: boolean,
 *   focusAfterCreation: boolean,
 *   isFirst: boolean,
 *   dependency?: import("../common/Dependencies.js").DependencyRole,
 *   editEntry?: any,
 *   onEditValue?: (entry: any, anchor: Element) => void,
 *   onChangeCode: (cellId: string, code: string) => void,
 *   onRunCell: (cellId: string) => void,
 *   onRunAndAdd: (cellId: string) => void,
 *   onComplete: (payload: { code: string, pos: number }) => Promise<any>,
 *   onCompleteSymbols: () => Promise<any>,
 *   onDiagnose: (payload: { code: string }) => Promise<any>,
 *   onFormat: (cellId: string) => void,
 *   formatEdit?: { code: string, token: number } | null,
 *   onCursorQuery: (query: string | null) => void,
 *   onDocsKey: (query: string) => void,
 *   onAddBefore: (cellId: string) => void,
 *   onAddAfter: (cellId: string) => void,
 *   onDelete: (cellId: string) => void,
 *   onToggleFold: (cellId: string, folded: boolean) => void,
 *   onToggleDisabled: (cellId: string, disabled: boolean) => void,
 *   onMoveSheet: (cellId: string, targetSheet: string) => void,
 *   onMoveDelta: (cellId: string, delta: number) => void,
 *   onFocusNeighbor: (cellId: string, delta: number, atEnd?: boolean) => void,
 *   onJump: (cellId: string) => void,
 *   onOutputPage: (cellId: string, page: number) => Promise<any>,
 *   onSetWidth: (cellId: string, width: "full" | "half" | "third") => void,
 *   onDragStart: (cellId: string, event: DragEvent) => void,
 *   onDragEnd: () => void,
 * }} props
 */
export function Cell({
  group = "",
  cell,
  cells,
  compatibleSheets,
  localCode,
  running,
  focusAfterCreation,
  isFirst,
  dependency,
  editEntry = null,
  onEditValue,
  onChangeCode,
  onRunCell,
  onRunAndAdd,
  onComplete,
  onCompleteSymbols,
  onDiagnose,
  onFormat,
  formatEdit = null,
  onCursorQuery,
  onDocsKey,
  onAddBefore,
  onAddAfter,
  onDelete,
  onToggleFold,
  onToggleDisabled,
  onMoveSheet,
  onMoveDelta,
  onFocusNeighbor,
  onJump,
  onOutputPage,
  onSetWidth,
  onDragStart,
  onDragEnd,
}) {
  const [menuOpen, setMenuOpen] = useState(false);
  const menuRef = usePopoverPosition(menuOpen, "end", cell.id);
  const codeDiffers = localCode !== cell.code;
  const lastResult = useRef(null);
  const result = cellResult(cell, localCode, lastResult.current);
  lastResult.current = result;
  const otherSheets = compatibleSheets.filter((sheet) => sheet.name !== cell.sheet);
  const summary = cell.layer === "summary";
  const width = summaryWidth(cell.metadata);
  const title = summary ? summaryTitle(cell) : null;

  useEffect(() => {
    if (!menuOpen) return;
    const onOutside = (/** @type {MouseEvent} */ event) => {
      if (menuRef.current && !menuRef.current.contains(/** @type {Node} */ (event.target))) {
        setMenuOpen(false);
      }
    };
    const onKey = (/** @type {KeyboardEvent} */ event) => {
      if (event.key === "Escape") setMenuOpen(false);
    };
    document.addEventListener("mousedown", onOutside);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onOutside);
      document.removeEventListener("keydown", onKey);
    };
  }, [menuOpen]);

  const cardClasses = [
    "sb-cell",
    `status-${cell.status}`,
    cell.folded ? "folded" : "unfolded",
    cell.disabled ? "disabled" : "",
    codeDiffers ? "code-differs" : "",
    running ? "running" : "",
    summary ? "summary-card" : "",
  ]
    .filter(Boolean)
    .join(" ");

  const header = html`
    <div class=${summary ? "sb-cell-toolbar sb-summary-header" : "sb-cell-toolbar"}>
      <div class="sb-cell-meta">
        ${summary
          ? html`<h3 class="sb-summary-card-title" title=${title}>${title}</h3>`
          : html`
              ${dependency ? html`<span class="sb-trace-tag">${dependencyLabels[dependency]}</span>` : null}
              ${cell.definitions?.length
                ? html`<span class="sb-defs" title="Defined symbols">
                    ${cell.definitions.join(", ")}
                  </span>`
                : null}
              ${cell.disabled ? html`<span class="sb-pill-disabled">Disabled</span>` : null}
              ${codeDiffers ? html`<span class="sb-pill-dirty">Unsaved edit</span>` : null}
            `}
        ${summary && dependency
          ? html`<span class="sb-trace-tag">${dependencyLabels[dependency]}</span>`
          : null}
      </div>

      <div class="sb-cell-actions" ref=${menuRef}>
        ${editEntry
          ? html`
              <button
                type="button"
                class="secondary sb-edit-value-btn"
                onClick=${(event) => onEditValue?.(editEntry, event.currentTarget)}
              >Edit Value</button>
            `
          : null}
        <button
          type="button"
          class="sb-icon-btn"
          title="Cell actions"
          aria-label="Cell actions"
          aria-expanded=${menuOpen}
          onClick=${() => setMenuOpen((open) => !open)}
        >
          ⋯
        </button>
        ${menuOpen
          ? html`
              <div class="sb-popover-menu" ref=${menuRef} role="menu">
                ${summary
                  ? html`
                      <div class="sb-menu-label">Card width</div>
                      <div class="sb-width-control">
                        ${SUMMARY_WIDTHS.map((value) => html`
                          <button
                            type="button"
                            key=${value}
                            role="menuitemradio"
                            aria-checked=${width === value}
                            onClick=${() => {
                              setMenuOpen(false);
                              onSetWidth(cell.id, value);
                            }}
                          >
                            ${value === "full" ? "Full" : value === "half" ? "Half" : "Third"}
                          </button>
                        `)}
                      </div>
                      <div class="sb-menu-divider"></div>
                    `
                  : null}
                <button
                  type="button"
                  role="menuitem"
                  title="Format cell (Alt+Shift+F)"
                  onClick=${() => {
                    setMenuOpen(false);
                    onFormat(cell.id);
                  }}
                >
                  Format cell
                </button>
                <button
                  type="button"
                  role="menuitem"
                  onClick=${() => {
                    setMenuOpen(false);
                    onToggleFold(cell.id, !cell.folded);
                  }}
                >
                  ${cell.folded ? "Show code" : "Hide code"}
                </button>
                <button
                  type="button"
                  role="menuitem"
                  onClick=${() => {
                    setMenuOpen(false);
                    onToggleDisabled(cell.id, !cell.disabled);
                  }}
                >
                  ${cell.disabled ? "Enable cell" : "Disable cell"}
                </button>
                <button
                  type="button"
                  role="menuitem"
                  onClick=${() => {
                    setMenuOpen(false);
                    onMoveDelta(cell.id, -1);
                  }}
                >
                  Move up
                </button>
                <button
                  type="button"
                  role="menuitem"
                  onClick=${() => {
                    setMenuOpen(false);
                    onMoveDelta(cell.id, +1);
                  }}
                >
                  Move down
                </button>
                ${otherSheets.length
                  ? html`
                      <div class="sb-menu-divider"></div>
                      <div class="sb-menu-label">Move to sheet</div>
                      ${otherSheets.map(
                        (target) => html`
                          <button
                            type="button"
                            role="menuitem"
                            key=${target.name}
                            onClick=${() => {
                              setMenuOpen(false);
                              onMoveSheet(cell.id, target.name);
                            }}
                          >
                            ${target.name}
                          </button>
                        `,
                      )}
                    `
                  : null}
                <div class="sb-menu-divider"></div>
                <button
                  type="button"
                  role="menuitem"
                  class="danger"
                  onClick=${() => {
                    setMenuOpen(false);
                    onDelete(cell.id);
                  }}
                >
                  Delete cell
                </button>
              </div>
            `
          : null}
      </div>
    </div>
  `;

  const footer = summary
    ? html`
        <div class="sb-summary-card-footer">
          ${cell.definitions?.length
            ? html`<span class="sb-defs" title="Defined symbols">${cell.definitions.join(", ")}</span>`
            : null}
          ${cell.disabled ? html`<span class="sb-pill-disabled">Disabled</span>` : null}
          ${codeDiffers ? html`<span class="sb-pill-dirty">Unsaved edit</span>` : null}
          <${RunArea}
            runtimeNs=${result?.runtime_ns}
            running=${running}
            disabled=${cell.disabled}
            codeDiffers=${codeDiffers}
            onRun=${() => onRunCell(cell.id)}
          />
        </div>
      `
    : null;

  return html`
    <article class=${cardClasses} id=${group ? `cell-${group}-${cell.id}` : `cell-${cell.id}`} data-cell-id=${cell.id} data-group=${group} data-dependency=${dependency} tabIndex=${-1}>
      <button
        type="button"
        class="sb-add-cell before"
        title="Add cell above"
        tabIndex=${isFirst ? undefined : -1}
        onClick=${() => onAddBefore(cell.id)}
      >
        <span aria-hidden="true">+</span>
      </button>

      <div
        class="sb-shoulder"
        draggable="true"
        title="Drag to reorder cell"
        onDragStart=${(event) => onDragStart(cell.id, event)}
        onDragEnd=${onDragEnd}
      >
        <button
          type="button"
          class="sb-fold-btn"
          title=${cell.folded ? "Show code" : "Hide code"}
          aria-label=${cell.folded ? "Show code" : "Hide code"}
          aria-expanded=${!cell.folded}
          onClick=${() => onToggleFold(cell.id, !cell.folded)}
        >
          ${cell.folded ? "▸" : "▾"}
        </button>
        <span class="sb-drag-grip" aria-hidden="true">⋮⋮</span>
      </div>

      <div class="sb-trafficlight" title=${`Cell status: ${cell.status}`}></div>

      <div class=${summary ? "sb-cell-body sb-summary-card" : "sb-cell-body"}>
        ${summary ? header : null}

        ${result?.output
          ? html`
              <div class="sb-cell-output">
                <${CellOutput}
                  output=${result.output}
                  onPage=${result.output === cell.output ? (page) => onOutputPage(cell.id, page) : undefined}
                />
              </div>
            `
          : null}

        ${result?.error
          ? html`
              <div class="sb-cell-error ${result.status}">
                <strong class="sb-error-type">${result.error.type}</strong>
                <pre class="sb-error-message">${result.error.message}</pre>
                <${DiagnosticLinks} cellIds=${result.error.cells} cells=${cells} onJump=${onJump} />
              </div>
            `
          : null}

        <${CellLogs} logs=${result?.logs} />

        ${summary ? null : header}

        ${cell.folded
          ? html`
              <button
                type="button"
                class="sb-folded-stub"
                onClick=${() => onToggleFold(cell.id, false)}
                title="Click to show cell code"
              >
                <code>${(localCode.split("\n")[0] || "(empty cell)").slice(0, 80)}</code>
                <span>Show code</span>
              </button>
            `
          : html`
              <div class="sb-cell-input-wrap">
                <${CellInput}
                  cellId=${cell.id}
                  group=${group}
                  localCode=${localCode}
                  focusAfterCreation=${focusAfterCreation}
                  onChange=${(nextCode) => onChangeCode(cell.id, nextCode)}
                  onSubmit=${() => onRunCell(cell.id)}
                  onRunAndAdd=${() => onRunAndAdd(cell.id)}
                  onDelete=${() => onDelete(cell.id)}
                  onComplete=${onComplete}
                  onCompleteSymbols=${onCompleteSymbols}
                  onDiagnose=${onDiagnose}
                  onFormat=${() => onFormat(cell.id)}
                  formatEdit=${formatEdit}
                  onCursorQuery=${onCursorQuery}
                  onDocsKey=${onDocsKey}
                  onFocusNeighbor=${(delta, atEnd) => onFocusNeighbor(cell.id, delta, atEnd)}
                  onMoveCell=${(delta) => onMoveDelta(cell.id, delta)}
                  onFold=${(nextFolded) => onToggleFold(cell.id, nextFolded)}
                />
                ${summary
                  ? null
                  : html`
                      <${RunArea}
                        runtimeNs=${result?.runtime_ns}
                        running=${running}
                        disabled=${cell.disabled}
                        codeDiffers=${codeDiffers}
                        onRun=${() => onRunCell(cell.id)}
                      />
                    `}
              </div>
            `}

        ${footer}
      </div>

      <button
        type="button"
        class="sb-add-cell after"
        title="Add cell below (Ctrl+Enter)"
        onClick=${() => onAddAfter(cell.id)}
      >
        <span aria-hidden="true">+</span>
      </button>
    </article>
  `;
}
