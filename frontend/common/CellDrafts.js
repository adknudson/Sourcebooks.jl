/**
 * Return the source text to show for one cell. A local draft wins over the
 * saved cell source.
 *
 * @param {{ id: string, code: string }} cell
 * @param {Record<string, string>} [drafts]
 * @returns {string}
 */
export function cellSource(cell, drafts = {}) {
  return drafts[cell.id] ?? cell.code;
}

/**
 * Drop drafts that no longer differ from the saved source, or whose cell no
 * longer exists. Keep the same map identity when nothing changes.
 *
 * @param {Record<string, string>} drafts
 * @param {Record<string, { code: string }>} cells
 * @param {(cellId: string) => boolean} [isPendingRun]
 * @returns {Record<string, string>}
 */
export function pruneCellDrafts(drafts, cells, isPendingRun = () => false) {
  let changed = false;
  const next = {};
  for (const [cellId, draft] of Object.entries(drafts)) {
    const cell = cells?.[cellId];
    if (!cell || (cell.code === draft && !isPendingRun(cellId))) {
      changed = true;
      continue;
    }
    next[cellId] = draft;
  }
  return changed ? next : drafts;
}
