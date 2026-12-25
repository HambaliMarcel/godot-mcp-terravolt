import { spawn, type ChildProcess } from "node:child_process";
import { join } from "node:path";
import { createInterface } from "node:readline";

import { ADDON_FOLDER } from "../catalog.js";
import { ToolError } from "../errors.js";

const TAIL_LINES = 30;

export type Driver = {
  readonly proc: ChildProcess;
  readonly port: number;
  /** The last lines that Godot printed, to explain why it ended. */
  readonly tail: () => string;
};

/** Start Godot with the addon's headless driver, and wait until it says which port it listens on. */
export function launchDriver(options: {
  readonly godotBinary: string;
  readonly projectPath: string;
  readonly env: Record<string, string>;
  readonly timeoutMs: number;
  readonly signal: AbortSignal;
}): Promise<Driver> {
  const script = join(ADDON_FOLDER, "headless", "headless_driver.gd");
  const args = ["--headless", "--path", options.projectPath, "--script", script];
  const proc = spawn(options.godotBinary, args, {
    windowsHide: true,
    stdio: ["ignore", "ignore", "pipe"],
    env: { ...process.env, ...options.env },
  });
  const lines: string[] = [];
  const tail = (): string => lines.join("\n");

  return new Promise((resolve, reject) => {
    const settle = (): void => {
      clearTimeout(timer);
      options.signal.removeEventListener("abort", onAbort);
      proc.off("close", onClose);
    };
    const fail = (symbol: string, hint: string): void => {
      settle();
      killTree(proc);
      reject(new ToolError(symbol, hint));
    };
    const onAbort = (): void => fail("headless.stopped", "Headless Godot was stopped.");
    const onClose = (code: number | null): void =>
      fail("headless.start_failed", `Godot ended with exit code ${code}.\n${tail()}`);
    const timer = setTimeout(
      () =>
        fail(
          "headless.start_timeout",
          `Godot took longer than ${options.timeoutMs} ms. The limit is set with --headless-boot-timeout-ms.\n${tail()}`,
        ),
      options.timeoutMs,
    );
    options.signal.addEventListener("abort", onAbort, { once: true });
    proc.once("close", onClose);
    // This stays: without a listener a late error would end the server.
    proc.on("error", (err) => fail("headless.start_failed", err.message));

    // Reading goes on after the start, because a full pipe would block Godot.
    createInterface({ input: proc.stderr }).on("line", (line) => {
      const port = /^TERRAVOLT_HEADLESS_PORT=(\d+)$/.exec(line.trim())?.[1];
      if (port !== undefined) {
        settle();
        resolve({ proc, port: Number(port), tail });
        return;
      }
      if (line.trim()) lines.push(line);
      if (lines.length > TAIL_LINES) lines.shift();
    });
  });
}

/** End a process and what it started: the console build for Windows runs Godot as a second process. */
export function killTree(proc: ChildProcess): void {
  if (proc.pid === undefined || proc.exitCode !== null) return;
  if (process.platform !== "win32") {
    proc.kill("SIGKILL");
    return;
  }
  const args = ["/pid", String(proc.pid), "/t", "/f"];
  spawn("taskkill", args, { stdio: "ignore", windowsHide: true }).on("error", () => proc.kill());
}
