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
import { visualEditState } from "../common/ValueEdit.js";

const html = htm.bind(h);

function FoldIcon({ folded }) {
  if (folded) {
    return html`
      <svg class="sb-fold-icon" viewBox="0 0 512 512" fill="currentColor" aria-hidden="true" focusable="false">
        <path d="M432,448a15.92,15.92,0,0,1-11.31-4.69l-352-352A16,16,0,0,1,91.31,68.69l352,352A16,16,0,0,1,432,448Z"/>
        <path d="M255.66,384c-41.49,0-81.5-12.28-118.92-36.5-34.07-22-64.74-53.51-88.7-91l0-.08c19.94-28.57,41.78-52.73,65.24-72.21a2,2,0,0,0,.14-2.94L93.5,161.38a2,2,0,0,0-2.71-.12c-24.92,21-48.05,46.76-69.08,76.92a31.92,31.92,0,0,0-.64,35.54c26.41,41.33,60.4,76.14,98.28,100.65C162,402,207.9,416,255.66,416a239.13,239.13,0,0,0,75.8-12.58,2,2,0,0,0,.77-3.31l-21.58-21.58a4,4,0,0,0-3.83-1A204.8,204.8,0,0,1,255.66,384Z"/>
        <path d="M490.84,238.6c-26.46-40.92-60.79-75.68-99.27-100.53C349,110.55,302,96,255.66,96a227.34,227.34,0,0,0-74.89,12.83,2,2,0,0,0-.75,3.31l21.55,21.55a4,4,0,0,0,3.88,1A192.82,192.82,0,0,1,255.66,128c40.69,0,80.58,12.43,118.55,37,34.71,22.4,65.74,53.88,89.76,91a.13.13,0,0,1,0,.16,310.72,310.72,0,0,1-64.12,72.73,2,2,0,0,0-.15,2.95l19.9,19.89a2,2,0,0,0,2.7.13,343.49,343.49,0,0,0,68.64-78.48A32.2,32.2,0,0,0,490.84,238.6Z"/>
        <path d="M256,160a95.88,95.88,0,0,0-21.37,2.4,2,2,0,0,0-1,3.38L346.22,278.34a2,2,0,0,0,3.38-1A96,96,0,0,0,256,160Z"/>
        <path d="M165.78,233.66a2,2,0,0,0-3.38,1,96,96,0,0,0,115,115,2,2,0,0,0,1-3.38Z"/>
      </svg>
    `;
  }
  return html`
    <svg class="sb-fold-icon" viewBox="0 0 512 512" fill="none" stroke="currentColor" stroke-width="32"
      stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">
      <path d="M255.66,112c-77.94,0-157.89,45.11-220.83,135.33a16,16,0,0,0-.27,17.77C82.92,340.8,161.8,400,255.66,400,348.5,400,429,340.62,477.45,264.75a16.14,16.14,0,0,0,0-17.47C428.89,172.28,347.8,112,255.66,112Z"/>
      <circle cx="256" cy="256" r="80"/>
    </svg>
  `;
}

