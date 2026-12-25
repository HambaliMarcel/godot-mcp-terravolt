import { strict as assert } from "node:assert";
import { once } from "node:events";
import { createServer } from "node:net";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { WebSocketServer } from "ws";

import { EditorLink } from "../../dist/editor/link.js";

const HELLO = {
  jsonrpc: "2.0",
  method: "server.hello",
  params: { project_path: "/game/", catalog_sha256: "abc" },
};

const TIMING = {
  acceptMs: 1_000,
  retryMs: 50,
  reloadMs: 2_000,
  reloadRetryMs: 20,
  heartbeatMs: 60_000,
};

const options = { timeoutMs: 2_000 };

async function freePort() {
  const server = createServer().listen(0, "127.0.0.1");
  await once(server, "listening");
  const { port } = server.address();
  server.close();
  await once(server, "close");
  return port;
}

/** A stand-in for the editor. `onConnection` decides what it does. */
async function editor(t, onConnection, port = 0) {
  const server = new WebSocketServer({ host: "127.0.0.1", port });
  server.on("connection", onConnection);
  await once(server, "listening");
  t.after(() => {
    for (const socket of server.clients) socket.terminate();
    server.close();
  });
  return server;
}

function connect(t, port, { timing = {}, token = "secret", log = () => {} } = {}) {
  const cfg = { godotHost: "127.0.0.1", godotPort: port, token };
  const link = new EditorLink(cfg, log, { ...TIMING, ...timing });
  t.after(() => link.stop());
  link.start();
  return link;
}

/** Greets, and answers every call with the name of its method. */
function answers(socket) {
  socket.send(JSON.stringify(HELLO));
  socket.on("message", (data) => {
    const { id, method } = JSON.parse(data);
    if (id !== undefined) socket.send(JSON.stringify({ jsonrpc: "2.0", id, result: method }));
  });
}

test("a call waits until the editor has said hello", async (t) => {
  const server = await editor(t, async (socket) => {
    await delay(50);
    answers(socket);
  });
  const link = connect(t, server.address().port);
  assert.equal(await link.request("ping", {}, options), "ping");
  assert.deepEqual(await link.status(), { info: HELLO.params });
});

test("the token goes along with the address and never into the log", async (t) => {
  const logged = [];
  let url;
  const server = await editor(t, (socket, request) => {
    url = request.url;
    answers(socket);
  });
  const link = connect(t, server.address().port, { log: (...entry) => logged.push(entry) });
  await link.request("ping", {}, options);
  assert.equal(url, "/?token=secret");
  assert.ok(logged.length > 0);
  assert.doesNotMatch(JSON.stringify([logged, link.url]), /secret/);
});

test("without an editor a call fails at once", async (t) => {
  const link = connect(t, await freePort());
  const call = { symbol: "transport.not_connected", sent: false };
  await assert.rejects(link.request("ping", {}, options), call);
  const startedAt = Date.now();
  for (let n = 0; n < 20; n += 1) await assert.rejects(link.request("ping", {}, options), call);
  assert.ok(Date.now() - startedAt < 200);
});

test("an editor that opens later is found", async (t) => {
  const port = await freePort();
  const link = connect(t, port);
  await assert.rejects(link.request("ping", {}, options));
  await editor(t, answers, port);
  while ("problem" in (await link.status())) await delay(10);
  assert.equal(await link.request("ping", {}, options), "ping");
});

test("a refusal says why", async (t) => {
  for (const [code, symbol] of [
    [4401, "transport.unauthorized"],
    [1008, "transport.peer_busy"],
  ]) {
    const server = await editor(t, (socket) => socket.close(code, "no"));
    const link = connect(t, server.address().port);
    await assert.rejects(link.request("ping", {}, options), { symbol, sent: false });
    const { problem } = await link.status();
    assert.equal(problem.symbol, symbol);
    link.stop();
  }
});

test("a program that never says hello is not an editor that is closed", async (t) => {
  const server = await editor(t, () => {});
  const link = connect(t, server.address().port, { timing: { acceptMs: 50 } });
  await assert.rejects(link.request("ping", {}, options), { symbol: "transport.no_answer" });
});

test("calls wait for an editor that reloads the addon", async (t) => {
  let connections = 0;
  const server = await editor(t, (socket) => {
    connections += 1;
    if (connections === 2) return socket.close(1011, "still loading");
    answers(socket);
    if (connections === 1) setTimeout(() => socket.close(1001, "reloading"), 30);
  });
  const link = connect(t, server.address().port);
  assert.equal(await link.request("first", {}, options), "first");
  await delay(60);
  assert.equal(await link.request("second", {}, options), "second");
  assert.equal(connections, 3);
});

test("a connection that breaks during a call says that the call was sent", async (t) => {
  const server = await editor(t, (socket) => {
    socket.send(JSON.stringify(HELLO));
    socket.on("message", () => socket.terminate());
  });
  const link = connect(t, server.address().port);
  await assert.rejects(link.request("node.delete", {}, options), {
    symbol: "transport.connection_lost",
    sent: true,
  });
});

test("an editor that vanished is noticed, but one that is busy keeps its calls", async (t) => {
  let connections = 0;
  const server = await editor(t, (socket) => {
    connections += 1;
    answers(socket);
    // Nothing is read any more, so pings and calls stay without an answer.
    if (connections === 1) socket._socket.pause();
  });
  const link = connect(t, server.address().port, { timing: { heartbeatMs: 30 } });
  await link.status();
  const busy = link.request("slow", {}, { timeoutMs: 300 });
  await assert.rejects(busy, { symbol: "dispatch.timeout" });
  assert.equal(connections, 1);
  while (connections < 2) await delay(10);
  assert.equal(await link.request("ping", {}, options), "ping");
});
