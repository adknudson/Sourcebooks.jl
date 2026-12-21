/**
 * Pure editor-group document model for the workbook editor.
 *
 * A group holds open document references as tabs. A split node holds two or
 * more child nodes with a `row` (side by side) or `column` (stacked) direction.
 * The model keeps unknown fields and document kinds so a saved layout survives
 * a version change.
 */

export const MAX_GROUPS = 4;

export function tabKey(tab) {
  return `${tab.kind}:${tab.id}`;
}

export function sheetTab(name) {
  return { kind: "sheet", id: name };
}

export function defaultEditors() {
  return {
    activeGroup: "g1",
    root: { type: "group", id: "g1", tabs: [], active: null },
  };
}

export function cloneNode(node) {
  if (!node || typeof node !== "object") return node;
  if (node.type === "split") {
    return { ...node, children: node.children.map(cloneNode) };
  }
  return {
    ...node,
    tabs: Array.isArray(node.tabs) ? node.tabs.map((tab) => ({ ...tab })) : [],
  };
}

export function allGroups(node) {
  if (!node) return [];
  if (node.type === "group") return [node];
  const groups = [];
  for (const child of node.children || []) groups.push(...allGroups(child));
  return groups;
}

export function findGroup(node, groupId) {
  return allGroups(node).find((group) => group.id === groupId) || null;
}

export function groupCount(editors) {
  return allGroups(editors?.root).length;
}

export function nextGroupId(editors) {
  const used = new Set(allGroups(editors?.root).map((group) => group.id));
  for (let index = 1; index < 1000; index += 1) {
    const id = `g${index}`;
    if (!used.has(id)) return id;
  }
  return `g${Date.now()}`;
}

function normalizeTab(raw) {
  if (!raw || typeof raw !== "object") return null;
  if (typeof raw.kind !== "string" || typeof raw.id !== "string" || raw.id.length === 0) {
    return null;
  }
  // Preview tabs are transient UI state, so a restored tab is always pinned.
  const { preview, ...rest } = raw;
  return { ...rest, kind: raw.kind, id: raw.id };
}

function pinnedTab(tab) {
  if (!tab || !tab.preview) return tab;
  const { preview, ...rest } = tab;
  return rest;
}

function normalizeGroup(raw, usedIds) {
  const group = { ...raw, type: "group" };
  if (typeof raw.id !== "string" || raw.id.length === 0 || usedIds.has(raw.id)) {
    let index = usedIds.size + 1;
    while (usedIds.has(`g${index}`)) index += 1;
    group.id = `g${index}`;
  }
  usedIds.add(group.id);

  const seen = new Set();
  group.tabs = (Array.isArray(raw.tabs) ? raw.tabs : [])
    .map(normalizeTab)
    .filter((tab) => {
      if (!tab) return false;
      const key = tabKey(tab);
      if (seen.has(key)) return false;
      seen.add(key);
      return true;
    });
  group.active = typeof raw.active === "string" && seen.has(raw.active)
    ? raw.active
    : group.tabs.length > 0
      ? tabKey(group.tabs[0])
      : null;
  return group;
}

function normalizeNode(raw, usedIds, depth = 0) {
  if (usedIds.size >= MAX_GROUPS || depth >= MAX_GROUPS) return null;
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
  if (raw.type === "split") {
    const children = (Array.isArray(raw.children) ? raw.children : [])
      .map((child) => normalizeNode(child, usedIds, depth + 1))
      .filter(Boolean);
    if (children.length === 0) return null;
    if (children.length === 1) return children[0];
    const ratio = Number.isFinite(raw.ratio)
      ? Math.min(Math.max(raw.ratio, 0.2), 0.8)
      : 0.5;
    return {
      ...raw,
      type: "split",
      direction: raw.direction === "column" ? "column" : "row",
      ratio,
      children,
    };
  }
  return normalizeGroup(raw, usedIds);
}

/**
 * Restore an editor tree. A malformed tree falls back to one empty group and
 * keeps unknown fields where the shape allows it.
 */
export function normalizeEditors(raw) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return defaultEditors();
  const usedIds = new Set();
  const root = normalizeNode(raw.root, usedIds) ?? defaultEditors().root;
  const groups = allGroups(root);
  const activeGroup = typeof raw.activeGroup === "string" && groups.some((group) => group.id === raw.activeGroup)
    ? raw.activeGroup
    : groups[0].id;
  return { ...raw, activeGroup, root };
}

export function activeTabOf(group) {
  if (!group || !Array.isArray(group.tabs)) return null;
  return group.tabs.find((tab) => tabKey(tab) === group.active) ?? group.tabs[0] ?? null;
}

export function activeGroupOf(editors) {
  return findGroup(editors?.root, editors?.activeGroup) ?? allGroups(editors?.root)[0] ?? null;
}

function replaceNode(node, groupId, replacement) {
  if (node.type === "group") {
    return node.id === groupId ? replacement : node;
  }
  return {
    ...node,
    children: node.children.map((child) => replaceNode(child, groupId, replacement)),
  };
}

