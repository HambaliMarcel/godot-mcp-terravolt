import { strict as assert } from "node:assert";
import { getEventListeners } from "node:events";
import test from "node:test";

import { LinkError } from "../../dist/errors.js";
import { MAX_MESSAGE_BYTES, RpcChannel } from "../../dist/rpc_channel.js";

function open(common) {
  const sent = [];
  const channel = new RpcChannel((text) => sent.push(JSON.parse(text)), common);
  return { channel, sent };
}

const options = { timeoutMs: 1_000 };

test("an answer settles the request it belongs to", async () => {
  const { channel, sent } = open({ token: "secret" });
  const a = channel.request("a", { n: 1 }, options);
  const b = channel.request("b", {}, options);
  assert.deepEqual(sent[0], {
    jsonrpc: "2.0",
    id: 1,
    method: "a",
    params: { n: 1 },
    token: "secret",
  });
  assert.equal(channel.busy, true);
  channel.receive({ id: 99, result: "for nobody" });
  channel.receive({ id: 2, result: "b" });
  channel.receive({ id: 1, result: "a" });
  assert.deepEqual(await Promise.all([a, b]), ["a", "b"]);
  assert.equal(channel.busy, false);
});

test("an error keeps its symbol, hint and context", async () => {
  const { channel } = open();
  const call = channel.request("scene.open", {}, options);
  channel.receive({
    id: 1,
    error: {
      code: -32000,
      message: "scene.path_not_found",
      data: { app_code: "scene.path_not_found", hint: "Look with scene_list.", context: { n: 1 } },
    },
  });
  await assert.rejects(call, {
    symbol: "scene.path_not_found",
    hint: "Look with scene_list.",
    context: { n: 1 },
  });
});

test("no answer in time is an error, and Godot is told to stop", async () => {
  const { channel, sent } = open();
  await assert.rejects(channel.request("slow", {}, { timeoutMs: 10 }), {
    symbol: "dispatch.timeout",
    sent: true,
  });
  assert.equal(sent[1].method, "dispatch.cancel");
  assert.deepEqual(sent[1].params, { target_id: 1 });
  assert.equal(sent[1].id, undefined);
});

test("a cancelled call ends at once, and Godot is told to stop", async () => {
  const { channel, sent } = open();
  const controller = new AbortController();
  const { signal } = controller;
  const call = channel.request("slow", {}, { ...options, signal });
  controller.abort(new Error("cancelled"));
  await assert.rejects(call, /cancelled/);
  assert.equal(sent[1].method, "dispatch.cancel");
  await assert.rejects(channel.request("late", {}, { ...options, signal }), /cancelled/);
  assert.equal(sent.length, 2, "a call that is cancelled before it starts is not sent");
});

test("a finished call leaves no listener on the signal", async () => {
  const { channel } = open();
  const { signal } = new AbortController();
  const call = channel.request("a", {}, { ...options, signal });
  channel.receive({ id: 1, result: null });
  assert.equal(await call, null);
  assert.equal(getEventListeners(signal, "abort").length, 0);
});

test("a message that is too large is not sent", async () => {
  const { channel, sent } = open();
  const text = "x".repeat(MAX_MESSAGE_BYTES);
  await assert.rejects(channel.request("script.write", { text }, options), {
    symbol: "transport.payload_too_large",
    sent: false,
  });
  assert.equal(sent.length, 0);
  assert.equal(channel.busy, false);
});

test("everything that waits fails when the link is gone", async () => {
  const { channel } = open();
  const calls = [channel.request("a", {}, options), channel.request("b", {}, options)];
  const lost = new LinkError("transport.connection_lost", true);
  channel.fail(lost);
  for (const call of calls) await assert.rejects(call, lost);
});
