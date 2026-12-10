import { sourceHash } from "./SourceHash.js";

/**
 * Merge a value or status frame. Keep unchanged cells by identity.
 *
 * @param {any} current
 * @param {any} patch
 * @returns {any}
 */
export function mergeSession(current, patch) {
  if (!patch) return current;
  if (!current) return patch;

  const merged = { ...current, ...patch };
  const cells = { ...(current.cells ?? {}) };
  for (const [id, delta] of Object.entries(patch.cells ?? {})) {
    cells[id] = { ...cells[id], ...delta };
  }
  merged.cells = cells;
  return merged;
}

/**
 * Keep the last displayed result while the draft differs from saved code.
 * Undo can reveal the latest server result without another run.
 *
 * @param {any} cell
 * @param {string} localCode
 * @param {any} [previous]
 */
export function cellResult(cell, localCode, previous = null) {
  const matches = localCode === cell.code ||
    (cell.source_hash && sourceHash(localCode) === cell.source_hash);
  return matches ? cell : previous;
}
