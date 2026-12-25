import { strict as assert } from "node:assert";
import test from "node:test";

import { LinkError } from "../../dist/errors.js";
import { localTools } from "../../dist/tools/local.js";
import { Metrics } from "../../dist/tools/metrics.js";

const { signal } = new AbortController();

async function status({ editor, projectPath, binary, running }) {
  const parts = {
    config: { projectPath, godotBinary: undefined },
    catalogSha256: "abc",
    editor: { url: "ws://127.0.0.1:6505", status: async () => editor },
    headless: { binary: () => binary, running: () => running },
    metrics: new Metrics(),
  };
  const { run } = localTools(parts).find(({ tool }) => tool.name === "router_status");
  return (await run({}, signal)).result;
}

const closed = { problem: new LinkError("transport.not_connected", false) };
const open = { info: { project_path: "/game/", godot_version: "4.8", catalog_sha256: "abc" } };

test("with an editor, calls go there and there is nothing to do", async () => {
  const answer = await status({ editor: open });
  assert.equal(answer.next_call, "editor");
  assert.equal(answer.editor.connected, true);
  assert.equal(answer.editor.godot_version, "4.8");
  assert.deepEqual(answer.advice, []);
});

test("without an editor, headless Godot takes over when it is set up", async () => {
  const answer = await status({ editor: closed, projectPath: "/game", binary: "/godot" });
  assert.equal(answer.next_call, "headless");
  assert.deepEqual(answer.headless, {
    available: true,
    running: false,
    project_path: "/game",
    godot_binary: "/godot",
  });
});

test("when nothing works, the advice names every missing setting", async () => {
  const answer = await status({ editor: closed });
  assert.equal(answer.next_call, "nowhere");
  assert.match(answer.advice.join(" "), /TERRAVOLT_PROJECT_PATH.*TERRAVOLT_GODOT_BINARY/);
});

test("an editor that refuses keeps headless Godot out", async () => {
  const editor = { problem: new LinkError("transport.unauthorized", false) };
  const answer = await status({ editor, projectPath: "/game", binary: "/godot" });
  assert.equal(answer.next_call, "nowhere");
  assert.equal(answer.editor.problem, "transport.unauthorized");
});

test("an addon of another version and another project are pointed out", async () => {
  const editor = { info: { ...open.info, catalog_sha256: "old" } };
  const answer = await status({ editor, projectPath: "/other" });
  assert.equal(answer.next_call, "editor");
  assert.equal(answer.advice.length, 2);
  assert.match(answer.advice[0], /different versions/);
  assert.match(answer.advice[1], /\/game\/ open/);
});
