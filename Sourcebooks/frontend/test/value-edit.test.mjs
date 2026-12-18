import test from "node:test";
import assert from "node:assert/strict";
import {
  addMatrixColumn,
  addMatrixRow,
  arrowNavigationTarget,
  moveListItem,
  moveMatrixColumn,
  moveMatrixRow,
  parseDictRows,
  parseMatrixRows,
  parseScalar,
  parseVectorRows,
  removeMatrixColumn,
  removeMatrixRow,
  scalarText,
  visualEditState,
} from "../common/ValueEdit.js";

test("scalarText formats each scalar kind", () => {
  assert.equal(scalarText("integer", 3), "3");
  assert.equal(scalarText("integer", "9223372036854775807"), "9223372036854775807");
  assert.equal(scalarText("float", 1.5), "1.5");
  assert.equal(scalarText("bool", true), true);
  assert.equal(scalarText("string", "alpha"), "alpha");
});

test("parseScalar accepts valid values for each kind", () => {
  assert.deepEqual(parseScalar("integer", " -12 "), { ok: true, value: "-12", error: null });
  assert.deepEqual(parseScalar("integer", "18446744073709551615"), {
    ok: true,
    value: "18446744073709551615",
    error: null,
  });
  assert.deepEqual(parseScalar("float", "2.5"), { ok: true, value: "2.5", error: null });
  assert.deepEqual(parseScalar("float", "2"), { ok: true, value: "2", error: null });
  assert.deepEqual(parseScalar("float", "1e100"), { ok: true, value: "1e100", error: null });
  assert.deepEqual(parseScalar("float", "Inf"), { ok: true, value: "Inf", error: null });
  assert.deepEqual(parseScalar("float", "NaN"), { ok: true, value: "NaN", error: null });
  assert.deepEqual(parseScalar("float", "Inf16"), { ok: true, value: "Inf16", error: null });
  assert.deepEqual(parseScalar("float", "Inf32"), { ok: true, value: "Inf32", error: null });
  assert.deepEqual(parseScalar("float", "-Inf64"), { ok: true, value: "-Inf64", error: null });
  assert.deepEqual(parseScalar("float", "NaN16"), { ok: true, value: "NaN16", error: null });
  assert.deepEqual(parseScalar("float", "NaN32"), { ok: true, value: "NaN32", error: null });
  assert.deepEqual(parseScalar("float", "NaN64"), { ok: true, value: "NaN64", error: null });
  assert.deepEqual(parseScalar("bool", true), { ok: true, value: true, error: null });
  assert.deepEqual(parseScalar("string", " a b "), { ok: true, value: " a b ", error: null });
});

test("parseScalar rejects invalid values", () => {
  assert.equal(parseScalar("integer", "1.5").ok, false);
  assert.equal(parseScalar("integer", "abc").ok, false);
  assert.equal(parseScalar("float", "").ok, false);
  assert.equal(parseScalar("float", "Infinity").ok, false);
  assert.equal(parseScalar("float", "nope").ok, false);
  assert.equal(parseScalar("bool", "maybe").ok, false);
  assert.equal(parseScalar("symbol", "left").ok, false);
  assert.equal(parseScalar("char", "z").ok, false);
  assert.equal(parseScalar("nothing", "nothing").ok, false);
  assert.equal(parseScalar("missing", "missing").ok, false);
  assert.equal(parseScalar("unknown", "x").ok, false);
});

test("parseVectorRows validates elements", () => {
  const valid = parseVectorRows("integer", ["1", " 2", "-3"]);
  assert.equal(valid.ok, true);
  assert.deepEqual(valid.value, ["1", "2", "-3"]);
  assert.deepEqual(valid.errors, [null, null, null]);

  const invalid = parseVectorRows("float", ["1.5", "nope"]);
  assert.equal(invalid.ok, false);
  assert.deepEqual(invalid.value, ["1.5"]);
  assert.equal(invalid.errors[0], null);
  assert.match(invalid.errors[1], /number/i);
});

test("parseMatrixRows validates rectangular rows and cells", () => {
  const valid = parseMatrixRows("integer", [["1", " 2"], ["-3", "4"]]);
  assert.equal(valid.ok, true);
  assert.deepEqual(valid.value, [["1", "2"], ["-3", "4"]]);
  assert.deepEqual(valid.errors, [[null, null], [null, null]]);
  assert.equal(valid.error, null);

  const empty = parseMatrixRows("float", []);
  assert.equal(empty.ok, true);
  assert.deepEqual(empty.value, []);
  assert.equal(empty.error, null);

  const invalid = parseMatrixRows("float", [["1.5", "nope"], ["2", "3"]]);
  assert.equal(invalid.ok, false);
  assert.match(invalid.errors[0][1], /number/i);
  assert.equal(invalid.errors[1][0], null);

  const ragged = parseMatrixRows("integer", [["1", "2"], ["3"]]);
  assert.equal(ragged.ok, false);
  assert.match(ragged.error, /same length/i);

  const missingRow = parseMatrixRows("integer", [["1"], "2"]);
  assert.equal(missingRow.ok, false);
  assert.match(missingRow.error, /list/i);
});

