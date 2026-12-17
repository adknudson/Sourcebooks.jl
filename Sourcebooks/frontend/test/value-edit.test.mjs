import test from "node:test";
import assert from "node:assert/strict";
import {
  addMatrixColumn,
  addMatrixRow,
  moveListItem,
  moveMatrixColumn,
  moveMatrixRow,
  parseDictRows,
  parseMatrixRows,
  parseScalar,
  parseVectorRows,
  removeMatrixColumn,
  removeMatrixRow,
  scalarAffixes,
  scalarText,
} from "../common/ValueEdit.js";

test("scalarText formats each scalar kind", () => {
  assert.equal(scalarText("integer", 3), "3");
  assert.equal(scalarText("integer", "9223372036854775807"), "9223372036854775807");
  assert.equal(scalarText("float", 1.5), "1.5");
  assert.equal(scalarText("bool", true), true);
  assert.equal(scalarText("string", "alpha"), "alpha");
  assert.equal(scalarText("symbol", "left"), "left");
  assert.equal(scalarText("char", "a"), "a");
});

test("scalarAffixes mark strings, chars, and symbols", () => {
  assert.deepEqual(scalarAffixes("string"), { prefix: "\"", suffix: "\"" });
  assert.deepEqual(scalarAffixes("char"), { prefix: "'", suffix: "'" });
  assert.deepEqual(scalarAffixes("symbol"), { prefix: ":", suffix: "" });
  assert.deepEqual(scalarAffixes("integer"), { prefix: "", suffix: "" });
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
  assert.deepEqual(parseScalar("symbol", " left "), { ok: true, value: "left", error: null });
  assert.deepEqual(parseScalar("char", "z"), { ok: true, value: "z", error: null });
  assert.deepEqual(parseScalar("char", "\\n"), { ok: true, value: "\n", error: null });
  assert.deepEqual(parseScalar("char", "\\x41"), { ok: true, value: "A", error: null });
  assert.deepEqual(parseScalar("char", "\\u0041"), { ok: true, value: "A", error: null });
  assert.deepEqual(parseScalar("char", "\\'"), { ok: true, value: "'", error: null });
});

test("parseScalar rejects invalid values", () => {
  assert.equal(parseScalar("integer", "1.5").ok, false);
  assert.equal(parseScalar("integer", "abc").ok, false);
  assert.equal(parseScalar("float", "").ok, false);
  assert.equal(parseScalar("float", "Infinity").ok, false);
  assert.equal(parseScalar("float", "nope").ok, false);
  assert.equal(parseScalar("bool", "maybe").ok, false);
  assert.equal(parseScalar("symbol", "two words").ok, false);
  assert.equal(parseScalar("char", "ab").ok, false);
  assert.equal(parseScalar("char", "\\q").ok, false);
  assert.equal(parseScalar("char", "\\n\\t").ok, false);
  assert.equal(parseScalar("char", "\\u12").ok, false);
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

test("moveListItem reorders items by drag position", () => {
  assert.deepEqual(moveListItem(["a", "b", "c"], 0, 2), ["b", "c", "a"]);
  assert.deepEqual(moveListItem(["a", "b", "c"], 2, 0), ["c", "a", "b"]);
  assert.deepEqual(moveListItem(["a", "b", "c"], 1, 1), ["a", "b", "c"]);
  assert.deepEqual(moveListItem(["a", "b"], 0, 9), ["b", "a"]);
  assert.deepEqual(moveListItem(["a", "b"], -1, 1), ["a", "b"]);
});

test("parseDictRows validates keys, values, and duplicate keys", () => {
  const valid = parseDictRows("symbol", "integer", [
    { key: "a", value: "2" },
    { key: "b", value: "3" },
  ]);
  assert.equal(valid.ok, true);
  assert.deepEqual(valid.value, [["a", "2"], ["b", "3"]]);
  assert.equal(valid.duplicateRows.size, 0);

  const duplicate = parseDictRows("symbol", "integer", [
    { key: "a", value: "1" },
    { key: "b", value: "2" },
    { key: " a ", value: "3" },
  ]);
  assert.equal(duplicate.ok, false);
  assert.deepEqual([...duplicate.duplicateRows].sort(), [0, 2]);
  assert.equal(duplicate.keyErrors[0], null);

  const invalid = parseDictRows("symbol", "integer", [
    { key: "", value: "1" },
    { key: "b", value: "bad" },
  ]);
  assert.equal(invalid.ok, false);
  assert.notEqual(invalid.keyErrors[0], null);
  assert.match(invalid.valueErrors[1], /integer/i);
});
