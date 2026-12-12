/**
 * Decide whether an arrow key at a document edge should move focus to a
 * neighboring cell. The editor keeps the key while the cursor can still move
 * inside the cell, and while a selection is active.
 *
 * @param {{ head: number, empty: boolean }} selection
 * @param {{ length: number }} doc
 * @param {number} direction -1 for up, 1 for down
 * @returns {boolean}
 */
export function leavesCell(selection, doc, direction) {
  if (!selection.empty) return false;
  if (direction < 0) return selection.head === 0;
  return selection.head === doc.length;
}
