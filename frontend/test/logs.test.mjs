import test from "node:test";
import assert from "node:assert/strict";
import { formatLogTime, hasLogAlert, logSummary } from "../common/Logs.js";

test("formatLogTime uses seconds with more detail under one second", () => {
  assert.equal(formatLogTime(0.0123), "0.012s");
  assert.equal(formatLogTime(1.234), "1.23s");
  assert.equal(formatLogTime(Number.NaN), "");
});

test("a warning or error highlights the strip", () => {
  assert.equal(hasLogAlert([{ level: "info" }]), false);
  assert.equal(hasLogAlert([{ level: "info" }, { level: "warn" }]), true);
  assert.equal(hasLogAlert([{ level: "error" }]), true);
  assert.equal(hasLogAlert(undefined), false);
});

test("the summary prefers the last warning or error", () => {
  const logs = [
    { level: "info", message: "start" },
    { level: "warn", message: "careful" },
    { level: "info", message: "done" },
  ];
  assert.equal(logSummary(logs), "careful");
  assert.equal(logSummary([{ level: "info", message: "done" }]), "done");
  assert.equal(logSummary([]), "");
});

test("a long summary is truncated", () => {
  assert.equal(logSummary([{ level: "info", message: "x".repeat(200) }]).length, 121);
});
