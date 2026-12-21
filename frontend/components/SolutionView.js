import { h } from "preact";
import { useEffect, useMemo, useRef, useState } from "preact/hooks";
import htm from "htm";
import { usePopoverPosition } from "../common/Popover.js";
import { setTransparentDragImage } from "../common/Drag.js";
import {
  canDropSelection,
  pruneSelection,
  selectOnClick,
  selectionItems,
  selectionKey,
} from "../common/Selection.js";

const html = htm.bind(h);

function collectVisibleItems(node, collapsed, items = []) {
  if (!node) return items;
  for (const folder of node.folders || []) {
    items.push(selectionKey("folder", folder.path));
    if (!collapsed.has(folder.path)) collectVisibleItems(folder, collapsed, items);
  }
  for (const entry of node.sheets || []) {
    items.push(selectionKey("sheet", entry.sheet.name));
  }
  return items;
}

function currentFolder(name) {
  const parts = name.split("/");
  parts.pop();
  return parts.join("/");
}

function suggestedDuplicatePath(name, sheets, folders, projectName, isSheet) {
  const directory = currentFolder(name);
  const leaf = name.split("/").pop() || name;
  const stem = isSheet ? leaf.replace(/\.jl$/, "") : leaf;
  const extension = isSheet ? ".jl" : "";
  const existing = [
    `${projectName}.jl`,
    ...folders,
    ...sheets.map((sheet) => sheet.name),
  ];
  for (let count = 1; ; count += 1) {
    const suffix = count === 1 ? "_copy" : `_copy${count}`;
    const candidate = directory
      ? `${directory}/${stem}${suffix}${extension}`
      : `${stem}${suffix}${extension}`;
    if (!existing.some((path) =>
      path === candidate || path.startsWith(`${candidate}/`) || candidate.startsWith(`${path}/`))) {
      return candidate;
    }
  }
}

function createFolder(name, path) {
  return { kind: "folder", name, path, folders: [], sheets: [] };
}

function ensureFolder(root, folderPath) {
  let node = root;
  let path = "";
  for (const part of String(folderPath).split("/").filter(Boolean)) {
    path = path ? `${path}/${part}` : part;
    let folder = node.folders.find((candidate) => candidate.name === part);
    if (!folder) {
      folder = createFolder(part, path);
      node.folders.push(folder);
    }
    node = folder;
  }
  return node;
}

/**
 * Build a folder tree from actual sheet paths and persisted folders under
 * `src/`. Folder and sheet order follow Sourcebooks include order.
 */
function buildTree(sheets, folders = []) {
  const root = { kind: "root", path: "", folders: [], sheets: [] };
  for (const folder of folders) {
    ensureFolder(root, folder);
  }
  for (const sheet of sheets) {
    const parts = sheet.name.split("/");
    const fileName = parts.pop();
    const node = ensureFolder(root, parts.join("/"));
    node.sheets.push({ sheet, label: fileName });
  }
  return root;
}

function filterTree(node, query) {
  if (!node || !query) return node;
  if (node.name && node.name.toLowerCase().includes(query)) return node;
  const folders = node.folders.map((folder) => filterTree(folder, query)).filter(Boolean);
  const sheets = node.sheets.filter(({ sheet }) =>
    sheet.name.toLowerCase().includes(query));
  if (folders.length === 0 && sheets.length === 0) return null;
  return { ...node, folders, sheets };
}

function folderHasSheets(folder) {
  return folder.sheets.length > 0 || folder.folders.some(folderHasSheets);
}

