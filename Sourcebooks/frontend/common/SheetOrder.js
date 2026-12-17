/**
 * Choose whether a dragged sheet drops before or after the hovered tab.
 *
 * @param {number} clientY
 * @param {number} top
 * @param {number} height
 * @returns {"before" | "after"}
 */
export function sheetDropPosition(clientY, top, height) {
  return clientY < top + height / 2 ? "before" : "after";
}

/**
 * Compute the 1-based sheet index for the server move_sheet action.
 *
 * The sheet list loses the dragged sheet before the new position is inserted,
 * so dragging down and dragging up need different offsets. Returns null when
 * the move would leave the order unchanged.
 *
 * @param {string[]} sheetNames
 * @param {string} sourceName
 * @param {string} targetName
 * @param {"before" | "after"} position
 * @returns {number | null}
 */
export function sheetMoveIndex(sheetNames, sourceName, targetName, position) {
  const sourceIndex = sheetNames.indexOf(sourceName);
  const targetIndex = sheetNames.indexOf(targetName);
  if (sourceIndex === -1 || targetIndex === -1 || sourceIndex === targetIndex) {
    return null;
  }
  const index = position === "before"
    ? (sourceIndex < targetIndex ? targetIndex : targetIndex + 1)
    : (sourceIndex < targetIndex ? targetIndex + 1 : targetIndex + 2);
  return index === sourceIndex + 1 ? null : index;
}
