import type { CallToolResult } from "@modelcontextprotocol/server";

import { LinkError, ToolError, isRecord } from "../errors.js";
import type { Answer } from "./tool.js";

function toolResult(payload: Record<string, unknown>): CallToolResult & { content: unknown[] } {
  return {
    structuredContent: payload,
    content: [{ type: "text", text: JSON.stringify(payload) }],
  };
}

/** `{ ok: true, ran_in, result }`. A picture is sent as an image, so that the assistant can see it. */
export function successResult({ result, ranIn }: Answer): CallToolResult {
  if (!isRecord(result) || typeof result["image_base64"] !== "string") {
    return toolResult({ ok: true, ran_in: ranIn, result });
  }
  const { image_base64: data, mime, ...rest } = result;
  const answer = toolResult({ ok: true, ran_in: ranIn, result: rest });
  answer.content.push({ type: "image", data: String(data), mimeType: String(mime) });
  return answer;
}

/** `{ ok: false, error, hint }`, where `error` is a symbol and `hint` says what to do. */
export function errorResult(err: unknown): CallToolResult {
  if (!(err instanceof ToolError)) {
    const hint = err instanceof Error ? err.message : String(err);
    return { ...toolResult({ ok: false, error: "router.unexpected_error", hint }), isError: true };
  }
  const payload: Record<string, unknown> = { ok: false, error: err.symbol, hint: err.hint };
  if (err.context !== undefined) payload["context"] = err.context;
  if (err instanceof LinkError && err.sent) payload["may_have_run"] = true;
  return { ...toolResult(payload), isError: true };
}
