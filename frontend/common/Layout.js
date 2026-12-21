/**
 * Pure tool-window layout model for the editor shell.
 *
 * The model keeps no DOM state, so the browser and `node --test` share the same
 * code. A layout is an ordered list of slots per edge, and each slot holds one
 * or more tools as tabs. Version 2 adds the editor-group tree.
 */

import { defaultEditors, normalizeEditors, openDocument, sheetTab } from "./Editors.js";

export const LAYOUT_VERSION = 2;
export const MIN_TOOL_SIZE = 160;
export const MAX_TOOL_SIZE = 900;
export const MAX_LAYOUT_BYTES = 64 * 1024;
export const MIN_SLOT_FRACTION = 0.08;
export const EDGES = ["left", "right", "bottom"];

/**
 * Tool ids from retired test and debugging panes. Stored layouts drop these
 * ids so old layouts do not keep showing unknown panes.
 */
const RETIRED_TOOL_IDS = new Set(["test", "tests", "debug", "debugger", "explorer"]);

function isRetiredToolId(toolId) {
  return RETIRED_TOOL_IDS.has(String(toolId).toLowerCase());
}

/**
 * Static tool descriptors. A tool that is not in this list is unknown to the
 * shell, but the model still preserves it so a saved layout stays stable when
 * a tool is added or removed. Retired test and debug ids are the exception.
 */
export const TOOL_DEFINITIONS = [
  { id: "solution", title: "Solution", icon: "◫", edge: "left", slot: 0, size: 280 },
  { id: "files", title: "Files", icon: "▤", edge: "left", slot: 0, size: 280 },
  { id: "imports", title: "Imports", icon: "⇥", edge: "left", slot: 1, size: 220 },
  { id: "variables", title: "Variables", icon: "{𝑥}", edge: "right", slot: 0, size: 320 },
  { id: "docs", title: "Docs", icon: "?", edge: "right", slot: 1, size: 260 },
  { id: "process", title: "Process", icon: "❯", edge: "right", slot: 1, size: 260 },
];

const TOOL_BY_ID = new Map(TOOL_DEFINITIONS.map((tool) => [tool.id, tool]));

export function toolDefinition(toolId) {
  return TOOL_BY_ID.get(toolId) || null;
}

export function cloneLayout(layout) {
  const areas = {};
  for (const edge of EDGES) {
    const slots = layout?.toolAreas?.[edge];
    areas[edge] = Array.isArray(slots)
      ? slots.map((slot) => ({ ...slot, tools: Array.isArray(slot.tools) ? [...slot.tools] : [] }))
      : [];
  }
  return { ...layout, version: LAYOUT_VERSION, toolAreas: areas };
}

function emptySlot(size, visible = false) {
  return { size, tools: [], active: null, visible };
}

function ensureSlot(layout, edge, index, size = 240) {
  const slots = layout.toolAreas[edge];
  if (!Array.isArray(slots)) layout.toolAreas[edge] = [];
  while (layout.toolAreas[edge].length <= index) {
    layout.toolAreas[edge].push(emptySlot(size));
  }
  return layout.toolAreas[edge][index];
}

/**
 * The default layout: Solution and Files left top, Imports left bottom
 * (closed), Variables right top, and Docs and Process right bottom (closed
 * tabs). A closed tool keeps its strip icon.
 */
export function defaultLayout(firstSheet = null) {
  const editors = defaultEditors();
  const layout = {
    version: LAYOUT_VERSION,
    formatOnSave: false,
    editors: firstSheet ? openDocument(editors, editors.activeGroup, sheetTab(firstSheet)) : editors,
    toolAreas: { left: [], right: [], bottom: [] },
  };
  for (const tool of TOOL_DEFINITIONS) {
    const slot = ensureSlot(layout, tool.edge, tool.slot, tool.size);
    if (!slot.tools.includes(tool.id)) slot.tools.push(tool.id);
    slot.active = tool.id;
    slot.visible = true;
  }
  layout.toolAreas.left[0].active = "solution";
  // A closed default slot keeps its strip icon.
  layout.toolAreas.left[1].visible = false;
  layout.toolAreas.right[1].visible = false;
  return layout;
}

