import { h } from "preact";
import { useEffect, useMemo, useRef, useState } from "preact/hooks";
import htm from "htm";
import { usePopoverPosition } from "../common/Popover.js";
import { setTransparentDragImage } from "../common/Drag.js";

const html = htm.bind(h);

function sheetBaseName(name) {
  return name.split("/").pop() || name;
}

function currentFolder(name) {
  const parts = name.split("/");
  parts.pop();
  return parts.join("/");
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
  onDragStart,
  onDragEnd,
}) {
  const isSummary = sheet.kind === "summary";
  const hasProblem = sheet.status === "error" || sheet.status === "blocked";
  const relations = new Set((sheet.display_order || []).map((id) => marks.get(id)));
  const upstream = relations.has("upstream") || relations.has("both");
  const downstream = relations.has("downstream") || relations.has("both");
  const active = sheet.name === activeSheet;
  return html`
    <li class="sb-solution-node">
      <div
        class=${`sb-solution-row sb-solution-sheet ${active ? "active" : ""} ${dragging ? "dragging" : ""}`}
        draggable=${!renaming}
        onDragStart=${(event) => onDragStart(sheet.name, event)}
        onDragEnd=${onDragEnd}
      >
        <button
          type="button"
          class="sb-solution-sheet-button"
          aria-current=${active ? "page" : undefined}
          title=${isSummary ? `${sheet.name} (Summary Sheet)` : `${sheet.name} (Calculation Sheet)`}
          onClick=${() => onSelectSheet(sheet.name)}
          onDblClick=${() => onPinSheet(sheet.name)}
        >
          ${isSummary
            ? html`<span class="sb-tab-kind-icon" aria-label="Summary sheet">¶</span>`
            : html`<span class="sb-tab-kind-icon calc" aria-label="Calculation sheet">ƒ</span>`}
          <span class="sb-solution-sheet-name">${label}</span>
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
                    onMoveToFolder(sheet.name);
                  }}
                >
                  Move to folder…
                </button>
                <div class="sb-menu-divider"></div>
                <button
                  type="button"
                  role="menuitem"
                  class="danger"
                  onClick=${() => {
                    onToggleMenu(null);
                    if (
                      (sheet.display_order || []).length === 0 ||
                      window.confirm(`Delete sheet ${sheet.name} and its ${(sheet.display_order || []).length} cell(s)?`)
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
 *   sheets: Array<{ name: string, kind: "calculation" | "summary", status: string, display_order: string[] }>,
 *   folders: string[],
 *   activeSheet: string | null,
 *   marks: Map<string, import("../common/Dependencies.js").DependencyRole>,
 *   onSelectSheet: (name: string) => void,
 *   onPinSheet: (name: string) => void,
 *   onAddSheet: (name: string, kind: "calculation" | "summary") => Promise<void>,
 *   onRenameSheet: (name: string, newName: string) => Promise<void>,
 *   onDeleteSheet: (name: string) => Promise<void>,
 *   onAddFolder: (name: string) => Promise<void>,
 *   onDeleteFolder: (name: string, recursive: boolean) => Promise<void>,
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
  onDeleteSheet,
  onAddFolder,
  onDeleteFolder,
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
  const [draggedSheet, setDraggedSheet] = useState(/** @type {string | null} */ (null));
  const [dropFolder, setDropFolder] = useState(/** @type {string | null} */ (null));

  const addRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const inputRef = useRef(/** @type {HTMLInputElement | null} */ (null));
  const renameInputRef = useRef(/** @type {HTMLInputElement | null} */ (null));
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
    } catch {
      // Keep the input open so the user can correct the sheet path.
    } finally {
      setRenamePending(false);
    }
  }

  async function moveSheetToFolder(name, folder) {
    const cleanFolder = String(folder || "").trim().replace(/^\/+|\/+$/g, "");
    const nextName = cleanFolder ? `${cleanFolder}/${sheetBaseName(name)}` : sheetBaseName(name);
    if (nextName === name) return;
    try {
      await onRenameSheet(name, nextName);
    } catch {
      // The editor banner shows the server error.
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

  async function removeFolder(folder) {
    const prefix = `${folder.path}/`;
    const contained = sheets
      .filter((sheet) => sheet.name.startsWith(prefix))
      .map((sheet) => sheet.name);
    const recursive = contained.length > 0;
    if (recursive) {
      const shown = contained.slice(0, 8);
      const list = shown.map((name) => `  • ${name}`).join("\n");
      const extra = contained.length > shown.length
        ? `\n  … and ${contained.length - shown.length} more`
        : "";
      const warning = [
        `Delete folder "${folder.path}" and its ${contained.length} ` +
          `${contained.length === 1 ? "sheet" : "sheets"}?`,
        "",
        `${list}${extra}`,
        "",
        "This deletes the sheets and their cells. Dependent cells rerun. " +
          "Other files on disk are kept.",
      ].join("\n");
      if (!window.confirm(warning)) return;
    }
    try {
      await onDeleteFolder(folder.path, recursive);
    } catch {
      // The editor banner shows the server error.
    }
  }

  async function promptMoveToFolder(name) {
    const answer = window.prompt(
      `Move ${name} to which folder under src/? Leave empty for src root.`,
      currentFolder(name),
    );
    if (answer === null) return;
    await moveSheetToFolder(name, answer);
  }

  function handleDragStart(name, event) {
    setDraggedSheet(name);
    event.dataTransfer?.setData("text/x-sb-sheet", name);
    if (event.dataTransfer) event.dataTransfer.effectAllowed = "move";
    setTransparentDragImage(event.dataTransfer, event.currentTarget, event);
  }

  function handleDragOverFolder(folder, event) {
    if (!draggedSheet) return;
    event.preventDefault();
    if (event.dataTransfer) event.dataTransfer.dropEffect = "move";
    setDropFolder((current) => current === folder ? current : folder);
  }

  async function handleDropFolder(folder, event) {
    event.preventDefault();
    const source = draggedSheet || event.dataTransfer?.getData("text/x-sb-sheet");
    setDraggedSheet(null);
    setDropFolder(null);
    if (source) await moveSheetToFolder(source, folder);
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
        dragging=${draggedSheet === sheet.name}
        renaming=${renamingSheet === sheet.name}
        renameName=${renameName}
        renamePending=${renamePending}
        renameInputRef=${renameInputRef}
        menuOpen=${menuFor === sheet.name}
        menuAnchor=${menuAnchor}
        onToggleMenu=${(name) => setMenuFor((current) => current === name ? null : name)}
        onSelectSheet=${onSelectSheet}
        onPinSheet=${onPinSheet}
        onRenameStart=${startRename}
        onRenameName=${setRenameName}
        onRenameSubmit=${submitRename}
        onRenameCancel=${() => setRenamingSheet(null)}
        onMoveToFolder=${promptMoveToFolder}
        onDeleteSheet=${onDeleteSheet}
        onDragStart=${handleDragStart}
        onDragEnd=${() => {
          setDraggedSheet(null);
          setDropFolder(null);
        }}
      />
    `;
  }

  function renderFolder(folder) {
    const isCollapsed = collapsed.has(folder.path);
    const target = dropFolder === folder.path;
    const hasSheets = folderHasSheets(folder);
    const containedCount = sheets.filter((sheet) =>
      sheet.name.startsWith(`${folder.path}/`)).length;
    return html`
      <li key=${folder.path} class="sb-solution-node">
        <div
          class=${`sb-solution-row sb-solution-folder ${target ? "drop-target" : ""}`}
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
            onClick=${() => toggleFolder(folder.path)}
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
                    class="danger"
                    onClick=${() => {
                      setFolderMenuFor(null);
                      removeFolder(folder);
                    }}
                  >
                    Delete folder${containedCount > 0
                      ? ` (${containedCount} ${containedCount === 1 ? "sheet" : "sheets"})`
                      : ""}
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
          title="Drop a sheet here to move it to src/"
          onDragOver=${(event) => handleDragOverFolder("", event)}
          onDragLeave=${() => {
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
