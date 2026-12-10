import test from "node:test";
import assert from "node:assert/strict";
import {
  UNDO_DELETE_MS,
  captureDeletedCell,
  createUndoDeleteNotice,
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
    restore_position: { index: 2, previous_cell_id: "other", next_cell_id: null },
  });
});

test("a cell outside the display order restores without an index", () => {
  const orphan = {
    cells: { x: { id: "x", code: "x = 1", sheet: "gone.jl" } },
    sheets: [],
  };
  assert.equal(captureDeletedCell(orphan, "x").index, null);
  assert.equal("restore_position" in undoDeletePayload(captureDeletedCell(orphan, "x")), false);
});

test("the notice lasts eight seconds for one cell", () => {
  assert.equal(UNDO_DELETE_MS, 8000);
});

test("a newer delete gets its own full timeout", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  let notice;
  const undo = createUndoDeleteNotice((next) => { notice = next; });
  t.after(undo.dispose);

  undo.show({ id: "a" });
  t.mock.timers.tick(UNDO_DELETE_MS - 1);
  undo.show({ id: "b" });
  t.mock.timers.tick(UNDO_DELETE_MS - 1);
  assert.equal(notice.cell.id, "b");
  t.mock.timers.tick(1);
  assert.equal(notice, null);
});

test("an older restore cannot clear or replace the latest delete notice", async (t) => {
  let notice;
  const undo = createUndoDeleteNotice((next) => { notice = next; });
  t.after(undo.dispose);

  for (const settle of ["resolve", "reject"]) {
    undo.show({ id: "a" });
    const pending = Promise.withResolvers();
    const restored = undo.restore(() => pending.promise);
    assert.equal(notice.restoring, true);
    let duplicate = false;
    await undo.restore(() => { duplicate = true; });
    assert.equal(duplicate, false);

    undo.show({ id: "b" });
    const latest = notice;
    pending[settle](new Error("Restore failed"));
    assert.equal(await restored, undefined);
    assert.equal(notice, latest);
  }

  const restored = await undo.restore(async (cell) => assert.equal(cell.id, "b"));
  assert.equal(restored.id, "b");
  assert.equal(notice, null);
});

test("a failed restore keeps the current notice and lets the user retry", async (t) => {
  let notice;
  const undo = createUndoDeleteNotice((next) => { notice = next; });
  t.after(undo.dispose);
  undo.show({ id: "a" });
  await undo.restore(async () => { throw new Error("Restore failed"); });
  assert.equal(notice.cell.id, "a");
  assert.equal(notice.restoring, false);
  assert.equal(notice.error, "Restore failed");
  assert.equal((await undo.restore(async () => {})).id, "a");
  assert.equal(notice, null);
});
