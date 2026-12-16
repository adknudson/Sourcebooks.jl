import test from "node:test";
import assert from "node:assert/strict";
import { ansiToHtml, colorHex } from "../common/Ansi.js";

const ESC = "\u001b";

test("plain text is escaped", () => {
  assert.equal(ansiToHtml("a < b & c > d"), "a &lt; b &amp; c &gt; d");
});

test("an SGR code wraps the text in a color span", () => {
  assert.equal(
    ansiToHtml(`${ESC}[31mred${ESC}[0m plain`),
    '<span style="color:#cd0000">red</span> plain',
  );
});

test("combined codes set weight and color", () => {
  assert.equal(
    ansiToHtml(`${ESC}[1;32mgreen${ESC}[0m`),
    '<span style="color:#00cd00;font-weight:700">green</span>',
  );
});

test("256-color and truecolor codes resolve", () => {
  assert.equal(ansiToHtml(`${ESC}[38;5;196mx${ESC}[0m`), '<span style="color:#ff0000">x</span>');
  assert.equal(ansiToHtml(`${ESC}[38;2;1;2;3mx${ESC}[0m`), '<span style="color:#010203">x</span>');
  assert.equal(colorHex(232), "#080808");
  assert.equal(colorHex(255), "#eeeeee");
});

test("a reset clears the style for later text", () => {
  assert.equal(
    ansiToHtml(`${ESC}[35mone${ESC}[0mtwo`),
    '<span style="color:#cd00cd">one</span>two',
  );
});

test("non-SGR control sequences are dropped", () => {
  assert.equal(ansiToHtml(`${ESC}[K${ESC}[?25ldone`), "done");
});

test("text after an escape keeps its style across a split", () => {
  assert.equal(
    ansiToHtml(`${ESC}[4munder${ESC}[24m normal`),
    '<span style="text-decoration:underline">under</span> normal',
  );
});

test("a terminal carriage-return line keeps its text", () => {
  assert.equal(ansiToHtml(`\rprogress 1`), "progress 1");
});
