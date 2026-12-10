import test from "node:test";
import assert from "node:assert/strict";
import { sourceHash } from "../common/SourceHash.js";
import { mergeSession } from "../common/Session.js";

test("sourceHash matches the server for ASCII and UTF-8 text", () => {
  assert.equal(sourceHash(""), "cbf29ce484222325");
  assert.equal(sourceHash("weight = 1"), "0c7c01f0c91231e5");
  assert.equal(sourceHash("α + 1"), "ff7678103e961836");
  assert.equal(sourceHash('x = "é"'), "2fc94a6446486c68");
});

test("mergeSession patches one cell and keeps the others by identity", () => {
  const kept = { id: "b", code: "keep = 1", status: "ok", output: { body: "1" } };
  const changed = { id: "a", code: "x = 1", status: "ok", output: { body: "1" } };
  const current = { id: "s", cells: { a: changed, b: kept }, stats: { cells_evaluated: 1 } };

  const merged = mergeSession(current, {
    id: "s",
    stats: { cells_evaluated: 2 },
    cells: { a: { output: { body: "2" }, source_hash: sourceHash("x = 1") } },
  });

  assert.equal(merged.cells.b, kept);
  assert.equal(merged.cells.a.code, "x = 1");
  assert.equal(merged.cells.a.output.body, "2");
  assert.equal(merged.stats.cells_evaluated, 2);
});

test("mergeSession keeps the old output when the source hash is stale", () => {
  const cell = { id: "a", code: "x = 1", status: "ok", output: { body: "1" }, runtime_ns: 5 };
  const current = { id: "s", cells: { a: cell } };

  const merged = mergeSession(
    current,
    {
      id: "s",
      cells: {
        a: {
          code: "x = 1",
          status: "error",
          error: { type: "Error" },
          output: null,
          runtime_ns: 9,
          source_hash: sourceHash("x = 1"),
        },
      },
    },
    { drafts: { a: "x = 2" } },
  );

  assert.equal(merged.cells.a.status, "error");
  assert.deepEqual(merged.cells.a.output, { body: "1" });
  assert.equal(merged.cells.a.error, cell.error);
  assert.equal(merged.cells.a.runtime_ns, 5);
});

test("mergeSession accepts the output when the source hash matches", () => {
  const cell = { id: "a", code: "x = 1", status: "ok", output: { body: "1" } };
  const current = { id: "s", cells: { a: cell } };

  const merged = mergeSession(
    current,
    {
      id: "s",
      cells: {
        a: { output: { body: "2" }, source_hash: sourceHash("x = 2") },
      },
    },
    { drafts: { a: "x = 2" } },
  );

  assert.equal(merged.cells.a.output.body, "2");
});