/**
 * One reactive cell card on the active sheet.
 *
 * @param {{
 *   group?: string,
 *   cell: any,
 *   cells: Record<string, any>,
 *   compatibleSheets: Array<{ name: string, kind: string }>,
 *   localCode: string,
 *   running: boolean,
 *   sheetDisabled?: boolean,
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
 *   onFocusCode?: () => void,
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
 *   onDragStart: (cellId: string, event: DragEvent, code: string) => void,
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
  sheetDisabled = false,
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
  onFocusCode,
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
  const definitions = cell.definitions ?? [];
  const editState = editEntry ? visualEditState(editEntry) : null;
  const hasOutput = Boolean(result?.output);
  const richOutput = hasOutput &&
    result.output.mime !== "text/plain" &&
    result.output.mime !== "application/vnd.sourcebooks.tree";
  const docstringOutput = hasOutput && result.output.docstring === true;
  const functionOutput = hasOutput && result.output.function_output === true;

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
    cell.stale ? "status-stale" : "",
    cell.folded ? "folded" : "unfolded",
    cell.disabled || sheetDisabled ? "disabled" : "",
    sheetDisabled ? "sheet-disabled" : "",
    codeDiffers ? "code-differs" : "",
    running ? "running" : "",
    menuOpen ? "menu-open" : "",
  ]
    .filter(Boolean)
    .join(" ");

  const header = html`
    <div class="sb-cell-toolbar">
      <div class="sb-cell-meta">
        ${dependency ? html`<span class="sb-trace-tag">${dependencyLabels[dependency]}</span>` : null}
        ${!hasOutput && definitions.length
          ? html`<span class="sb-defs" title="Defined symbols">
              ${definitions.join(", ")}
            </span>`
          : null}
        ${sheetDisabled
          ? html`<span class="sb-pill-disabled" title="Enable the sheet to edit or run cells">Sheet disabled</span>`
          : cell.disabled
            ? html`<span class="sb-pill-disabled">Disabled</span>`
            : null}
        ${cell.stale
          ? html`<span class="sb-pill-stale" title="Stored result. Not live.">Not live</span>`
          : null}
        ${codeDiffers ? html`<span class="sb-pill-dirty">Unsaved edit</span>` : null}
      </div>

      <div class="sb-cell-actions" ref=${menuRef}>
        ${editEntry && editState
          ? html`
              <button
                type="button"
                class="secondary sb-edit-value-btn"
                disabled=${sheetDisabled || editState.disabled}
                title=${sheetDisabled ? "Enable the sheet to edit values" : editState.title}
                onClick=${(event) => {
                  if (!sheetDisabled) onEditValue?.(editEntry, event.currentTarget);
                }}
              >Edit Value</button>
            `
          : null}
        <button
          type="button"
          class="sb-icon-btn"
          title=${sheetDisabled ? "Enable the sheet to change cells" : "Cell actions"}
          aria-label="Cell actions"
          disabled=${sheetDisabled}
          aria-expanded=${menuOpen}
          onClick=${() => setMenuOpen((open) => !open)}
        >
          ⋯
        </button>
        ${menuOpen && !sheetDisabled
          ? html`
              <div class="sb-popover-menu" ref=${menuRef} role="menu">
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

  return html`
    <article class=${cardClasses} id=${group ? `cell-${group}-${cell.id}` : `cell-${cell.id}`} data-cell-id=${cell.id} data-group=${group} data-dependency=${dependency} tabIndex=${-1}>
      <button
        type="button"
        class="sb-add-cell before"
        title=${sheetDisabled ? "Enable the sheet to add cells" : "Add cell above"}
        tabIndex=${isFirst ? undefined : -1}
        disabled=${sheetDisabled}
        onClick=${() => onAddBefore(cell.id)}
      >
        <span aria-hidden="true">+</span>
      </button>

      <div
        class="sb-shoulder"
        draggable=${!sheetDisabled}
        title=${sheetDisabled ? "Sheet is disabled" : "Drag to move cell"}
        onDragStart=${(event) => {
          if (!sheetDisabled) onDragStart(cell.id, event, cell.code);
        }}
        onDragEnd=${onDragEnd}
      >
        <button
          type="button"
          class="sb-fold-btn"
          title=${sheetDisabled
            ? "Enable the sheet to change cells"
            : cell.folded ? "Show code" : "Hide code"}
          aria-label=${cell.folded ? "Show code" : "Hide code"}
          aria-expanded=${!cell.folded}
          disabled=${sheetDisabled}
          onClick=${() => onToggleFold(cell.id, !cell.folded)}
        >
          <${FoldIcon} folded=${cell.folded} />
        </button>
      </div>

      <div class="sb-trafficlight" title=${`Cell status: ${cell.status}`}></div>

      <div class="sb-cell-body">
        ${cell.stale
          ? html`
              <div class="sb-stale-banner" role="note">
                Not live. This stored result stays marked until the workspace finishes loading.
              </div>
            `
          : null}

        ${hasOutput
          ? html`
              <div class=${richOutput
                ? `sb-cell-output rich-output${docstringOutput ? " docstring-output" : ""}${functionOutput ? " function-output" : ""}`
                : "sb-cell-output"}>
                ${definitions.length && !docstringOutput && !functionOutput
                  ? html`<span class="sb-output-name" title="Defined symbols">
                      ${definitions.join(", ")}
                    </span>`
                  : null}
                <div class="sb-output-body">
                  <${CellOutput}
                    output=${result.output}
                    onPage=${result.output === cell.output ? (page) => onOutputPage(cell.id, page) : undefined}
                  />
                </div>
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

        ${header}

        <div class="sb-cell-input-wrap" hidden=${cell.folded}>
          <${CellInput}
            cellId=${cell.id}
            group=${group}
            localCode=${localCode}
            visible=${!cell.folded}
            readOnly=${sheetDisabled}
            focusAfterCreation=${focusAfterCreation}
            onChange=${(nextCode) => {
              if (!sheetDisabled) onChangeCode(cell.id, nextCode);
            }}
            onSubmit=${() => {
              if (!sheetDisabled) onRunCell(cell.id);
            }}
            onRunAndAdd=${() => {
              if (!sheetDisabled) onRunAndAdd(cell.id);
            }}
            onDelete=${() => {
              if (!sheetDisabled) onDelete(cell.id);
            }}
            onComplete=${onComplete}
            onCompleteSymbols=${onCompleteSymbols}
            onDiagnose=${onDiagnose}
            onFormat=${() => {
              if (!sheetDisabled) onFormat(cell.id);
            }}
            formatEdit=${formatEdit}
            onCursorQuery=${onCursorQuery}
            onDocsKey=${onDocsKey}
            onFocus=${onFocusCode}
            onFocusNeighbor=${(delta, atEnd) => onFocusNeighbor(cell.id, delta, atEnd)}
            onMoveCell=${(delta) => {
              if (!sheetDisabled) onMoveDelta(cell.id, delta);
            }}
            onFold=${(nextFolded) => {
              if (!sheetDisabled) onToggleFold(cell.id, nextFolded);
            }}
          />
        </div>
        <${RunArea}
          runtimeNs=${result?.runtime_ns}
          running=${running}
          disabled=${cell.disabled}
          locked=${sheetDisabled}
          codeDiffers=${codeDiffers}
          onRun=${() => {
            if (!sheetDisabled) onRunCell(cell.id);
          }}
        />
      </div>

      <button
        type="button"
        class="sb-add-cell after"
        title=${sheetDisabled ? "Enable the sheet to add cells" : "Add cell below (Ctrl+Enter)"}
        disabled=${sheetDisabled}
        onClick=${() => onAddAfter(cell.id)}
      >
        <span aria-hidden="true">+</span>
      </button>
    </article>
  `;
}
