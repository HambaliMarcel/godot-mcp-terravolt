import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(() => godot.close());

const pressed = {
  path: "UI/Start",
  signal: "pressed",
  target_path: "Actors/Player",
  method: "_on_button_pressed",
};
const entered = {
  path: "UI/Start",
  signal: "mouse_entered",
  target_path: ".",
  method: "_on_player_died",
};

test("lists the signals a script declares, with their arguments", async () => {
  const { signals } = await godot("signal.list_declared", { path: "Actors/Player" });
  assert.deepEqual(signals, [
    { name: "died", arguments: [{ name: "reason", type: "String" }], builtin: false },
    { name: "unused", arguments: [], builtin: false },
  ]);
  const all = await godot("signal.list_declared", { path: "UI/Start", include_builtin: true });
  assert.ok(all.signals.some((s) => s.name === "pressed" && s.builtin));
});

test("adds a declaration after the other signals and removes it again", async () => {
  const before = godot.read("actors/player.gd");
  const added = await godot("signal.add_declaration", {
    script_path: "actors/player.gd",
    name: "healed",
    arguments: [{ name: "amount", type: "int" }, { name: "by" }],
    comment: "Somebody healed the player.",
  });
  assert.equal(added.declaration, "signal healed(amount: int, by)");
  assert.match(
    godot.read("actors/player.gd"),
    /signal unused\n## Somebody healed the player\.\nsignal healed\(amount: int, by\)\n\n@export/,
  );
  const { signals } = await godot("signal.list_declared", { path: "Actors/Player" });
  assert.deepEqual(signals.at(-1).arguments, [
    { name: "amount", type: "int" },
    { name: "by", type: "Variant" },
  ]);
  await godot.fails(
    "signal.add_declaration",
    { script_path: "actors/player.gd", name: "healed" },
    "signal.name_exists",
  );

  await godot("signal.remove_declaration", { script_path: "actors/player.gd", name: "healed" });
  assert.equal(godot.read("actors/player.gd"), before);
});

test("keeps a signal that the script uses", async () => {
  const error = await godot.fails(
    "signal.remove_declaration",
    { script_path: "actors/player.gd", name: "died" },
    "signal.in_use",
  );
  assert.deepEqual(error.context.lines, [22]);
});

test("connects and disconnects, and the scene file has the connection", async () => {
  await godot("signal.connect", { ...entered, one_shot: true, binds: ["x", 2] });
  assert.match(
    godot.read("main.tscn"),
    /signal="mouse_entered" from="UI\/Start" to="\." method="_on_player_died" flags=6 binds= \["x", 2\]/,
  );
  const { connections } = await godot("signal.list_connections", {
    path: "UI/Start",
    signal: "mouse_entered",
  });
  assert.deepEqual(connections, [
    { ...entered, deferred: false, one_shot: true, binds: ["x", 2], method_exists: true },
  ]);

  await godot("signal.disconnect", entered);
  assert.doesNotMatch(godot.read("main.tscn"), /mouse_entered/);
  await godot.fails("signal.disconnect", entered, "signal.not_connected");
});

test("connects several at once, or none of them", async () => {
  await godot.fails(
    "signal.bulk_connect",
    { connections: [entered, pressed] },
    "signal.already_connected",
  );
  assert.doesNotMatch(godot.read("main.tscn"), /mouse_entered/);
  await godot("signal.bulk_connect", {
    connections: [entered, { ...entered, signal: "mouse_exited" }],
  });
  const { connected } = {
    connected: (await godot("signal.list_connections", { path: "UI/Start" })).connections,
  };
  assert.deepEqual(connected.map((c) => c.signal).sort(), [
    "mouse_entered",
    "mouse_exited",
    "pressed",
  ]);
  await godot("signal.bulk_disconnect", {
    connections: [entered, { ...entered, signal: "mouse_exited" }],
  });
});

test("refuses signals and methods that don't exist", async () => {
  await godot.fails("signal.connect", { ...pressed, signal: "nope" }, "signal.unknown");
  await godot.fails("signal.connect", { ...entered, method: "nope" }, "signal.method_unknown");
  await godot.fails("signal.connect", { ...entered, path: "Nope" }, "scene.node_path_not_found");
});

test("draws the connections as a graph", async () => {
  const { graph, connection_count } = await godot("signal.graph");
  assert.equal(connection_count, 2);
  assert.match(graph, /^flowchart LR\n/);
  assert.match(graph, /n0 -->\|"died: _on_player_died"\| n1/);
  assert.match((await godot("signal.graph", { format: "dot" })).graph, /^digraph signals \{/);
});
