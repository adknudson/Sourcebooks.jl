/**
 * Locate package names in the shared import lines. The server uses Julia's
 * parser to decide which packages to install or remove.
 */

const IMPORT_LINE = /^\s*(using|import)\s+(.*)$/;
const PACKAGE_NAME = /^[_\p{ID_Start}][\p{ID_Continue}!]*$/u;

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
    const code = line.split("#", 1)[0];
    let statementStart = offset;
    for (const statement of code.split(";")) {
      const start = statementStart;
      statementStart += statement.length + 1;
      const match = IMPORT_LINE.exec(statement);
      if (!match) continue;
      const prefix = statement.length - match[2].length;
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
            const from = start + prefix + cursor + (part.length - part.trimStart().length);
            ranges.push({ name: root, from, to: from + root.length });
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

/**
 * Report whether a compat range was written by hand instead of chosen from the
 * version picker. The picker writes one exact entry such as `=1.6.1`.
 *
 * @param {string | null | undefined} compat
 * @returns {boolean}
 */
export function compatIsCustom(compat) {
  const text = String(compat ?? "").trim();
  if (!text) return false;
  return !/^=\s*\d+(?:\.\d+)*$/.test(text);
}

/**
 * Build the exact compat entry for one package version.
 *
 * @param {string} version
 * @returns {string}
 */
export function pickerCompat(version) {
  return `=${String(version ?? "").trim()}`;
}

/**
 * Collect the newest-first versions from registry lookup entries. Duplicate
 * versions across UUIDs appear once, so the picker never repeats a button.
 *
 * @param {Array<{ versions?: string[] }> | null | undefined} entries
 * @returns {string[]}
 */
export function registryVersionList(entries) {
  const seen = new Set();
  const versions = [];
  for (const entry of entries || []) {
    for (const version of entry?.versions || []) {
      if (seen.has(version)) continue;
      seen.add(version);
      versions.push(version);
    }
  }
  return versions;
}

/**
 * Tell the picker how to label the current compat entry.
 *
 * @param {string | null | undefined} compat
 * @returns {"latest" | "exact" | "custom"}
 */
export function compatMode(compat) {
  const text = String(compat ?? "").trim();
  if (!text) return "latest";
  return compatIsCustom(text) ? "custom" : "exact";
}
