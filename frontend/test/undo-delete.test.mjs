import test from "node:test";
import assert from "node:assert/strict";
import {
  UNDO_DELETE_MS,
  captureDeletedCell,
  undoDeletePayload,
} from "../common/UndoDelete.js";

const session = {
  cells: {
    "cell-a": {
      id: "cell-a",
      code: "saved = 1",
      sheet: "summary.jl",
      layer: "summary",
      folded: true,
      disabled: false,
      metadata: { width: "half", title: "Saved" },
    },
  },
  sheets: [
    { name: "summary.jl", display_order: ["other", "cell-a"] },
  ],
};

test("captureDeletedCell keeps the old sheet, position, and display state", () => {
  const entry = captureDeletedCell(session, "cell-a");
  assert.equal(entry.id, "cell-a");
  assert.equal(entry.sheet, "summary.jl");
  assert.equal(entry.index, 2);
  assert.equal(entry.code, "saved = 1");
  assert.equal(entry.layer, "summary");
  assert.equal(entry.folded, true);
  assert.equal(entry.disabled, false);
  assert.deepEqual(entry.metadata, { width: "half", title: "Saved" });
});

test("captureDeletedCell restores the local draft and copies metadata", () => {
  const entry = captureDeletedCell(session, "cell-a", { "cell-a": "draft = 2" });
  assert.equal(entry.code, "draft = 2");
  entry.metadata.width = "wide";
  assert.equal(session.cells["cell-a"].metadata.width, "half");
});

test("undoDeletePayload asks add_cell for the same cell id", () => {
  const payload = undoDeletePayload(captureDeletedCell(session, "cell-a"));
  assert.deepEqual(payload, {
    cell_id: "cell-a",
    sheet: "summary.jl",
    code: "saved = 1",
    layer: "summary",
    folded: true,
    disabled: false,
    metadata: { width: "half", title: "Saved" },
    index: 2,
  });
});

test("a cell outside the display order restores without an index", () => {
  const orphan = {
    cells: { x: { id: "x", code: "x = 1", sheet: "gone.jl" } },
    sheets: [],
  };
  assert.equal(captureDeletedCell(orphan, "x").index, null);
  assert.equal("index" in undoDeletePayload(captureDeletedCell(orphan, "x")), false);
});

test("the notice lasts eight seconds for one cell", () => {
  assert.equal(UNDO_DELETE_MS, 8000);
});
