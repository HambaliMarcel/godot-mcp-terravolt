import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { connect } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { after, test } from "node:test";
import { fileURLToPath } from "node:url";

import { godotBinary, killTree, openProject } from "../lib/project.mjs";

const addon = new URL("../../packages/godot-mcp-addon/", import.meta.url);
const driver = fileURLToPath(new URL("headless/headless_driver.gd", addon));

/** A headless Godot that is spoken to line by line, to send what the helper never would. */
async function startDriver(folder) {
  const token = randomBytes(16).toString("hex");
  const child = spawn(godotBinary(), ["--headless", "--path", folder, "--script", driver], {
    stdio: ["ignore", "ignore", "pipe"],
    env: { ...process.env, TERRAVOLT_HEADLESS_TOKEN: token },
  });
  const ended = once(child, "exit");
  const port = await new Promise((done, fail) => {
    child.once("exit", (code) => fail(new Error(`Godot ended with code ${code}`)));
    createInterface({ input: child.stderr }).on("line", (line) => {
      const found = /^TERRAVOLT_HEADLESS_PORT=(\d+)/.exec(line);
      if (found) done(Number(found[1]));
    });
  });

  const open = async () => {
    const socket = connect(port, "127.0.0.1");
    socket.on("error", () => {});
    await once(socket, "connect");
    const replies = [];
    let arrived = () => {};
    createInterface({ input: socket }).on("line", (line) => {
      replies.push(JSON.parse(line));
      arrived();
    });
    let nextId = 1;
    const connection = {
      socket,
      replies,
      closed: once(socket, "close"),
      line: (text) => socket.write(`${text}\n`),
      send: (message) => connection.line(JSON.stringify({ jsonrpc: "2.0", token, ...message })),
      async reply(id) {
        for (;;) {
          const found = replies.find((reply) => reply.id === id);
          if (found) return found;
          await new Promise((done) => (arrived = done));
        }
      },
      call(method, params) {
        const id = nextId++;
        connection.send({ id, method, params });
        return connection.reply(id);
      },
    };
    return connection;
  };

  const client = await open();
  return {
    client,
    open,
    async stop() {
      client.socket.destroy();
      const timer = setTimeout(() => killTree(child), 8_000);
      await ended;
      clearTimeout(timer);
    },
  };
}

const project = await openProject();
// Godot waits for its first client, so the one of the helper has to show up to leave again.
await project("ping");
const godot = await startDriver(project.folder);
const { client } = godot;
after(async () => {
  await godot.stop();
  await project.close();
});

const symbol = (reply) => reply.error?.data.app_code;

test("answers a ping and says which Godot and project it serves", async () => {
  assert.deepEqual((await client.call("ping")).result, { pong: true });
  const { result } = await client.call("server.info");
  assert.equal(result.addon_version, "0.2.0");
  assert.equal(result.mode, "headless");
  assert.match(result.godot_version, /^4\./);
  assert.equal(join(result.project_path, "."), join(project.folder, "."));
  assert.match(result.catalog_sha256, /^[0-9a-f]{64}$/);
  assert.ok(result.log_path.endsWith("mcp_log.txt"));
});

test("says what is wrong with a request that it can't run", async () => {
  const unknown = await client.call("nope.nothing");
  assert.equal(unknown.error.code, -32601);
  assert.equal(symbol(unknown), "protocol.method_not_found");
  const invalid = await client.call("node.get", { path: 1, extra: true });
  assert.equal(invalid.error.code, -32602);
  assert.match(invalid.error.data.hint, /path/);
  assert.equal(symbol(await client.call("node.get", {})), "protocol.invalid_params");
  assert.equal(symbol(await client.call("editor.run_undo")), "editor.not_available");

  client.send({ id: "old", jsonrpc: "1.0", method: "ping" });
  assert.equal((await client.reply("old")).error.code, -32600);
  client.send({ id: "list", method: "ping", params: [1] });
  assert.equal((await client.reply("list")).error.code, -32600);
});

test("answers no notification", async () => {
  const before = client.replies.length;
  client.send({ method: "ping" });
  await client.call("ping");
  assert.equal(client.replies.length, before + 1);
});

test("keeps a log of the failed calls that can be filtered", async () => {
  await client.call("scene.open", { path: "nope.tscn" });
  const { entries } = (await client.call("log.tail", { lines: 1 })).result;
  assert.equal(entries.length, 1);
  assert.equal(entries[0].level, "warn");
  assert.equal(entries[0].event, "call_failed");
  assert.equal(entries[0].method, "scene.open");
  assert.equal(entries[0].error.data.app_code, "scene.path_not_found");
  assert.deepEqual((await client.call("log.tail", { level: "error" })).result.entries, []);
  assert.equal(symbol(await client.call("log.tail", { lines: 0 })), "protocol.invalid_params");
});

test("cuts off who sends no token, a wrong one or no JSON, and goes on serving", async () => {
  for (const line of ['{"id":1,"method":"ping"}', '{"id":1,"token":"wrong"}', "not json"]) {
    const stranger = await godot.open();
    stranger.line(line);
    await stranger.closed;
    assert.deepEqual(stranger.replies, []);
  }
  assert.deepEqual((await client.call("ping")).result, { pong: true });
});

test("a cancelled slow call ends without an answer", async () => {
  assert.equal((await client.call("runtime.start_headless")).result.running, true);
  const sequence = [{ action: "jump", hold_ms: 30_000 }];
  client.send({ id: "slow", method: "runtime.simulate_sequence", params: { sequence } });
  client.send({ method: "dispatch.cancel", params: { target_id: "slow" } });
  let cancelled;
  const deadline = Date.now() + 10_000;
  while (!cancelled && Date.now() < deadline) {
    const { entries } = (await client.call("log.tail", { level: "warn" })).result;
    cancelled = entries.find((entry) => entry.method === "runtime.simulate_sequence");
  }
  assert.equal(cancelled?.error.data.app_code, "dispatch.cancelled");
  assert.equal(
    client.replies.some((reply) => reply.id === "slow"),
    false,
  );
  assert.deepEqual((await client.call("runtime.stop")).result, { stopped: true });
});

test("asks for a restart after a new class_name, and knows the class after it", async () => {
  await client.call("scene.open", { path: "actors/player.tscn" });
  const content = "class_name Enemy\nextends Node2D\n";
  const written = await client.call("script.write", { path: "enemy.gd", content });
  assert.equal(written.result.path, "res://enemy.gd");

  const refused = await client.call("node.add", { type: "Enemy" });
  assert.equal(symbol(refused), "headless.restart_needed");
  assert.deepEqual(refused.error.data.context, { scene: "res://actors/player.tscn" });
  assert.doesNotMatch(project.read("actors/player.tscn"), /Enemy/);

  const next = await startDriver(project.folder);
  try {
    const added = await next.client.call("node.add", { type: "Enemy", scene_path: "main.tscn" });
    assert.equal(added.result.path, "Enemy");
  } finally {
    await next.stop();
  }
});
