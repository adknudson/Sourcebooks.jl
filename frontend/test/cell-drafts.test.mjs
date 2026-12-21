import test from "node:test";
import assert from "node:assert/strict";
import { cellSource, pruneCellDrafts } from "../common/CellDrafts.js";

test("cellSource prefers an unsaved draft", () => {
  const cell = { id: "cell-a", code: "x = 1" };
  assert.equal(cellSource(cell), "x = 1");
  assert.equal(cellSource(cell, { "cell-a": "x = 2" }), "x = 2");
  assert.equal(cellSource({ id: "cell-b", code: "y = 1" }, { "cell-a": "x = 2" }), "y = 1");
});

test("pruneCellDrafts keeps drafts through fold state updates", () => {
  const drafts = { "cell-a": "x = 2" };
  const cells = {
    "cell-a": { id: "cell-a", code: "x = 1", folded: true },
    "cell-b": { id: "cell-b", code: "y = 1", folded: false },
  };
  assert.equal(pruneCellDrafts(drafts, cells), drafts);
  assert.equal(cellSource(cells["cell-a"], drafts), "x = 2");
});

test("pruneCellDrafts drops saved and removed drafts", () => {
  const drafts = {
    "saved": "x = 1",
    "pending": "y = 2",
    "removed": "z = 3",
    "draft": "w = 4",
  };
  const cells = {
    "saved": { code: "x = 1" },
    "pending": { code: "y = 1" },
    "draft": { code: "w = 1" },
  };
  const pruned = pruneCellDrafts(drafts, cells, (cellId) => cellId === "pending");
  assert.deepEqual(pruned, { pending: "y = 2", draft: "w = 4" });
});
