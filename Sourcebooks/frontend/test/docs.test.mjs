import test from "node:test";
import assert from "node:assert/strict";
import { docsQuery, nameAtCursor } from "../common/JuliaNames.js";

function at(text, marker) {
  const position = text.indexOf(marker);
  assert.notEqual(position, -1, `marker ${JSON.stringify(marker)} is missing`);
  return nameAtCursor(text, position);
}

test("a cursor inside a name returns the whole name", () => {
  assert.equal(at("left_sum = weighted_sum(left, weight)", "ight"), "weighted_sum");
});

test("a cursor at the end of a name returns that name", () => {
  const text = "weight = 0.5";
  assert.equal(nameAtCursor(text, "weight".length), "weight");
});

test("a cursor on a macro name keeps the at sign", () => {
  assert.equal(at("result = @time compute()", "time"), "@time");
});

test("a dotted name stays whole from either side of the dot", () => {
  assert.equal(at("Base.sum(xs)", "Base"), "Base.sum");
  assert.equal(at("Base.sum(xs)", "sum"), "Base.sum");
});

test("a name with a bang keeps the bang", () => {
  const text = "push!(list, 1)";
  assert.equal(nameAtCursor(text, "push!".length), "push!");
});

test("a cursor between tokens returns null", () => {
  assert.equal(at("x + 1", "+"), null);
});

test("a cursor on an operator returns null", () => {
  assert.equal(at("x == y", "=="), null);
});

test("a number is not a name", () => {
  assert.equal(at("x = 12345", "123"), null);
});

test("a line that starts with a question mark is a docs query", () => {
  assert.equal(at("? weighted_sum", "weighted_sum"), "weighted_sum");
  assert.equal(nameAtCursor("?", 1), null);
});

test("an empty text or an invalid position returns null", () => {
  assert.equal(nameAtCursor("", 0), null);
  assert.equal(nameAtCursor("sum", -5), "sum");
  assert.equal(nameAtCursor("sum", 99), "sum");
  assert.equal(nameAtCursor(null, 0), null);
});

test("the question mark rule follows the line under the cursor", () => {
  const text = "x = 1\n? sum\ny = 2";
  const position = text.indexOf("sum");
  assert.equal(nameAtCursor(text, position), "sum");
});

test("a doc link label becomes a binding query", () => {
  assert.equal(docsQuery("Base.isdone(itr)"), "Base.isdone");
  assert.equal(docsQuery("map"), "map");
  assert.equal(docsQuery("Vector{T}"), "Vector");
  assert.equal(docsQuery("  "), "");
});
