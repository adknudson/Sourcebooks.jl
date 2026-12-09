import test from "node:test";
import assert from "node:assert/strict";
import { unicodeScript } from "../common/JuliaCompletion.js";
import { EMOJI_SYMBOLS, LATEX_SYMBOLS } from "../common/JuliaSymbols.js";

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

test("symbol tables include source and emoji entries", () => {
  assert.equal(LATEX_SYMBOLS["\\alpha"], "α");
  assert.equal(LATEX_SYMBOLS["\\^2"], "²");
  assert.equal(LATEX_SYMBOLS["\\ddot"], "̈");
  assert.equal(LATEX_SYMBOLS["\\_<"], "˱");
  assert.equal(EMOJI_SYMBOLS["\\:cat:"], "🐱");
});
