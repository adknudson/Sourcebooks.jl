import test from "node:test";
import assert from "node:assert/strict";
import {
  buildLineMap,
  collectLineMap,
  createScrollFeedbackGuard,
  lineForPreviewOffset,
  offsetForSourceLine,
} from "../common/MarkdownScrollSync.js";

test("line map interpolates between neighboring preview blocks", () => {
  const map = buildLineMap([
    { line: 1, top: 0, height: 30 },
    { line: 10, top: 100, height: 50 },
  ]);
  assert.equal(lineForPreviewOffset(map, 0), 1);
  assert.equal(lineForPreviewOffset(map, 50), 5.5);
  assert.equal(lineForPreviewOffset(map, 100), 10);
  assert.equal(offsetForSourceLine(map, 1), 0);
  assert.equal(offsetForSourceLine(map, 5.5), 50);
  assert.equal(offsetForSourceLine(map, 10), 100);
});

test("multi-line code blocks interpolate source lines across their height", () => {
  const map = buildLineMap([
    { line: 1, top: 0, height: 20 },
    { line: 5, endLine: 9, top: 40, height: 120 },
    { line: 12, top: 200, height: 20 },
  ]);
  assert.equal(lineForPreviewOffset(map, 40), 5);
  assert.equal(lineForPreviewOffset(map, 100), 7);
  assert.equal(lineForPreviewOffset(map, 160), 9);
  assert.equal(offsetForSourceLine(map, 7), 100);
  assert.equal(offsetForSourceLine(map, 9), 160);
});

test("hidden and collapsed blocks do not create anchors", () => {
  const map = buildLineMap([
    { line: 1, top: 0, height: 20 },
    { line: 4, top: 20, height: 0 },
    { line: 8, top: 40, height: 20, hidden: true },
    { line: 12, top: 60, height: 20 },
  ]);
  assert.equal(map.byOffset.length, 2);
  assert.equal(lineForPreviewOffset(map, 30), 1 + (30 / 60) * 11);
  assert.equal(offsetForSourceLine(map, 6.5), 30);
});

test("line lookup works for DOM elements relative to the scroll container", () => {
  const root = {
    querySelectorAll() {
      return [
        fakeElement("1", "1", 10, 20),
        fakeElement("4", "6", 40, 80),
        {
          hidden: true,
          getAttribute: () => "8",
          getClientRects: () => [{}],
          getBoundingClientRect: () => ({ top: 100, height: 20 }),
        },
      ];
    },
  };
  const container = {
    scrollTop: 5,
    getBoundingClientRect: () => ({ top: 10 }),
  };
  const map = collectLineMap(root, container);
  assert.equal(map.byOffset[0].top, 5);
  assert.equal(lineForPreviewOffset(map, 5), 1);
  assert.equal(lineForPreviewOffset(map, 35), 4);
  assert.equal(lineForPreviewOffset(map, 75), 5);
  assert.equal(offsetForSourceLine(map, 4), 35);
});

function fakeElement(line, endLine, top, height) {
  return {
    hidden: false,
    getAttribute(name) {
      if (name === "data-line") return line;
      if (name === "data-line-end") return endLine;
      return null;
    },
    getClientRects: () => [{}],
    getBoundingClientRect: () => ({ top, height }),
  };
}

test("feedback guard suppresses only the programmatic target for its window", () => {
  const guard = createScrollFeedbackGuard(150);
  guard.suppress("preview", 1000);
  assert.equal(guard.isSuppressed("preview", 1050), true);
  assert.equal(guard.isSuppressed("editor", 1050), false);
  assert.equal(guard.isSuppressed("preview", 1200), false);
  assert.equal(guard.isSuppressed("preview", 1201), false);

  guard.suppress("editor", 2000);
  guard.clear("editor");
  assert.equal(guard.isSuppressed("editor", 2010), false);
});
