import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const enemy = `extends Node2D

@export var hp := 3
`;

const godot = await openProject({ files: { "enemy.gd": enemy } });
after(() => godot.close());

const get = (path, params = {}) => godot("node.get", { path, ...params });
const scene = () => godot.read("main.tscn");
const connections = async () => (await godot("signal.list_connections")).connections;

test("adds a node with children, groups and a unique name", async () => {
  const added = await godot("node.add", {
    type: "Sprite2D",
    parent_path: "Actors",
    name: "Coin",
    index: 0,
    unique_name: true,
    groups: ["loot"],
    properties: { position: [1, 2], modulate: "#ff0000" },
    children: [{ type: "Area2D", name: "Hit" }],
  });
  assert.deepEqual(added, { path: "Actors/Coin", type: "Sprite2D" });
  const coin = /\[node name="Coin" type="Sprite2D" parent="Actors"[^\]]*groups=\["loot"\]/;
  assert.match(scene(), coin);
  assert.match(scene(), /unique_name_in_owner = true\nmodulate = Color\(1, 0, 0, 1\)\n/);
  assert.match(scene(), /modulate = Color[^\n]*\nposition = Vector2\(1, 2\)/);
  assert.match(scene(), /\[node name="Hit" type="Area2D" parent="Actors\/Coin"/);
  assert.deepEqual((await get("Actors")).children, ["Coin", "Player"]);
  assert.equal((await godot("node.add", { type: "Node2D", name: "Camera" })).path, "Camera2");
});

test("refuses a node it can't make, and changes nothing", async () => {
  const before = scene();
  await godot.fails("node.add", { type: "Nope" }, "node.type_unknown");
  await godot.fails("node.add", { type: "Resource" }, "node.type_unknown");
  const orphan = { type: "Node2D", parent_path: "Nope" };
  await godot.fails("node.add", orphan, "scene.node_path_not_found");
  await godot.fails("node.add", { type: "Node2D", properties: { nope: 1 } }, "value.invalid");
  const parent = { type: "Node2D", children: [{ type: "Nope" }] };
  await godot.fails("node.add", parent, "node.type_unknown");
  assert.equal(scene(), before);
});

test("shows the changed properties of a node, or the ones asked for", async () => {
  const player = await get("Actors/Player");
  assert.equal(player.type, "CharacterBody2D");
  assert.equal(player.script, "res://actors/player.gd");
  assert.equal(player.instance_of, "res://actors/player.tscn");
  assert.ok(player.inherits.includes("Node2D"));
  assert.deepEqual(player.groups, ["heroes"]);
  assert.equal(player.properties.speed, 400);
  assert.equal(player.properties.visible, undefined);
  const asked = await get("Actors/Player", { properties: ["visible", "position:x"] });
  assert.deepEqual(asked.properties, { visible: true, "position:x": 5 });
  assert.equal((await get("Actors/Player", { all_properties: true })).properties.visible, true);
  await godot.fails("node.get", { path: "Actors", properties: ["nope"] }, "node.property_unknown");
  await godot.fails("node.get", { path: "/root/Other" }, "scene.node_path_not_found");
});

test("changes properties, groups and metadata together, or nothing", async () => {
  const changed = await godot("node.modify", {
    path: "Camera",
    properties: { "zoom:x": 2 },
    add_groups: ["view"],
    metadata: { hp: 5 },
    unique_name: true,
  });
  assert.equal(changed.changed["zoom:x"].before, 1);
  assert.equal(changed.changed["zoom:x"].after, 2);
  assert.match(scene(), /name="Camera" type="Camera2D"[^\]]*groups=\["view"\]/);
  assert.match(scene(), /zoom = Vector2\(2, 1\)\nmetadata\/hp = 5/);
  assert.deepEqual((await get("Camera")).metadata, { hp: 5 });

  const before = scene();
  const bad = { path: "Camera", properties: { zoom: [3, 3] }, metadata: { "not a name": 1 } };
  await godot.fails("node.modify", bad, "value.invalid");
  await godot.fails("node.modify", { path: ".", unique_name: true }, "node.is_root");
  assert.equal(scene(), before);
  assert.equal((await get("Camera", { properties: ["zoom:y"] })).properties["zoom:y"], 1);

  await godot("node.modify", { path: "Camera", remove_groups: ["view"], metadata: { hp: null } });
  assert.doesNotMatch(scene(), /groups=\["view"\]|metadata\/hp/);
});

test("lists the groups of the scene and who is in them", async () => {
  const { groups } = await godot("node.list_groups");
  assert.deepEqual(groups, { heroes: ["Actors/Player"], loot: ["Actors/Coin"] });
  assert.deepEqual((await godot("node.list_groups", { path: "UI" })).groups, {});
});

test("copies a node with its children, next to the original or elsewhere", async () => {
  const copy = await godot("node.duplicate", { path: "Actors/Coin" });
  assert.equal(copy.path, "Actors/Coin2");
  assert.deepEqual((await get("Actors")).children, ["Coin", "Coin2", "Player"]);
  assert.deepEqual((await get("Actors/Coin2")).children, ["Hit"]);
  assert.match(scene(), /name="Hit" type="Area2D" parent="Actors\/Coin2"/);
  const elsewhere = { path: "Actors/Coin", parent_path: "UI", name: "Icon" };
  const moved = await godot("node.duplicate", elsewhere);
  assert.equal(moved.path, "UI/Icon");
  await godot.fails("node.duplicate", { path: "." }, "node.is_root");
  const nowhere = { path: "Actors", parent_path: "Nope" };
  await godot.fails("node.duplicate", nowhere, "scene.node_path_not_found");
});