export function normalizeSize(size, fallback = 280) {
  const value = Number(size);
  if (!Number.isFinite(value)) return fallback;
  return Math.min(Math.max(Math.round(value), MIN_TOOL_SIZE), MAX_TOOL_SIZE);
}

function normalizeSlot(raw, fallback) {
  const slot = raw && typeof raw === "object" && !Array.isArray(raw) ? { ...raw } : {};
  const tools = Array.isArray(slot.tools)
    ? slot.tools.filter((id) => typeof id === "string" && !isRetiredToolId(id))
    : [];
  const uniqueTools = [...new Set(tools)];
  const active = typeof slot.active === "string" && uniqueTools.includes(slot.active)
    ? slot.active
    : uniqueTools[0] ?? null;
  const visible = uniqueTools.length === 0
    ? false
    : typeof slot.visible === "boolean"
      ? slot.visible
      : fallback?.visible ?? true;
  return {
    ...slot,
    size: normalizeSize(slot.size, fallback?.size ?? 280),
    tools: uniqueTools,
    active,
    visible,
  };
}

/**
 * Merge a stored layout onto the current defaults.
 *
 * Known tools that the stored layout does not place appear at their default
 * position, which is how a newly added tool shows up. Retired test and debug
 * tool ids are dropped. Other unknown tool ids and unknown fields stay in place.
 */
export function mergeLayout(raw, firstSheet = null) {
  const defaults = defaultLayout(firstSheet);
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return defaults;
  const storedAreas = raw.toolAreas && typeof raw.toolAreas === "object" && !Array.isArray(raw.toolAreas)
    ? raw.toolAreas
    : {};
  const layout = {
    ...raw,
    version: LAYOUT_VERSION,
    formatOnSave: raw.formatOnSave === true,
    editors: raw.editors == null ? defaults.editors : normalizeEditors(raw.editors),
    toolAreas: cloneLayout(defaults).toolAreas,
  };
  for (const edge of EDGES) {
    const stored = storedAreas[edge];
    if (!Array.isArray(stored)) continue;
    const fallbackEdge = defaults.toolAreas[edge];
    layout.toolAreas[edge] = stored.map((slot, index) =>
      normalizeSlot(slot, fallbackEdge[index])
    );
  }

  for (const tool of TOOL_DEFINITIONS) {
    if (findTool(layout, tool.id)) continue;
    const slot = ensureSlot(layout, tool.edge, tool.slot, tool.size);
    const empty = slot.tools.length === 0;
    slot.tools.push(tool.id);
    if (empty) slot.active = tool.id;
    slot.visible = true;
  }
  return layout;
}

export function byteLength(text) {
  return new TextEncoder().encode(String(text)).length;
}

/**
 * Parse a stored layout string. A malformed or oversized value falls back to
 * the defaults and returns a warning, so opening a project never fails.
 */
export function parseLayout(text, firstSheet = null) {
  if (typeof text !== "string" || !text.trim()) {
    return { layout: defaultLayout(firstSheet), warning: "" };
  }
  if (byteLength(text) > MAX_LAYOUT_BYTES) {
    return {
      layout: defaultLayout(firstSheet),
      warning: "The saved layout is too large. Using the default layout.",
    };
  }
  let raw;
  try {
    raw = JSON.parse(text);
  } catch {
    return {
      layout: defaultLayout(firstSheet),
      warning: "The saved layout is not valid JSON. Using the default layout.",
    };
  }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return {
      layout: defaultLayout(firstSheet),
      warning: "The saved layout has the wrong shape. Using the default layout.",
    };
  }
  return { layout: mergeLayout(raw, firstSheet), warning: "" };
}

export function serializeLayout(layout) {
  return JSON.stringify(layout);
}

export function findTool(layout, toolId) {
  for (const edge of EDGES) {
    const slots = layout?.toolAreas?.[edge] || [];
    for (let index = 0; index < slots.length; index += 1) {
      if (slots[index].tools.includes(toolId)) {
        return { edge, index, slot: slots[index] };
      }
    }
  }
  return null;
}

export function toolsForEdge(layout, edge) {
  const found = [];
  const slots = layout?.toolAreas?.[edge] || [];
  slots.forEach((slot, index) => {
    for (const toolId of slot.tools) found.push({ toolId, index, slot });
  });
  return found;
}

