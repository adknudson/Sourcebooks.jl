import { h } from "preact";
import { useEffect, useMemo, useRef, useState } from "preact/hooks";
import htm from "htm";
import { pruneSelection, selectOnClick } from "../common/Selection.js";

const html = htm.bind(h);

function sheetNameForPath(path, sheetNames) {
  return sheetNames.find((name) => path === `src/${name}`) ?? null;
}

function visibleTreePaths(tree, expanded) {
  const paths = [];
  const walk = (node) => {
    paths.push(node.path);
    if (node.kind === "dir" && expanded.has(node.path)) {
      for (const child of node.children || []) walk(child);
    }
  };
  for (const child of tree?.children || []) walk(child);
  return paths;
}

function fileIcon(path) {
  const extension = (path.split(".").pop() || "").toLowerCase();
  if (extension === "jl") return "ƒ";
  if (extension === "md") return "◫";
  if (extension === "toml" || extension === "json" || extension === "yml" || extension === "yaml") return "⚙";
  return "▥";
}

function TreeNode({ node, depth, expanded, onToggle, selected, onSelect, onOpenFile, onPreviewSheet, onOpenSheet, sheetNames }) {
  const isDir = node.kind === "dir";
  const sheetName = isDir ? null : sheetNameForPath(node.path, sheetNames);
  const open = expanded.has(node.path);
  const isSelected = selected.has(node.path);
  const indent = `${0.35 + depth * 0.85}rem`;
  const openDocument = () => {
    if (sheetName) onOpenSheet(sheetName);
    else onOpenFile(node.path);
  };
  return html`
    <li class="sb-tree-node">
      <button
        type="button"
        class="sb-tree-row ${isSelected ? "selected" : ""} ${sheetName ? "sheet" : ""}"
        style=${`padding-left: ${indent};`}
        title=${node.path}
        aria-expanded=${isDir ? open : undefined}
        onClick=${(event) => {
          onSelect(node.path, event);
          if (event.ctrlKey || event.metaKey || event.shiftKey) return;
          if (isDir) onToggle(node.path);
          else if (sheetName) onPreviewSheet?.(sheetName);
        }}
        onDblClick=${isDir ? undefined : openDocument}
        onKeyDown=${(event) => {
          if (isDir || event.key !== "Enter") return;
          event.preventDefault();
          openDocument();
        }}
      >
        <span class="sb-tree-icon" aria-hidden="true">
          ${isDir ? (open ? "▾" : "▸") : sheetName ? "▤" : fileIcon(node.path)}
        </span>
        <span class="sb-tree-name">${node.name}</span>
        ${sheetName ? html`<span class="sb-tree-tag">sheet</span>` : null}
      </button>
      ${isDir && open && Array.isArray(node.children) && node.children.length > 0
        ? html`
            <ul class="sb-tree-children">
              ${node.children.map((child) => html`
                <${TreeNode}
                  key=${child.path}
                  node=${child}
                  depth=${depth + 1}
                  expanded=${expanded}
                  onToggle=${onToggle}
                  selected=${selected}
                  onSelect=${onSelect}
                  onOpenFile=${onOpenFile}
                  onPreviewSheet=${onPreviewSheet}
                  onOpenSheet=${onOpenSheet}
                  sheetNames=${sheetNames}
                />
              `)}
            </ul>
          `
        : null}
    </li>
  `;
}

/**
 * Files view tree with a refresh action and a typed-path fallback.
 *
 * @param {{
 *   tree: { name: string, path: string, kind: string, children?: any[] } | null,
 *   loading: boolean,
 *   error: string,
 *   truncated: boolean,
 *   sheetNames: string[],
 *   onRefresh: () => Promise<void>,
 *   onOpenFile: (path: string) => void,
 *   onPreviewSheet: (name: string) => void,
 *   onOpenSheet: (name: string) => void,
 * }} props
 */
export function ProjectTree({
  tree,
  loading,
  error,
  truncated,
  sheetNames,
  onRefresh,
  onOpenFile,
  onPreviewSheet,
  onOpenSheet,
}) {
  const [expanded, setExpanded] = useState(() => new Set(["src"]));
  const [selected, setSelected] = useState(() => new Set());
  const anchorRef = useRef(/** @type {string | null} */ (null));
  const [pathDraft, setPathDraft] = useState("");
  const visibleOrder = useMemo(() => visibleTreePaths(tree, expanded), [tree, expanded]);
  const visibleSet = useMemo(() => new Set(visibleOrder), [visibleOrder]);

  useEffect(() => {
    setSelected((current) => pruneSelection(current, visibleSet));
    if (anchorRef.current && !visibleSet.has(anchorRef.current)) anchorRef.current = null;
  }, [visibleSet]);

  const toggle = (path) => {
    setExpanded((current) => {
      const next = new Set(current);
      if (next.has(path)) next.delete(path);
      else next.add(path);
      return next;
    });
  };

  const selectNode = (path, event) => {
    const result = selectOnClick(selected, anchorRef.current, visibleOrder, path, {
      toggle: event.ctrlKey || event.metaKey,
      range: event.shiftKey,
    });
    anchorRef.current = result.anchor;
    setSelected(result.selected);
  };

  const openTypedPath = (event) => {
    event.preventDefault();
    const path = pathDraft.trim().replace(/^\.\//, "");
    if (!path) return;
    const sheet = sheetNameForPath(path, sheetNames);
    if (sheet) onOpenSheet(sheet);
    else onOpenFile(path);
    setPathDraft("");
  };

  const children = tree?.children || [];

  return html`
    <div class="sb-project-tree">
      <div class="sb-project-tree-header">
        <h3>Files</h3>
        <button
          type="button"
          class="secondary sb-tree-refresh"
          title="Refresh file list"
          disabled=${loading}
          onClick=${() => onRefresh()}
        >${loading ? "…" : "Refresh"}</button>
      </div>

      ${error ? html`<p class="sb-tree-error">${error}</p>` : null}
      ${truncated ? html`<p class="muted">The file list was truncated.</p>` : null}

      ${children.length === 0
        ? html`<p class="muted">${loading ? "Loading files…" : "No files."}</p>`
        : html`
            <ul class="sb-tree-root">
              ${children.map((child) => html`
                <${TreeNode}
                  key=${child.path}
                  node=${child}
                  depth=${0}
                  expanded=${expanded}
                  onToggle=${toggle}
                  selected=${selected}
                  onSelect=${selectNode}
                  onOpenFile=${onOpenFile}
                  onPreviewSheet=${onPreviewSheet}
                  onOpenSheet=${onOpenSheet}
                  sheetNames=${sheetNames}
                />
              `)}
            </ul>
          `}

      <form class="sb-open-path" onSubmit=${openTypedPath}>
        <label for="sb-open-path-input">Open file</label>
        <input
          id="sb-open-path-input"
          type="text"
          placeholder="README.md"
          autocomplete="off"
          value=${pathDraft}
          onInput=${(event) => setPathDraft(event.currentTarget.value)}
        />
        <button type="submit" disabled=${!pathDraft.trim()}>Open</button>
      </form>
      <p class="hint">Double-click a file or press Enter to open it. Ctrl-click or Shift-click selects multiple items.</p>
    </div>
  `;
}
