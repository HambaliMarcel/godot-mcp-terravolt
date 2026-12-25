import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openEditor } from "../lib/editor.mjs";

const editor = await openEditor({
  settings: { "server/max_clients": 2, "security/allow_execute_script": true },
});
after(() => editor.close());

const script = (code) => editor("editor.execute_script", { code }).then((r) => r.returned);
const player = async (name) =>
  (await editor("node.get", { path: "Actors/Player", properties: [name] })).properties[name];
const connections = async () => (await editor("signal.list_connections")).connections.length;

test("lets no client in without the right token", async () => {
  for (const token of ["wrong", undefined]) {
    const stranger = await editor.connect(token);
    assert.equal(stranger.hello, null);
    assert.equal((await stranger.closed).code, 4401);
  }
});

test("greets a client with what server.info says", async () => {
  const info = await editor("server.info");
  assert.equal(editor.hello.jsonrpc, "2.0");
  assert.equal(info.mode, "editor");
  assert.equal(info.listen_address, `127.0.0.1:${editor.port}`);
  const { uptime_sec: then, ...hello } = editor.hello.params;
  const { uptime_sec: now, ...rest } = info;
  assert.deepEqual(hello, rest);
  assert.ok(now >= then);
  const reply = await editor.client.send("not json", null);
  assert.equal(reply.error.code, -32700);
});

test("turns a client away when there are enough", async () => {
  const second = await editor.connect(editor.token);
  assert.ok(second.hello);
  const third = await editor.connect(editor.token);
  assert.equal(third.hello, null);
  assert.equal((await third.closed).code, 1008);
  second.socket.close();
  await second.closed;
  const next = await editor.connect(editor.token);
  assert.ok(next.hello);
  next.socket.close();
  await next.closed;
});

test("opens a scene, and the tools work on it", async () => {
  const opened = await editor("scene.open", { path: "actors/player.tscn" });
  assert.equal(opened.scene, "res://actors/player.tscn");
  assert.equal(opened.node_count, 3);
  assert.equal((await editor("scene.get_tree")).tree.name, "Player");
  const main = await editor("scene.open", { path: "main.tscn" });
  assert.equal(main.node_count, 9);
  assert.ok(main.open_scenes.includes("res://actors/player.tscn"));
});

test("writes a change only on save, and can undo and redo it", async () => {
  const before = editor.read("main.tscn");
  await editor("node.modify", { path: "Actors/Player", properties: { speed: 555 } });
  assert.equal(await player("speed"), 555);
  assert.deepEqual((await editor("editor.run_undo")).undone, ["Change Player"]);
  assert.equal(await player("speed"), 400);
  assert.deepEqual((await editor("editor.run_redo")).redone, ["Change Player"]);
  assert.equal(await player("speed"), 555);
  assert.equal(editor.read("main.tscn"), before);
  await editor.fails("scene.close", {}, "scene.unsaved");
  await editor("scene.save");
  assert.match(editor.read("main.tscn"), /speed = 555\.0/);
  assert.deepEqual((await editor("editor.run_redo")).redone, []);

  await editor("node.add", { type: "Node2D", name: "Unwanted" });
  await editor("scene.close", { unsaved: "discard" });
  await editor("scene.open", { path: "main.tscn" });
  await editor.fails("node.get", { path: "Unwanted" }, "scene.node_path_not_found");
});

test("undo brings back deleted, renamed and moved nodes with their connections", async () => {
  await editor("node.delete", { path: "Actors/Player" });
  assert.equal(await connections(), 0);
  await editor("editor.run_undo");
  assert.equal(await connections(), 2);
  await editor("node.rename", { path: "Actors/Player", new_name: "Hero" });
  await editor("node.move", { path: "Actors/Hero", parent_path: "." });
  const { undone } = await editor("editor.run_undo", { steps: 2 });
  assert.deepEqual(undone, ["Move Hero", "Rename Player"]);
  assert.equal(await player("camera_path"), "../../Camera");
  assert.equal(await connections(), 2);
});

