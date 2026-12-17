import test from "node:test";
import assert from "node:assert/strict";
import { dropSide } from "../common/Drag.js";
import { sheetMoveIndex } from "../common/SheetOrder.js";

test("dropSide splits an item at its midpoint", () => {
  assert.equal(dropSide(109, 100, 20), "before");
  assert.equal(dropSide(110, 100, 20), "after");
  assert.equal(dropSide(111, 100, 20), "after");
});

test("sheetMoveIndex accounts for removing the dragged sheet", () => {
  const sheets = ["a", "b", "c", "d"];
  assert.equal(sheetMoveIndex(sheets, "a", "c", "before"), 2);
  assert.equal(sheetMoveIndex(sheets, "a", "c", "after"), 3);
  assert.equal(sheetMoveIndex(sheets, "d", "b", "before"), 2);
  assert.equal(sheetMoveIndex(sheets, "d", "b", "after"), 3);
  assert.equal(sheetMoveIndex(sheets, "a", "b", "before"), null);
  assert.equal(sheetMoveIndex(sheets, "b", "a", "after"), null);
  assert.equal(sheetMoveIndex(sheets, "a", "a", "before"), null);
});
