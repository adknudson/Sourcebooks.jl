import test from "node:test";
import assert from "node:assert/strict";
import {
  juliaCompletionSource,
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

function completionContext(code, explicit = false) {
  return {
    explicit,
    pos: code.length,
    aborted: false,
    state: {
      doc: { toString: () => code },
      sliceDoc: (from, to) => code.slice(from, to),
    },
    matchBefore: () => null,
  };
}

test("automatic completion does not open after a quote", async () => {
  let calls = 0;
  const source = juliaCompletionSource(async () => {
    calls += 1;
    return { start: 0, stop: 1, items: [{ label: "x", kind: "variable" }] };
  }, async () => null);

  for (const code of ["\"", "\"\"\"", "'", "'''"]) {
    assert.equal(await source(completionContext(code)), null);
  }
  assert.equal(calls, 0);
});

test("explicit completion still works after a quote", async () => {
  let calls = 0;
  const source = juliaCompletionSource(async () => {
    calls += 1;
    return {
      start: 1,
      stop: 1,
      items: [{ label: "data.csv", insert: "data.csv", kind: "path" }],
    };
  }, async () => null);

  const result = await source(completionContext("\"", true));
  assert.equal(calls, 1);
  assert.equal(result.from, 1);
  assert.equal(result.options[0].label, "data.csv");
});
