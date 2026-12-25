import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const plugin = `[plugin]
name="Demo"
version="1.2"
script="plugin.gd"
`;
const state = `extends Node

var score := 5
`;

const godot = await openProject({ files: { "addons/demo/plugin.cfg": plugin, "state.gd": state } });
after(() => godot.close());

const config = () => godot.read("project.godot");
const set = (settings, params = {}) => godot("project.set_settings", { settings, ...params });
const get = async (params) => (await godot("project.get_settings", params)).settings;
const autoloads = async () => (await godot("project.list_autoloads")).autoloads;

test("sums up the project", async () => {
  const info = await godot("project.info");
  assert.equal(info.name, "Game One");
  assert.equal(info.main_scene, "res://main.tscn");
  assert.equal(info.open_scene, "res://main.tscn");
  assert.deepEqual(info.autoloads, []);
  assert.deepEqual(info.addons, [
    { name: "Demo", version: "1.2", path: "res://addons/demo/plugin.cfg", enabled: false },
  ]);
  assert.equal(info.files_by_type.tscn, 2);
  assert.equal(info.files_by_type.gd, 3);
});

test("reads the changed settings, named ones or all below a prefix", async () => {
  const changed = await get({});
  assert.equal(changed["application/config/name"].value, "Game One");
  assert.equal(changed["display/window/size/viewport_width"], undefined);
  const named = await get({ names: ["display/window/size/viewport_width"] });
  assert.deepEqual(named, { "display/window/size/viewport_width": { value: 1152, default: 1152 } });
  const below = await get({ prefix: "display/window/size/viewport_" });
  assert.deepEqual(Object.keys(below).sort(), [
    "display/window/size/viewport_height",
    "display/window/size/viewport_width",
  ]);
  await godot.fails("project.get_settings", { names: ["nope/x"] }, "project.setting_unknown");
});

test("writes settings to project.godot, after showing them on request", async () => {
  const wanted = {
    "display/window/size/viewport_width": 800,
    "rendering/environment/defaults/default_clear_color": "#102030",
    "custom/list": [1, 2],
  };
  const before = config();
  const preview = await set(wanted, { dry_run: true });
  assert.equal(preview.dry_run, true);
  assert.equal(preview.changed["display/window/size/viewport_width"].before, 1152);
  assert.equal(config(), before);

  await set(wanted);
  assert.match(config(), /window\/size\/viewport_width=800\n/);
  assert.match(config(), /default_clear_color=Color\(0\.06\d*, 0\.12\d*, 0\.18\d*, 1\)/);
  assert.match(config(), /\[custom\]\n\nlist=\[1, 2\]/);

  await set({ "display/window/size/viewport_width": null, "custom/list": null });
  assert.doesNotMatch(config(), /viewport_width|custom/);
});

test("changes all settings or none, and leaves the protected ones alone", async () => {
  const before = config();
  const half = { "display/window/size/viewport_width": 640, "display/window/size/mode": "x" };
  await godot.fails("project.set_settings", { settings: half }, "value.invalid");
  for (const name of ["autoload/X", "input/jump", "terravolt_mcp/security/allow_execute_script"]) {
    const settings = { "display/window/size/viewport_width": 640, [name]: true };
    await godot.fails("project.set_settings", { settings }, "project.setting_locked");
  }
  assert.equal(config(), before);
  const width = await get({ names: ["display/window/size/viewport_width"] });
  assert.equal(width["display/window/size/viewport_width"].value, 1152);
});

test("chooses the scene the game starts with", async () => {
  const chosen = await godot("project.set_main_scene", { path: "actors/player.tscn" });
  assert.deepEqual(chosen, { before: "res://main.tscn", after: "res://actors/player.tscn" });
  assert.match(config(), /run\/main_scene="res:\/\/actors\/player\.tscn"/);
  await godot.fails("project.set_main_scene", { path: "nope.tscn" }, "scene.path_not_found");
  await godot("project.set_main_scene", { path: "main.tscn" });
});

test("adds an autoload that scripts can use at once, and removes it", async () => {
  const added = await godot("project.add_autoload", { name: "State", path: "state.gd" });
  assert.deepEqual(added.autoloads, [{ name: "State", path: "res://state.gd", singleton: true }]);
  assert.match(config(), /\[autoload\]\n\nState="\*res:\/\/state\.gd"/);
  godot.write("hud.gd", "extends Label\n\nfunc _ready() -> void:\n\ttext = str(State.score)\n");
  await godot("node.add", { type: "res://hud.gd", name: "Hud" });
  assert.deepEqual((await godot("scene.validate")).problems, []);
  await godot("node.delete", { path: "Hud" });

  const plain = { name: "Plain", path: "main.tscn", singleton: false };
  const both = await godot("project.add_autoload", plain);
  assert.equal(both.autoloads[1].singleton, false);
  assert.match(config(), /Plain="res:\/\/main\.tscn"/);
  await godot("project.remove_autoload", { name: "Plain" });
  const left = await godot("project.remove_autoload", { name: "State" });
  assert.deepEqual(left.autoloads, []);
  assert.doesNotMatch(config(), /\[autoload\]/);
  await godot.fails("project.remove_autoload", { name: "State" }, "project.autoload_unknown");
});

test("refuses an autoload with a taken or unusable name, or a file that can't be one", async () => {
  const add = (name, path, symbol) => godot.fails("project.add_autoload", { name, path }, symbol);
  await add("Node", "state.gd", "project.autoload_name_taken");
  await add("Player", "state.gd", "project.autoload_name_taken");
  await add("a b", "state.gd", "project.autoload_name_invalid");
  await add("Missing", "nope.gd", "project.autoload_path_not_found");
  await add("Config", "addons/demo/plugin.cfg", "project.autoload_invalid");
  assert.deepEqual(await autoloads(), []);
  godot.takeErrors();
});

test("does not write settings while override.cfg would end up in them", async () => {
  godot.write("override.cfg", "");
  const before = config();
  const settings = { "display/window/size/viewport_width": 640 };
  await godot.fails("project.set_settings", { settings }, "project.has_override");
  assert.equal(config(), before);
});

test("picks up files that were added or changed outside Godot", async () => {
  const main = godot.read("main.tscn");
  await godot("scene.get_tree");
  godot.write("enemy.gd", "class_name Enemy\nextends Node2D\n\n@export var hp := 3\n");
  godot.write("main.tscn", `${main.trimEnd()}\n\n[node name="Outside" type="Node" parent="."]\n`);
  const answer = await godot("project.refresh", { reload_scene: true });
  assert.deepEqual(answer, { scene: "res://main.tscn", scene_reloaded: true });
  const { tree } = await godot("scene.get_tree");
  assert.equal(tree.children.at(-1).name, "Outside");
  await godot("node.add", { type: "Enemy", name: "Foe", properties: { hp: 9 } });
  const foe = /name="Foe" type="Node2D"[^\]]*\]\nscript = [^\n]*\nhp = 9/;
  assert.match(godot.read("main.tscn"), foe);
});
