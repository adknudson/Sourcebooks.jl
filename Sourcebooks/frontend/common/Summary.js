export const SUMMARY_WIDTHS = ["full", "half", "third"];

/**
 * Return the card width for a summary cell. Unknown or missing values fall back
 * to "full", because a width is presentation, not logic.
 *
 * @param {{ width?: unknown } | null | undefined} metadata
 * @returns {"full" | "half" | "third"}
 */
export function summaryWidth(metadata) {
  const width = metadata && metadata.width;
  return SUMMARY_WIDTHS.includes(width) ? width : "full";
}

/**
 * Return the card title. Prefer the metadata title, then the first defined
 * symbol, then "Card".
 *
 * @param {{ metadata?: { title?: unknown }, definitions?: string[] }} cell
 * @returns {string}
 */
export function summaryTitle(cell) {
  const title = cell && cell.metadata && cell.metadata.title;
  if (typeof title === "string" && title.trim() !== "") return title;
  const definition = cell && cell.definitions && cell.definitions[0];
  return typeof definition === "string" && definition !== "" ? definition : "Card";
}
