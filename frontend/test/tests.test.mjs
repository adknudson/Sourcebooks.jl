import test from "node:test";
import assert from "node:assert/strict";
import { testCells, testItemName, testStatusMeta } from "../common/Tests.js";

test("a test item cell reports its title", () => {
  assert.equal(testItemName('@testitem "weight math" begin\n    @test true\nend'), "weight math");
});

test("leading whitespace still finds the macro", () => {
  assert.equal(testItemName('  @testitem "spaced" begin\nend'), "spaced");
});

test("a normal cell is not a test", () => {
  assert.equal(testItemName("x = 1"), null);
  assert.equal(testItemName("@testset \"x\" begin\nend"), null);
});

test("test cells are listed by sheet and name", () => {
  const cells = {
    a: { code: '@testitem "second" begin\nend', sheet: "summary.jl" },
    b: { code: "x = 1", sheet: "inputs.jl" },
    c: { code: '@testitem "first" begin\nend', sheet: "calculations.jl" },
  };
  assert.deepEqual(testCells(cells), [
    { cellId: "c", name: "first", sheet: "calculations.jl" },
    { cellId: "a", name: "second", sheet: "summary.jl" },
  ]);
});

test("an empty cell map lists no tests", () => {
  assert.deepEqual(testCells({}), []);
  assert.deepEqual(testCells(null), []);
});

test("each status maps to one badge", () => {
  assert.equal(testStatusMeta("pass").mark, "✓");
  assert.equal(testStatusMeta("fail").mark, "✗");
  assert.equal(testStatusMeta("error").mark, "!");
  assert.equal(testStatusMeta("broken").mark, "–");
  assert.equal(testStatusMeta("stale").mark, "…");
  assert.equal(testStatusMeta("nonsense").tone, "idle");
});
