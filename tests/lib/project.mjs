/**
 * Runs the addon in headless Godot, on a copy of `tests/fixtures/game`.
 *
 *   const godot = await openProject();
 *   after(() => godot.close());
 *   const { path } = await godot("node.add", { type: "Sprite2D" });
 *   await godot.fails("node.add", { type: "Nope" }, "node.type_unknown");
 */
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { once } from "node:events";
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { connect } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..", "..");
const fixture = join(root, "tests", "fixtures", "game");
const addon = join(root, "packages", "godot-mcp-addon");
const temp = join(tmpdir(), "terravolt-tests");
mkdirSync(temp, { recursive: true });

export function godotBinary() {
  const binary = process.env.TERRAVOLT_GODOT_BINARY;
  if (!binary || !existsSync(binary)) {
    throw new Error(
      "Set TERRAVOLT_GODOT_BINARY to the Godot executable. These tests run in Godot.",
    );
  }
  return binary;
}

/** The fixture after Godot imported it once. Every test project starts as a copy of that. */
function importedFixture(binary) {
  const hash = createHash("sha256").update(binary);
  for (const file of [
    "project.godot",
    "main.tscn",
    "main.gd",
    "actors/player.tscn",
    "actors/player.gd",
  ]) {
    hash.update(readFileSync(join(fixture, file)));
  }
  const ready = join(temp, `game-${hash.digest("hex").slice(0, 12)}`);
  if (existsSync(ready)) return ready;
  const work = mkdtempSync(join(temp, "import-"));
  cpSync(fixture, work, { recursive: true });
  const run = spawnSync(binary, ["--headless", "--path", work, "--import"], { encoding: "utf8" });
  assert.equal(run.status, 0, `Godot could not import the fixture:\n${run.stdout}${run.stderr}`);
  try {
    renameSync(work, ready);
  } catch {
    // Another test file was faster.
    rmSync(work, { recursive: true, force: true });
  }
  return ready;
}

