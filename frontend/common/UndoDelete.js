/** Milliseconds a delete notice stays on screen for one cell. */
export const UNDO_DELETE_MS = 8000;

/**
 * Capture the data needed to put a cell back after a delete. `index` uses the
 * server's one-based insertion position, which is the zero-based display-order
 * position plus one.
 *
 * @param {any} session
 * @param {string} cellId
 * @param {Record<string, string>} [drafts]
 */
export function captureDeletedCell(session, cellId, drafts = {}) {
  const cell = session?.cells?.[cellId];
  if (!cell) return null;
  const sheet = (session.sheets ?? []).find((entry) => entry.name === cell.sheet);
  const position = (sheet?.display_order ?? []).indexOf(cellId);

  return {
    id: cellId,
    sheet: cell.sheet,
    index: position >= 0 ? position + 1 : null,
    // Restore what the user saw, including text that was not saved yet.
    code: drafts[cellId] ?? cell.code,
    layer: cell.layer,
    folded: cell.folded,
    disabled: cell.disabled,
    metadata: { ...(cell.metadata ?? {}) },
  };
}

/**
 * Build the `add_cell` payload that restores one captured cell.
 *
 * @param {ReturnType<typeof captureDeletedCell>} entry
 */
export function undoDeletePayload(entry) {
  const payload = {
    cell_id: entry.id,
    sheet: entry.sheet,
    code: entry.code,
    layer: entry.layer,
    folded: entry.folded,
    disabled: entry.disabled,
    metadata: entry.metadata ?? {},
  };
  if (entry.index != null) payload.index = entry.index;
  return payload;
}