export function visibleSlots(layout, edge) {
  return (layout?.toolAreas?.[edge] || [])
    .map((slot, index) => ({ slot, index }))
    .filter((entry) => entry.slot.visible && entry.slot.tools.length > 0);
}

export function edgeSize(layout, edge) {
  const visible = visibleSlots(layout, edge);
  if (visible.length === 0) return 0;
  return normalizeSize(visible[0].slot.size);
}

function slotWeight(slot) {
  const value = Number(slot?.span);
  return Number.isFinite(value) && value > 0 ? value : 1;
}

/**
 * Fractions for the visible slots on one edge. Missing or invalid spans split
 * the edge evenly, so old layouts keep their 50-50 behavior.
 */
export function visibleSlotFractions(layout, edge) {
  const visible = visibleSlots(layout, edge);
  if (visible.length === 0) return [];
  const weights = visible.map(({ slot }) => slotWeight(slot));
  const total = weights.reduce((sum, weight) => sum + weight, 0);
  return visible.map((entry, position) => ({
    ...entry,
    fraction: total > 0 ? weights[position] / total : 1 / visible.length,
  }));
}

/**
 * Move the boundary after one visible slot by a fraction of the edge. The two
 * neighbor slots share their combined space, and other slots keep their size.
 */
export function resizeSlotBoundary(layout, edge, firstIndex, deltaFraction) {
  if (!Number.isFinite(deltaFraction)) return layout;
  const visible = visibleSlotFractions(layout, edge);
  const position = visible.findIndex((entry) => entry.index === firstIndex);
  if (position === -1 || position >= visible.length - 1) return layout;
  const first = visible[position];
  const second = visible[position + 1];
  const pairTotal = first.fraction + second.fraction;
  const minimum = Math.min(MIN_SLOT_FRACTION, pairTotal / 2);
  const nextFirst = Math.min(
    Math.max(first.fraction + deltaFraction, minimum),
    pairTotal - minimum,
  );
  const nextSecond = pairTotal - nextFirst;
  const next = cloneLayout(layout);
  for (const entry of visible) {
    let fraction = entry.fraction;
    if (entry.index === first.index) fraction = nextFirst;
    else if (entry.index === second.index) fraction = nextSecond;
    next.toolAreas[edge][entry.index].span = fraction;
  }
  return next;
}

export function setSlotVisible(layout, edge, index, visible) {
  const slot = layout?.toolAreas?.[edge]?.[index];
  if (!slot || Boolean(slot.visible) === Boolean(visible)) return layout;
  const next = cloneLayout(layout);
  const target = next.toolAreas[edge][index];
  target.visible = Boolean(visible);
  if (target.visible && (!target.active || !target.tools.includes(target.active))) {
    target.active = target.tools[0] ?? null;
  }
  return next;
}

export function setActiveTool(layout, edge, index, toolId) {
  const slot = layout?.toolAreas?.[edge]?.[index];
  if (!slot || !slot.tools.includes(toolId) || slot.active === toolId) return layout;
  const next = cloneLayout(layout);
  next.toolAreas[edge][index].active = toolId;
  return next;
}

export function setSlotSize(layout, edge, index, size) {
  const slot = layout?.toolAreas?.[edge]?.[index];
  if (!slot) return layout;
  const next = cloneLayout(layout);
  const target = next.toolAreas[edge][index];
  target.size = normalizeSize(size, target.size);
  return next;
}

/** Resize every slot on one edge, because the edge owns a single splitter. */
export function setEdgeSize(layout, edge, size) {
  const slots = layout?.toolAreas?.[edge] || [];
  if (slots.length === 0) return layout;
  const next = cloneLayout(layout);
  const value = normalizeSize(size, slots[0].size);
  for (const slot of next.toolAreas[edge]) slot.size = value;
  return next;
}

function removeToolFromLayout(layout, toolId) {
  for (const currentEdge of EDGES) {
    for (const slot of layout.toolAreas[currentEdge]) {
      const at = slot.tools.indexOf(toolId);
      if (at !== -1) slot.tools.splice(at, 1);
      if (slot.active === toolId) slot.active = slot.tools[0] ?? null;
      if (slot.tools.length === 0) slot.visible = false;
    }
  }
}

