import { strict as assert } from "node:assert";
import test from "node:test";

import { ConfigError, readCommandLine } from "../../dist/config.js";

const read = (argv = [], env = {}) => readCommandLine(argv, env).config;

test("without options it looks for the editor on this computer and offers every tool", () => {
  assert.deepEqual(read(), {
    projectPath: undefined,
    godotBinary: undefined,
    categories: undefined,
    readOnly: false,
    godotHost: "127.0.0.1",
    godotPort: 6505,
    requestTimeoutMs: 60_000,
    headlessBootTimeoutMs: 30_000,
    logLevel: "info",
    token: undefined,
  });
});

test("an option can come from the environment, and the command line wins", () => {
  const env = {
    TERRAVOLT_PROJECT_PATH: "/game",
    TERRAVOLT_GODOT_BINARY: "/godot",
    TERRAVOLT_GODOT_PORT: "7000",
    TERRAVOLT_CATEGORIES: "scene, node,",
    TERRAVOLT_READ_ONLY: "1",
    TERRAVOLT_TOKEN: "abc",
  };
  const config = read(["--godot-port", "7001"], env);
  assert.equal(config.projectPath, "/game");
  assert.equal(config.godotBinary, "/godot");
  assert.equal(config.godotPort, 7001);
  assert.deepEqual(config.categories, ["scene", "node"]);
  assert.equal(config.readOnly, true);
  assert.equal(config.token, "abc");
});

test("a wrong value is refused with the name of its option", () => {
  for (const [argv, expected] of [
    [["--godot-port", "abc"], /--godot-port must be a whole number from 1 to 65535, got "abc"/],
    [["--godot-port", "70000"], /--godot-port/],
    [["--request-timeout-ms", "0"], /--request-timeout-ms/],
    [["--request-timeout-ms", "1.5"], /--request-timeout-ms/],
    [["--log-level", "loud"], /--log-level must be one of debug, info, warn, error, got "loud"/],
    [["--no-such-option"], /--no-such-option/],
    [["extra"], /extra/],
  ]) {
    assert.throws(
      () => read(argv),
      (err) => err instanceof ConfigError && expected.test(err.message),
      argv.join(" "),
    );
  }
  assert.throws(() => read([], { TERRAVOLT_GODOT_PORT: "soon" }), /--godot-port/);
});

test("some options only print something", () => {
  const print = (...argv) => readCommandLine(argv, {}).print;
  assert.equal(print(), undefined);
  assert.equal(print("--help"), "help");
  assert.equal(print("-h"), "help");
  assert.equal(print("--version"), "version");
  assert.equal(print("--print-config"), "config");
});
