export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** A failure with a symbol, such as `scene.path_not_found`, and a sentence that says what to do. */
export class ToolError extends Error {
  override readonly name: string = "ToolError";

  constructor(
    readonly symbol: string,
    readonly hint: string,
    readonly context?: Record<string, unknown>,
  ) {
    super(hint ? `${symbol}: ${hint}` : symbol);
  }
}

const LINK_HINTS = {
  "transport.not_connected": "No Godot editor with the Terravolt MCP plugin is open.",
  "transport.no_answer":
    "The Godot editor is open but does not answer. It may be importing files or showing a dialog, or the addon in the project is older than this server.",
  "transport.unauthorized":
    "The editor refused the pairing token. Run the editor and this server as the same user, or set TERRAVOLT_TOKEN to the same value for both.",
  "transport.peer_busy":
    "The editor already serves as many MCP clients as it allows. Close one of them, or raise terravolt_mcp/server/max_clients in the project settings.",
  "transport.connection_lost":
    "The editor closed the connection before it answered. Check whether the change was made before you repeat it.",
  "transport.payload_too_large":
    "The message is larger than 16 MB. Ask for less, or send it in parts.",
  "dispatch.timeout":
    "Godot did not answer in time. The first call in a project that was never opened in Godot also imports its files, which can take minutes. Check whether the change was made before you repeat it. The limit is set with --request-timeout-ms.",
  "headless.crashed": "Headless Godot ended before it answered. The next call starts it again.",
  "headless.stopped": "Headless Godot was stopped.",
} as const;

export type LinkSymbol = keyof typeof LINK_HINTS;

/** The link to Godot failed. When `sent` is true, Godot may have done what it was asked for. */
export class LinkError extends ToolError {
  override readonly name = "LinkError";

  constructor(
    override readonly symbol: LinkSymbol,
    readonly sent: boolean,
    hint: string = LINK_HINTS[symbol],
  ) {
    super(symbol, hint);
  }
}

/** The error of a JSON-RPC answer. */
export function errorFromGodot(raw: unknown): ToolError {
  const error = isRecord(raw) ? raw : {};
  const data = isRecord(error["data"]) ? error["data"] : {};
  return new ToolError(
    String(data["app_code"] ?? error["message"] ?? "godot.unknown_error"),
    String(data["hint"] ?? ""),
    isRecord(data["context"]) ? data["context"] : undefined,
  );
}