/**
 * Move a tool to one edge and slot. An empty source slot stays in place, so
 * the other slots on that edge keep their order.
 */
export function moveTool(layout, toolId, edge, index) {
  const definition = toolDefinition(toolId);
  if (!definition || !EDGES.includes(edge) || index < 0) return layout;
  const next = cloneLayout(layout);
  removeToolFromLayout(next, toolId);
  const target = ensureSlot(next, edge, index, definition.size);
  target.tools.push(toolId);
  target.active = toolId;
  target.visible = true;
  return next;
}

/**
 * Move a tool before or after another tool icon on one edge.
 * Reordering inside one slot keeps its visible state and active tab.
 */
export function moveToolRelative(layout, toolId, edge, targetToolId, position) {
  const definition = toolDefinition(toolId);
  if (!definition || !EDGES.includes(edge) || toolId === targetToolId) return layout;
  if (position !== "before" && position !== "after") return layout;
  const targetSlotIndex = (layout?.toolAreas?.[edge] || [])
    .findIndex((slot) => slot.tools.includes(targetToolId));
  if (targetSlotIndex === -1) return layout;
  const sourceSlotIndex = (layout?.toolAreas?.[edge] || [])
    .findIndex((slot) => slot.tools.includes(toolId));
  const sameSlot = sourceSlotIndex === targetSlotIndex;
  const originalActive = layout.toolAreas[edge][targetSlotIndex].active;
  const next = cloneLayout(layout);
  removeToolFromLayout(next, toolId);
  const targetSlot = next.toolAreas[edge][targetSlotIndex];
  const targetIndex = targetSlot.tools.indexOf(targetToolId);
  if (targetIndex === -1) return layout;
  const insertAt = position === "before" ? targetIndex : targetIndex + 1;
  targetSlot.tools.splice(insertAt, 0, toolId);
  if (sameSlot) {
    if (originalActive && targetSlot.tools.includes(originalActive)) {
      targetSlot.active = originalActive;
    } else if (!targetSlot.tools.includes(targetSlot.active)) {
      targetSlot.active = targetSlot.tools[0] ?? null;
    }
  } else {
    targetSlot.active = toolId;
    targetSlot.visible = true;
  }
  return next;
}

/** Show a tool where it already sits, or at its default position when hidden. */
export function showTool(layout, toolId) {
  const found = findTool(layout, toolId);
  if (found) {
    const next = setSlotVisible(layout, found.edge, found.index, true);
    return setActiveTool(next, found.edge, found.index, toolId);
  }
  const definition = toolDefinition(toolId);
  if (!definition) return layout;
  return moveTool(layout, toolId, definition.edge, definition.slot);
}

/** A tool with no edge is hidden. The current shell hides its whole slot. */
export function hideTool(layout, toolId) {
  const found = findTool(layout, toolId);
  return found ? setSlotVisible(layout, found.edge, found.index, false) : layout;
}

export function toggleTool(layout, toolId) {
  const found = findTool(layout, toolId);
  if (!found) return showTool(layout, toolId);
  if (found.slot.visible && found.slot.active === toolId) {
    return setSlotVisible(layout, found.edge, found.index, false);
  }
  const next = setSlotVisible(layout, found.edge, found.index, true);
  return setActiveTool(next, found.edge, found.index, toolId);
}

export function hideAllTools(layout) {
  const next = cloneLayout(layout);
  for (const edge of EDGES) {
    for (const slot of next.toolAreas[edge]) slot.visible = false;
  }
  return next;
}

export function slotPlacementValue(layout, toolId) {
  const found = findTool(layout, toolId);
  if (!found) return "hidden";
  return `${found.edge}:${found.index}`;
}

export function slotLabel(edge, index) {
  if (edge === "bottom") return "Bottom";
  return `${edge === "left" ? "Left" : "Right"} ${index === 0 ? "top" : "bottom"}`;
}

/** Enable or disable formatting before saving cells in one project. */
export function setFormatOnSave(layout, enabled) {
  const value = Boolean(enabled);
  if (layout?.formatOnSave === value) return layout;
  return { ...cloneLayout(layout), formatOnSave: value };
}
