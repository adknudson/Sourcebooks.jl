/**
 * Package names in the shared import lines. The server has the same parser in
 * `src/packages.jl`, so the editor and Apply agree on what a line names.
 */

const IMPORT_LINE = /^\s*(using|import)\s+(.*)$/;
const PACKAGE_NAME = /^[A-Za-z_][A-Za-z0-9_]*$/;

/**
 * Every package name in one import line, with its document range. The range
 * covers the root module name, so the status mark sits next to the name even
 * when the line uses a dotted path or an alias.
 *
 * @param {string} text
 * @returns {Array<{ name: string, from: number, to: number }>}
 */
export function importNameRanges(text) {
  const ranges = [];
  const lines = String(text ?? "").split("\n");
  let offset = 0;
  for (const line of lines) {
    const match = IMPORT_LINE.exec(line);
    if (match) {
      const prefix = line.length - match[2].length;
      const rest = match[2];
      // `using A: x, y` names A only, so drop the member list.
      const colon = rest.indexOf(":");
      const head = colon === -1 ? rest : rest.slice(0, colon);
      let cursor = 0;
      for (const part of head.split(",")) {
        const item = part.trim();
        if (item) {
          const alias = item.split(/\s+as\s+/)[0].trim();
          const root = alias.split(".")[0].trim();
          if (PACKAGE_NAME.test(root)) {
            const start = offset + prefix + cursor + (part.length - part.trimStart().length);
            ranges.push({ name: root, from: start, to: start + root.length });
          }
        }
        cursor += part.length + 1;
      }
    }
    offset += line.length + 1;
  }
  return ranges;
}

/**
 * The unique package names in the import text, in the order they appear.
 *
 * @param {string} text
 * @returns {string[]}
 */
export function importPackageNames(text) {
  const names = [];
  const seen = new Set();
  for (const range of importNameRanges(text)) {
    if (seen.has(range.name)) continue;
    seen.add(range.name);
    names.push(range.name);
  }
  return names;
}

/**
 * Index the status entries that the server returns by package name.
 *
 * @param {Array<{ name: string, status: string }> | null | undefined} entries
 * @returns {Map<string, any>}
 */
export function importStatusMap(entries) {
  const map = new Map();
  for (const entry of entries || []) {
    if (entry && entry.name) map.set(entry.name, entry);
  }
  return map;
}

const MARKS = {
  installed: { icon: "check", label: "Installed", tone: "installed" },
  stdlib: { icon: "check", label: "Standard library", tone: "stdlib" },
  missing: { icon: "cloud", label: "Will be installed", tone: "missing" },
  unknown: { icon: "error", label: "Not in any registry", tone: "unknown" },
};

/**
 * The icon and label for one status. An unrecognized status reads as an error,
 * so a new server status never shows a false check mark.
 *
 * @param {string} status
 */
export function markFor(status) {
  return MARKS[status] || MARKS.unknown;
}
