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
  const order = sheet?.display_order ?? [];
  const position = order.indexOf(cellId);

  return {
    id: cellId,
    sheet: cell.sheet,
    index: position >= 0 ? position + 1 : null,
    previousCellId: position > 0 ? order[position - 1] : null,
    nextCellId: position >= 0 ? order[position + 1] ?? null : null,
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
  if (entry.index != null) {
    payload.restore_position = {
      index: entry.index,
      previous_cell_id: entry.previousCellId,
      next_cell_id: entry.nextCellId,
    };
  }
  return payload;
}

/**
 * Track one undo notice and its expiry. A restore can update only the notice
 * that started it.
 */
export function createUndoDeleteNotice(onChange, errorMessage = (error) => error.message) {
  let notice = null;
  let timer;

  function dispose() {
    clearTimeout(timer);
    notice = null;
  }

  function dismiss() {
    dispose();
    onChange(null);
  }

  function publish(next) {
    clearTimeout(timer);
    notice = next;
    if (!next.restoring) timer = setTimeout(dismiss, UNDO_DELETE_MS);
    onChange(next);
  }

  function show(cell) {
    publish({ cell, restoring: false, error: "" });
  }

  async function restore(send) {
    if (!notice || notice.restoring) return;
    const pending = { cell: notice.cell, restoring: true, error: "" };
    publish(pending);
    try {
      await send(pending.cell);
    } catch (error) {
      if (notice === pending) {
        publish({ cell: pending.cell, restoring: false, error: errorMessage(error) });
      }
      return;
    }
    if (notice !== pending) return;
    dismiss();
    return pending.cell;
  }

  return { show, restore, dismiss, dispose };
}
