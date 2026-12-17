import test from "node:test";
import assert from "node:assert/strict";
import { sheetDropPosition, sheetMoveIndex } from "../common/SheetOrder.js";

test("sheetDropPosition splits a tab at its midpoint", () => {
  assert.equal(sheetDropPosition(109, 100, 20), "before");
  assert.equal(sheetDropPosition(110, 100, 20), "after");
  assert.equal(sheetDropPosition(111, 100, 20), "after");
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
