import { connect as connectTcp } from "node:net";
import WebSocket from "ws";

import type { Config } from "../config.js";
import { LinkError, type LinkSymbol, isRecord } from "../errors.js";
import type { Logger } from "../logger.js";
import { MAX_MESSAGE_BYTES, RpcChannel, type CallOptions } from "../rpc_channel.js";
import { readToken } from "./token.js";

/** What the addon says about itself when it accepts a connection. */
export type EditorInfo = {
  readonly addon_version?: string;
  readonly godot_version?: string;
  readonly project_path?: string;
  readonly catalog_sha256?: string;
};

type ConnectionTarget = { host: string; port: number };

/** The addon closes a connection with these codes when it does not want it. */
const REFUSALS: Record<number, LinkSymbol> = {
  1008: "transport.peer_busy",
  4401: "transport.unauthorized",
};

const DEFAULT_TIMING = {
  /** How long the editor may take to accept a connection. */
  acceptMs: 5_000,
  /** The pause between two attempts to connect. */
  retryMs: 3_000,
  /** An editor that just went away may only be reloading. Calls wait this long for it. */
  reloadMs: 10_000,
  /** The pause between two attempts while calls may be waiting. */
  reloadRetryMs: 500,
  heartbeatMs: 15_000,
};

/**
 * The connection to the open editor. It connects by itself whenever an editor appears, so a call never
 * has to wait for a connection that is known to be down.
 */
export class EditorLink {
  private state: "connecting" | "up" | "down" = "connecting";
  private socket: WebSocket | undefined;
  private channel: RpcChannel | undefined;
  private problem: LinkSymbol = "transport.not_connected";
  private about: EditorInfo | undefined;
  private lostAt = Number.NEGATIVE_INFINITY;
  private stopped = false;
  private retry: NodeJS.Timeout | undefined;
  private readonly waiting = new Set<() => void>();

  constructor(
    private readonly cfg: Pick<Config, "godotHost" | "godotPort" | "token">,
    private readonly log: Logger,
    private readonly timing = DEFAULT_TIMING,
  ) {}

  start(): void {
    this.connect();
  }

  stop(): void {
    this.stopped = true;
    clearTimeout(this.retry);
    this.socket?.close(1000);
    this.settle("down");
  }

  get url(): string {
    const { godotHost: host, godotPort: port } = this.cfg;
    return `ws://${host.includes(":") ? `[${host}]` : host}:${port}`;
  }

  /** The editor at the other end, or why there is none. */
  async status(): Promise<{ info: EditorInfo } | { problem: LinkError }> {
    await this.settled();
    return this.about ? { info: this.about } : { problem: this.error() };
  }

  async request(
    method: string,
    params: Record<string, unknown>,
    options: CallOptions,
  ): Promise<unknown> {
    await this.settled();
    if (this.channel === undefined) throw this.error();
    return await this.channel.request(method, params, options);
  }

  private error(): LinkError {
    return new LinkError(this.problem, false);
  }

  /** Wait while it is not known yet whether there is an editor. */
  private async settled(): Promise<void> {
    if (this.state !== "connecting") return;
    await new Promise<void>((resolve) => this.waiting.add(resolve));
  }

  private settle(state: "up" | "down"): void {
    this.state = state;
    for (const resolve of this.waiting) resolve();
    this.waiting.clear();
  }

  private connect(): void {
    // The editor writes a new token each time it starts.
    const token = this.cfg.token ?? readToken(this.cfg.godotPort);
    let reached = false;
    const socket = new WebSocket(
      token ? `${this.url}/?token=${encodeURIComponent(token)}` : this.url,
      {
        maxPayload: MAX_MESSAGE_BYTES,
        perMessageDeflate: false,
        createConnection: ({ host, port }: ConnectionTarget) =>
          connectTcp({ host, port }).once("connect", () => (reached = true)),
      } as WebSocket.ClientOptions,
    );
    const channel = new RpcChannel((text) => socket.send(text));
    const patience = setTimeout(() => socket.terminate(), this.timing.acceptMs);
    let heartbeat: NodeJS.Timeout | undefined;
    let tooLarge = false;
    this.socket = socket;

    socket.on("message", (data) => {
      const message = this.parse(data.toString());
      if (message?.["method"] !== "server.hello") return channel.receive(message);
      clearTimeout(patience);
      heartbeat = this.keepAlive(socket, channel);
      this.onUp(channel, isRecord(message["params"]) ? message["params"] : {});
    });
    socket.on("error", (err: NodeJS.ErrnoException) => {
      tooLarge = err.code === "WS_ERR_UNSUPPORTED_MESSAGE_LENGTH";
      this.log("debug", "editor", "socket_error", { message: err.message });
    });
    socket.on("close", (code) => {
      clearTimeout(patience);
      clearInterval(heartbeat);
      const lost = tooLarge ? "transport.payload_too_large" : "transport.connection_lost";
      channel.fail(new LinkError(lost, true));
      const silent = reached && heartbeat === undefined;
      this.onDown(REFUSALS[code] ?? (silent ? "transport.no_answer" : "transport.not_connected"));
    });
  }

  private parse(text: string): Record<string, unknown> | undefined {
    try {
      const message: unknown = JSON.parse(text);
      return isRecord(message) ? message : undefined;
    } catch {
      this.log("warn", "editor", "bad_message", { start: text.slice(0, 100) });
      return undefined;
    }
  }

  private onUp(channel: RpcChannel, info: EditorInfo): void {
    this.channel = channel;
    this.about = info;
    this.log("info", "editor", "connected", { url: this.url, project: info.project_path });
    this.settle("up");
  }

  private onDown(problem: LinkSymbol): void {
    if (this.stopped) return;
    if (this.state === "up") {
      this.lostAt = Date.now();
      this.state = "connecting";
    }
    // An editor that is simply not open is no news.
    const level = this.channel || problem !== this.problem ? "warn" : "debug";
    this.log(level, "editor", "not_connected", { url: this.url, problem });
    this.channel = undefined;
    this.about = undefined;
    this.problem = problem;

    const reloading = Date.now() - this.lostAt < this.timing.reloadMs;
    if (!reloading) this.settle("down");
    this.retry = setTimeout(
      () => this.connect(),
      reloading ? this.timing.reloadRetryMs : this.timing.retryMs,
    );
  }

  /** Notice an editor that vanished without closing the connection. */
  private keepAlive(socket: WebSocket, channel: RpcChannel): NodeJS.Timeout {
    let answered = true;
    socket.on("pong", () => (answered = true));
    return setInterval(() => {
      // A busy editor answers late. The calls that wait for it have their own time limit.
      if (!answered && !channel.busy) return socket.terminate();
      answered = false;
      socket.ping();
    }, this.timing.heartbeatMs);
  }
}