test("plays the game and stops it", async () => {
  assert.equal((await editor("runtime.play")).running, true);
  assert.equal((await editor("runtime.status")).mode, "headless");
  const { current_scene } = await editor("runtime.list_nodes", { max_depth: 1 });
  assert.equal(current_scene, "res://main.tscn");
  const speed = { path: "Actors/Player", expression: "speed" };
  assert.equal((await editor("runtime.evaluate", speed)).value, 555);
  assert.deepEqual(await editor("runtime.stop"), { stopped: true });
  assert.deepEqual(await editor("runtime.status"), { running: false });
  await editor.fails("runtime.evaluate", speed, "runtime.no_session");

  await editor("runtime.play", { scene: "actors/player.tscn" });
  const played = await editor("runtime.list_nodes", { max_depth: 0 });
  assert.equal(played.current_scene, "res://actors/player.tscn");
  await editor("runtime.play", { scene: "current" });
  const current = await editor("runtime.list_nodes", { max_depth: 0 });
  assert.equal(current.current_scene, "res://main.tscn");
  await editor("runtime.stop");
  await editor.fails("runtime.play", { scene: "nope.tscn" }, "scene.path_not_found");
});

test("selects a node and opens a script", async () => {
  const focused = await editor("editor.focus_node", { path: "Actors/Player" });
  assert.equal(focused.selected, "Actors/Player");
  const selected = "return str(EditorInterface.get_selection().get_selected_nodes()[0].name)";
  assert.equal(await script(selected), "Player");
  await editor.fails("editor.focus_node", { path: "Nope" }, "scene.node_path_not_found");

  await editor("editor.open_script", { path: "actors/player.gd", line: 3 });
  const open = "return EditorInterface.get_script_editor().get_current_script().resource_path";
  assert.equal(await script(open), "res://actors/player.gd");
  await editor.fails("editor.open_script", { path: "nope.gd" }, "script.path_not_found");
});

test("has no picture of an editor without a window", async () => {
  await editor.fails("editor.screenshot", {}, "editor.no_picture");
  await editor.fails("editor.screenshot", { target: "2d" }, "editor.no_picture");
  editor.takeErrors();
});

test("runs code, keeps what Godot printed and stops when the user forbids it", async () => {
  const ran = await editor("editor.execute_script", {
    code: 'print("hello")\npush_warning("careful")\nreturn root.name',
  });
  assert.equal(ran.returned, "Main");
  assert.deepEqual(
    ran.output.map((e) => e.message),
    ["hello", "careful"],
  );
  const { entries, position } = await editor("editor.error_log_tail", { lines: 1 });
  assert.deepEqual(
    entries.map((e) => [e.level, e.message]),
    [["warning", "careful"]],
  );
  assert.deepEqual((await editor("editor.error_log_tail", { after: position })).entries, []);
  await editor.fails("editor.execute_script", { code: "return (" }, "script.invalid");

  const setting = '"terravolt_mcp/security/allow_execute_script"';
  await script(`ProjectSettings.set_setting(${setting}, false)`);
  const code = { code: "return 1" };
  await editor.fails("editor.execute_script", code, "editor.execute_script_disabled");
  editor.takeErrors();
});

test("knows a new script class without a restart", async () => {
  editor.write("enemy.gd", "class_name Enemy\nextends Node2D\n\n@export var hp := 3\n");
  await editor("project.refresh");
  await editor("node.add", { type: "Enemy", name: "Foe", properties: { hp: 9 } });
  const foe = await editor("node.get", { path: "Foe" });
  assert.equal(foe.script, "res://enemy.gd");
  assert.equal(foe.properties.hp, 9);
});

test("shows the new content after a scene was created over the open one", async () => {
  await editor("scene.create", { path: "level.tscn" });
  await editor("scene.open", { path: "level.tscn" });
  await editor("scene.create", { path: "level.tscn", root_type: "Node3D", overwrite: true });
  assert.equal((await editor("scene.get_tree")).tree.type, "Node3D");
});
