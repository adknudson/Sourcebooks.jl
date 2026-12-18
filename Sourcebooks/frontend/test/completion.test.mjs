import test from "node:test";
import assert from "node:assert/strict";
import {
  operatorCompletionText,
  unicodeCompletionOptions,
  unicodeCompletionQuery,
  unicodeScript,
  unicodeTabCompletion,
} from "../common/JuliaCompletion.js";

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

test("unicode tab completion finds a trailing query", () => {
  assert.deepEqual(unicodeCompletionQuery("x = \\al", 7), {
    from: 4,
    to: 7,
    text: "\\al",
  });
  assert.equal(unicodeCompletionQuery("alpha", 5), null);
});

test("unicode tab completion prefers exact matches and includes scripts", () => {
  const symbols = {
    latex: { "\\alpha": "α", "\\aleph": "ℵ", "\\in": "∈", "\\infty": "∞" },
    emoji: { "\\:smile:": "😄" },
  };
  const alpha = unicodeTabCompletion("\\al", 3, symbols);
  assert.deepEqual(alpha.options.map((option) => option.apply), ["α", "ℵ"]);
  const exact = unicodeCompletionOptions("\\in", symbols);
  assert.equal(exact[0].apply, "∈");
  assert.equal(unicodeCompletionOptions("\\:smile:", symbols)[0].apply, "😄");
  assert.deepEqual(unicodeCompletionOptions("\\^2", symbols), [
    { label: "\\^2", apply: "²", detail: "²" },
  ]);
  assert.deepEqual(unicodeCompletionOptions("\\missing", symbols), []);
  const inline = unicodeTabCompletion("name = \"\\al\"", 11, symbols);
  assert.equal(inline.from, 8);
  assert.equal(inline.options[0].apply, "α");
});
