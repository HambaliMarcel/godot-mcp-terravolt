/** The server together with a real headless Godot. */
import { strict as assert } from "node:assert";
import { rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import test from "node:test";

import { caller, connectClient, patience } from "../lib/client.mjs";
import { copyGame, godotBinary, isRunning, until } from "../../../../tests/lib/project.mjs";

async function open(t) {
  const folder = copyGame();
  const client = await connectClient(t, [], {
    TERRAVOLT_GODOT_BINARY: godotBinary(),
    TERRAVOLT_PROJECT_PATH: folder,
    ...patience,
  });
  return { folder, client, call: caller(client) };
}

test("without an editor, the tools work on the files of the project", async (t) => {
  const { client, call } = await open(t);
  const before = await call("router_status");
  assert.equal(before.result.next_call, "headless");
  assert.equal(before.result.headless.running, false);

  const added = await call("node_add", { type: "Marker2D", name: "Goal", scene_path: "main.tscn" });
  assert.equal(added.ok, true, JSON.stringify(added));
  assert.equal(added.ran_in, "headless");
  const tree = await call("scene_get_tree", { scene_path: "main.tscn" });
  assert.match(JSON.stringify(tree.result), /"Goal"/);

  const refused = await call("editor_run_undo");
  assert.equal(refused.error, "transport.not_connected", "undo needs the editor");
  const wrong = await call("scene_get", { path: "nope.tscn" });
  assert.equal(wrong.ok, false);
  assert.match(wrong.hint, /nope\.tscn/);

  const { result } = await call("router_status");
  assert.equal(result.headless.running, true);
  await client.close();
});

test("a new script class is known after a refresh, because Godot is started again", async (t) => {
  const { folder, call } = await open(t);
  await call("ping");
  writeFileSync(
    join(folder, "enemy.gd"),
    "class_name Enemy\nextends Node2D\n\n@export var hp := 3\n",
  );
  assert.equal((await call("project_refresh")).ok, true);
  const params = { type: "Enemy", name: "E1", properties: { hp: 9 }, scene_path: "main.tscn" };
  const added = await call("node_add", params);
  assert.equal(added.ok, true, JSON.stringify(added));
});

test("a project that was never opened in Godot is imported first", async (t) => {
  const { folder, call } = await open(t);
  rmSync(join(folder, ".godot"), { recursive: true });
  const answers = await Promise.all([call("scene_list"), call("node_get", { path: "." })]);
  for (const answer of answers) assert.equal(answer.ok, true, JSON.stringify(answer));
});

test("headless Godot can be started for another project, stopped, and starts again by itself", async (t) => {
  const { call } = await open(t);
  const other = copyGame();
  const { result: started } = await call("headless_start", { project_path: other });
  assert.equal(started.project_path, other);
  assert.ok(isRunning(started.pid));

  assert.deepEqual((await call("headless_stop")).result, { running: false });
  await until(() => !isRunning(started.pid));
  assert.equal((await call("ping")).ran_in, "headless");

  const nowhere = await call("headless_start", { project_path: join(other, "actors") });
  assert.equal(nowhere.error, "headless.no_project");
});

test("headless Godot ends together with the server", async (t) => {
  const { client, call } = await open(t);
  const { result } = await call("headless_start");
  assert.ok(isRunning(result.pid));
  await client.close();
  await until(() => !isRunning(result.pid));
});

test("two calls at the same time share one Godot", async (t) => {
  const { call } = await open(t);
  const answers = await Promise.all([call("ping"), call("server_info"), call("scene_list")]);
  assert.ok(answers.every((answer) => answer.ran_in === "headless"));
  const { result } = await call("router_metrics");
  assert.equal(result.find((row) => row.tool === "ping").failures, 0);
});
