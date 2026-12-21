import test from "node:test";
import assert from "node:assert/strict";
import {
  markdownFileUrl,
  resolveMarkdownImage,
  resolveMarkdownTarget,
} from "../common/MarkdownPreview.js";

test("relative Markdown links resolve from the file directory", () => {
  assert.deepEqual(resolveMarkdownTarget("docs/notes/guide.md", "../README.md#start"), {
    kind: "project",
    path: "docs/README.md",
  });
  assert.deepEqual(resolveMarkdownTarget("README.md", "./src/sheet1.jl"), {
    kind: "project",
    path: "src/sheet1.jl",
  });
  assert.deepEqual(resolveMarkdownTarget("docs/guide.md", "my%20notes.md"), {
    kind: "project",
    path: "docs/my notes.md",
  });
});

test("rooted Markdown links resolve from the project root", () => {
  assert.deepEqual(resolveMarkdownTarget("docs/guide.md", "/README.md"), {
    kind: "project",
    path: "README.md",
  });
  assert.deepEqual(resolveMarkdownTarget("docs/guide.md", "/src/../README.md"), {
    kind: "project",
    path: "README.md",
  });
  assert.deepEqual(resolveMarkdownTarget("README.md", "/../secret.md"), { kind: "invalid" });
  assert.deepEqual(resolveMarkdownTarget("README.md", "../secret.md"), { kind: "invalid" });
  assert.deepEqual(resolveMarkdownTarget("README.md", "C:\\secret.md"), { kind: "invalid" });
});

test("external, anchor, and unsafe Markdown links are classified", () => {
  assert.deepEqual(resolveMarkdownTarget("README.md", "https://example.com/docs"), {
    kind: "external",
    href: "https://example.com/docs",
  });
  assert.deepEqual(resolveMarkdownTarget("README.md", "mailto:user@example.com"), {
    kind: "external",
    href: "mailto:user@example.com",
  });
  assert.deepEqual(resolveMarkdownTarget("README.md", "#details"), {
    kind: "anchor",
    href: "#details",
  });
  assert.deepEqual(resolveMarkdownTarget("README.md", "javascript:alert(1)"), { kind: "invalid" });
  assert.deepEqual(resolveMarkdownTarget("README.md", "/"), { kind: "invalid" });
});

test("Markdown image sources resolve to project images or external URLs", () => {
  assert.deepEqual(resolveMarkdownImage("docs/guide.md", "../images/plot.png"), {
    kind: "project",
    path: "images/plot.png",
  });
  assert.deepEqual(resolveMarkdownImage("docs/guide.md", "https://example.com/plot.png"), {
    kind: "external",
    src: "https://example.com/plot.png",
  });
  assert.deepEqual(resolveMarkdownImage("README.md", "data:image/png;base64,AAAA"), {
    kind: "external",
    src: "data:image/png;base64,AAAA",
  });
  assert.deepEqual(resolveMarkdownImage("README.md", "../../outside.png"), { kind: "invalid" });
});

test("project image URLs encode the session and path", () => {
  assert.equal(
    markdownFileUrl("sess-1", "images/plot 1.png"),
    "/api/sessions/sess-1/file?path=images%2Fplot%201.png",
  );
});
