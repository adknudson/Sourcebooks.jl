import test from "node:test";
import assert from "node:assert/strict";
import { leavesCell } from "../common/CellNavigation.js";

const cursor = (head, empty = true) => ({ head, empty });
const doc = (length) => ({ length });

test("ArrowUp on the first line leaves the cell", () => {
  assert.equal(leavesCell(cursor(0), doc(12), -1), true);
});

test("ArrowUp inside the cell stays", () => {
  assert.equal(leavesCell(cursor(5), doc(12), -1), false);
});

test("ArrowDown on the last line leaves the cell", () => {
  assert.equal(leavesCell(cursor(12), doc(12), 1), true);
});

test("ArrowDown inside the cell stays", () => {
  assert.equal(leavesCell(cursor(5), doc(12), 1), false);
});

test("an empty cell leaves in both directions", () => {
  assert.equal(leavesCell(cursor(0), doc(0), -1), true);
  assert.equal(leavesCell(cursor(0), doc(0), 1), true);
});

test("a selection keeps the editor's normal behavior", () => {
  assert.equal(leavesCell(cursor(0, false), doc(12), -1), false);
  assert.equal(leavesCell(cursor(12, false), doc(12), 1), false);
});

test("a multi-line cell only leaves at the outer edges", () => {
  const text = "left = 1\nright = 2";
  assert.equal(leavesCell(cursor(0), doc(text.length), -1), true);
  assert.equal(leavesCell(cursor(8), doc(text.length), -1), false);
  assert.equal(leavesCell(cursor(9), doc(text.length), 1), false);
  assert.equal(leavesCell(cursor(text.length), doc(text.length), 1), true);
});
