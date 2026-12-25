import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const broken = `[gd_scene load_steps=2 format=3]

[ext_resource type="Texture2D" path="res://gone.png" id="1"]

[node name="Broken" type="Sprite2D"]
texture = ExtResource("1")
`;
const orphaned = `[gd_scene format=3]

[node name="Orphaned" type="Node2D"]

[node name="Start" type="Button" parent="."]

[connection signal="pressed" from="Start" to="." method="nope"]
`;

const godot = await openProject({
  files: { "model.gltf": '{"asset":{"version":"2.0"}}', "orphaned.tscn": orphaned },
});
after(() => godot.close());

const open = (path) => godot("scene.open", { path });
const names = (node) => node.children?.map((child) => child.name) ?? [];
const tree = async (params) => (await godot("scene.get_tree", params)).tree;

test("lists the scenes, by pattern and with 3D models on request", async () => {
  const all = await godot("scene.list");
  const paths = (answer) => answer.scenes.map((scene) => scene.path);
  assert.deepEqual(paths(all), [
    "res://actors/player.tscn",
    "res://main.tscn",
    "res://orphaned.tscn",
  ]);
  assert.equal(all.open, "res://main.tscn");
  assert.equal(all.scenes[1].uid, "uid://bmain0000001");
  const actors = await godot("scene.list", { pattern: "res://actors/**/*.tscn" });
  assert.deepEqual(paths(actors), ["res://actors/player.tscn"]);
  const models = await godot("scene.list", { pattern: "*.gltf", include_imported: true });
  assert.deepEqual(paths(models), ["res://model.gltf"]);
});

test("describes a scene file without opening it", async () => {
  const scene = await godot("scene.get", { path: "actors/player.tscn" });
  assert.equal(scene.root_name, "Player");
  assert.equal(scene.root_type, "CharacterBody2D");
  assert.equal(scene.node_count, 3);
  assert.deepEqual(scene.dependencies, ["res://actors/player.gd"]);
  assert.equal((await godot("scene.list")).open, "res://main.tscn");
  await godot.fails("scene.get", { path: "nope.tscn" }, "scene.path_not_found");
  await godot.fails("scene.get", { path: "../nope.tscn" }, "path.outside_project");
});

test("creates a scene with nodes in it and leaves an existing file alone", async () => {
  const made = await godot("scene.create", {
    path: "levels/level_one.tscn",
    properties: { position: [3, 4] },
    children: [
      { type: "Camera2D" },
      { type: "res://actors/player.tscn", name: "Hero", properties: { speed: 90 } },
      { type: "Node2D", name: "Props", groups: ["props"], children: [{ type: "Sprite2D" }] },
    ],
  });
  assert.equal(made.node_count, 7);
  const text = godot.read("levels/level_one.tscn");
  assert.match(text, /\[node name="LevelOne" type="Node2D"[^\]]*\]\nposition = Vector2\(3, 4\)/);
  const hero = /\[node name="Hero" parent="\."[^\]]*instance=ExtResource[^\]]*\]\nspeed = 90/;
  assert.match(text, hero);
  assert.match(text, /\[node name="Sprite2D" type="Sprite2D" parent="Props"/);
  assert.match(text, /\[node name="Props"[^\]]*groups=\["props"\]/);

  await godot.fails("scene.create", { path: "levels/level_one.tscn" }, "file.exists");
  await godot.fails("scene.create", { path: "levels/level.txt" }, "file.wrong_type");
  await godot.fails("scene.create", { path: "bad.tscn", root_type: "Nope" }, "node.type_unknown");
  assert.equal(godot.exists("bad.tscn"), false);

  await open("levels/level_one.tscn");
  const again = { path: "levels/level_one.tscn", root_type: "Node3D", overwrite: true };
  await godot("scene.create", again);
  assert.equal((await tree()).type, "Node3D");
});

test("opens a scene and shows its tree, down to the depth asked for", async () => {
  const opened = await open("main.tscn");
  assert.equal(opened.node_count, 9);
  assert.deepEqual(opened.open_scenes, ["res://main.tscn"]);
  const root = await tree({ max_depth: 1 });
  assert.deepEqual(names(root), ["Actors", "Camera", "Anim", "UI"]);
  assert.equal(root.children[0].children, undefined);
  assert.equal(root.children[0].child_count, 1);
  const player = await tree({ path: "Actors/Player", max_children: 1 });
  assert.equal(player.instance_of, "res://actors/player.tscn");
  assert.deepEqual(names(player), ["Shape"]);
  assert.equal(player.child_count, 2);
  await godot.fails("scene.get_tree", { path: "Nope" }, "scene.node_path_not_found");
  await godot.fails("scene.open", { path: "nope.tscn" }, "scene.path_not_found");
});

