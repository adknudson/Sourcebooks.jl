/**
 * Choose the insertion slot for a pointer position over the cell list. A point
 * in the top half of a cell inserts before it, and a point in the bottom half
 * inserts after it.
 *
 * @param {Array<{ top: number, height: number }>} cellRects
 * @param {number} clientY
 * @returns {number}
 */
export function dropSlotForY(cellRects, clientY) {
  for (let index = 0; index < cellRects.length; index += 1) {
    const rect = cellRects[index];
    if (clientY < rect.top + rect.height / 2) return index;
  }
  return cellRects.length;
}