export function focusGroup(editors, groupId) {
  if (!findGroup(editors.root, groupId) || editors.activeGroup === groupId) return editors;
  return { ...editors, activeGroup: groupId };
}

export function openDocument(editors, groupId, tab, options = {}) {
  const group = findGroup(editors.root, groupId);
  if (!group) return editors;
  const preview = options?.preview === true;
  const key = tabKey(tab);
  const existing = group.tabs.find((candidate) => tabKey(candidate) === key);
  if (existing) {
    const tabs = preview ? group.tabs : group.tabs.map((candidate) =>
      tabKey(candidate) === key ? pinnedTab(candidate) : candidate);
    return { ...editors, activeGroup: groupId, root: replaceNode(editors.root, groupId, { ...group, tabs, active: key }) };
  }

  const nextTab = preview ? { ...tab, preview: true } : { ...tab };
  const previewIndex = preview
    ? group.tabs.findIndex((candidate) => candidate.preview === true)
    : -1;
  const tabs = previewIndex >= 0
    ? group.tabs.map((candidate, index) => index === previewIndex ? nextTab : candidate)
    : [...group.tabs, nextTab];
  const nextGroup = { ...group, tabs, active: key };
  return { ...editors, activeGroup: groupId, root: replaceNode(editors.root, groupId, nextGroup) };
}

/** Promote a preview tab into a regular pinned tab. */
export function pinTab(editors, groupId, key) {
  const group = findGroup(editors.root, groupId);
  if (!group) return editors;
  const tab = group.tabs.find((candidate) => tabKey(candidate) === key);
  if (!tab || !tab.preview) return editors;
  const tabs = group.tabs.map((candidate) =>
    tabKey(candidate) === key ? pinnedTab(candidate) : candidate);
  return { ...editors, root: replaceNode(editors.root, groupId, { ...group, tabs }) };
}

export function setActiveTab(editors, groupId, key) {
  const group = findGroup(editors.root, groupId);
  if (!group || !group.tabs.some((tab) => tabKey(tab) === key)) return editors;
  const nextGroup = { ...group, active: key };
  return { ...editors, activeGroup: groupId, root: replaceNode(editors.root, groupId, nextGroup) };
}

function removeGroupFromTree(node, groupId) {
  if (node.type === "group") return node.id === groupId ? null : node;
  const children = node.children
    .map((child) => removeGroupFromTree(child, groupId))
    .filter(Boolean);
  if (children.length === 0) return null;
  if (children.length === 1) return children[0];
  return { ...node, children };
}

export function closeGroup(editors, groupId) {
  const group = findGroup(editors.root, groupId);
  if (!group) return editors;
  if (groupCount(editors) <= 1) {
    if (group.tabs.length === 0 && group.active === null) return editors;
    return {
      ...editors,
      root: replaceNode(editors.root, groupId, { ...group, tabs: [], active: null }),
    };
  }
  const root = removeGroupFromTree(cloneNode(editors.root), groupId);
  if (!root) return editors;
  const groups = allGroups(root);
  const activeGroup = editors.activeGroup === groupId ? groups[0].id : editors.activeGroup;
  return { ...editors, root, activeGroup };
}

export function closeTab(editors, groupId, key) {
  const group = findGroup(editors.root, groupId);
  if (!group) return editors;
  const index = group.tabs.findIndex((tab) => tabKey(tab) === key);
  if (index === -1) return editors;
  const tabs = group.tabs.filter((_, tabIndex) => tabIndex !== index);
  if (tabs.length === 0 && groupCount(editors) > 1) {
    return closeGroup(editors, groupId);
  }
  const active = group.active === key
    ? tabs[Math.min(index, tabs.length - 1)]
      ? tabKey(tabs[Math.min(index, tabs.length - 1)])
      : null
    : group.active;
  const nextGroup = { ...group, tabs, active };
  return { ...editors, root: replaceNode(editors.root, groupId, nextGroup) };
}

/**
 * Split a group in one direction. The new group starts with a copy of the
 * source group's active document. The model caps the tree at `MAX_GROUPS`.
 */
export function splitGroup(editors, groupId, direction) {
  if (groupCount(editors) >= MAX_GROUPS) return editors;
  const group = findGroup(editors.root, groupId);
  if (!group) return editors;
  const source = cloneNode(group);
  const id = nextGroupId(editors);
  const tab = activeTabOf(group);
  const newGroup = {
    type: "group",
    id,
    tabs: tab ? [{ ...tab }] : [],
    active: tab ? tabKey(tab) : null,
  };
  const split = {
    type: "split",
    direction: direction === "column" ? "column" : "row",
    ratio: 0.5,
    children: [source, newGroup],
  };
  return {
    ...editors,
    activeGroup: id,
    root: replaceNode(editors.root, groupId, split),
  };
}

/**
 * Reorder one tab within its group, before or after another tab.
 * The active tab and the workbook content stay unchanged.
 */