test("a renamed node keeps its connections, animations and references", async () => {
  const renamed = await godot("node.rename", { path: "Actors/Player", new_name: "Hero" });
  assert.equal(renamed.path, "Actors/Hero");
  assert.deepEqual(renamed.scripts_that_name_it, ["res://main.gd"]);
  assert.match(scene(), /NodePath\("Actors\/Hero:position"\)/);
  assert.match(scene(), /signal="died" from="Actors\/Hero" to="\."/);
  assert.match(scene(), /signal="pressed" from="UI\/Start" to="Actors\/Hero"/);
  const taken = { path: "Actors/Coin", new_name: "Coin2" };
  await godot.fails("node.rename", taken, "node.name_collision");
  assert.equal((await godot("node.rename", { path: ".", new_name: "World" })).path, ".");
  assert.match(scene(), /\[node name="World" type="Node2D"/);
});

test("a moved node stays where it was and keeps its connections and paths", async () => {
  const moved = await godot("node.move", { path: "Actors/Hero", parent_path: "." });
  assert.equal(moved.path, "Hero");
  assert.ok(moved.updated_paths >= 1);
  const { properties } = await get("Hero", { properties: ["position", "scale", "camera_path"] });
  assert.deepEqual(properties.position, { x: 20, y: 30 });
  assert.deepEqual(properties.scale, { x: 2, y: 2 });
  assert.equal(properties.camera_path, "../Camera");
  assert.match(scene(), /NodePath\("Hero:position"\)/);
  assert.deepEqual((await connections()).map((c) => [c.path, c.target_path]).sort(), [
    ["Hero", "."],
    ["UI/Start", "Hero"],
  ]);
});

test("moves a node among its siblings and refuses to move it below itself", async () => {
  assert.equal((await godot("node.move", { path: "Hero", index: 0 })).index, 0);
  assert.equal((await get(".")).children[0], "Hero");
  const below = { path: "Actors", parent_path: "Actors/Coin" };
  await godot.fails("node.move", below, "node.cycle_detected");
  const lost = { path: "Actors", parent_path: "Nope" };
  await godot.fails("node.move", lost, "scene.node_path_not_found");
  await godot.fails("node.move", { path: ".", parent_path: "Actors" }, "node.is_root");
});

test("deletes a node with what is below it and reports the cut connections", async () => {
  const deleted = await godot("node.delete", { path: "Hero" });
  assert.equal(deleted.node_count, 3);
  assert.deepEqual(deleted.removed_connections.sort(), [
    "Hero.died -> World._on_player_died",
    "UI/Start.pressed -> Hero._on_button_pressed",
  ]);
  assert.doesNotMatch(scene(), /name="Hero"|\[connection/);
  await godot.fails("node.delete", { path: "." }, "node.is_root");
  await godot.fails("node.delete", { path: "Hero" }, "scene.node_path_not_found");
});

test("attaches a script, replaces it only on request and detaches it", async () => {
  const attach = (params) => godot("node.attach_script", { path: "Camera2", ...params });
  assert.equal((await attach({ script_path: "enemy.gd" })).script, "res://enemy.gd");
  assert.match(scene(), /name="Camera2"[^\]]*\]\nscript = ExtResource/);
  assert.equal((await get("Camera2", { properties: ["hp"] })).properties.hp, 3);
  const again = { path: "Camera2", script_path: "main.gd" };
  await godot.fails("node.attach_script", again, "node.script_already_attached");
  assert.equal((await attach({ script_path: "main.gd", replace: true })).script, "res://main.gd");
  assert.equal((await godot("node.detach_script", { path: "Camera2" })).detached, "res://main.gd");
  assert.equal((await get("Camera2")).script, null);
  await godot.fails("node.detach_script", { path: "Camera2" }, "node.no_script");

  const wrong = { path: "UI", script_path: "actors/player.gd" };
  await godot.fails("node.attach_script", wrong, "node.wrong_type");
  const gone = { path: "UI", script_path: "nope.gd" };
  await godot.fails("node.attach_script", gone, "script.path_not_found");
});

test("evaluates an expression on a node without keeping what it changed", async () => {
  const sum = { path: "UI/Start", expression: "size.x + extra", inputs: { extra: 1 } };
  assert.equal((await godot("node.evaluate_expression", sum)).value, 101);
  const before = scene();
  await godot("node.evaluate_expression", { path: "UI/Start", expression: "set_text('Changed')" });
  assert.equal((await get("UI/Start", { properties: ["text"] })).properties.text, "Start");
  assert.equal(scene(), before);
  const bad = { path: ".", expression: "1 +" };
  await godot.fails("node.evaluate_expression", bad, "expression.parse_error");
  const os = { path: ".", expression: "OS.get_name()" };
  await godot.fails("node.evaluate_expression", os, "expression.execute_error");
  godot.takeErrors();
});
