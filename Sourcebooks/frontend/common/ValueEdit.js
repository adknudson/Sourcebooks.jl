/**
 * Convert one wire scalar value into the text shown in an edit field.
 *
 * @param {string} kind
 * @param {any} value
 * @returns {any}
 */
export function scalarText(kind, value) {
  if (kind === "bool") return Boolean(value);
  if (kind === "nothing") return "nothing";
  if (kind === "missing") return "missing";
  if (value === null || value === undefined) return "";
  return String(value);
}

/**
 * Validate one edit field and convert it to the wire value sent to the server.
 *
 * @param {string} kind
 * @param {any} input
 * @returns {{ ok: boolean, value: any, error: string | null }}
 */
export function parseScalar(kind, input) {
  if (kind === "bool") {
    if (typeof input === "boolean") return { ok: true, value: input, error: null };
    if (input === "true") return { ok: true, value: true, error: null };
    if (input === "false") return { ok: true, value: false, error: null };
    return { ok: false, value: null, error: "Choose true or false." };
  }
  const raw = typeof input === "string" ? input : String(input ?? "");
  if (kind === "integer") {
    const text = raw.trim();
    if (!/^[+-]?\d+$/.test(text)) {
      return { ok: false, value: null, error: "Enter an integer." };
    }
    const value = Number(text);
    if (!Number.isSafeInteger(value)) {
      return { ok: false, value: null, error: "Enter a safe integer." };
    }
    return { ok: true, value, error: null };
  }
  if (kind === "float") {
    const text = raw.trim();
    if (text === "") return { ok: false, value: null, error: "Enter a number." };
    const value = Number(text);
    if (!Number.isFinite(value)) {
      return { ok: false, value: null, error: "Enter a finite number." };
    }
    return { ok: true, value, error: null };
  }
  if (kind === "string") return { ok: true, value: raw, error: null };
  if (kind === "symbol") {
    const text = raw.trim();
    if (text === "" || /\s/.test(text)) {
      return { ok: false, value: null, error: "Enter a Symbol name without spaces." };
    }
    return { ok: true, value: text, error: null };
  }
  if (kind === "char") {
    const chars = Array.from(raw);
    if (chars.length !== 1) return { ok: false, value: null, error: "Enter one character." };
    return { ok: true, value: chars[0], error: null };
  }
  if (kind === "nothing") {
    if (raw.trim() === "nothing") return { ok: true, value: null, error: null };
    return { ok: false, value: null, error: 'Enter "nothing".' };
  }
  if (kind === "missing") {
    if (raw.trim() === "missing") return { ok: true, value: null, error: null };
    return { ok: false, value: null, error: 'Enter "missing".' };
  }
  return { ok: false, value: null, error: "Unsupported editor field." };
}

/**
 * Move one list item to another drag position, keeping the same array identity
 * when the move is a no-op.
 *
 * @param {any[]} items
 * @param {number} from
 * @param {number} to
 * @returns {any[]}
 */
export function moveListItem(items, from, to) {
  if (!Number.isInteger(from) || !Number.isInteger(to)) return items;
  if (from < 0 || from >= items.length || items.length === 0) return items;
  const target = Math.min(Math.max(to, 0), items.length - 1);
  if (target === from) return items;
  const next = [...items];
  const [moved] = next.splice(from, 1);
  next.splice(target, 0, moved);
  return next;
}

/**
 * Validate a list of vector rows against one element kind.
 *
 * @param {string} elementKind
 * @param {any[]} rows
 * @returns {{ ok: boolean, value: any[], errors: Array<string | null> }}
 */
export function parseVectorRows(elementKind, rows) {
  const errors = rows.map(() => null);
  const value = [];
  rows.forEach((row, index) => {
    const parsed = parseScalar(elementKind, row);
    if (!parsed.ok) {
      errors[index] = parsed.error;
      return;
    }
    value.push(parsed.value);
  });
  return { ok: errors.every((error) => error === null), value, errors };
}

/**
 * Validate dictionary rows and flag duplicate keys on every affected row.
 *
 * @param {string} keyKind
 * @param {string} valueKind
 * @param {{ key: any, value: any }[]} rows
 * @returns {{ ok: boolean, value: any[][], keyErrors: Array<string | null>,
 *   valueErrors: Array<string | null>, duplicateRows: Set<number> }}
 */
export function parseDictRows(keyKind, valueKind, rows) {
  const keyErrors = rows.map(() => null);
  const valueErrors = rows.map(() => null);
  const duplicateRows = new Set();
  const seen = new Map();
  const value = [];
  rows.forEach((row, index) => {
    const key = parseScalar(keyKind, row.key);
    const item = parseScalar(valueKind, row.value);
    if (!key.ok) keyErrors[index] = key.error;
    if (!item.ok) valueErrors[index] = item.error;
    if (key.ok) {
      const identity = JSON.stringify([keyKind, key.value]);
      if (seen.has(identity)) {
        duplicateRows.add(index);
        duplicateRows.add(seen.get(identity));
      } else {
        seen.set(identity, index);
      }
    }
    if (key.ok && item.ok) value.push([key.value, item.value]);
  });
  const ok = keyErrors.every((error) => error === null) &&
    valueErrors.every((error) => error === null) &&
    duplicateRows.size === 0;
  return { ok, value, keyErrors, valueErrors, duplicateRows };
}