const copies = [];
// At the exit every Godot that used a copy has ended or is about to.
process.on("exit", () => {
  for (const folder of copies) {
    rmSync(folder, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
  }
});

/** A copy of the game that is removed when the tests are done. */
export function copyGame() {
  const folder = mkdtempSync(join(temp, "copy-"));
  copies.push(folder);
  cpSync(importedFixture(godotBinary()), folder, { recursive: true });
  return folder;
}

export function isRunning(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

export async function until(check, timeoutMs = 15_000) {
  const deadline = Date.now() + timeoutMs;
  while (!(await check())) {
    assert.ok(Date.now() < deadline, `waited ${timeoutMs} ms for: ${check}`);
    await delay(50);
  }
}

class ToolError extends Error {
  constructor({ code, message, data }) {
    super(`${message}: ${data?.hint ?? ""} ${JSON.stringify(data?.context ?? {})}`);
    Object.assign(this, {
      code,
      symbol: data?.app_code ?? message,
      hint: data?.hint,
      context: data?.context,
    });
  }
}

class Session {
  static async start(folder, scene) {
    const session = new Session();
    session.token = randomBytes(16).toString("hex");
    session.nextId = 1;
    session.waiting = new Map();
    session.errors = [];
    const driver = join(addon, "headless", "headless_driver.gd");
    session.process = spawn(godotBinary(), ["--headless", "--path", folder, "--script", driver], {
      stdio: ["ignore", "ignore", "pipe"],
      env: {
        ...process.env,
        TERRAVOLT_HEADLESS_TOKEN: session.token,
        TERRAVOLT_HEADLESS_SCENE: scene,
      },
    });
    const port = await new Promise((done, fail) => {
      const failed = (why) => fail(new Error(`${why}:\n${session.errors.join("\n")}`));
      session.process.once("exit", (code) => failed(`Godot ended with code ${code}`));
      // An addon that does not compile leaves Godot running without a word on its port.
      const timer = setTimeout(() => {
        failed("Godot did not open its port");
        killTree(session.process);
      }, 60_000);
      createInterface({ input: session.process.stderr }).on("line", (line) => {
        const found = /^TERRAVOLT_HEADLESS_PORT=(\d+)/.exec(line);
        if (found) {
          clearTimeout(timer);
          done(Number(found[1]));
        } else if (line.trim()) session.errors.push(line);
      });
    });
    session.socket = connect(port, "127.0.0.1");
    session.socket.on("error", () => {});
    session.socket.on("close", () => {
      for (const { fail } of session.waiting.values())
        fail(new Error(`Godot ended:\n${session.errors.join("\n")}`));
    });
    createInterface({ input: session.socket }).on("line", (line) => {
      const { id, result, error } = JSON.parse(line);
      const { done, fail } = session.waiting.get(id);
      session.waiting.delete(id);
      if (error) fail(new ToolError(error));
      else done(result);
    });
    return session;
  }

  request(method, params) {
    const id = this.nextId++;
    const message = JSON.stringify({ jsonrpc: "2.0", id, method, params, token: this.token });
    return new Promise((done, fail) => {
      this.waiting.set(id, { done, fail });
      this.socket.write(`${message}\n`);
    });
  }

  /** Godot has to end by itself when its client leaves. */
  async stop() {
    if (!hasEnded(this.process)) {
      const ended = once(this.process, "exit");
      const timer = setTimeout(() => {
        this.errors.push("godot-mcp-addon: headless Godot did not end when its client left");
        killTree(this.process);
      }, 10_000);
      this.socket.destroy();
      await ended;
      clearTimeout(timer);
    }
  }
}

/** A process that was killed has a signal and no exit code. */
export const hasEnded = (child) => child.exitCode !== null || child.signalCode !== null;

/** On Windows the console build of Godot starts the real one as a child process. */
export function killTree(child) {
  if (process.platform === "win32") spawnSync("taskkill", ["/T", "/F", "/PID", String(child.pid)]);
  else child.kill("SIGKILL");
}

/**
 * @param {{ scene?: string, files?: Record<string, string | Buffer> }} options `scene` is the open scene,
 * and `files` are written into the project before Godot starts.
 */
export async function openProject({ scene = "res://main.tscn", files = {} } = {}) {
  const imported = importedFixture(godotBinary());
  const folder = mkdtempSync(join(temp, "run-"));
  cpSync(imported, folder, { recursive: true });
  const file = (path) => join(folder, path.replace(/^res:\/\//, ""));
  const write = (path, content) => {
    mkdirSync(dirname(file(path)), { recursive: true });
    writeFileSync(file(path), content);
  };
  for (const [path, content] of Object.entries(files)) write(path, content);

  let session = await Session.start(folder, scene);
  const errors = [];

  const godot = async (method, params = {}) => {
    try {
      return await session.request(method, params);
    } catch (error) {
      if (error.symbol !== "headless.restart_needed") throw error;
      // The MCP server does the same: it starts Godot again and repeats the request.
      await session.stop();
      errors.push(...session.errors);
      session = await Session.start(folder, error.context.scene);
      return await session.request(method, params);
    }
  };

  return Object.assign(godot, {
    folder,
    file,
    write,
    read: (path) => readFileSync(file(path), "utf8"),
    exists: (path) => existsSync(file(path)),

    /** The call has to fail with this symbol. Returns the error. */
    async fails(method, params, symbol) {
      try {
        const result = await godot(method, params);
        assert.fail(
          `${method} should fail with ${symbol}, but it returned ${JSON.stringify(result)}`,
        );
      } catch (error) {
        if (!(error instanceof ToolError)) throw error;
        assert.equal(error.symbol, symbol, error.message);
        return error;
      }
    },

    /** Take what Godot printed so far, for a test that causes an error on purpose. */
    takeErrors: () => errors.splice(0).concat(session.errors.splice(0)),

    /** Ends Godot. It fails when Godot reported an error that came from the code of the addon. */
    async close() {
      await session.stop();
      const printed = [...errors, ...session.errors].join("\n");
      rmSync(folder, { recursive: true, force: true, maxRetries: 5 });
      // The addon is a caller in every backtrace of a game that a test drives. Only entry [0] caused the error.
      const causes = printed.replace(/^ *\[[1-9]\d*\] .*$/gm, "");
      assert.doesNotMatch(causes, /godot-mcp-addon/, `Godot reported errors:\n${printed}`);
    },
  });
}
