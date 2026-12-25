#!/usr/bin/env node
import { readFileSync } from "node:fs";

import { ConfigError, USAGE, readCommandLine } from "./config.js";
import { createLogger } from "./logger.js";
import { createRouter } from "./router.js";

/** Longer than headless Godot needs to stop. */
const STOP_MS = 5_000;

const { version } = JSON.parse(
  readFileSync(new URL("../package.json", import.meta.url), "utf8"),
) as { version: string };

/** Only for commands that print and exit. While serving, stdout belongs to MCP. */
function print(text: string): void {
  // eslint-disable-next-line no-restricted-syntax
  process.stdout.write(`${text.trimEnd()}\n`);
}

function main(): void {
  const { config, print: what } = readCommandLine(process.argv.slice(2));
  if (what === "help") return print(USAGE);
  if (what === "version") return print(`terravolt-godot-mcp ${version}`);
  if (what === "config") {
    return print(JSON.stringify({ ...config, token: config.token && "(set)" }, null, 2));
  }

  const log = createLogger(config.logLevel);
  const router = createRouter(config, version, log);
  let stopping = false;
  const stop = (reason: string): void => {
    if (stopping) return;
    stopping = true;
    log("info", "router", "stopping", { reason });
    // The process has to end even if something refuses to close.
    setTimeout(() => process.exit(0), STOP_MS).unref();
    void router.shutdown().finally(() => process.exit(0));
  };
  process.on("SIGINT", () => stop("SIGINT"));
  process.on("SIGTERM", () => stop("SIGTERM"));
  // An MCP client ends a server by closing its input.
  process.stdin.on("end", () => stop("the client left"));
  process.stdin.on("close", () => stop("the client left"));
  router.serve();
}

try {
  main();
} catch (err) {
  if (!(err instanceof ConfigError)) throw err;
  process.stderr.write(
    `terravolt-godot-mcp: ${err.message}\nRun it with --help for the options.\n`,
  );
  process.exitCode = 2;
}
