import { strict as assert } from "node:assert";
import { once } from "node:events";
import { createServer } from "node:net";
import { createInterface } from "node:readline";
import test from "node:test";

import { connectToDriver } from "../../dist/headless/connection.js";
import { MAX_MESSAGE_BYTES } from "../../dist/rpc_channel.js";

const options = { timeoutMs: 2_000 };

/** Connect to a stand-in for the driver. `onRequest` gets each message and the socket to answer on. */
async function open(t, onRequest) {
  const server = createServer((socket) => {
    socket.on("error", () => {});
    createInterface({ input: socket }).on("line", (line) => onRequest(JSON.parse(line), socket));
    t.after(() => socket.destroy());
  }).listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => server.close());
  let closed = 0;
  const connection = await connectToDriver({
    port: server.address().port,
    token: "secret",
    tail: () => "last words",
    onClose: () => (closed += 1),
  });
  t.after(() => connection.close());
  return { ...connection, closed: () => closed };
}

const answer = (socket, message) => socket.write(`${JSON.stringify(message)}\n`);

test("calls share one connection and carry the token", async (t) => {
  const seen = [];
  const { channel } = await open(t, (message, socket) => {
    seen.push(message);
    const reply = () => answer(socket, { id: message.id, result: message.method });
    if (message.method === "slow") setTimeout(reply, 30);
    else reply();
  });
  const calls = [channel.request("slow", {}, options), channel.request("fast", {}, options)];
  assert.deepEqual(await Promise.all(calls), ["slow", "fast"]);
  assert.ok(seen.every((message) => message.token === "secret"));
});

test("a character that is split over two chunks stays whole", async (t) => {
  const text = "\u00e9t\u00e9 \u65e5\u672c \u{1f3ae}";
  const { channel } = await open(t, async ({ id }, socket) => {
    for (const byte of Buffer.from(`${JSON.stringify({ id, result: text })}\n`)) {
      socket.write(Buffer.from([byte]));
      await new Promise((resolve) => setImmediate(resolve));
    }
  });
  assert.equal(await channel.request("read", {}, options), text);
});

test("when Godot ends, the error shows what it printed last", async (t) => {
  const { channel, closed } = await open(t, (_message, socket) => socket.destroy());
  await assert.rejects(channel.request("x", {}, options), {
    symbol: "headless.crashed",
    sent: true,
    hint: /last words$/,
  });
  assert.equal(closed(), 1);
});

test("closing the connection on purpose is not a crash", async (t) => {
  const { channel, close } = await open(t, () => {});
  const call = channel.request("x", {}, options);
  close();
  await assert.rejects(call, { symbol: "headless.stopped" });
});

test("an answer that is too large ends the call instead of the memory", async (t) => {
  const { channel } = await open(t, (_message, socket) => {
    socket.write(Buffer.alloc(MAX_MESSAGE_BYTES + 1, "a"));
  });
  await assert.rejects(channel.request("x", {}, options), {
    symbol: "transport.payload_too_large",
  });
});
