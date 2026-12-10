/**
 * Read the name under a cursor so the Docs pane can look it up.
 *
 * The helper works on plain text, not on the editor, so `node --test` covers
 * the rules. A line that starts with `?` is a docs query, following Pluto's
 * convention for a scratch lookup.
 */

const NAME_START = /[\p{L}_@$]/u;
const NAME_PART = /[\p{L}\p{N}_!$]/u;

function isNameStart(char) {
  return typeof char === "string" && char.length > 0 && NAME_START.test(char);
}

function isNamePart(char) {
  return typeof char === "string" && char.length > 0 && NAME_PART.test(char);
}

/**
 * Return the name around `position`, or `null` when the cursor touches no name.
 * A dotted name stays whole, so a cursor on `Base` in `Base.sum` yields
 * `Base.sum`.
 *
 * @param {string} text
 * @param {number} position
 * @returns {string | null}
 */
export function nameAtCursor(text, position) {
  if (typeof text !== "string") return null;
  const length = text.length;
  const pos = Number.isInteger(position) ? Math.max(0, Math.min(position, length)) : 0;

  const lineStart = text.lastIndexOf("\n", pos - 1) + 1;
  const rawLineEnd = text.indexOf("\n", pos);
  const lineEnd = rawLineEnd === -1 ? length : rawLineEnd;
  const line = text.slice(lineStart, lineEnd);
  if (line.startsWith("?")) {
    const query = line.slice(1).trim();
    if (query) return query;
  }

  let start = pos;
  let end = pos;
  while (start > 0 && isNamePart(text[start - 1])) start -= 1;
  while (end < length && isNamePart(text[end])) end += 1;
  if (start === end) return null;
  // The macro and interpolation sigils lead the name but are not part of it.
  if (start > 0 && (text[start - 1] === "@" || text[start - 1] === "$")) start -= 1;
  if (!isNameStart(text[start])) return null;

  // Walk out across dots so a qualified name reaches the server as one query.
  while (start >= 2 && text[start - 1] === "." && isNamePart(text[start - 2])) {
    let left = start - 1;
    while (left > 0 && isNamePart(text[left - 1])) left -= 1;
    if (!isNameStart(text[left])) break;
    start = left;
  }
  while (end + 1 < length && text[end] === "." && isNamePart(text[end + 1])) {
    let right = end + 1;
    while (right < length && isNamePart(text[right])) right += 1;
    end = right;
  }

  return text.slice(start, end);
}

/**
 * Turn a doc link label into a lookup query. A label like
 * `Base.isdone(itr)` names a method, so only the binding part is kept.
 *
 * @param {string} text
 * @returns {string}
 */
export function docsQuery(text) {
  const trimmed = String(text || "").trim();
  if (!trimmed) return "";
  const cut = trimmed.search(/[({]/);
  return (cut === -1 ? trimmed : trimmed.slice(0, cut)).trim();
}