test("matrix row and column helpers keep the grid rectangular", () => {
  const rows = [["1", "2"], ["3", "4"]];
  assert.deepEqual(addMatrixRow(rows, "x"), [["1", "2"], ["3", "4"], ["x", "x"]]);
  assert.deepEqual(addMatrixRow([], 2, "x"), [["x", "x"]]);
  assert.deepEqual(removeMatrixRow(rows, 0), [["3", "4"]]);
  assert.equal(removeMatrixRow(rows, 9), rows);

  assert.deepEqual(addMatrixColumn(rows, "x"), [["1", "2", "x"], ["3", "4", "x"]]);
  assert.deepEqual(removeMatrixColumn(rows, 1), [["1"], ["3"]]);
  assert.equal(removeMatrixColumn(rows, 9), rows);
  assert.equal(addMatrixColumn([], "x").length, 0);
});

test("moveMatrixRow and moveMatrixColumn reorder the grid", () => {
  const rows = [["1", "2", "3"], ["4", "5", "6"]];
  assert.deepEqual(moveMatrixRow(rows, 0, 1), [["4", "5", "6"], ["1", "2", "3"]]);
  assert.equal(moveMatrixRow(rows, 1, 1), rows);
  assert.equal(moveMatrixRow(rows, -1, 1), rows);

  assert.deepEqual(moveMatrixColumn(rows, 0, 2), [
    ["2", "3", "1"],
    ["5", "6", "4"],
  ]);
  assert.deepEqual(moveMatrixColumn(rows, 2, 0), [
    ["3", "1", "2"],
    ["6", "4", "5"],
  ]);
  assert.equal(moveMatrixColumn(rows, 1, 1), rows);
  assert.equal(moveMatrixColumn(rows, 9, 0), rows);
  assert.equal(moveMatrixColumn([], 0, 1).length, 0);
});

test("arrowNavigationTarget moves vertically inside a one-column vector", () => {
  const base = { rows: 3, columns: 1, row: 1, column: 0 };
  assert.deepEqual(arrowNavigationTarget({ ...base, key: "ArrowUp" }),
    { row: 0, column: 0 });
  assert.deepEqual(arrowNavigationTarget({ ...base, key: "ArrowDown" }),
    { row: 2, column: 0 });
  assert.equal(arrowNavigationTarget({
    ...base, row: 0, key: "ArrowUp",
  }), null);
  assert.equal(arrowNavigationTarget({
    ...base, row: 2, key: "ArrowDown",
  }), null);
  assert.equal(arrowNavigationTarget({
    ...base, key: "ArrowLeft", atStart: true, atEnd: true,
  }), null);
  assert.equal(arrowNavigationTarget({
    ...base, key: "ArrowRight", atStart: true, atEnd: true,
  }), null);
});

test("arrowNavigationTarget moves across dictionary and matrix columns at caret edges", () => {
  const dict = { rows: 2, columns: 2, row: 0, column: 1 };
  assert.deepEqual(arrowNavigationTarget({
    ...dict, key: "ArrowLeft", atStart: true, atEnd: false,
  }), { row: 0, column: 0 });
  assert.equal(arrowNavigationTarget({
    ...dict, key: "ArrowLeft", atStart: false, atEnd: false,
  }), null);
  assert.deepEqual(arrowNavigationTarget({
    ...dict, row: 0, column: 0, key: "ArrowRight", atStart: false, atEnd: true,
  }), { row: 0, column: 1 });
  assert.equal(arrowNavigationTarget({
    ...dict, row: 1, column: 1, key: "ArrowRight", atStart: true, atEnd: true,
  }), null);
  assert.deepEqual(arrowNavigationTarget({
    ...dict, row: 1, column: 0, key: "ArrowUp",
  }), { row: 0, column: 0 });

  const matrix = { rows: 2, columns: 3, row: 1, column: 0 };
  assert.deepEqual(arrowNavigationTarget({
    ...matrix, key: "ArrowRight", atEnd: true,
  }), { row: 1, column: 1 });
  assert.equal(arrowNavigationTarget({
    ...matrix, key: "ArrowRight", atEnd: false,
  }), null);
  assert.equal(arrowNavigationTarget({
    ...matrix, key: "ArrowLeft", atStart: true,
  }), null);
  assert.deepEqual(arrowNavigationTarget({
    ...matrix, row: 0, column: 2, key: "ArrowDown",
  }), { row: 1, column: 2 });
  assert.equal(arrowNavigationTarget({
    ...matrix, row: 1, column: 2, key: "ArrowDown",
  }), null);
});

