import test from "node:test";
import assert from "node:assert/strict";
import { dropSlotForY } from "../common/CellDrop.js";

const cells = [
  { top: 100, height: 100 },
  { top: 220, height: 100 },
];

test("a point above the first cell inserts at the start", () => {
  assert.equal(dropSlotForY(cells, 20), 0);
});

test("each cell uses its midpoint to choose before or after", () => {
  assert.equal(dropSlotForY(cells, 140), 0);
  assert.equal(dropSlotForY(cells, 160), 1);
  assert.equal(dropSlotForY(cells, 260), 1);
  assert.equal(dropSlotForY(cells, 280), 2);
});

test("a point in the gap between cells inserts between them", () => {
  assert.equal(dropSlotForY(cells, 205), 1);
});

test("a point below the last cell inserts at the end", () => {
  assert.equal(dropSlotForY(cells, 900), 2);
  assert.equal(dropSlotForY([], 900), 0);
});
