import test from "node:test";
import assert from "node:assert/strict";
import { operatorCompletionText, unicodeScript } from "../common/JuliaCompletion.js";

test("superscript and subscript runs convert", () => {
  assert.equal(unicodeScript("\\^2"), "²");
  assert.equal(unicodeScript("\\^23"), "²³");
  assert.equal(unicodeScript("\\^x"), "ˣ");
  assert.equal(unicodeScript("\\_12"), "₁₂");
  assert.equal(unicodeScript("\\_a"), "ₐ");
});

test("script conversion declines other text", () => {
  assert.equal(unicodeScript("\\^"), null);
  assert.equal(unicodeScript("\\alpha"), null);
  assert.equal(unicodeScript("^2"), null);
  assert.equal(unicodeScript("\\^?"), null);
  assert.equal(unicodeScript("\\^2?"), "²");
});

test("operator labels add the symbol prefix", () => {
  assert.equal(operatorCompletionText("+"), ":+");
  assert.equal(operatorCompletionText("≤"), ":≤");
  assert.equal(operatorCompletionText(":"), ":(:)");
});
