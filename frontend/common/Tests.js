const TEST_ITEM = /^\s*@testitem\s+"([^"]+)"/;

/**
 * The title of a cell whose code starts with `@testitem`, or null for any other
 * cell. The server parses the same macro for the authoritative list.
 *
 * @param {string} code
 * @returns {string | null}
 */
export function testItemName(code) {
  const match = TEST_ITEM.exec(String(code ?? ""));
  return match ? match[1] : null;
}

/**
 * Every test cell in a session's cell map, sorted by sheet and name.
 *
 * @param {Record<string, { code: string, sheet?: string }>} cells
 * @returns {Array<{ cellId: string, name: string, sheet: string }>}
 */
export function testCells(cells) {
  const items = [];
  for (const [cellId, cell] of Object.entries(cells || {})) {
    const name = testItemName(cell?.code);
    if (!name) continue;
    items.push({ cellId, name, sheet: cell.sheet || "" });
  }
  items.sort((left, right) =>
    `${left.sheet}\u0000${left.name}`.localeCompare(`${right.sheet}\u0000${right.name}`));
  return items;
}

const STATUS_META = {
  pass: { label: "Passed", tone: "ok", mark: "✓" },
  fail: { label: "Failed", tone: "error", mark: "✗" },
  error: { label: "Error", tone: "error", mark: "!" },
  broken: { label: "Skipped", tone: "muted", mark: "–" },
  stale: { label: "Stale", tone: "warn", mark: "…" },
  running: { label: "Running", tone: "running", mark: "" },
};

/**
 * The label, tone, and mark for one test result status.
 *
 * @param {string | null | undefined} status
 */
export function testStatusMeta(status) {
  return STATUS_META[status] || { label: "Not run", tone: "idle", mark: "" };
}