function SheetRow({
  sheet,
  label,
  activeSheet,
  marks,
  selected,
  multiSelected,
  dragging,
  renaming,
  renameName,
  renamePending,
  renameInputRef,
  menuOpen,
  menuAnchor,
  onToggleMenu,
  onSelectSheet,
  onPinSheet,
  onRenameStart,
  onRenameName,
  onRenameSubmit,
  onRenameCancel,
  onMoveToFolder,
  onDeleteSheet,
  onToggleDisabled,
  onDuplicateSheet,
  onDragStart,
  onDragEnd,
}) {
  const isSummary = sheet.kind === "summary";
  const isDisabled = Boolean(sheet.disabled);
  const hasProblem = sheet.status === "error" || sheet.status === "blocked";
  const relations = new Set((sheet.display_order || []).map((id) => marks.get(id)));
  const upstream = relations.has("upstream") || relations.has("both");
  const downstream = relations.has("downstream") || relations.has("both");
  const active = sheet.name === activeSheet;
  return html`
    <li class="sb-solution-node">
      <div
        class=${`sb-solution-row sb-solution-sheet ${active ? "active" : ""} ${selected ? "selected" : ""} ${dragging ? "dragging" : ""} ${menuOpen ? "menu-open" : ""} ${isDisabled ? "disabled" : ""}`}
        draggable=${!renaming}
        onDragStart=${(event) => onDragStart(sheet.name, event)}
        onDragEnd=${onDragEnd}
      >
        <button
          type="button"
          class="sb-solution-sheet-button"
          aria-current=${active ? "page" : undefined}
          title=${`${sheet.name} (${isSummary ? "Summary" : "Calculation"} Sheet${isDisabled ? ", Disabled" : ""})`}
          onClick=${(event) => onSelectSheet(sheet.name, event)}
          onDblClick=${() => onPinSheet(sheet.name)}
        >
          ${isSummary
            ? html`<span class="sb-tab-kind-icon" aria-label="Summary sheet">¶</span>`
            : html`<span class="sb-tab-kind-icon calc" aria-label="Calculation sheet">ƒ</span>`}
          <span class="sb-solution-sheet-name">${label}</span>
          ${isDisabled
            ? html`<span class="sb-sheet-disabled-tag" title="Sheet is disabled">disabled</span>`
            : null}
          ${upstream ? html`<span class="sb-trace-tag" data-dependency="upstream" title="Has upstream cells">↑</span>` : null}
          ${downstream ? html`<span class="sb-trace-tag" data-dependency="downstream" title="Has downstream cells">↓</span>` : null}
          ${hasProblem
            ? html`<span class="sb-tab-dot ${sheet.status}" title=${`Sheet has ${sheet.status} cells`}></span>`
            : null}
        </button>
        <button
          type="button"
          class="sb-solution-menu-trigger"
          title="Sheet actions"
          aria-label=${`Actions for ${sheet.name}`}
          disabled=${renamePending}
          onClick=${(event) => {
            event.stopPropagation();
            onToggleMenu(sheet.name, event.currentTarget);
          }}
        >⋯</button>
        ${menuOpen
          ? html`
              <div class="sb-popover-menu sb-tab-popover" ref=${menuAnchor} role="menu">
                <div class="sb-menu-label">${isSummary ? "Summary Sheet" : "Calculation Sheet"}</div>
                <button
                  type="button"
                  role="menuitem"
                  onClick=${() => {
                    onToggleMenu(null);
                    onRenameStart(sheet.name);
                  }}
                >
                  Rename sheet
                </button>
                <button
                  type="button"
                  role="menuitem"
                  onClick=${() => {
                    onToggleMenu(null);
                    Promise.resolve(onDuplicateSheet(sheet.name)).catch(() => {});
                  }}
                >
                  ${multiSelected ? "Duplicate selected items…" : "Duplicate sheet…"}
                </button>
                <button
                  type="button"
                  role="menuitem"
                  onClick=${() => {
                    onToggleMenu(null);
                    Promise.resolve(onToggleDisabled(sheet.name, !isDisabled)).catch(() => {});
                  }}
                >
                  ${isDisabled ? "Enable sheet" : "Disable sheet"}
                </button>
                <button
                  type="button"
                  role="menuitem"
                  onClick=${() => {
                    onToggleMenu(null);
                    onMoveToFolder(sheet.name);
                  }}
                >
                  ${multiSelected ? "Move selected items to folder…" : "Move to folder…"}
                </button>
                <div class="sb-menu-divider"></div>
                <button
                  type="button"
                  role="menuitem"
                  class="danger"
                  onClick=${() => {
                    onToggleMenu(null);
                    onDeleteSheet(sheet.name);
                  }}
                >
                  ${multiSelected ? "Delete selected items" : "Delete sheet"}
                </button>
              </div>
            `
          : null}
        ${renaming
          ? html`
              <form
                class="sb-sheet-name-form sb-solution-rename"
                onSubmit=${onRenameSubmit}
                onKeyDown=${(event) => {
                  if (event.key === "Escape" && !renamePending) onRenameCancel();
                }}
              >
                <input
                  ref=${renameInputRef}
                  type="text"
                  aria-label="New sheet path"
                  value=${renameName}
                  onInput=${(event) => onRenameName(event.currentTarget.value)}
                  autocomplete="off"
                  readOnly=${renamePending}
                />
                <button type="submit" disabled=${renamePending || !renameName.trim()}>Rename</button>
                <button
                  type="button"
                  class="secondary"
                  disabled=${renamePending}
                  onClick=${onRenameCancel}
                >Cancel</button>
              </form>
            `
          : null}
      </div>
    </li>
  `;
}

