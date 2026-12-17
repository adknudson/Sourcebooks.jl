/**
 * Convert one wire scalar value into the text shown in an edit field.
 *
 * @param {string} kind
 * @param {any} value
 * @returns {any}
 */
export function scalarText(kind, value) {
  if (kind === "bool") return Boolean(value);
  if (value === null || value === undefined) return "";
  return String(value);
}

function parseCharInput(raw) {
  const chars = Array.from(raw);
  if (chars.length === 1) return { ok: true, value: chars[0], error: null };
  if (chars.length === 0) return { ok: false, value: null, error: "Enter one character." };

  const simple = {
    n: "\n",
    t: "\t",
    r: "\r",
    b: "\b",
    f: "\f",
    v: "\v",
    a: "\x07",
    e: "\x1b",
    0: "\0",
    "\\": "\\",
    "'": "'",
    '"': '"',
  };
  let decoded = "";
  for (let index = 0; index < raw.length;) {
    if (raw[index] !== "\\") {
      const char = String.fromCodePoint(raw.codePointAt(index));
      decoded += char;
      index += char.length;
      continue;
    }
    index += 1;
    if (index >= raw.length) {
      return { ok: false, value: null, error: "Enter one character." };
    }
    const escape = raw[index];
    if (Object.prototype.hasOwnProperty.call(simple, escape)) {
      decoded += simple[escape];
      index += 1;
      continue;
    }
    let digits = 0;
    if (escape === "x") digits = 2;
    else if (escape === "u") digits = 4;
    else if (escape === "U") digits = 8;
    if (digits === 0) {
      return { ok: false, value: null, error: "Enter one character." };
    }
    const hex = raw.slice(index + 1, index + 1 + digits);
    if (hex.length !== digits || !/^[0-9a-fA-F]+$/.test(hex)) {
      return { ok: false, value: null, error: "Enter one character." };
    }
    const codePoint = Number.parseInt(hex, 16);
    if (codePoint > 0x10ffff || (codePoint >= 0xd800 && codePoint <= 0xdfff)) {
      return { ok: false, value: null, error: "Enter one character." };
    }
    decoded += String.fromCodePoint(codePoint);
    index += 1 + digits;
  }
  const result = Array.from(decoded);
  if (result.length !== 1) {
    return { ok: false, value: null, error: "Enter one character." };
  }
  return { ok: true, value: result[0], error: null };
}

/**
 * Return the decorative prefix and suffix shown around one edit field.
 *
 * @param {string} kind
 * @returns {{ prefix: string, suffix: string }}
 */
