/**
 * Runs the addon inside the headless Godot editor, on a copy of `tests/fixtures/game`.
 *
 *   const editor = await openEditor();
 *   after(() => editor.close());
 *   await editor("scene.open", { path: "main.tscn" });
 *   await editor.fails("node.add", { type: "Nope" }, "node.type_unknown");
 */
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";

import WebSocket from "ws";

import { godotBinary, killTree } from "./project.mjs";

const root = fileURLToPath(new URL("../../", import.meta.url));
const fixture = join(root, "tests", "fixtures", "game");
const addon = join(root, "packages", "godot-mcp-addon");
const temp = join(tmpdir(), "terravolt-tests");

class ToolError extends Error {
  constructor({ code, message, data }) {
    super(`${message}: ${data?.hint ?? ""} ${JSON.stringify(data?.context ?? {})}`);
    Object.assign(this, { code, symbol: data?.app_code ?? message, context: data?.context });
  }
}

async function freePort() {
  const server = createServer().listen(0, "127.0.0.1");
  await once(server, "listening");
  const { port } = server.address();
  server.close();
  return port;
}

/** A client that has been let in (`hello`) or turned away (`closed`). */
async function connect(port, token) {
  const query = token === undefined ? "" : `?token=${token}`;
  const socket = new WebSocket(`ws://127.0.0.1:${port}/${query}`, { maxPayload: 64 * 1024 * 1024 });
  const waiting = new Map();
  let greet;
  const greeted = new Promise((done) => (greet = done));
  const closed = new Promise((done) => {
    socket.on("close", (code, reason) => {
      const gone = new Error(`The editor closed: ${code} ${reason}`);
      for (const { fail } of waiting.values()) fail(gone);
      done({ code, reason: String(reason) });
    });
  });
  socket.on("error", () => {});
  socket.on("message", (data) => {
    const message = JSON.parse(data);
    if (message.method === "server.hello") return greet(message);
    waiting.get(message.id)?.done(message);
    waiting.delete(message.id);
  });

  let nextId = 1;
  const client = {
    socket,
    closed,
    /** Send any text, and wait for the reply with this id. */
    send(text, id) {
      return new Promise((done, fail) => {
        waiting.set(id, { done, fail });
        socket.send(text);
      });
    },
    async request(method, params) {
      const id = nextId++;
      const reply = await client.send(JSON.stringify({ jsonrpc: "2.0", id, method, params }), id);
      if (reply.error) throw new ToolError(reply.error);
      return reply.result;
    },
  };
  client.hello = await Promise.race([greeted, closed.then(() => null)]);
  return client;
}

/** @param {{ settings?: Record<string, string> }} options `settings` go into [terravolt_mcp]. */
export async function openEditor({ settings = {} } = {}) {
  const binary = godotBinary();
  mkdirSync(temp, { recursive: true });
  const base = mkdtempSync(join(temp, "editor-"));
  const folder = join(base, "game");
  const home = join(base, "home");
  cpSync(fixture, folder, { recursive: true });
  const run = spawnSync(binary, ["--headless", "--path", folder, "--import"], { encoding: "utf8" });
  assert.equal(run.status, 0, `Godot could not import the fixture:\n${run.stdout}${run.stderr}`);
  cpSync(addon, join(folder, "addons", "terravolt_mcp"), {
    recursive: true,
    filter: (source) => !source.endsWith(".uid"),
  });

  const port = await freePort();
  const own = Object.entries({ "server/port": port, ...settings });
  const config = join(folder, "project.godot");
  writeFileSync(
    config,
    `${readFileSync(config, "utf8")}
[editor_plugins]

enabled=PackedStringArray("res://addons/terravolt_mcp/plugin.cfg")

[terravolt_mcp]

${own.map(([key, value]) => `${key}=${value}`).join("\n")}

[editor]

run/main_run_args="--headless"
`,
  );

  // Its own home also keeps the settings of the editor away from the ones of the user.
  const env = {
    ...process.env,
    HOME: home,
    USERPROFILE: home,
    APPDATA: join(home, "AppData", "Roaming"),
    LOCALAPPDATA: join(home, "AppData", "Local"),
  };
  delete env.TERRAVOLT_TOKEN;
  mkdirSync(env.APPDATA, { recursive: true });
  mkdirSync(env.LOCALAPPDATA, { recursive: true });
  const child = spawn(binary, ["--headless", "--editor", "--path", folder], {
    stdio: ["ignore", "pipe", "pipe"],
    env,
  });
  const printed = [];
  for (const input of [child.stdout, child.stderr]) {
    createInterface({ input }).on("line", (line) => printed.push(line));
  }

  const kill = async () => {
    if (child.exitCode !== null) return;
    const ended = once(child, "exit");
    killTree(child);
    await ended;
  };
  const stop = async () => {
    await kill();
    rmSync(base, { recursive: true, force: true, maxRetries: 20, retryDelay: 200 });
  };

  let token = "";
  let client;
  try {
    const tokenFile = join(home, ".terravolt-mcp", `editor-${port}.token`);
    const deadline = Date.now() + 60_000;
    while (token.length < 64) {
      assert.equal(child.exitCode, null, `The editor ended:\n${printed.join("\n")}`);
      assert.ok(Date.now() < deadline, `The editor wrote no token:\n${printed.join("\n")}`);
      await new Promise((done) => setTimeout(done, 100));
      if (existsSync(tokenFile)) token = readFileSync(tokenFile, "utf8");
    }
    client = await connect(port, token);
    // Waits until the editor has looked at all files.
    await client.request("project.refresh", {});
  } catch (error) {
    await stop();
    throw error;
  }

  const editor = (method, params = {}) => client.request(method, params);
  const file = (path) => join(folder, path.replace(/^res:\/\//, ""));
  return Object.assign(editor, {
    port,
    token,
    client,
    hello: client.hello,
    folder,
    home,
    /** End the editor and leave the project where it is. */
    kill,
    connect: (given) => connect(port, given),
    read: (path) => readFileSync(file(path), "utf8"),
    exists: (path) => existsSync(file(path)),
    write(path, content) {
      mkdirSync(dirname(file(path)), { recursive: true });
      writeFileSync(file(path), content);
    },

    /** The call has to fail with this symbol. Returns the error. */
    async fails(method, params, symbol) {
      try {
        const result = await editor(method, params);
        const got = JSON.stringify(result);
        assert.fail(`${method} should fail with ${symbol}, but it returned ${got}`);
      } catch (error) {
        if (!(error instanceof ToolError)) throw error;
        assert.equal(error.symbol, symbol, error.message);
        return error;
      }
    },

    /** Take what Godot printed so far, for a test that causes an error on purpose. */
    takeErrors: () => printed.splice(0),

    /** Ends Godot. It fails when a script of the addon had an error. */
    async close() {
      client.socket.close();
      await stop();
      const text = printed.join("\n");
      // Without a window Godot can't draw the picture of a scene it saves, and says so with a backtrace.
      const noPicture =
        /ERROR: Parameter "t" is null\.\n\s+at: texture_2d_get.*\n(\s+(GDScript|\[\d+\]).*\n)*/g;
      const ours = /SCRIPT ERROR|addons\/terravolt_mcp/;
      assert.doesNotMatch(text.replace(noPicture, ""), ours, `Godot reported errors:\n${text}`);
    },
  });
}
