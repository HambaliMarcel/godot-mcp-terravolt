import { strict as assert } from "node:assert";
import test from "node:test";

import { LinkError, ToolError } from "../../dist/errors.js";
import { godotTool } from "../../dist/tools/godot.js";

const { signal } = new AbortController();

/** A tool with stand-ins for both sides. Each one gives its answers in order, or throws them. */
function tool({
  editor = [],
  headless = [],
  readOnly = false,
  editorOnly = false,
  properties = {},
}) {
  const calls = [];
  const side = (name, answers) => ({
    request: async (method, params, { timeoutMs }) => {
      calls.push({ side: name, method, params, timeoutMs });
      const answer = answers.shift();
      if (answer instanceof Error) throw answer;
      return answer;
    },
  });
  const entry = {
    name: "scene_list",
    method: "scene.list",
    readOnly,
    editorOnly,
    inputSchema: { type: "object", properties, required: [], additionalProperties: false },
  };
  const sides = { editor: side("editor", editor), headless: side("headless", headless) };
  const runnable = godotTool(entry, sides, 1_000);
  return { ...runnable, call: (params = {}) => runnable.run(params, signal), calls };
}

const noEditor = new LinkError("transport.not_connected", false);
const lost = new LinkError("transport.connection_lost", true);

test("the editor answers when it is there", async () => {
  const { call, calls } = tool({ editor: ["from the editor"] });
  assert.deepEqual(await call({ a: 1, _mode: "auto" }), {
    result: "from the editor",
    ranIn: "editor",
  });
  assert.deepEqual(calls, [
    { side: "editor", method: "scene.list", params: { a: 1 }, timeoutMs: 5_000 },
  ]);
});

test("headless Godot answers when no editor is open", async () => {
  const { call } = tool({ editor: [noEditor], headless: ["from headless Godot"] });
  assert.deepEqual(await call(), { result: "from headless Godot", ranIn: "headless" });
});

test("headless Godot stays out when an editor may have the project open", async () => {
  for (const symbol of [
    "transport.no_answer",
    "transport.unauthorized",
    "transport.peer_busy",
    "dispatch.timeout",
  ]) {
    const { call, calls } = tool({ editor: [new LinkError(symbol, false)] });
    await assert.rejects(call(), { symbol });
    assert.equal(calls.length, 1, symbol);
  }
});

test("an error of the tool is the answer", async () => {
  const refused = new ToolError("scene.path_not_found", "Look with scene_list.");
  const { call, calls } = tool({ editor: [refused], readOnly: true });
  await assert.rejects(call(), refused);
  assert.equal(calls.length, 1);
});

test("a change is never repeated", async () => {
  const { call, calls } = tool({ editor: [lost, "again"], headless: ["again"] });
  await assert.rejects(call(), lost);
  assert.equal(calls.length, 1);
});

test("a tool that only reads is asked again after the connection broke", async () => {
  const back = tool({ editor: [lost, "again"], readOnly: true });
  assert.deepEqual(await back.call(), { result: "again", ranIn: "editor" });

  const closed = tool({ editor: [lost, noEditor], headless: ["file"], readOnly: true });
  assert.deepEqual(await closed.call(), { result: "file", ranIn: "headless" });

  const twice = tool({ editor: [lost, lost, "third"], readOnly: true });
  await assert.rejects(twice.call(), lost);
});

test("_mode picks one side", async () => {
  const headless = tool({ editor: ["editor"], headless: ["headless"] });
  assert.equal((await headless.call({ _mode: "headless" })).result, "headless");
  assert.deepEqual(headless.calls[0].params, {});

  const editor = tool({ editor: [noEditor], headless: ["headless"] });
  await assert.rejects(editor.call({ _mode: "editor" }), noEditor);
});

test("a tool that needs the editor has no _mode and never runs in headless Godot", async () => {
  const only = tool({ editor: [noEditor], headless: ["headless"], editorOnly: true });
  assert.equal(only.tool.inputSchema.properties._mode, undefined);
  await assert.rejects(only.call(), noEditor);
  assert.deepEqual(tool({}).tool.inputSchema.properties._mode.enum, ["auto", "editor", "headless"]);
});

test("when neither side is set up, the error says what both need", async () => {
  const { call } = tool({
    editor: [noEditor],
    headless: [new ToolError("headless.no_project", "Set TERRAVOLT_PROJECT_PATH.")],
  });
  await assert.rejects(call(), {
    symbol: "transport.not_connected",
    hint: "No Godot editor with the Terravolt MCP plugin is open. Set TERRAVOLT_PROJECT_PATH.",
  });

  const broken = new ToolError("headless.start_failed", "Godot ended with exit code 1.");
  await assert.rejects(tool({ editor: [noEditor], headless: [broken] }).call(), broken);
});

test("a call gets more time than the limit of its tool", async () => {
  const properties = { timeout_ms: { type: "integer", default: 300_000 } };
  const { call, calls } = tool({ editor: [1, 2, 3], properties });
  await call();
  await call({ timeout_ms: 20_000 });
  await call({ timeout_ms: 10 });
  assert.deepEqual(
    calls.map((entry) => entry.timeoutMs),
    [305_000, 25_000, 5_010],
  );
});
