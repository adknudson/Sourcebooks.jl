/**
 * Pure selection helpers shared by the Solution and Files views.
 *
 * Selection keys in the Solution view are `sheet:<name>` or `folder:<path>`.
 * Files view keys are plain project paths.
 */

export function selectionKey(kind, id) {
  return `${kind}:${id}`;
}

export function parseSelectionKey(key) {
  const text = String(key);
  const separator = text.indexOf(":");
  if (separator <= 0) return { kind: "", id: text };
  return { kind: text.slice(0, separator), id: text.slice(separator + 1) };
}

/**
 * Apply one click to a selection set.
 *
 * @param {Set<string>} selected
 * @param {string | null} anchor
 * @param {string[]} order
 * @param {string} key
 * @param {{ toggle?: boolean, range?: boolean }} [options]
 */
export function selectOnClick(selected, anchor, order, key, options = {}) {
  const toggle = options.toggle === true;
  const range = options.range === true;
  if (range && anchor && order.includes(key)) {
    const start = order.indexOf(anchor);
    const end = order.indexOf(key);
    if (start !== -1 && end !== -1) {
      const next = toggle ? new Set(selected) : new Set();
      const first = Math.min(start, end);
      const last = Math.max(start, end);
      for (let index = first; index <= last; index += 1) next.add(order[index]);
      return { selected: next, anchor };
    }
  }
  if (toggle) {
    const next = new Set(selected);
    if (next.has(key)) next.delete(key);
    else next.add(key);
    return { selected: next, anchor: next.size > 0 ? key : null };
  }
  return { selected: new Set([key]), anchor: key };
}

/** Drop keys that are no longer present in the visible tree. */
export function pruneSelection(selected, allowed) {
  let next = null;
  for (const key of selected) {
    if (allowed.has(key)) continue;
    if (next === null) next = new Set(selected);
    next.delete(key);
  }
  return next ?? selected;
}

/** Split Solution selection keys into sheet names and folder paths. */
export function selectionItems(selected) {
  const sheets = [];
  const folders = [];
  for (const key of selected) {
    const { kind, id } = parseSelectionKey(key);
    if (kind === "sheet") sheets.push(id);
    else if (kind === "folder") folders.push(id);
  }
  return { sheets, folders };
}

export function folderContainsPath(folder, path) {
  return path === folder || path.startsWith(`${folder}/`);
}

/**
 * Return true when moving the selection into `target` is invalid.
 * A folder cannot move into itself or one of its descendants.
 */
export function selectionMoveInvalid(items, target) {
  if (!target) return false;
  return (items.folders || []).some((folder) => folderContainsPath(folder, target));
}

/** Return true when at least one selected item would change path. */
export function selectionNeedsMove(items, target) {
  const folders = items.folders || [];
  const sheets = items.sheets || [];
  const activeFolders = folders.filter((folder) =>
    !folders.some((other) => other !== folder && folder.startsWith(`${other}/`)));
  for (const sheetName of sheets) {
    if (activeFolders.some((folder) => sheetName.startsWith(`${folder}/`))) continue;
    const current = sheetName.split("/").slice(0, -1).join("/");
    if (current !== target) return true;
  }
  for (const folder of activeFolders) {
    const base = folder.split("/").pop() || folder;
    const next = target ? `${target}/${base}` : base;
    if (next !== folder) return true;
  }
  return false;
}

export function canDropSelection(items, target) {
  return !selectionMoveInvalid(items, target) && selectionNeedsMove(items, target);
}
