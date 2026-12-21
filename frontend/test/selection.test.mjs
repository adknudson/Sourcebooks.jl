import test from "node:test";
import assert from "node:assert/strict";
import {
  canDropSelection,
  parseSelectionKey,
  pruneSelection,
  selectOnClick,
  selectionItems,
  selectionKey,
  selectionMoveInvalid,
  selectionNeedsMove,
} from "../common/Selection.js";

const order = ["folder:reports", "sheet:reports/a.jl", "sheet:reports/b.jl", "sheet:c.jl"];

test("plain click selects one item and sets the anchor", () => {
  const result = selectOnClick(new Set(["sheet:c.jl"]), "sheet:c.jl", order, "sheet:reports/a.jl");
  assert.deepEqual([...result.selected], ["sheet:reports/a.jl"]);
  assert.equal(result.anchor, "sheet:reports/a.jl");
});

test("ctrl-click toggles an item in the selection", () => {
  const added = selectOnClick(new Set(["sheet:c.jl"]), "sheet:c.jl", order, "sheet:reports/a.jl", {
    toggle: true,
  });
  assert.deepEqual([...added.selected], ["sheet:c.jl", "sheet:reports/a.jl"]);
  const removed = selectOnClick(added.selected, added.anchor, order, "sheet:c.jl", {
    toggle: true,
  });
  assert.deepEqual([...removed.selected], ["sheet:reports/a.jl"]);
});

test("shift-click selects the visible range from the anchor", () => {
  const result = selectOnClick(new Set(["sheet:c.jl"]), "sheet:reports/a.jl", order,
    "sheet:c.jl", { range: true });
  assert.deepEqual([...result.selected], [
    "sheet:reports/a.jl",
    "sheet:reports/b.jl",
    "sheet:c.jl",
  ]);
  assert.equal(result.anchor, "sheet:reports/a.jl");
});

test("ctrl-shift-click adds the range to the existing selection", () => {
  const result = selectOnClick(new Set(["folder:reports"]), "sheet:reports/a.jl", order,
    "sheet:reports/b.jl", { range: true, toggle: true });
  assert.deepEqual([...result.selected], [
    "folder:reports",
    "sheet:reports/a.jl",
    "sheet:reports/b.jl",
  ]);
});

test("pruning drops hidden items and keeps unchanged sets by identity", () => {
  const selected = new Set(["sheet:reports/a.jl", "sheet:c.jl"]);
  const allowed = new Set(["sheet:reports/a.jl"]);
  const pruned = pruneSelection(selected, allowed);
  assert.deepEqual([...pruned], ["sheet:reports/a.jl"]);
  assert.equal(pruneSelection(selected, new Set(selected)), selected);
});

test("selection keys split into sheets and folders", () => {
  assert.deepEqual(parseSelectionKey(selectionKey("folder", "reports/2026")), {
    kind: "folder",
    id: "reports/2026",
  });
  assert.deepEqual(selectionItems(new Set([
    "sheet:a/one.jl",
    "folder:a",
    "sheet:two.jl",
  ])), {
    sheets: ["a/one.jl", "two.jl"],
    folders: ["a"],
  });
});

test("folder moves reject the folder itself and its descendants", () => {
  const items = { sheets: [], folders: ["reports"] };
  assert.equal(selectionMoveInvalid(items, "reports"), true);
  assert.equal(selectionMoveInvalid(items, "reports/2026"), true);
  assert.equal(selectionMoveInvalid(items, "archive"), false);
  assert.equal(selectionMoveInvalid(items, ""), false);
});

test("drag drops require a real path change", () => {
  assert.equal(canDropSelection({ sheets: ["a/one.jl"], folders: [] }, "a"), false);
  assert.equal(canDropSelection({ sheets: ["a/one.jl"], folders: [] }, "b"), true);
  assert.equal(canDropSelection({ sheets: [], folders: ["a/b"] }, "a"), false);
  assert.equal(canDropSelection({ sheets: [], folders: ["a/b"] }, "archive"), true);
  assert.equal(canDropSelection({ sheets: [], folders: ["a"] }, "a/child"), false);
  assert.equal(selectionNeedsMove({
    sheets: ["a/one.jl"],
    folders: ["a"],
  }, "c"), true);
});
