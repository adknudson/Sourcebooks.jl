import test from "node:test";
import assert from "node:assert/strict";
import {
  moveListItem,
  parseDictRows,
  parseScalar,
  parseVectorRows,
  scalarText,
} from "../common/ValueEdit.js";

test("scalarText formats each scalar kind", () => {
  assert.equal(scalarText("integer", 3), "3");
  assert.equal(scalarText("float", 1.5), "1.5");
  assert.equal(scalarText("bool", true), true);
  assert.equal(scalarText("string", "alpha"), "alpha");
  assert.equal(scalarText("symbol", "left"), "left");
  assert.equal(scalarText("char", "a"), "a");
  assert.equal(scalarText("nothing", null), "nothing");
  assert.equal(scalarText("missing", null), "missing");
});

test("parseScalar accepts valid values for each kind", () => {
  assert.deepEqual(parseScalar("integer", " -12 "), { ok: true, value: -12, error: null });
  assert.deepEqual(parseScalar("float", "2.5"), { ok: true, value: 2.5, error: null });
  assert.deepEqual(parseScalar("float", "2"), { ok: true, value: 2, error: null });
  assert.deepEqual(parseScalar("bool", true), { ok: true, value: true, error: null });
  assert.deepEqual(parseScalar("string", " a b "), { ok: true, value: " a b ", error: null });
  assert.deepEqual(parseScalar("symbol", " left "), { ok: true, value: "left", error: null });
  assert.deepEqual(parseScalar("char", "z"), { ok: true, value: "z", error: null });
  assert.deepEqual(parseScalar("nothing", "nothing"), { ok: true, value: null, error: null });
  assert.deepEqual(parseScalar("missing", "missing"), { ok: true, value: null, error: null });
});

test("parseScalar rejects invalid values", () => {
  assert.equal(parseScalar("integer", "1.5").ok, false);
  assert.equal(parseScalar("integer", "abc").ok, false);
  assert.equal(parseScalar("float", "").ok, false);
  assert.equal(parseScalar("float", "Infinity").ok, false);
  assert.equal(parseScalar("bool", "maybe").ok, false);
  assert.equal(parseScalar("symbol", "two words").ok, false);
  assert.equal(parseScalar("char", "ab").ok, false);
  assert.equal(parseScalar("nothing", "none").ok, false);
  assert.equal(parseScalar("missing", "nothing").ok, false);
  assert.equal(parseScalar("unknown", "x").ok, false);
});

test("parseVectorRows validates elements", () => {
  const valid = parseVectorRows("integer", ["1", " 2", "-3"]);
  assert.equal(valid.ok, true);
  assert.deepEqual(valid.value, [1, 2, -3]);
  assert.deepEqual(valid.errors, [null, null, null]);

  const invalid = parseVectorRows("float", ["1.5", "nope"]);
  assert.equal(invalid.ok, false);
  assert.deepEqual(invalid.value, [1.5]);
  assert.equal(invalid.errors[0], null);
  assert.match(invalid.errors[1], /number/i);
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
  assert.deepEqual(valid.value, [["a", 2], ["b", 3]]);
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
