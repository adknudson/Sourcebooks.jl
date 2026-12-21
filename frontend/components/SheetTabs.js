import { h } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { usePopoverPosition } from "../common/Popover.js";
import { dropSide, setTransparentDragImage } from "../common/Drag.js";
import { sheetMoveIndex } from "../common/SheetOrder.js";

const html = htm.bind(h);

/**
 * Sheet tab bar following `session.sheet_order`, with drag-and-drop tab
 * reordering, distinct Summary vs Calculation styling, status indicators, and
 * the `+` menu for `Add Calculation Sheet` / `Add Summary Sheet`.
 *
 * @param {{
 *   sheets: Array<{ name: string, kind: "calculation" | "summary", status: string, display_order: string[] }>,
 *   activeSheet: string | null,
 *   marks: Map<string, import("../common/Dependencies.js").DependencyRole>,
 *   onSelectSheet: (name: string) => void,
 *   onPinSheet?: (name: string) => void,
 *   onAddSheet: (name: string, kind: "calculation" | "summary") => Promise<void>,
 *   onRenameSheet: (name: string, newName: string) => Promise<void>,
 *   onDeleteSheet: (name: string) => Promise<void>,
 *   onMoveSheet: (name: string, index: number) => Promise<void>,
 * }} props
 */
export function SheetTabs({
  sheets,
  activeSheet,
  marks,
  onSelectSheet,
  onPinSheet,
  onAddSheet,
  onRenameSheet,
  onDeleteSheet,
  onMoveSheet,
}) {
  const [addMenuOpen, setAddMenuOpen] = useState(false);
  const [addingKind, setAddingKind] = useState(/** @type {"calculation" | "summary" | null} */ (null));
  const [newName, setNewName] = useState("");
  const [tabMenuFor, setTabMenuFor] = useState(/** @type {string | null} */ (null));
  const [renamingSheet, setRenamingSheet] = useState(/** @type {string | null} */ (null));
  const [renameName, setRenameName] = useState("");
  const [renamePending, setRenamePending] = useState(false);
  const [draggedSheet, setDraggedSheet] = useState(/** @type {string | null} */ (null));
  const [dropTarget, setDropTarget] = useState(
    /** @type {{ name: string, position: "before" | "after" } | null} */ (null),
  );

  const addRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const inputRef = useRef(/** @type {HTMLInputElement | null} */ (null));
  const tabMenuRef = usePopoverPosition(tabMenuFor !== null, "end", tabMenuFor);
  const addMenuRef = usePopoverPosition(addMenuOpen, "start");
  const renameInputRef = useRef(/** @type {HTMLInputElement | null} */ (null));

  useEffect(() => {
    if (addingKind) {
      requestAnimationFrame(() => inputRef.current?.focus());
    }
  }, [addingKind]);

  useEffect(() => {
    if (renamingSheet) {
      renameInputRef.current?.focus();
      renameInputRef.current?.select();
    }
  }, [renamingSheet]);

  useEffect(() => {
    if (!addMenuOpen && !tabMenuFor) return;
    const onOutside = (/** @type {MouseEvent} */ event) => {
      const target = /** @type {Node} */ (event.target);
      if (addMenuOpen && addRef.current && !addRef.current.contains(target)) {
        setAddMenuOpen(false);
      }
      if (tabMenuFor && tabMenuRef.current && !tabMenuRef.current.contains(target)) {
        setTabMenuFor(null);
      }
    };
    const onKey = (/** @type {KeyboardEvent} */ event) => {
      if (event.key === "Escape") {
        setAddMenuOpen(false);
        setAddingKind(null);
        setTabMenuFor(null);
      }
    };
    document.addEventListener("mousedown", onOutside);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onOutside);
      document.removeEventListener("keydown", onKey);
    };
  }, [addMenuOpen, tabMenuFor]);

  async function submitNewSheet(event) {
    event.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed || !addingKind) return;
    try {
      await onAddSheet(trimmed, addingKind);
      setNewName("");
      setAddingKind(null);
    } catch {
      // Editor banner surfaces validation errors while keeping the input open for correction.
    }
  }

  async function submitRename(event) {
    event.preventDefault();
    const trimmed = renameName.trim();
    if (!trimmed || !renamingSheet || renamePending) return;
    setRenamePending(true);
    try {
      await onRenameSheet(renamingSheet, trimmed);
      setRenamingSheet(null);
    } catch {
      // Keep the input open so the user can correct the name.
    } finally {
      setRenamePending(false);
    }
  }

  function handleTabDrop(targetName, event) {
    event.preventDefault();
    const source = draggedSheet || event.dataTransfer?.getData("text/x-sb-sheet");
    const rect = event.currentTarget.getBoundingClientRect();
    const position = dropTarget?.name === targetName
      ? dropTarget.position
      : dropSide(event.clientX, rect.left, rect.width);
    setDraggedSheet(null);
    setDropTarget(null);
    if (!source || source === targetName) return;
    const index = sheetMoveIndex(
      sheets.map((sheet) => sheet.name),
      source,
      targetName,
      position,
    );
    if (index === null) return;
    onMoveSheet(source, index);
  }

  return html`
    <nav class="sb-sheetbar" aria-label="Workbook sheets">
      <div class="sb-tab-list" role="tablist">
        ${sheets.map((sheet, index) => {
          const active = sheet.name === activeSheet;
          const isSummary = sheet.kind === "summary";
          const hasProblem = sheet.status === "error" || sheet.status === "blocked";
          const relations = new Set(sheet.display_order.map((id) => marks.get(id)));
          const upstream = relations.has("upstream") || relations.has("both");
          const downstream = relations.has("downstream") || relations.has("both");
          const dropPosition = dropTarget?.name === sheet.name ? dropTarget.position : null;
          const classes = [
            "sb-tab-wrap",
            active ? "active" : "",
            isSummary ? "summary" : "calculation",
            draggedSheet === sheet.name ? "dragging" : "",
            dropPosition ? `drop-${dropPosition}` : "",
          ].filter(Boolean).join(" ");
          return html`
            <div
              key=${sheet.name}
              class=${classes}
              draggable=${renamingSheet !== sheet.name}
              onDragStart=${(event) => {
                setDraggedSheet(sheet.name);
                event.dataTransfer?.setData("text/x-sb-sheet", sheet.name);
                if (event.dataTransfer) event.dataTransfer.effectAllowed = "move";
                setTransparentDragImage(event.dataTransfer, event.currentTarget, event);
              }}
              onDragOver=${(event) => {
                if (!draggedSheet || draggedSheet === sheet.name) return;
                event.preventDefault();
                if (event.dataTransfer) event.dataTransfer.dropEffect = "move";
                const rect = event.currentTarget.getBoundingClientRect();
                const position = dropSide(event.clientX, rect.left, rect.width);
                setDropTarget((current) =>
                  current?.name === sheet.name && current.position === position
                    ? current
                    : { name: sheet.name, position });
              }}
              onDragLeave=${(event) => {
                if (event.relatedTarget && event.currentTarget.contains(event.relatedTarget)) return;
                setDropTarget((current) => current?.name === sheet.name ? null : current);
              }}
              onDrop=${(event) => handleTabDrop(sheet.name, event)}
              onDragEnd=${() => {
                setDraggedSheet(null);
                setDropTarget(null);
              }}
            >
              <button
                type="button"
                role="tab"
                class="sb-tab"
                aria-selected=${active}
                onClick=${() => onSelectSheet(sheet.name)}
                onDblClick=${() => onPinSheet?.(sheet.name)}
                title=${isSummary ? `${sheet.name} (Summary Sheet)` : `${sheet.name} (Calculation Sheet)`}
              >
                ${isSummary
                  ? html`<span class="sb-tab-kind-icon" aria-label="Summary sheet">¶</span>`
                  : html`<span class="sb-tab-kind-icon calc" aria-label="Calculation sheet">ƒ</span>`}
                <span class="sb-tab-name">${sheet.name}</span>
                ${upstream ? html`<span class="sb-trace-tag" data-dependency="upstream" title="Has upstream cells">↑</span>` : null}
                ${downstream ? html`<span class="sb-trace-tag" data-dependency="downstream" title="Has downstream cells">↓</span>` : null}
                ${hasProblem
                  ? html`<span
                      class="sb-tab-dot ${sheet.status}"
                      title=${`Sheet has ${sheet.status} cells`}
                    ></span>`
                  : null}
              </button>

              <button
                type="button"
                class="sb-tab-menu-trigger"
                title="Sheet actions"
                aria-label=${`Actions for ${sheet.name}`}
                disabled=${renamePending}
                onClick=${(event) => {
                  event.stopPropagation();
                  setTabMenuFor((current) => (current === sheet.name ? null : sheet.name));
                }}
              >
                ⋯
              </button>

              ${tabMenuFor === sheet.name
                ? html`
                    <div class="sb-popover-menu sb-tab-popover" ref=${tabMenuRef} role="menu">
                      <div class="sb-menu-label">
                        ${isSummary ? "Summary Sheet" : "Calculation Sheet"}
                      </div>
                      <button
                        type="button"
                        role="menuitem"
                        onClick=${() => {
                          setTabMenuFor(null);
                          setRenameName(sheet.name);
                          setRenamingSheet(sheet.name);
                        }}
                      >
                        Rename sheet
                      </button>
                      <button
                        type="button"
                        role="menuitem"
                        disabled=${index === 0}
                        onClick=${() => {
                          setTabMenuFor(null);
                          onMoveSheet(sheet.name, index);
                        }}
                      >
                        Move left
                      </button>
                      <button
                        type="button"
                        role="menuitem"
                        disabled=${index === sheets.length - 1}
                        onClick=${() => {
                          setTabMenuFor(null);
                          onMoveSheet(sheet.name, index + 2);
                        }}
                      >
                        Move right
                      </button>
                      <div class="sb-menu-divider"></div>
                      <button
                        type="button"
                        role="menuitem"
                        class="danger"
                        onClick=${() => {
                          setTabMenuFor(null);
                          if (
                            sheet.display_order.length === 0 ||
                            window.confirm(`Delete sheet ${sheet.name} and its ${sheet.display_order.length} cell(s)?`)
                          ) {
                            onDeleteSheet(sheet.name);
                          }
                        }}
                      >
                        Delete sheet
                      </button>
                    </div>
                  `
                : null}
              ${renamingSheet === sheet.name
                ? html`
                    <form
                      class="sb-sheet-name-form"
                      onSubmit=${submitRename}
                      onKeyDown=${(event) => {
                        if (event.key === "Escape" && !renamePending) setRenamingSheet(null);
                      }}
                    >
                      <input
                        ref=${renameInputRef}
                        type="text"
                        aria-label="New sheet name"
                        value=${renameName}
                        onInput=${(event) => setRenameName(event.currentTarget.value)}
                        autocomplete="off"
                        readOnly=${renamePending}
                      />
                      <button type="submit" disabled=${renamePending || !renameName.trim()}>Rename</button>
                      <button
                        type="button"
                        class="secondary"
                        disabled=${renamePending}
                        onClick=${() => setRenamingSheet(null)}
                      >
                        Cancel
                      </button>
                    </form>
                  `
                : null}
            </div>
          `;
        })}

        <div class="sb-add-sheet" ref=${addRef}>
          ${addingKind
            ? html`
                <form class="sb-sheet-name-form" onSubmit=${submitNewSheet}>
                  <span class="sb-add-kind-tag ${addingKind}">
                    ${addingKind === "summary" ? "Summary" : "Calculation"}
                  </span>
                  <input
                    ref=${inputRef}
                    type="text"
                    placeholder="sheet_name.jl"
                    value=${newName}
                    onInput=${(event) => setNewName(event.currentTarget.value)}
                    autocomplete="off"
                  />
                  <button type="submit" disabled=${!newName.trim()}>Add</button>
                  <button
                    type="button"
                    class="secondary"
                    onClick=${() => {
                      setAddingKind(null);
                      setNewName("");
                    }}
                  >
                    Cancel
                  </button>
                </form>
              `
            : html`
                <button
                  type="button"
                  class="sb-add-tab-btn"
                  title="Add sheet"
                  aria-label="Add sheet"
                  aria-expanded=${addMenuOpen}
                  onClick=${() => setAddMenuOpen((open) => !open)}
                >
                  +
                </button>
                ${addMenuOpen
                  ? html`
                      <div class="sb-popover-menu sb-add-sheet-menu" ref=${addMenuRef} role="menu">
                        <button
                          type="button"
                          role="menuitem"
                          onClick=${() => {
                            setAddMenuOpen(false);
                            setAddingKind("calculation");
                            setNewName("");
                          }}
                        >
                          <span class="sb-tab-kind-icon calc">ƒ</span>
                          Add Calculation Sheet
                        </button>
                        <button
                          type="button"
                          role="menuitem"
                          onClick=${() => {
                            setAddMenuOpen(false);
                            setAddingKind("summary");
                            setNewName("");
                          }}
                        >
                          <span class="sb-tab-kind-icon">¶</span>
                          Add Summary Sheet
                        </button>
                      </div>
                    `
                  : null}
              `}
        </div>
      </div>
    </nav>
  `;
}
