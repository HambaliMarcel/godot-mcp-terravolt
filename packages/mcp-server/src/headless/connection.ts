import { createConnection, type Socket } from "node:net";

import { LinkError, isRecord } from "../errors.js";
import { MAX_MESSAGE_BYTES, RpcChannel } from "../rpc_channel.js";

const NEWLINE = 0x0a;

export type DriverConnection = {
  readonly channel: RpcChannel;
  readonly close: () => void;
};

/**
 * Connect to the headless driver over TCP, one JSON message per line. The connection stays open for the
 * whole session: Godot ends by itself when it is gone.
 */
export function connectToDriver(options: {
  readonly port: number;
  readonly token: string;
  /** The last output of Godot, to explain a crash. */
  readonly tail: () => string;
  readonly onClose: () => void;
}): Promise<DriverConnection> {
  return new Promise((resolve, reject) => {
    const socket = createConnection({ host: "127.0.0.1", port: options.port });
    const channel = new RpcChannel((text) => socket.write(`${text}\n`), { token: options.token });
    let stopped = false;
    let tooLarge = false;

    socket.setNoDelay(true);
    socket.on("error", reject);
    socket.once("connect", () =>
      resolve({
        channel,
        close: () => {
          stopped = true;
          socket.destroy();
        },
      }),
    );
    socket.on("close", () => {
      const symbol = tooLarge
        ? "transport.payload_too_large"
        : stopped
          ? "headless.stopped"
          : "headless.crashed";
      const output = symbol === "headless.crashed" ? options.tail() : "";
      const reason = new LinkError(symbol, true);
      channel.fail(output ? new LinkError(symbol, true, `${reason.hint}\n${output}`) : reason);
      options.onClose();
    });
    onLine(
      socket,
      (line) => channel.receive(parse(line)),
      () => {
        tooLarge = true;
        socket.destroy();
      },
    );
  });
}

function parse(line: string): Record<string, unknown> | undefined {
  try {
    const message: unknown = JSON.parse(line);
    return isRecord(message) ? message : undefined;
  } catch {
    return undefined;
  }
}

/** Whole lines only are decoded, because a character can be split over two chunks. */
function onLine(socket: Socket, handle: (line: string) => void, onTooLong: () => void): void {
  let parts: Buffer[] = [];
  let size = 0;
  socket.on("data", (chunk: Buffer) => {
    let start = 0;
    for (let end = chunk.indexOf(NEWLINE); end >= 0; end = chunk.indexOf(NEWLINE, start)) {
      parts.push(chunk.subarray(start, end));
      handle(Buffer.concat(parts).toString("utf8"));
      parts = [];
      size = 0;
      start = end + 1;
    }
    if (start === chunk.length) return;
    parts.push(chunk.subarray(start));
    size += chunk.length - start;
    if (size > MAX_MESSAGE_BYTES) onTooLong();
  });
}
