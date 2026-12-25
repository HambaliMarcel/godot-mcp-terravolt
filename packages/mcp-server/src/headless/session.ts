import type { ChildProcess } from "node:child_process";
import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { existsSync } from "node:fs";
import path from "node:path";

import type { Config } from "../config.js";
import { ToolError } from "../errors.js";
import type { Logger } from "../logger.js";
import type { CallOptions, RpcChannel } from "../rpc_channel.js";
import { findGodot } from "./binary.js";
import { connectToDriver } from "./connection.js";
import { killTree, launchDriver } from "./driver.js";

/** Godot ends by itself when the connection closes. After this time it is ended by force. */
const STOP_MS = 3_000;

type Session = {
  readonly proc: ChildProcess;
  readonly channel: RpcChannel;
  readonly close: () => void;
  readonly projectPath: string;
  readonly startedAt: number;
  /** The requests that Godot has not answered yet. */
  readonly unanswered: Set<Promise<unknown>>;
};

/** The one headless Godot process: started when a call needs it, kept for the next ones, then stopped. */
export class HeadlessGodot {
  private session: Session | undefined;
  private starting: AbortController | undefined;
  /** Starts and stops run one after another, so that two calls never start two processes. */
  private queue: Promise<unknown> = Promise.resolve();

  constructor(
    private readonly cfg: Pick<Config, "godotBinary" | "projectPath" | "headlessBootTimeoutMs">,
    private readonly log: Logger,
  ) {}

  /** The Godot executable that would be used, or undefined when there is none. */
  binary(): string | undefined {
    return findGodot(this.cfg.godotBinary);
  }

  running(): { pid: number | undefined; project_path: string; uptime_sec: number } | undefined {
    if (!this.session) return undefined;
    const { proc, projectPath, startedAt } = this.session;
    const uptime = Math.round((Date.now() - startedAt) / 1000);
    return { pid: proc.pid, project_path: projectPath, uptime_sec: uptime };
  }

  /**
   * Start Godot for a project. Without `projectPath` the running session stays, or the project from the
   * settings is used.
   */
  async start(projectPath?: string): Promise<void> {
    await this.ensure(projectPath);
  }

  async request(
    method: string,
    params: Record<string, unknown>,
    options: CallOptions,
  ): Promise<unknown> {
    const session = await this.ensure();
    try {
      return await send(session, method, params, options);
    } catch (err) {
      if (!(err instanceof ToolError) || err.symbol !== "headless.restart_needed") throw err;
      // Godot only learns about new classes, new autoloads and changed scripts when it starts. It has not
      // run the request.
      const next = await this.replace(session, String(err.context?.["scene"] ?? ""));
      return await send(next, method, params, options);
    }
  }

  stop(): Promise<void> {
    this.starting?.abort();
    return this.exclusive(() => this.end());
  }

  private exclusive<T>(run: () => Promise<T>): Promise<T> {
    const result = this.queue.then(run);
    this.queue = result.catch(() => {});
    return result;
  }

  private ensure(projectPath?: string): Promise<Session> {
    return this.exclusive(async () => {
      const wanted = projectPath ?? this.session?.projectPath ?? this.cfg.projectPath;
      if (!wanted) {
        throw new ToolError(
          "headless.no_project",
          "Set TERRAVOLT_PROJECT_PATH to the project folder to work in headless Godot.",
        );
      }
      const project = path.resolve(wanted);
      if (this.session?.projectPath === project) return this.session;
      await this.end();
      return (this.session = await this.launch(project, ""));
    });
  }

  /** Two calls can ask for a restart at the same time. Only the first one gets it. */
  private replace(old: Session, scene: string): Promise<Session> {
    return this.exclusive(async () => {
      if (this.session && this.session !== old) return this.session;
      // A call that still runs in the old process may finish there.
      await Promise.allSettled(old.unanswered);
      await this.end();
      return (this.session = await this.launch(old.projectPath, scene));
    });
  }

  private async end(): Promise<void> {
    const session = this.session;
    if (!session) return;
    this.session = undefined;
    session.close();
    const { proc } = session;
    if (proc.exitCode !== null || proc.signalCode !== null) return;
    const timer = setTimeout(() => killTree(proc), STOP_MS);
    await once(proc, "exit");
    clearTimeout(timer);
  }

  private async launch(projectPath: string, scene: string): Promise<Session> {
    if (!existsSync(path.join(projectPath, "project.godot"))) {
      throw new ToolError("headless.no_project", `There is no project.godot in ${projectPath}.`);
    }
    const godotBinary = this.binary();
    if (!godotBinary) {
      const { godotBinary: given } = this.cfg;
      throw new ToolError(
        "headless.no_godot",
        given
          ? `${given} is not a Godot executable.`
          : "Set TERRAVOLT_GODOT_BINARY to the Godot 4 executable to work in headless Godot.",
      );
    }

    const abort = new AbortController();
    this.starting = abort;
    try {
      const token = randomBytes(24).toString("hex");
      this.log("info", "headless", "starting", { godot: godotBinary, project: projectPath });
      const { proc, port, tail } = await launchDriver({
        godotBinary,
        projectPath,
        env: { TERRAVOLT_HEADLESS_TOKEN: token, TERRAVOLT_HEADLESS_SCENE: scene },
        timeoutMs: this.cfg.headlessBootTimeoutMs,
        signal: abort.signal,
      });
      const onClose = (): void => {
        if (this.session?.proc !== proc) return;
        this.log("warn", "headless", "ended", { pid: proc.pid });
        this.session = undefined;
      };
      const connection = await connectToDriver({ port, token, tail, onClose });
      return { proc, ...connection, projectPath, startedAt: Date.now(), unanswered: new Set() };
    } finally {
      this.starting = undefined;
    }
  }
}

async function send(
  { channel, unanswered }: Session,
  method: string,
  params: Record<string, unknown>,
  options: CallOptions,
): Promise<unknown> {
  const answer = channel.request(method, params, options);
  unanswered.add(answer);
  try {
    return await answer;
  } finally {
    unanswered.delete(answer);
  }
}
