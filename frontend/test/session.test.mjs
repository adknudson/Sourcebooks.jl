import test from "node:test";
import assert from "node:assert/strict";
import { sourceHash } from "../common/SourceHash.js";
import { mergeSession, cellResult } from "../common/Session.js";
import { registerHooks } from "node:module";

test("sourceHash matches the server for ASCII and UTF-8 text", () => {
  assert.equal(sourceHash(""), "cbf29ce484222325");
  assert.equal(sourceHash("weight = 1"), "0c7c01f0c91231e5");
  assert.equal(sourceHash("α + 1"), "ff7678103e961836");
  assert.equal(sourceHash('x = "é"'), "2fc94a6446486c68");
});

test("mergeSession patches one cell and keeps the others by identity", () => {
  const kept = { id: "b", code: "keep = 1", status: "ok", output: { body: "1" } };
  const changed = { id: "a", code: "x = 1", status: "ok", output: { body: "1" } };
  const current = { id: "s", cells: { a: changed, b: kept }, stats: { cells_evaluated: 1 } };

  const merged = mergeSession(current, {
    id: "s",
    stats: { cells_evaluated: 2 },
    cells: { a: { output: { body: "2" }, source_hash: sourceHash("x = 1") } },
  });

  assert.equal(merged.cells.b, kept);
  assert.equal(merged.cells.a.code, "x = 1");
  assert.equal(merged.cells.a.output.body, "2");
  assert.equal(merged.stats.cells_evaluated, 2);
});

test("a stale result stays hidden until the draft matches the evaluated code", () => {
  const cell = { id: "a", code: "x = 1", status: "ok", output: { body: "1" }, runtime_ns: 5 };
  const current = { id: "s", cells: { a: cell } };

  const merged = mergeSession(
    current,
    {
      id: "s",
      cells: {
        a: {
          code: "x = 1",
          status: "error",
          error: { type: "Error" },
          output: null,
          runtime_ns: 9,
          source_hash: sourceHash("x = 1"),
        },
      },
    },
  );

  assert.equal(merged.cells.a.status, "error");
  assert.equal(cellResult(cell, "x = 2", cell), cell);
  assert.equal(cellResult(merged.cells.a, "x = 2", cell), cell);
  assert.equal(cellResult(merged.cells.a, "x = 2"), null);
  assert.equal(cellResult(merged.cells.a, "x = 1").error.type, "Error");
});

test("mergeSession accepts the output when the source hash matches", () => {
  const cell = { id: "a", code: "x = 1", status: "ok", output: { body: "1" } };
  const current = { id: "s", cells: { a: cell } };

  const merged = mergeSession(
    current,
    {
      id: "s",
      cells: {
        a: { output: { body: "2" }, source_hash: sourceHash("x = 2") },
      },
    },
  );

  assert.equal(cellResult(merged.cells.a, "x = 2").output.body, "2");
});

test("the connection applies only contiguous patches and ignores late frames", async (t) => {
  const codec = `export default {
    createCodec: () => ({ addExtPacker() {}, addExtUnpacker() {} }),
    encode: (value) => new TextEncoder().encode(JSON.stringify(value)),
    decode: (bytes) => JSON.parse(new TextDecoder().decode(bytes)),
  };`;
  const hooks = registerHooks({
    resolve(specifier, context, nextResolve) {
      return nextResolve(specifier === "msgpack-lite" ? `data:text/javascript,${encodeURIComponent(codec)}` : specifier, context);
    },
  });
  t.after(() => hooks.deregister());
  const { createSessionConnection } = await import("../common/Connection.js");
  const { pack, unpack } = await import("../msgpack.js");
  const sockets = [];
  const reconnect = Promise.withResolvers();
  class FakeSocket {
    static OPEN = 1;
    readyState = FakeSocket.OPEN;
    sent = [];
    constructor(url) {
      this.url = url;
      sockets.push(this);
      if (sockets.length === 2) reconnect.resolve(this);
    }
    send(bytes) { this.sent.push(unpack(bytes)); }
    close() { this.onclose?.(); }
    receive(message) { this.onmessage({ data: Uint8Array.from(pack(message)).buffer }); }
  }

  t.mock.property(globalThis, "WebSocket", FakeSocket);
  globalThis.location = { protocol: "http:", host: "localhost" };
  t.after(() => { delete globalThis.location; });

  const applied = [];
  const layouts = [];
  const conn = createSessionConnection({
    sessionId: "s",
    onSession: (_, frame) => applied.push(frame.seq),
    onLayout: (...args) => layouts.push(args),
    onSessionClosed: () => {},
    onConnectionChange: () => {},
    onError: assert.fail,
  });
  t.after(() => conn.close());
  const flush = () => new Promise((resolve) => setImmediate(resolve));
  const frame = (seq, kind = "value", fields = {}) => ({
    seq, kind, type: "session", version: 1, session: { id: "s" }, ...fields,
  });

  const first = sockets[0];
  first.receive(frame(3, "structural"));
  first.receive(frame(5));
  first.receive(frame(6));
  await flush();
  assert.deepEqual(applied, [3]);
  assert.deepEqual(first.sent.map(({ type }) => type), ["subscribe"]);

  first.receive(frame(6, "structural", { request_id: first.sent[0].request_id }));
  first.receive(frame(4, "structural"));
  first.receive(frame(5));
  const action = conn.send("update_cell");
  first.receive(frame(5, "value", { type: "ack", request_id: first.sent[1].request_id }));
  assert.equal((await action).seq, 5);
  assert.deepEqual(applied, [3, 6]);

  first.receive(frame(9));
  await flush();
  first.receive(frame(8, "structural", { request_id: first.sent[2].request_id }));
  await flush();
  assert.deepEqual(applied, [3, 6, 8]);
  assert.equal(first.sent[3].type, "subscribe");

  first.close();
  const second = await reconnect.promise;
  assert.equal(new URL(second.url).searchParams.get("since_seq"), "8");
  second.receive({ type: "session_synced", seq: 8, version: 1, layout: "{}", layout_version: 2 });
  await flush();
  assert.deepEqual(layouts, [["{}", 2]]);
});