test("arrowNavigationTarget rejects invalid grid positions", () => {
  const base = { rows: 2, columns: 2, row: 0, column: 0, key: "ArrowDown" };
  assert.equal(arrowNavigationTarget({ ...base, row: -1 }), null);
  assert.equal(arrowNavigationTarget({ ...base, column: 2 }), null);
  assert.equal(arrowNavigationTarget({ ...base, rows: 0 }), null);
  assert.equal(arrowNavigationTarget({ ...base, key: "Tab" }), null);
});

test("moveListItem reorders items by drag position", () => {
  assert.deepEqual(moveListItem(["a", "b", "c"], 0, 2), ["b", "c", "a"]);
  assert.deepEqual(moveListItem(["a", "b", "c"], 2, 0), ["c", "a", "b"]);
  assert.deepEqual(moveListItem(["a", "b", "c"], 1, 1), ["a", "b", "c"]);
  assert.deepEqual(moveListItem(["a", "b"], 0, 9), ["b", "a"]);
  assert.deepEqual(moveListItem(["a", "b"], -1, 1), ["a", "b"]);
});

test("parseScalar checks integer ranges", () => {
  const int8 = { min: "-128", max: "127" };
  const uint8 = { min: "0", max: "255" };
  assert.deepEqual(parseScalar("integer", "-128", int8), {
    ok: true,
    value: "-128",
    error: null,
  });
  assert.deepEqual(parseScalar("integer", "127", int8), {
    ok: true,
    value: "127",
    error: null,
  });
  const above = parseScalar("integer", "128", int8);
  assert.equal(above.ok, false);
  assert.match(above.error, /from -128 to 127/i);
  const negative = parseScalar("integer", "-1", uint8);
  assert.equal(negative.ok, false);
  assert.match(negative.error, /from 0 to 255/i);
  assert.equal(parseScalar("integer", "256", uint8).ok, false);
  assert.equal(parseScalar("integer", "1", null).ok, true);
});

test("visualEditState explains disabled visual editing", () => {
  assert.equal(visualEditState({ name: "x", editable: true }), null);
  assert.deepEqual(visualEditState({
    name: "values",
    visual_editor: { kind: "vector" },
    editable: true,
    edit_reason: null,
  }), {
    disabled: false,
    title: "Edit values",
    reason: null,
  });
  const reason = "Dictionary values of type Symbol cannot be edited visually yet.";
  assert.deepEqual(visualEditState({
    name: "settings",
    visual_editor: { kind: "dict" },
    editable: false,
    edit_reason: reason,
  }), {
    disabled: true,
    title: reason,
    reason,
  });
  const fallback = visualEditState({
    name: "settings",
    visual_editor: { kind: "dict" },
    editable: false,
  });
  assert.equal(fallback.disabled, true);
  assert.equal(fallback.title, "Visual editing is not available.");
  assert.equal(fallback.reason, "Visual editing is not available.");
});

test("parseDictRows validates keys, values, and duplicate keys", () => {
  const valid = parseDictRows("string", "integer", [
    { key: "a", value: "2" },
    { key: "b", value: "3" },
  ]);
  assert.equal(valid.ok, true);
  assert.deepEqual(valid.value, [["a", "2"], ["b", "3"]]);
  assert.equal(valid.duplicateRows.size, 0);

  const duplicate = parseDictRows("string", "integer", [
    { key: "a", value: "1" },
    { key: "b", value: "2" },
    { key: "a", value: "3" },
  ]);
  assert.equal(duplicate.ok, false);
  assert.deepEqual([...duplicate.duplicateRows].sort(), [0, 2]);
  assert.equal(duplicate.keyErrors[0], null);

  const invalid = parseDictRows("string", "integer", [
    { key: "", value: "1" },
    { key: "b", value: "bad" },
  ]);
  assert.equal(invalid.ok, false);
  assert.equal(invalid.keyErrors[0], null);
  assert.match(invalid.valueErrors[1], /integer/i);

  const ranged = parseDictRows("integer", "integer", [
    { key: "1", value: "300" },
    { key: "256", value: "2" },
  ], { min: "0", max: "255" }, { min: "-128", max: "127" });
  assert.equal(ranged.ok, false);
  assert.equal(ranged.keyErrors[0], null);
  assert.match(ranged.valueErrors[0], /-128 to 127/);
  assert.match(ranged.keyErrors[1], /0 to 255/);
  assert.equal(ranged.valueErrors[1], null);
});
