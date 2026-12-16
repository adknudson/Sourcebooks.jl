import test from "node:test";
import assert from "node:assert/strict";
import {
  createDiagnosticsScheduler,
  normalizeDiagnostics,
} from "../common/Diagnostics.js";

function fakeTimers() {
  let nextId = 1;
  const timers = new Map();
  return {
    setTimer(callback, ms) {
      const id = nextId++;
      timers.set(id, { callback, ms });
      return id;
    },
    clearTimer(id) {
      timers.delete(id);
    },
    get size() {
      return timers.size;
    },
    get delay() {
      return [...timers.values()][0]?.ms;
    },
    runNext() {
      const [id, timer] = timers.entries().next().value;
      timers.delete(id);
      return timer.callback();
    },
  };
}

test("normalizeDiagnostics clamps offsets and drops malformed entries", () => {
  const normalized = normalizeDiagnostics([
    { from: -2, to: 99, severity: "warning", message: "careful" },
    { from: 0, to: 1, severity: "bogus", message: 7 },
    { from: "bad", to: 1, message: "drop me" },
  ], 5);

  assert.deepEqual(normalized, [
    { from: 0, to: 5, severity: "warning", message: "careful" },
    { from: 0, to: 1, severity: "error", message: "7" },
  ]);
});

test("rapid edits debounce to one request for the latest code", async () => {
  const timers = fakeTimers();
  const requests = [];
  const pending = [];
  const updates = [];
  const scheduler = createDiagnosticsScheduler({
    request: ({ code }) => {
      requests.push(code);
      return new Promise((resolve) => pending.push(resolve));
    },
    onDiagnostics: (diagnostics) => updates.push(diagnostics),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  scheduler.schedule("x = ");
  scheduler.schedule("x = (");
  scheduler.schedule("α = [1, 2");
  assert.equal(timers.size, 1);
  assert.equal(timers.delay, 250);

  const run = timers.runNext();
  assert.deepEqual(requests, ["α = [1, 2"]);
  pending[0]({
    diagnostics: [{ from: 10, to: 10, severity: "error", message: "Expected `]`" }],
  });
  await run;

  assert.equal(requests.length, 1);
  assert.deepEqual(updates, [[
    { from: 10, to: 10, severity: "error", message: "Expected `]`" },
  ]]);
});

test("a stale response is ignored and a valid cell clears diagnostics", async () => {
  const timers = fakeTimers();
  const requests = [];
  const pending = [];
  const updates = [];
  const scheduler = createDiagnosticsScheduler({
    request: ({ code }) => {
      requests.push(code);
      return new Promise((resolve) => pending.push(resolve));
    },
    onDiagnostics: (diagnostics) => updates.push(diagnostics),
    setTimer: timers.setTimer,
    clearTimer: timers.clearTimer,
  });

  scheduler.schedule("x = (");
  const firstRun = timers.runNext();
  assert.deepEqual(requests, ["x = ("]);

  scheduler.schedule("x = 1");
  pending[0]({
    diagnostics: [{ from: 4, to: 4, severity: "error", message: "Expected `)`" }],
  });
  await firstRun;
  assert.deepEqual(updates, []);

  const secondRun = timers.runNext();
  assert.deepEqual(requests, ["x = (", "x = 1"]);
  pending[1]({ diagnostics: [] });
  await secondRun;
  assert.deepEqual(updates, [[]]);
});