export function scalarAffixes(kind) {
  if (kind === "string") return { prefix: "\"", suffix: "\"" };
  if (kind === "char") return { prefix: "'", suffix: "'" };
  if (kind === "symbol") return { prefix: ":", suffix: "" };
  return { prefix: "", suffix: "" };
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
    return { ok: true, value: text, error: null };
  }
  if (kind === "float") {
    const text = raw.trim();
    const valid = /^[+-]?(?:(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?|Inf(?:16|32|64)?|NaN(?:16|32|64)?)$/;
    if (!valid.test(text)) {
      return { ok: false, value: null, error: "Enter a number." };
    }
    return { ok: true, value: text, error: null };
  }
  if (kind === "string") return { ok: true, value: raw, error: null };
  if (kind === "symbol") {
    const text = raw.trim();
    if (text === "" || /\s/.test(text)) {
      return { ok: false, value: null, error: "Enter a Symbol name without spaces." };
    }
    return { ok: true, value: text, error: null };
  }
  if (kind === "char") return parseCharInput(raw);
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
 * Validate a rectangular list of matrix rows against one element kind.
 *
 * @param {string} elementKind
 * @param {any[][]} rows
 * @returns {{ ok: boolean, value: any[][], errors: Array<Array<string | null>>,
 *   error: string | null }}
 */
export function parseMatrixRows(elementKind, rows) {
  if (!Array.isArray(rows)) {
    return {
      ok: false,
      value: [],
      errors: [],
      error: "Matrix rows must be a list.",
    };
  }
  if (rows.length === 0) {
    return { ok: true, value: [], errors: [], error: null };
  }
  if (rows.some((row) => !Array.isArray(row))) {
    return {
      ok: false,
      value: [],
      errors: [],
      error: "Each matrix row must be a list.",
    };
  }
  const width = rows[0].length;
  if (rows.some((row) => row.length !== width)) {
    return {
      ok: false,
      value: [],
      errors: [],
      error: "All matrix rows must have the same length.",
    };
  }

  const errors = rows.map((row) => row.map(() => null));
  const value = [];
  let ok = true;
  rows.forEach((row, rowIndex) => {
    const parsedRow = [];
    row.forEach((cell, columnIndex) => {
      const parsed = parseScalar(elementKind, cell);
      if (!parsed.ok) {
        errors[rowIndex][columnIndex] = parsed.error;
        ok = false;
        return;
      }
      parsedRow.push(parsed.value);
    });
    value.push(parsedRow);
  });
  return { ok, value, errors, error: null };
}

/**
 * Append an empty row to a matrix. The optional fill value and column count
 * let the caller keep a matrix rectangular even when it has no rows.
 *
 * @param {any[][]} rows
 * @param {number | any} columnsOrFill
 * @param {any} fill
 * @returns {any[][]}
 */
export function addMatrixRow(rows, columnsOrFill = undefined, fill = undefined) {
  if (!Array.isArray(rows)) return rows;
  let columns;
  let value;
  if (typeof columnsOrFill === "number") {
    columns = columnsOrFill;
    value = fill;
  } else {
    columns = rows.length > 0 && Array.isArray(rows[0]) ? rows[0].length : 1;
    value = columnsOrFill;
  }
  if (value === undefined) value = "";
  const width = Number.isInteger(columns) && columns > 0 ? columns : 0;
  return [...rows, Array.from({ length: width }, () => value)];
}

/**
 * Remove one matrix row by index, keeping the same array on a no-op.
 *
 * @param {any[][]} rows
 * @param {number} index
 * @returns {any[][]}
 */
export function removeMatrixRow(rows, index) {
  if (!Array.isArray(rows) || !Number.isInteger(index)) return rows;
  if (index < 0 || index >= rows.length) return rows;
  return rows.filter((_, position) => position !== index);
}

/**
 * Append one filled cell to every row of a matrix.
 *
 * @param {any[][]} rows
 * @param {any} fill
 * @returns {any[][]}
 */
export function addMatrixColumn(rows, fill = "") {
  if (!Array.isArray(rows)) return rows;
  if (rows.length === 0) return rows;
  return rows.map((row) => (Array.isArray(row) ? [...row, fill] : row));
}

/**
 * Remove one matrix column by index from every row, keeping identities on a
 * no-op.
 *
 * @param {any[][]} rows
 * @param {number} index
 * @returns {any[][]}
 */
export function removeMatrixColumn(rows, index) {
  if (!Array.isArray(rows) || !Number.isInteger(index)) return rows;
  if (!rows.some((row) => Array.isArray(row) && index >= 0 && index < row.length)) {
    return rows;
  }
  return rows.map((row) => (Array.isArray(row)
    ? row.filter((_, position) => position !== index)
    : row));
}

/**
 * Move one matrix row to another drag position, keeping the same array on a
 * no-op.
 *
 * @param {any[][]} rows
 * @param {number} from
 * @param {number} to
 * @returns {any[][]}
 */
export function moveMatrixRow(rows, from, to) {
  return moveListItem(rows, from, to);
}

/**
 * Move one matrix column to another drag position in every row, keeping the
 * same array on a no-op.
 *
 * @param {any[][]} rows
 * @param {number} from
 * @param {number} to
 * @returns {any[][]}
 */
export function moveMatrixColumn(rows, from, to) {
  if (!Array.isArray(rows) || rows.length === 0) return rows;
  if (!Number.isInteger(from) || !Number.isInteger(to)) return rows;
  const width = Array.isArray(rows[0]) ? rows[0].length : 0;
  if (from < 0 || from >= width) return rows;
  const target = Math.min(Math.max(to, 0), width - 1);
  if (target === from) return rows;
  return rows.map((row) => (Array.isArray(row)
    ? moveListItem(row, from, target)
    : row));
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
