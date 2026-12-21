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

function integerRangeError(text, range) {
  if (!range) return null;
  const value = BigInt(text);
  const hasMin = range.min !== undefined && range.min !== null;
  const hasMax = range.max !== undefined && range.max !== null;
  const below = hasMin && value < BigInt(range.min);
  const above = hasMax && value > BigInt(range.max);
  if (!below && !above) return null;
  if (hasMin && hasMax) {
    return `Enter an integer from ${range.min} to ${range.max}.`;
  }
  if (hasMin) {
    return `Enter an integer from ${range.min} or larger.`;
  }
  return `Enter an integer up to ${range.max}.`;
}

/**
 * Validate one edit field and convert it to the wire value sent to the server.
 *
 * A range limits an integer field to the inclusive bounds.
 *
 * @param {string} kind
 * @param {any} input
 * @param {{ min?: string | null, max?: string | null } | null} [range]
 * @returns {{ ok: boolean, value: any, error: string | null }}
 */
export function parseScalar(kind, input, range = null) {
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
    const rangeError = integerRangeError(text, range);
    if (rangeError) return { ok: false, value: null, error: rangeError };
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
  return { ok: false, value: null, error: "Unsupported editor field." };
}

/**
 * Find the neighboring field an arrow key should focus in a visual editor grid.
 *
 * Left and right only leave a field when the caret is at the matching edge.
 * Vectors have one column, so those keys never move between entries.
 *
 * @param {{
 *   rows: number,
 *   columns: number,
 *   row: number,
 *   column: number,
 *   key: string,
 *   atStart?: boolean,
 *   atEnd?: boolean,
 * }} position
 * @returns {{ row: number, column: number } | null}
 */
export function arrowNavigationTarget({
  rows,
  columns,
  row,
  column,
  key,
  atStart = false,
  atEnd = false,
}) {
  if (![rows, columns, row, column].every(Number.isInteger)) return null;
  if (row < 0 || row >= rows || column < 0 || column >= columns) return null;
  let nextRow = row;
  let nextColumn = column;
  if (key === "ArrowUp") {
    nextRow -= 1;
  } else if (key === "ArrowDown") {
    nextRow += 1;
  } else if (key === "ArrowLeft" && columns > 1 && atStart) {
    nextColumn -= 1;
  } else if (key === "ArrowRight" && columns > 1 && atEnd) {
    nextColumn += 1;
  } else {
    return null;
  }
  if (nextRow < 0 || nextRow >= rows) return null;
  if (nextColumn < 0 || nextColumn >= columns) return null;
  return { row: nextRow, column: nextColumn };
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
 * Describe the "Edit Value" button state for one catalog entry.
 *
 * Return null when the entry has no visual editor kind.
 *
 * @param {{ name?: string, visual_editor?: any, editable?: boolean,
 *   edit_reason?: string | null }} entry
 * @returns {{ disabled: boolean, title: string, reason: string | null } | null}
 */
export function visualEditState(entry) {
  if (!entry?.visual_editor) return null;
  if (entry.editable) {
    return {
      disabled: false,
      title: `Edit ${entry.name ?? ""}`.trim(),
      reason: null,
    };
  }
  const reason = typeof entry.edit_reason === "string" && entry.edit_reason
    ? entry.edit_reason
    : "Visual editing is not available.";
  return { disabled: true, title: reason, reason };
}

/**
 * Validate dictionary rows and flag duplicate keys on every affected row.
 *
 * A range limits integer keys or values to the inclusive bounds.
 *
 * @param {string} keyKind
 * @param {string} valueKind
 * @param {{ key: any, value: any }[]} rows
 * @param {{ min?: string | null, max?: string | null } | null} [keyRange]
 * @param {{ min?: string | null, max?: string | null } | null} [valueRange]
 * @returns {{ ok: boolean, value: any[][], keyErrors: Array<string | null>,
 *   valueErrors: Array<string | null>, duplicateRows: Set<number> }}
 */
export function parseDictRows(keyKind, valueKind, rows, keyRange = null, valueRange = null) {
  const keyErrors = rows.map(() => null);
  const valueErrors = rows.map(() => null);
  const duplicateRows = new Set();
  const seen = new Map();
  const value = [];
  rows.forEach((row, index) => {
    const key = parseScalar(keyKind, row.key, keyRange);
    const item = parseScalar(valueKind, row.value, valueRange);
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
