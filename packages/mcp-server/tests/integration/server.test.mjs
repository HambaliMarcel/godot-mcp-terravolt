import { strict as assert } from "node:assert";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import test from "node:test";

import { cleanEnv, connectClient, entry } from "../lib/client.mjs";

const run = (args, env = {}) =>
  spawnSync(process.execPath, [entry, ...args], {
    encoding: "utf8",
    env: { ...cleanEnv, ...env },
    timeout: 20_000,
  });

test("--version and --help print to stdout", () => {
  const version = run(["--version"]);
  assert.equal(version.status, 0, version.stderr);
  assert.match(version.stdout, /^terravolt-godot-mcp \d+\.\d+\.\d+\n$/);
  const help = run(["--help"]);
  assert.equal(help.status, 0, help.stderr);
  assert.match(help.stdout, /--read-only/);
});

test("--print-config shows the settings, but not the token", () => {
  const env = { TERRAVOLT_TOKEN: "do-not-print" };
  const { status, stdout, stderr } = run(["--print-config", "--godot-port", "7000"], env);
  assert.equal(status, 0, stderr);
  assert.equal(JSON.parse(stdout).godotPort, 7000);
  assert.equal(JSON.parse(stdout).token, "(set)");
  assert.doesNotMatch(stdout, /do-not-print/);
});

test("a wrong option ends with a short message", () => {
  for (const [args, message] of [
    [["--nope"], /^terravolt-godot-mcp: .*--nope/],
    [["--categories", "nope"], /^terravolt-godot-mcp: there is no tool category nope/],
  ]) {
    const { status, stderr } = run(args);
    assert.equal(status, 2);
    assert.match(stderr, message);
    assert.doesNotMatch(stderr, /\n\s+at /, "no stack trace");
  }
});

test("the server ends when its client closes stdin", async () => {
  const child = spawn(process.execPath, [entry, "--godot-port", "1"], {
    env: cleanEnv,
    stdio: ["pipe", "pipe", "ignore"],
  });
  const clientInfo = { name: "test", version: "0" };
  const params = { protocolVersion: "2025-06-18", capabilities: {}, clientInfo };
  child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id: 1, method: "initialize", params })}\n`);
  const [answer] = await once(child.stdout, "data");
  assert.match(String(answer), /"serverInfo"/);
  child.stdin.end();
  const [code] = await once(child, "exit", { signal: AbortSignal.timeout(15_000) });
  assert.equal(code, 0);
});

test("a client sees the tools and gets useful errors, without Godot", async (t) => {
  const client = await connectClient(t, ["--categories", "scene", "--read-only"]);
  assert.match(client.getInstructions(), /router_status/);

  const { tools } = await client.listTools();
  const byName = new Map(tools.map((tool) => [tool.name, tool]));
  assert.ok(byName.has("scene_list") && byName.has("router_status"));
  assert.ok(!byName.has("scene_create") && !byName.has("node_get"));
  const get = byName.get("scene_get");
  assert.ok(get.inputSchema.properties.path, "the real schema is published");
  assert.equal(get.annotations.readOnlyHint, true);
  assert.equal(get.title, "Scene details");

  const invalid = await client.callTool({ name: "scene_get", arguments: { _mode: "nope" } });
  assert.equal(invalid.isError, true);
  assert.match(invalid.content[0].text, /path/);

  const down = await client.callTool({ name: "scene_list", arguments: {} });
  assert.equal(down.isError, true);
  assert.equal(down.structuredContent.error, "transport.not_connected");
  assert.match(down.structuredContent.hint, /TERRAVOLT_PROJECT_PATH/);

  const status = await client.callTool({ name: "router_status", arguments: {} });
  assert.equal(status.structuredContent.result.next_call, "nowhere");
  const metrics = await client.callTool({ name: "router_metrics", arguments: {} });
  assert.equal(
    metrics.structuredContent.result.find((row) => row.tool === "scene_list").failures,
    1,
  );
});