/**
 * Rider-style Solution view for one workbook. Sheets are grouped by their
 * actual folders under `src/`. Workbook order comes from Sourcebooks include
 * order; users organize sheets by moving them into folders, not by reordering
 * them.
 *
 * @param {{
 *   projectName: string,
 *   sheets: Array<{ name: string, kind: "calculation" | "summary", disabled?: boolean, status: string, display_order: string[] }>,
 *   folders: string[],
 *   activeSheet: string | null,
 *   marks: Map<string, import("../common/Dependencies.js").DependencyRole>,
 *   onSelectSheet: (name: string) => void,
 *   onPinSheet: (name: string) => void,
 *   onAddSheet: (name: string, kind: "calculation" | "summary") => Promise<void>,
 *   onRenameSheet: (name: string, newName: string) => Promise<void>,
 *   onDuplicateSheet: (name: string, newName: string) => Promise<void>,
 *   onDuplicateFolder: (name: string, newName: string) => Promise<void>,
 *   onDuplicateItems: (items: { sheets: string[], folders: string[], folder: string }) => Promise<void>,
 *   onToggleSheetDisabled: (name: string, disabled: boolean) => Promise<void>,
 *   onDeleteItems: (items: { sheets: string[], folders: string[] }) => Promise<void>,
 *   onMoveItems: (items: { sheets: string[], folders: string[], folder: string }) => Promise<void>,
 *   onAddFolder: (name: string) => Promise<void>,
 * }} props
 */
