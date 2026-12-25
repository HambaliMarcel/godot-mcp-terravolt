import { strict as assert } from "node:assert";
import test from "node:test";

import { LinkError, ToolError } from "../../dist/errors.js";
import { Metrics } from "../../dist/tools/metrics.js";
import { errorResult, successResult } from "../../dist/tools/results.js";

test("an answer says where it was made", () => {
  const { structuredContent, content, isError } = successResult({
    result: { a: 1 },
    ranIn: "editor",
  });
  assert.deepEqual(structuredContent, { ok: true, ran_in: "editor", result: { a: 1 } });
  assert.deepEqual(JSON.parse(content[0].text), structuredContent);
  assert.equal(isError, undefined);
});

test("a picture is sent as an image and not as text", () => {
  const result = { width: 2, image_base64: "aGk=", mime: "image/png" };
  const { structuredContent, content } = successResult({ result, ranIn: "editor" });
  assert.deepEqual(structuredContent.result, { width: 2 });
  assert.deepEqual(content[1], { type: "image", data: "aGk=", mimeType: "image/png" });
});

test("an error has a symbol and says what to do", () => {
  const err = new ToolError("node.not_found", "Look with scene_get.", { path: "Hero" });
  const { structuredContent, isError } = errorResult(err);
  assert.equal(isError, true);
  assert.deepEqual(structuredContent, {
    ok: false,
    error: "node.not_found",
    hint: "Look with scene_get.",
    context: { path: "Hero" },
  });
});

test("a call that got lost says that the change may have been made", () => {
  const sent = errorResult(new LinkError("transport.connection_lost", true));
  assert.equal(sent.structuredContent.may_have_run, true);
  const refused = errorResult(new LinkError("transport.not_connected", false));
  assert.equal(refused.structuredContent.may_have_run, undefined);
  assert.match(refused.structuredContent.hint, /plugin/);
});

test("an error nobody expected still becomes an answer", () => {
  const { structuredContent, isError } = errorResult(new Error("boom"));
  assert.equal(isError, true);
  assert.deepEqual(structuredContent, {
    ok: false,
    error: "router.unexpected_error",
    hint: "boom",
  });
});

test("the metrics show each tool once, the slowest first", () => {
  const metrics = new Metrics();
  metrics.record("fast", true, 5);
  metrics.record("slow", true, 500);
  metrics.record("fast", false, 8);
  assert.deepEqual(metrics.list(), [
    { tool: "slow", calls: 1, failures: 0, average_ms: 500, longest_ms: 500 },
    { tool: "fast", calls: 2, failures: 1, average_ms: 7, longest_ms: 8 },
  ]);
});