test("finds nodes by class, script class, group and name", async () => {
  const find = async (selector) => (await godot("scene.find_in_tree", selector)).matches;
  const paths = async (selector) => (await find(selector)).map((match) => match.path);
  assert.deepEqual(await paths({ type: "Player" }), ["Actors/Player"]);
  assert.deepEqual(await paths({ group: "heroes" }), ["Actors/Player"]);
  assert.deepEqual(await paths({ name: "S*", below: "UI" }), ["UI/Start"]);
  const first = await godot("scene.find_in_tree", { type: "Node2D", limit: 2 });
  assert.equal(first.matches.length, 2);
  assert.ok(first.total > 2);
  const [player] = await find({ group: "heroes", include_properties: true });
  assert.equal(player.script, "res://actors/player.gd");
  assert.equal(player.properties.speed, 400);
});

test("places an instance of a scene where it is asked for", async () => {
  const added = await godot("scene.instantiate", {
    source_path: "actors/player.tscn",
    parent_path: "Actors",
    name: "Second",
    index: 0,
    properties: { position: [1, 2] },
  });
  assert.equal(added.path, "Actors/Second");
  assert.deepEqual(names(await tree({ path: "Actors" })), ["Second", "Player"]);
  const text = godot.read("main.tscn");
  assert.match(text, /\[node name="Second" parent="Actors"[^\]]*instance=ExtResource\("1/);
  assert.match(text, /name="Second"[^\n]*\nposition = Vector2\(1, 2\)/);
  await godot.fails("scene.instantiate", { source_path: "main.tscn" }, "scene.cycle");
  await godot.fails("scene.instantiate", { source_path: "nope.tscn" }, "scene.path_not_found");
  await godot("node.delete", { path: "Actors/Second" });
});

test("saves a branch as a scene and can put an instance in its place", async () => {
  const before = godot.read("main.tscn");
  await godot("scene.pack", { path: "UI", output_path: "parts/copy.tscn" });
  assert.match(godot.read("parts/copy.tscn"), /\[node name="Start" type="Button" parent="\."/);
  assert.doesNotMatch(godot.read("parts/copy.tscn"), /connection/);
  assert.equal(godot.read("main.tscn"), before);
  await godot.fails("scene.pack", { path: "UI", output_path: "parts/copy.tscn" }, "file.exists");
  const root = { path: ".", output_path: "all.tscn", replace: true };
  await godot.fails("scene.pack", root, "node.is_root");

  const ui = { path: "UI", output_path: "parts/ui.tscn", replace: true };
  const packed = await godot("scene.pack", ui);
  assert.equal(packed.replaced, "UI");
  const lost = "UI/Start.pressed -> Actors/Player._on_button_pressed";
  assert.deepEqual(packed.lost_connections, [lost]);
  assert.match(godot.read("main.tscn"), /\[node name="UI" parent="\."[^\]]*instance=ExtResource/);
  assert.equal((await tree({ path: "UI" })).instance_of, "res://parts/ui.tscn");
});

test("replaces a node and keeps its name, children, groups and place", async () => {
  await godot("node.modify", { path: "Actors", add_groups: ["crowd"] });
  const replaced = await godot("scene.replace", { path: "Actors", type: "CanvasGroup" });
  assert.equal(replaced.type, "CanvasGroup");
  assert.deepEqual(replaced.lost_connections, []);
  const text = godot.read("main.tscn");
  assert.match(text, /name="Actors" type="CanvasGroup"[^\]]*groups=\["crowd"\]\]/);
  assert.match(text, /name="Actors"[^\n]*\nposition = Vector2\(10, 20\)/);
  assert.match(text, /signal="died" from="Actors\/Player"/);
  const root = await tree();
  assert.equal(names(root)[0], "Actors");
  assert.deepEqual(names(root.children[0]), ["Player"]);

  const alone = { path: "Actors", type: "Node2D", keep_children: false };
  const empty = await godot("scene.replace", alone);
  assert.equal(empty.type, "Node2D");
  assert.equal((await tree({ path: "Actors" })).child_count, 0);
  await godot.fails("scene.replace", { path: ".", type: "Node3D" }, "node.is_root");
  await godot.fails("scene.replace", { path: "Camera", type: "Nope" }, "node.type_unknown");
});

test("saves the open scene under another name and goes on with that file", async () => {
  await open("main.tscn");
  const main = godot.read("main.tscn");
  const saved = await godot("scene.save_as", { path: "other.tscn" });
  assert.equal(saved.path, "res://other.tscn");
  assert.notEqual(saved.uid, "uid://bmain0000001");
  await godot("node.add", { type: "Marker2D", name: "Only" });
  assert.match(godot.read("other.tscn"), /name="Only"/);
  assert.equal(godot.read("main.tscn"), main);
  assert.equal((await godot("scene.save")).path, "res://other.tscn");
  await godot.fails("scene.save_as", { path: "main.tscn" }, "file.exists");
});

test("reports a sound scene, a missing method and a missing file", async () => {
  const sound = await godot("scene.validate", { scene_path: "levels/level_one.tscn" });
  assert.deepEqual(sound.problems, []);
  const orphan = await godot("scene.validate", { scene_path: "orphaned.tscn" });
  assert.equal(orphan.valid, false);
  assert.deepEqual(orphan.problems, [
    {
      problem: "signal connected to a missing method",
      node: "Start",
      signal: "pressed",
      target: ".",
      method: "nope",
    },
  ]);
  godot.write("broken.tscn", broken);
  const missing = await godot("scene.validate", { scene_path: "broken.tscn" });
  assert.equal(missing.valid, false);
  assert.deepEqual(missing.problems, [{ problem: "missing file", file: "res://gone.png" }]);
  godot.takeErrors();
});

test("never saves a scene without a script that has an error", async () => {
  const player = godot.read("actors/player.gd");
  const broken = `${player}\nfunc broken(:\n`;
  const values = { "arena.tscn": /speed = 400\.0/, "actors/player.tscn": /speed = 250\.0/ };
  const hero = { type: "res://actors/player.tscn", properties: { speed: 400 } };
  await godot("scene.create", { path: "arena.tscn", children: [hero] });
  for (const [path, value] of Object.entries(values)) {
    godot.write("actors/player.gd", broken);
    const before = godot.read(path);
    const change = { type: "Marker2D", name: "Mark", scene_path: path };
    const error = await godot.fails("node.add", change, "scene.file_not_loaded");
    assert.deepEqual(error.context.files, ["res://actors/player.gd"]);
    assert.equal(godot.read(path), before);
    const { valid, problems } = await godot("scene.validate", { scene_path: path });
    assert.equal(valid, false);
    assert.equal(problems[0].problem, "script with errors");
    assert.equal(problems[0].file, "res://actors/player.gd");
    assert.equal(problems[0].line, player.split("\n").length + 1);
    // Nothing of the refused change is left in memory.
    assert.equal((await godot("scene.find_in_tree", { name: "Mark" })).total, 0);

    godot.write("actors/player.gd", player);
    await godot("node.add", change);
    assert.match(godot.read(path), /name="Mark"/);
    assert.match(godot.read(path), value);
  }
  godot.takeErrors();
});

test("knows the values of a script that was changed outside Godot", async () => {
  const add = (name) => godot("node.add", { type: "Marker2D", name, scene_path: "knight.tscn" });
  const script = "extends Enemy\n";
  const enemy = "class_name Enemy\nextends Node2D\n\n@export var armor := 1\n";
  godot.write("enemy.gd", enemy);
  godot.write("knight.gd", script);
  await godot("project.refresh");
  await godot("scene.create", { path: "knight.tscn", root_type: "res://knight.gd" });
  await add("First");
  await open("main.tscn");

  godot.write("enemy.gd", `${enemy}@export var shield := 1\n`);
  const scene = godot.read("knight.tscn");
  godot.write("knight.tscn", scene.replace(/(script = .*)/, "$1\nshield = 7"));
  await add("Second");
  assert.match(godot.read("knight.tscn"), /shield = 7/);

  // The scene is open, and the script it does not name itself breaks and is repaired.
  godot.write("enemy.gd", "class_name Enemy\nextends Nothing\n");
  const refused = { type: "Marker2D", scene_path: "knight.tscn" };
  const error = await godot.fails("node.add", refused, "scene.file_not_loaded");
  assert.deepEqual(error.context.files, ["res://knight.gd"]);
  godot.write("enemy.gd", `${enemy}@export var shield := 1\n@export var sword := 1\n`);
  await godot("node.modify", { path: ".", properties: { sword: 3 } });
  assert.match(godot.read("knight.tscn"), /shield = 7/);
  assert.match(godot.read("knight.tscn"), /sword = 3/);
  godot.takeErrors();
});

test("closes the scene, after which tools ask for one", async () => {
  await open("main.tscn");
  assert.equal((await godot("scene.close")).closed, "res://main.tscn");
  await godot.fails("scene.get_tree", {}, "editor.no_active_scene");
  await godot.fails("scene.save", {}, "editor.no_active_scene");
  await godot.fails("scene.close", {}, "editor.no_active_scene");
  const reopened = await godot("scene.get_tree", { scene_path: "main.tscn" });
  assert.equal(reopened.scene, "res://main.tscn");
});

test("keeps a scene that other files use, unless the deletion is forced", async () => {
  await godot("scene.create", { path: "part.tscn" });
  await godot("scene.create", { path: "user.tscn", children: [{ type: "res://part.tscn" }] });
  const part = { path: "part.tscn" };
  const error = await godot.fails("scene.delete", part, "resource.dependency_block");
  assert.deepEqual(error.context.used_by, ["res://user.tscn"]);
  assert.ok(godot.exists("part.tscn"));
  const forced = await godot("scene.delete", { path: "part.tscn", force: true });
  assert.deepEqual(forced.was_used_by, ["res://user.tscn"]);
  assert.equal(godot.exists("part.tscn"), false);

  await open("other.tscn");
  await godot("scene.delete", { path: "other.tscn" });
  assert.equal(godot.exists("other.tscn"), false);
  await godot.fails("scene.get_tree", {}, "editor.no_active_scene");
  godot.takeErrors();
});