export function SolutionView({
  projectName,
  sheets,
  folders = [],
  activeSheet,
  marks,
  onSelectSheet,
  onPinSheet,
  onAddSheet,
  onRenameSheet,
  onDuplicateSheet,
  onDuplicateFolder,
  onDuplicateItems,
  onToggleSheetDisabled,
  onDeleteItems,
  onMoveItems,
  onAddFolder,
}) {
  const [filter, setFilter] = useState("");
  const [collapsed, setCollapsed] = useState(() => new Set());
  const [addMenuOpen, setAddMenuOpen] = useState(false);
  const [addingKind, setAddingKind] = useState(/** @type {"calculation" | "summary" | null} */ (null));
  const [newName, setNewName] = useState("");
  const [menuFor, setMenuFor] = useState(/** @type {string | null} */ (null));
  const [folderMenuFor, setFolderMenuFor] = useState(/** @type {string | null} */ (null));
  const [renamingSheet, setRenamingSheet] = useState(/** @type {string | null} */ (null));
  const [renameName, setRenameName] = useState("");
  const [renamePending, setRenamePending] = useState(false);
  const [selected, setSelected] = useState(() => new Set());
  const [draggedItems, setDraggedItems] = useState(
    /** @type {{ sheets: string[], folders: string[] } | null} */ (null),
  );
  const [dropFolder, setDropFolder] = useState(/** @type {string | null} */ (null));

  const addRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const inputRef = useRef(/** @type {HTMLInputElement | null} */ (null));
  const renameInputRef = useRef(/** @type {HTMLInputElement | null} */ (null));
  const selectedAnchorRef = useRef(/** @type {string | null} */ (null));
  const menuAnchor = usePopoverPosition(menuFor !== null, "end", menuFor);
  const folderMenuAnchor = usePopoverPosition(folderMenuFor !== null, "end", folderMenuFor);
  const addMenuRef = usePopoverPosition(addMenuOpen, "start");

  useEffect(() => {
    if (addingKind) requestAnimationFrame(() => inputRef.current?.focus());
  }, [addingKind]);

  useEffect(() => {
    if (renamingSheet) {
      renameInputRef.current?.focus();
      renameInputRef.current?.select();
    }
  }, [renamingSheet]);

  useEffect(() => {
    if (!addMenuOpen && !menuFor && !folderMenuFor) return;
    const onOutside = (/** @type {MouseEvent} */ event) => {
      const target = /** @type {Node} */ (event.target);
      if (addMenuOpen && addRef.current && !addRef.current.contains(target)) {
        setAddMenuOpen(false);
      }
      if (menuFor && menuAnchor.current && !menuAnchor.current.contains(target)) {
        setMenuFor(null);
      }
      if (folderMenuFor && folderMenuAnchor.current &&
          !folderMenuAnchor.current.contains(target)) {
        setFolderMenuFor(null);
      }
    };
    const onKey = (/** @type {KeyboardEvent} */ event) => {
      if (event.key === "Escape") {
        setAddMenuOpen(false);
        setAddingKind(null);
        setMenuFor(null);
        setFolderMenuFor(null);
      }
    };
    document.addEventListener("mousedown", onOutside);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onOutside);
      document.removeEventListener("keydown", onKey);
    };
  }, [addMenuOpen, menuFor, folderMenuFor, menuAnchor, folderMenuAnchor]);

  const tree = useMemo(() => buildTree(sheets, folders), [sheets, folders]);
  const query = filter.trim().toLowerCase();
  const visibleTree = useMemo(
    () => (query ? filterTree(tree, query) : tree),
    [tree, query],
  );
  const hasVisibleFolders = (visibleTree?.folders?.length || 0) > 0;
  const visibleOrder = useMemo(
    () => collectVisibleItems(visibleTree, collapsed),
    [visibleTree, collapsed],
  );
  const visibleSet = useMemo(() => new Set(visibleOrder), [visibleOrder]);
  const selectedItems = useMemo(() => selectionItems(selected), [selected]);
  const selectedCount = selected.size;

  useEffect(() => {
    setSelected((current) => pruneSelection(current, visibleSet));
    if (selectedAnchorRef.current && !visibleSet.has(selectedAnchorRef.current)) {
      selectedAnchorRef.current = null;
    }
  }, [visibleSet]);

  function clearSelection() {
    setSelected(new Set());
    selectedAnchorRef.current = null;
  }

  function selectItem(key, event) {
    const result = selectOnClick(selected, selectedAnchorRef.current, visibleOrder, key, {
      toggle: event.ctrlKey || event.metaKey,
      range: event.shiftKey,
    });
    selectedAnchorRef.current = result.anchor;
    setSelected(result.selected);
  }

  function handleSelectSheet(name, event) {
    selectItem(selectionKey("sheet", name), event);
    if (!event.ctrlKey && !event.metaKey && !event.shiftKey) onSelectSheet(name);
  }

  function handleSelectFolder(path, event) {
    selectItem(selectionKey("folder", path), event);
    if (!event.ctrlKey && !event.metaKey && !event.shiftKey) toggleFolder(path);
  }

  function itemsForRow(kind, id) {
    const key = selectionKey(kind, id);
    return selected.has(key) ? selectionItems(selected) : selectionItems(new Set([key]));
  }

  function rowIsMultiSelected(kind, id) {
    return selected.has(selectionKey(kind, id)) && selected.size > 1;
  }

  function toggleFolder(path) {
    setCollapsed((current) => {
      const next = new Set(current);
      if (next.has(path)) next.delete(path);
      else next.add(path);
      return next;
    });
  }

  async function submitNewSheet(event) {
    event.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed || !addingKind) return;
    try {
      await onAddSheet(trimmed, addingKind);
      setNewName("");
      setAddingKind(null);
    } catch {
      // The editor banner shows validation errors while the input stays open.
    }
  }

  function startRename(name) {
    setRenameName(name);
    setRenamingSheet(name);
  }

  async function submitRename(event) {
    event.preventDefault();
    const trimmed = renameName.trim();
    if (!trimmed || !renamingSheet || renamePending) return;
    setRenamePending(true);
    try {
      await onRenameSheet(renamingSheet, trimmed);
      setRenamingSheet(null);
      clearSelection();
    } catch {
      // Keep the input open so the user can correct the sheet path.
    } finally {
      setRenamePending(false);
    }
  }

  async function promptNewFolder() {
    const answer = window.prompt("New folder path under src/", "");
    if (answer === null) return;
    const clean = answer.trim().replace(/^\/+|\/+$/g, "");
    if (!clean) return;
    try {
      await onAddFolder(clean);
    } catch {
      // The editor banner shows validation errors.
    }
  }

  async function duplicateSingleSheet(name) {
    const answer = window.prompt(
      `Duplicate ${name} to which sheet path under src/?`,
      suggestedDuplicatePath(name, sheets, folders, projectName, true),
    );
    if (answer === null) return;
    const target = answer.trim();
    if (!target) return;
    try {
      await onDuplicateSheet(name, target);
      clearSelection();
    } catch {
      // The editor banner shows validation errors.
    }
  }

  async function duplicateSingleFolder(path) {
    const answer = window.prompt(
      `Duplicate folder ${path}/ to which folder path under src/?`,
      suggestedDuplicatePath(path, sheets, folders, projectName, false),
    );
    if (answer === null) return;
    const target = answer.trim().replace(/^\/+|\/+$/g, "");
    if (!target) return;
    try {
      await onDuplicateFolder(path, target);
      clearSelection();
    } catch {
      // The editor banner shows validation errors.
    }
  }

  async function promptDuplicateItems(items) {
    const sheetNames = items.sheets || [];
    const folderPaths = items.folders || [];
    const count = sheetNames.length + folderPaths.length;
    if (count === 0) return;
    if (count === 1 && sheetNames.length === 1) {
      await duplicateSingleSheet(sheetNames[0]);
      return;
    }
    if (count === 1 && folderPaths.length === 1) {
      await duplicateSingleFolder(folderPaths[0]);
      return;
    }
    const answer = window.prompt(
      `Duplicate ${count} selected items into which folder under src/? Leave empty for src root.`,
      "",
    );
    if (answer === null) return;
    const cleanFolder = answer.trim().replace(/^\/+|\/+$/g, "");
    try {
      await onDuplicateItems({ sheets: sheetNames, folders: folderPaths, folder: cleanFolder });
      clearSelection();
    } catch {
      // The editor banner shows validation errors.
    }
  }

  async function duplicateSheetRow(name) {
    await promptDuplicateItems(itemsForRow("sheet", name));
  }

  async function duplicateFolderRow(path) {
    await promptDuplicateItems(itemsForRow("folder", path));
  }

  function selectedRemoval(items) {
    const removedFolders = [...(items.folders || [])];
    const sheetNames = new Set(items.sheets || []);
    for (const folder of removedFolders) {
      const prefix = `${folder}/`;
      for (const sheet of sheets) {
        if (sheet.name.startsWith(prefix)) sheetNames.add(sheet.name);
      }
    }
    const removedSheets = sheets
      .filter((sheet) => sheetNames.has(sheet.name))
      .map((sheet) => sheet.name);
    return { removedSheets, removedFolders };
  }

  async function deleteItems(items) {
    try {
      await onDeleteItems({
        sheets: items.sheets || [],
        folders: items.folders || [],
      });
      clearSelection();
    } catch {
      // The editor banner shows the server error.
    }
  }

  function confirmDeleteItems(items) {
    const { removedSheets, removedFolders } = selectedRemoval(items);
    if (removedSheets.length === 0 && removedFolders.length === 0) return;
    const singleSheet = removedFolders.length === 0 &&
      (items.sheets || []).length === 1 && removedSheets.length === 1;
    if (singleSheet) {
      const sheet = sheets.find((candidate) => candidate.name === removedSheets[0]);
      const count = (sheet?.display_order || []).length;
      if (count > 0 &&
          !window.confirm(`Delete sheet ${removedSheets[0]} and its ${count} cell(s)?`)) {
        return;
      }
    } else if (!(removedSheets.length === 0 && removedFolders.length === 1)) {
      const parts = [];
      if (removedFolders.length > 0) {
        parts.push(`${removedFolders.length} ${removedFolders.length === 1 ? "folder" : "folders"}`);
      }
      if (removedSheets.length > 0) {
        parts.push(`${removedSheets.length} ${removedSheets.length === 1 ? "sheet" : "sheets"}`);
      }
      const lines = [`Delete ${parts.join(" and ")}?`, ""];
      if (removedFolders.length > 0) {
        const shown = removedFolders.slice(0, 8);
        const extra = removedFolders.length > shown.length
          ? ` … and ${removedFolders.length - shown.length} more` : "";
        lines.push(`Folders: ${shown.join(", ")}${extra}`);
      }
      if (removedSheets.length > 0) {
        const shown = removedSheets.slice(0, 8);
        const extra = removedSheets.length > shown.length
          ? ` … and ${removedSheets.length - shown.length} more` : "";
        lines.push(`Sheets: ${shown.join(", ")}${extra}`);
      }
      lines.push("", "This deletes the sheets and their cells. Dependent cells rerun. " +
        "Other files on disk are kept.");
      if (!window.confirm(lines.join("\n"))) return;
    }
    deleteItems(items);
  }

  function removeSheet(name) {
    confirmDeleteItems(itemsForRow("sheet", name));
  }

  function removeFolder(folder) {
    confirmDeleteItems(itemsForRow("folder", folder.path));
  }

  async function commitMove(items, folder) {
    const cleanFolder = String(folder || "").trim().replace(/^\/+|\/+$/g, "");
    try {
      await onMoveItems({
        sheets: items.sheets || [],
        folders: items.folders || [],
        folder: cleanFolder,
      });
      clearSelection();
    } catch {
      // The editor banner shows the server error.
    }
  }

  async function promptMoveItems(items) {
    const count = (items.sheets?.length || 0) + (items.folders?.length || 0);
    if (count === 0) return;
    let defaultTarget = "";
    if (count === 1) {
      if (items.sheets?.length === 1) defaultTarget = currentFolder(items.sheets[0]);
      else if (items.folders?.length === 1) defaultTarget = currentFolder(items.folders[0]);
    }
    const label = count === 1 ? (items.sheets[0] || items.folders[0]) : `${count} selected items`;
    const answer = window.prompt(
      `Move ${label} to which folder under src/? Leave empty for src root.`,
      defaultTarget,
    );
    if (answer === null) return;
    await commitMove(items, answer);
  }

  async function promptMoveToFolder(name) {
    await promptMoveItems(itemsForRow("sheet", name));
  }

  function beginDrag(kind, id, event) {
    const key = selectionKey(kind, id);
    let active = selected;
    if (!active.has(key)) {
      active = new Set([key]);
      selectedAnchorRef.current = key;
      setSelected(active);
    }
    const items = selectionItems(active);
    setDraggedItems(items);
    event.dataTransfer?.setData("application/x-sb-solution", JSON.stringify(items));
    if (event.dataTransfer) event.dataTransfer.effectAllowed = "move";
    const count = items.sheets.length + items.folders.length;
    setTransparentDragImage(event.dataTransfer, event.currentTarget, event, {
      label: count > 1 ? `${count} items` : undefined,
      labelSelector: ".sb-solution-sheet-name, .sb-solution-folder-name",
    });
  }

  function handleDragStart(name, event) {
    beginDrag("sheet", name, event);
  }

  function handleFolderDragStart(path, event) {
    beginDrag("folder", path, event);
  }

  function handleDragEnd() {
    setDraggedItems(null);
    setDropFolder(null);
  }

  function handleDragOverFolder(folder, event) {
    if (!draggedItems || !canDropSelection(draggedItems, folder)) return;
    event.preventDefault();
    if (event.dataTransfer) event.dataTransfer.dropEffect = "move";
    setDropFolder((current) => current === folder ? current : folder);
  }

  async function handleDropFolder(folder, event) {
    event.preventDefault();
    let source = draggedItems;
    if (!source) {
      try {
        source = JSON.parse(event.dataTransfer?.getData("application/x-sb-solution") || "null");
      } catch {
        source = null;
      }
    }
    setDraggedItems(null);
    setDropFolder(null);
    if (!source || !canDropSelection(source, folder)) return;
    await commitMove(source, folder);
  }

  function renderSheet(entry) {
    const { sheet, label } = entry;
    return html`
      <${SheetRow}
        key=${sheet.name}
        sheet=${sheet}
        label=${label}
        activeSheet=${activeSheet}
        marks=${marks}
        selected=${selected.has(selectionKey("sheet", sheet.name))}
        multiSelected=${rowIsMultiSelected("sheet", sheet.name)}
        dragging=${Boolean(draggedItems?.sheets.includes(sheet.name))}
        renaming=${renamingSheet === sheet.name}
        renameName=${renameName}
        renamePending=${renamePending}
        renameInputRef=${renameInputRef}
        menuOpen=${menuFor === sheet.name}
        menuAnchor=${menuAnchor}
        onToggleMenu=${(name) => setMenuFor((current) => current === name ? null : name)}
        onSelectSheet=${handleSelectSheet}
        onPinSheet=${onPinSheet}
        onRenameStart=${startRename}
        onRenameName=${setRenameName}
        onRenameSubmit=${submitRename}
        onRenameCancel=${() => setRenamingSheet(null)}
        onMoveToFolder=${promptMoveToFolder}
        onDeleteSheet=${removeSheet}
        onToggleDisabled=${onToggleSheetDisabled}
        onDuplicateSheet=${duplicateSheetRow}
        onDragStart=${handleDragStart}
        onDragEnd=${handleDragEnd}
      />
    `;
  }

  function renderFolder(folder) {
    const isCollapsed = collapsed.has(folder.path);
    const target = dropFolder === folder.path;
    const hasSheets = folderHasSheets(folder);
    const containedCount = sheets.filter((sheet) =>
      sheet.name.startsWith(`${folder.path}/`)).length;
    const folderKey = selectionKey("folder", folder.path);
    const folderSelected = selected.has(folderKey);
    const multiSelected = folderSelected && selected.size > 1;
    const dragging = Boolean(draggedItems?.folders.includes(folder.path));
    return html`
      <li key=${folder.path} class="sb-solution-node">
        <div
          class=${`sb-solution-row sb-solution-folder ${target ? "drop-target" : ""} ${folderSelected ? "selected" : ""} ${dragging ? "dragging" : ""} ${folderMenuFor === folder.path ? "menu-open" : ""}`}
          draggable=${true}
          onDragStart=${(event) => handleFolderDragStart(folder.path, event)}
          onDragEnd=${handleDragEnd}
          onDragOver=${(event) => handleDragOverFolder(folder.path, event)}
          onDragLeave=${(event) => {
            if (event.currentTarget.contains(event.relatedTarget)) return;
            setDropFolder((current) => current === folder.path ? null : current);
          }}
          onDrop=${(event) => handleDropFolder(folder.path, event)}
        >
          <button
            type="button"
            class="sb-solution-folder-button"
            aria-expanded=${!isCollapsed}
            title=${`src/${folder.path}/`}
            onClick=${(event) => handleSelectFolder(folder.path, event)}
          >
            <span class="sb-solution-chevron" aria-hidden="true">${isCollapsed ? "▸" : "▾"}</span>
            <span class="sb-solution-folder-icon" aria-hidden="true">▱</span>
            <span class="sb-solution-folder-name">${folder.name}</span>
            ${hasSheets ? null : html`<span class="sb-solution-empty-tag">empty</span>`}
          </button>
          <button
            type="button"
            class="sb-solution-menu-trigger"
            title="Folder actions"
            aria-label=${`Actions for ${folder.path}`}
            onClick=${(event) => {
              event.stopPropagation();
              setFolderMenuFor((current) => current === folder.path ? null : folder.path);
            }}
          >⋯</button>
          ${folderMenuFor === folder.path
            ? html`
                <div class="sb-popover-menu sb-tab-popover" ref=${folderMenuAnchor} role="menu">
                  <div class="sb-menu-label">Folder</div>
                  <button
                    type="button"
                    role="menuitem"
                    onClick=${() => {
                      setFolderMenuFor(null);
                      Promise.resolve(duplicateFolderRow(folder.path)).catch(() => {});
                    }}
                  >
                    ${multiSelected ? "Duplicate selected items…" : "Duplicate folder…"}
                  </button>
                  <div class="sb-menu-divider"></div>
                  <button
                    type="button"
                    role="menuitem"
                    class="danger"
                    onClick=${() => {
                      setFolderMenuFor(null);
                      removeFolder(folder);
                    }}
                  >
                    ${multiSelected
                      ? "Delete selected items"
                      : `Delete folder${containedCount > 0
                          ? ` (${containedCount} ${containedCount === 1 ? "sheet" : "sheets"})`
                          : ""}`}
                  </button>
                </div>
              `
            : null}
        </div>
        ${isCollapsed
          ? null
          : html`
              <ul class="sb-solution-children">
                ${folder.folders.map(renderFolder)}
                ${folder.sheets.map(renderSheet)}
              </ul>
            `}
      </li>
    `;
  }

  const rootTarget = dropFolder === "";
  return html`
    <div class="sb-solution-view">
      <div class="sb-solution-toolbar">
        <input
          type="search"
          class="sb-solution-filter"
          placeholder="Filter sheets"
          aria-label="Filter sheets"
          value=${filter}
          onInput=${(event) => setFilter(event.currentTarget.value)}
        />
        <div class="sb-solution-add" ref=${addRef}>
          <button
            type="button"
            class="sb-solution-add-btn"
            title="Add sheet"
            aria-label="Add sheet"
            aria-expanded=${addMenuOpen}
            onClick=${() => setAddMenuOpen((open) => !open)}
          >+</button>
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
                  <div class="sb-menu-divider"></div>
                  <button
                    type="button"
                    role="menuitem"
                    onClick=${() => {
                      setAddMenuOpen(false);
                      promptNewFolder();
                    }}
                  >
                    <span aria-hidden="true">▱</span>
                    New folder…
                  </button>
                </div>
              `
            : null}
        </div>
      </div>
      ${selectedCount > 0
        ? html`
            <div class="sb-solution-selection" role="status">
              <span class="sb-solution-selection-count">${selectedCount} selected</span>
              <button type="button" class="secondary" title="Duplicate selected items as disabled copies"
                onClick=${() => promptDuplicateItems(selectedItems)}>Duplicate…</button>
              <button type="button" class="secondary" title="Move selected items to folder"
                onClick=${() => promptMoveItems(selectedItems)}>Move…</button>
              <button type="button" class="secondary sb-solution-delete-btn"
                onClick=${() => confirmDeleteItems(selectedItems)}>Delete</button>
              <button type="button" class="secondary" onClick=${clearSelection}>Clear</button>
            </div>
          `
        : null}
      ${addingKind
        ? html`
            <form class="sb-sheet-name-form sb-solution-add-form" onSubmit=${submitNewSheet}>
              <span class="sb-add-kind-tag ${addingKind}">
                ${addingKind === "summary" ? "Summary" : "Calculation"}
              </span>
              <input
                ref=${inputRef}
                type="text"
                placeholder="folder/sheet_name.jl"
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
              >Cancel</button>
            </form>
          `
        : null}
      <div class="sb-solution-root">
        <div
          class=${`sb-solution-root-row ${rootTarget ? "drop-target" : ""}`}
          title="Drop sheets or folders here to move them to src/"
          onDragOver=${(event) => handleDragOverFolder("", event)}
          onDragLeave=${(event) => {
            if (event.currentTarget.contains(event.relatedTarget)) return;
            setDropFolder((current) => current === "" ? null : current);
          }}
          onDrop=${(event) => handleDropFolder("", event)}
        >
          <span class="sb-solution-root-icon" aria-hidden="true">◫</span>
          <strong>${projectName}</strong>
        </div>
        ${!hasVisibleFolders && (visibleTree?.sheets?.length || 0) === 0
          ? html`<p class="muted sb-solution-empty">${query ? "No matching sheets." : "No sheets yet."}</p>`
          : html`
              <ul class="sb-solution-tree">
                ${(visibleTree?.folders || []).map(renderFolder)}
                ${(visibleTree?.sheets || []).map(renderSheet)}
              </ul>
            `}
      </div>
    </div>
  `;
}
