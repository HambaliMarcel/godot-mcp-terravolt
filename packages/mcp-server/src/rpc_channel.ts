import { LinkError, errorFromGodot, isRecord } from "./errors.js";

/** The addon has the same limit. */
export const MAX_MESSAGE_BYTES = 16 * 1024 * 1024;

export type CallOptions = {
  readonly timeoutMs: number;
  readonly signal?: AbortSignal | undefined;
};

type Waiting = {
  readonly resolve: (result: unknown) => void;
  readonly reject: (reason: unknown) => void;
  readonly release: () => void;
};

/** JSON-RPC requests over a link that carries text, each with its own timeout and abort signal. */
export class RpcChannel {
  private readonly waiting = new Map<number, Waiting>();
  private lastId = 0;

  /** `common` goes along with every message. */
  constructor(
    private readonly send: (text: string) => void,
    private readonly common: Record<string, unknown> = {},
  ) {}

  /** Whether a request waits for its answer. */
  get busy(): boolean {
    return this.waiting.size > 0;
  }

  request(
    method: string,
    params: Record<string, unknown>,
    { timeoutMs, signal }: CallOptions,
  ): Promise<unknown> {
    return new Promise((resolve, reject) => {
      if (signal?.aborted) {
        reject(signal.reason);
        return;
      }
      const id = (this.lastId += 1);
      const giveUp = (reason: unknown): void => {
        this.take(id)?.reject(reason);
        // Without this Godot goes on with work that nobody waits for.
        this.send(this.encode({ method: "dispatch.cancel", params: { target_id: id } }));
      };
      const onAbort = (): void => giveUp(signal?.reason);
      const timer = setTimeout(() => giveUp(new LinkError("dispatch.timeout", true)), timeoutMs);
      signal?.addEventListener("abort", onAbort, { once: true });
      this.waiting.set(id, {
        resolve,
        reject,
        release: () => {
          clearTimeout(timer);
          signal?.removeEventListener("abort", onAbort);
        },
      });
      try {
        this.send(this.encode({ id, method, params }));
      } catch (err) {
        this.take(id)?.reject(err);
      }
    });
  }

  /** Give an answer to the request that waits for it. */
  receive(message: unknown): void {
    if (!isRecord(message)) return;
    const waiting = this.take(Number(message["id"]));
    if (message["error"] === undefined) waiting?.resolve(message["result"]);
    else waiting?.reject(errorFromGodot(message["error"]));
  }

  /** The link is gone: nothing that waits will be answered. */
  fail(reason: LinkError): void {
    for (const id of [...this.waiting.keys()]) this.take(id)?.reject(reason);
  }

  private encode(message: Record<string, unknown>): string {
    const text = JSON.stringify({ jsonrpc: "2.0", ...message, ...this.common });
    if (Buffer.byteLength(text) > MAX_MESSAGE_BYTES) {
      throw new LinkError("transport.payload_too_large", false);
    }
    return text;
  }

  private take(id: number): Waiting | undefined {
    const waiting = this.waiting.get(id);
    this.waiting.delete(id);
    waiting?.release();
    return waiting;
  }
}
