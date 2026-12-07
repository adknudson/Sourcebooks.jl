import { h } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { CellInput } from "./CellInput.js";
import { RunArea } from "./RunArea.js";

const html = htm.bind(h);

/**
 * One Pluto-style reactive cell card on the active sheet.
 *
 * @param {{
 *   cell: any,
 *   sheetKind: "calculation" | "summary",
 *   compatibleSheets: Array<{ name: string, kind: string }>,
 *   localCode: string,
 *   running: boolean,
 *   focusAfterCreation: boolean,
 *   isFirst: boolean,
 *   onChangeCode: (cellId: string, code: string) => void,
 *   onRunCell: (cellId: string) => void,
 *   onRunAndAdd: (cellId: string) => void,
 *   onAddBefore: (cellId: string) => void,
 *   onAddAfter: (cellId: string) => void,
 *   onDelete: (cellId: string) => void,
 *   onToggleFold: (cellId: string, folded: boolean) => void,
 *   onToggleDisabled: (cellId: string, disabled: boolean) => void,
 *   onChangeLayer: (cellId: string, layer: string) => void,
 *   onMoveSheet: (cellId: string, targetSheet: string) => void,
 *   onMoveDelta: (cellId: string, delta: number) => void,
 *   onFocusNeighbor: (cellId: string, delta: number, atEnd?: boolean) => void,
 *   onDragStart: (cellId: string, event: DragEvent) => void,
 *   onDragEnd: () => void,
 * }} props
 */
export function Cell({
  cell,
  sheetKind,
  compatibleSheets,
  localCode,
  running,
  focusAfterCreation,
  isFirst,
  onChangeCode,
  onRunCell,
  onRunAndAdd,
  onAddBefore,
  onAddAfter,
  onDelete,
  onToggleFold,
  onToggleDisabled,
  onChangeLayer,
  onMoveSheet,
  onMoveDelta,
  onFocusNeighbor,
  onDragStart,
  onDragEnd,
}) {
  const [menuOpen, setMenuOpen] = useState(false);
  const menuRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const codeDiffers = localCode !== cell.code;
  const otherSheets = compatibleSheets.filter((sheet) => sheet.name !== cell.sheet);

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
    `layer-${cell.layer}`,
    cell.folded ? "folded" : "unfolded",
    cell.disabled ? "disabled" : "",
    codeDiffers ? "code-differs" : "",
    running ? "running" : "",
  ]
    .filter(Boolean)
    .join(" ");

  return html`
    <article class=${cardClasses} data-cell-id=${cell.id}>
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

      <div class="sb-cell-body">
        ${cell.output
          ? html`
              <div class="sb-cell-output">
                <pre class="sb-output-plain">${cell.output.body}</pre>
              </div>
            `
          : null}

        ${cell.error
          ? html`
              <div class="sb-cell-error ${cell.status}">
                <strong class="sb-error-type">${cell.error.type}</strong>
                <pre class="sb-error-message">${cell.error.message}</pre>
              </div>
            `
          : null}

        <div class="sb-cell-toolbar">
          <div class="sb-cell-meta">
            ${sheetKind === "calculation"
              ? html`
                  <div class="sb-layer-switch" role="group" aria-label="Cell layer">
                    <button
                      type="button"
                      class="sb-layer-btn ${cell.layer === "define" ? "active define" : ""}"
                      onClick=${() => cell.layer !== "define" && onChangeLayer(cell.id, "define")}
                    >
                      Define
                    </button>
                    <button
                      type="button"
                      class="sb-layer-btn ${cell.layer === "transform" ? "active transform" : ""}"
                      onClick=${() => cell.layer !== "transform" && onChangeLayer(cell.id, "transform")}
                    >
                      Transform
                    </button>
                  </div>
                `
              : html`<span class="sb-layer-pill summary">Summary</span>`}

            ${cell.definitions?.length
              ? html`<span class="sb-defs" title="Defined symbols">
                  ${cell.definitions.join(", ")}
                </span>`
              : null}

            ${cell.disabled ? html`<span class="sb-pill-disabled">Disabled</span>` : null}
            ${codeDiffers ? html`<span class="sb-pill-dirty">Unsaved edit</span>` : null}
          </div>

          <div class="sb-cell-actions" ref=${menuRef}>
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
                  <div class="sb-popover-menu" role="menu">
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
                  localCode=${localCode}
                  remoteCode=${cell.code}
                  focusAfterCreation=${focusAfterCreation}
                  onChange=${(nextCode) => onChangeCode(cell.id, nextCode)}
                  onSubmit=${() => onRunCell(cell.id)}
                  onRunAndAdd=${() => onRunAndAdd(cell.id)}
                  onDelete=${() => onDelete(cell.id)}
                  onFocusNeighbor=${(delta, atEnd) => onFocusNeighbor(cell.id, delta, atEnd)}
                  onMoveCell=${(delta) => onMoveDelta(cell.id, delta)}
                  onFold=${(nextFolded) => onToggleFold(cell.id, nextFolded)}
                />
                <${RunArea}
                  runtimeNs=${cell.runtime_ns}
                  running=${running}
                  disabled=${cell.disabled}
                  codeDiffers=${codeDiffers}
                  onRun=${() => onRunCell(cell.id)}
                />
              </div>
            `}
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