export function reorderTab(editors, groupId, key, targetKey, position) {
  const group = findGroup(editors.root, groupId);
  if (!group) return editors;
  const sourceIndex = group.tabs.findIndex((tab) => tabKey(tab) === key);
  const targetIndex = group.tabs.findIndex((tab) => tabKey(tab) === targetKey);
  if (sourceIndex === -1 || targetIndex === -1 || sourceIndex === targetIndex) {
    return editors;
  }
  const targetAfter = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex;
  const insertIndex = position === "before" ? targetAfter : targetAfter + 1;
  if (insertIndex === sourceIndex) return editors;

  const tabs = group.tabs.slice();
  const [tab] = tabs.splice(sourceIndex, 1);
  tabs.splice(insertIndex, 0, tab);
  return {
    ...editors,
    root: replaceNode(editors.root, groupId, { ...group, tabs }),
  };
}

/** Move a tab to another group. The source group closes when it becomes empty. */
export function moveTab(editors, fromGroupId, key, toGroupId) {
  const source = findGroup(editors.root, fromGroupId);
  const target = findGroup(editors.root, toGroupId);
  if (!source || !target) return editors;
  const tab = source.tabs.find((candidate) => tabKey(candidate) === key);
  if (!tab) return editors;
  if (fromGroupId === toGroupId) return setActiveTab(editors, toGroupId, key);

  const next = openDocument(editors, toGroupId, pinnedTab(tab));
  return closeTab(next, fromGroupId, key);
}

/**
 * Move a tab to a new group split beside a target group. `side` is "left",
 * "right", "top", or "bottom". The source group closes when it becomes empty.
 */
export function moveTabSplit(editors, fromGroupId, key, targetGroupId, side) {
  const source = findGroup(editors.root, fromGroupId);
  const target = findGroup(editors.root, targetGroupId);
  if (!source || !target) return editors;
  const index = source.tabs.findIndex((candidate) => tabKey(candidate) === key);
  if (index === -1) return editors;
  if (fromGroupId === targetGroupId && source.tabs.length <= 1) return editors;

  const tab = source.tabs[index];
  let next = editors;
  if (fromGroupId === targetGroupId) {
    const tabs = source.tabs.filter((_, tabIndex) => tabIndex !== index);
    const active = source.active === key
      ? tabs[Math.min(index, tabs.length - 1)]
        ? tabKey(tabs[Math.min(index, tabs.length - 1)])
        : null
      : source.active;
    next = {
      ...editors,
      root: replaceNode(editors.root, fromGroupId, { ...source, tabs, active }),
    };
  } else {
    next = closeTab(editors, fromGroupId, key);
  }

  if (groupCount(next) >= MAX_GROUPS) return editors;
  const targetAfter = findGroup(next.root, targetGroupId);
  if (!targetAfter) return editors;

  const id = nextGroupId(next);
  const newGroup = {
    type: "group",
    id,
    tabs: [{ ...pinnedTab(tab) }],
    active: tabKey(tab),
  };
  const split = {
    type: "split",
    direction: side === "top" || side === "bottom" ? "column" : "row",
    ratio: 0.5,
    children: side === "left" || side === "top"
      ? [newGroup, targetAfter]
      : [targetAfter, newGroup],
  };
  return {
    ...next,
    activeGroup: id,
    root: replaceNode(next.root, targetGroupId, split),
  };
}

/** Close every tab for one sheet in every group. */
export function closeSheetTabs(editors, name) {
  const key = tabKey(sheetTab(name));
  let next = editors;
  for (const group of allGroups(editors.root)) {
    if (group.tabs.some((tab) => tabKey(tab) === key)) {
      next = closeTab(next, group.id, key);
    }
  }
  return next;
}

/** Update every tab that points at a renamed sheet. */
export function renameSheetTabs(editors, oldName, newName) {
  const oldKey = tabKey(sheetTab(oldName));
  const newKey = tabKey(sheetTab(newName));
  let next = editors;
  for (const group of allGroups(editors.root)) {
    if (!group.tabs.some((tab) => tabKey(tab) === oldKey)) continue;
    const seen = new Set();
    const tabs = [];
    for (const tab of group.tabs) {
      const replacement = tabKey(tab) === oldKey ? { ...tab, id: newName } : { ...tab };
      const key = tabKey(replacement);
      if (seen.has(key)) continue;
      seen.add(key);
      tabs.push(replacement);
    }
    const active = group.active === oldKey ? newKey : group.active;
    next = {
      ...next,
      root: replaceNode(next.root, group.id, { ...group, tabs, active }),
    };
  }
  return next;
}

/**
 * Close restored tabs whose sheet no longer exists. Returns the same object
 * when nothing changed, so the caller can skip a save.
 */
export function removeMissingSheets(editors, sheetNames) {
  const known = sheetNames instanceof Set ? sheetNames : new Set(sheetNames);
  let next = editors;
  for (const group of allGroups(editors.root)) {
    for (const tab of group.tabs) {
      if (tab.kind !== "sheet" || known.has(tab.id)) continue;
      next = closeTab(next, group.id, tabKey(tab));
    }
  }
  return next;
}

export function serializeEditors(editors) {
  return JSON.stringify(editors);
}
