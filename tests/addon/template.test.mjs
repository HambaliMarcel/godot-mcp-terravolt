import assert from "node:assert/strict";
import { existsSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { after, afterEach, test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
// Saves and settings go to user://, so the project gets a name of its own.
await godot("project.set_settings", {
  settings: { "application/config/name": `terravolt-template-test-${process.pid}` },
});
const userData = (await godot("project.info")).user_data_path;
after(async () => {
  await godot.close();
  rmSync(userData, { recursive: true, force: true });
});
afterEach(() => godot("runtime.stop"));

const start = (scene) => godot("runtime.start_headless", { scene });
const value = async (path, expression) =>
  (await godot("runtime.evaluate", { path, expression })).value;
const set = (path, key, to) => godot("runtime.set_property", { path, key, value: to });
const hold = (action, ms) =>
  godot("runtime.simulate_sequence", { sequence: [{ action, hold_ms: ms }] });
const press = (action) => godot("runtime.send_input", { events: [{ type: "action", action }] });
const release = (action) =>
  godot("runtime.send_input", { events: [{ type: "action", action, pressed: false }] });
const tap = async (action) => {
  await press(action);
  await sleep(50);
  await release(action);
  await sleep(50);
};
const click = (text) => godot("runtime.click_ui", { selector: { text } });

async function quiet(level = "warning") {
  const { entries } = await godot("runtime.log_tail", { level });
  assert.deepEqual(entries, []);
}

/** A scene with one instance of each of the given scenes. */
async function level(path, sources, root_type = "Node") {
  await godot("scene.create", { path, root_type, root_name: "Level" });
  await godot("scene.open", { path });
  for (const [name, source_path] of Object.entries(sources))
    await godot("scene.instantiate", { source_path, name });
}

test("lists the templates and refuses what it does not know", async () => {
  const { templates } = await godot("template.list");
  assert.deepEqual(
    templates.map((t) => t.template),
    [
      "dialogue",
      "enemy_2d",
      "hud",
      "main_menu",
      "pause_menu",
      "player_2d",
      "player_3d",
      "player_topdown_2d",
      "save_game",
      "settings_menu",
    ],
  );
  const view = templates.find((t) => t.template === "player_3d").options.view;
  assert.deepEqual([view.default, view.values], ["third", ["third", "first"]]);
  await godot.fails("template.create", { template: "nope" }, "template.unknown");
  await godot.fails(
    "template.create",
    { template: "hud", options: { nope: 1 } },
    "template.option_unknown",
  );
  await godot.fails(
    "template.create",
    { template: "hud", options: { max_health: "a" } },
    "value.invalid",
  );
  await godot.fails("template.create", { template: "hud", name: "a b" }, "value.invalid");
  await godot.fails(
    "template.create",
    { template: "hud", folder: "res://../x" },
    "path.outside_project",
  );
});

test("player_2d runs, jumps, and has coyote time and a jump buffer", async () => {
  const made = await godot("template.create", {
    template: "player_2d",
    name: "Hero",
    folder: "res://p2d",
  });
  assert.deepEqual(made.files, [
    "res://p2d/hero.gd",
    "res://p2d/hero.tscn",
    "res://p2d/hero_demo.tscn",
  ]);
  assert.deepEqual(made.added_input_actions, ["move_left", "move_right"]);
  assert.deepEqual(made.kept_input_actions, ["jump"]);
  assert.match(godot.read("p2d/hero_demo.tscn"), /path="res:\/\/p2d\/hero.tscn"/);
  assert.match(godot.read("p2d/hero.tscn"), /\[node name="Hero"/);
  assert.match(godot.read("project.godot"), /move_left=\{/);
  await godot.fails(
    "template.create",
    { template: "player_2d", name: "Hero", folder: "res://p2d" },
    "file.exists",
  );
  await godot("template.create", {
    template: "player_2d",
    name: "Hero",
    folder: "res://p2d",
    overwrite: true,
  });

  await start("res://p2d/hero_demo.tscn");
  await sleep(400);
  assert.equal(await value("Hero", "is_on_floor()"), true);
  const before = await value("Hero", "position.x");
  await hold("move_right", 300);
  assert.ok((await value("Hero", "position.x")) > before + 30);
  await sleep(300);
  const floor = await value("Hero", "position.y");
  await press("jump");
  await sleep(150);
  assert.ok((await value("Hero", "position.y")) < floor - 20);
  await release("jump");
  await sleep(900);

  // Long after leaving the ground there is no jump.
  await set("Hero", "position", [500, -2000]);
  await sleep(300);
  await tap("jump");
  assert.ok((await value("Hero", "velocity.y")) > 0);
  // With a long coyote time there is one.
  await set("Hero", "coyote_time", 30);
  await set("Hero", "position", [0, 60]);
  await sleep(600);
  await set("Hero", "position", [500, -2000]);
  await sleep(200);
  await press("jump");
  await sleep(50);
  assert.ok((await value("Hero", "velocity.y")) < 0);
  await release("jump");
  // A jump pressed in the air happens on landing.
  await set("Hero", "coyote_time", 0.1);
  await set("Hero", "jump_buffer_time", 30);
  await set("Hero", "velocity", [0, 0]);
  await set("Hero", "position", [0, -300]);
  await sleep(200);
  await tap("jump");
  assert.ok((await value("Hero", "_buffer_left")) > 20);
  await sleep(1200);
  assert.ok((await value("Hero", "_buffer_left")) <= 0);
  await quiet();
});

test("player_topdown_2d walks in all directions and stops at walls", async () => {
  await godot("template.create", {
    template: "player_topdown_2d",
    folder: "res://top",
    options: { camera: false },
  });
  assert.doesNotMatch(godot.read("top/player.tscn"), /Camera2D/);
  await start("res://top/player_demo.tscn");
  await hold("move_up", 300);
  assert.ok((await value("Player", "position.y")) < -20);
  await hold("move_right", 2500);
  const x = await value("Player", "position.x");
  assert.ok(x > 250 && x < 300, `x ${x}`);
  await quiet();
});

test("player_3d walks and jumps in third person", async () => {
  await godot("template.create", { template: "player_3d", folder: "res://p3d" });
  await start("res://p3d/player_demo.tscn");
  await sleep(800);
  assert.equal(await value("Player", "is_on_floor()"), true);
  await hold("move_forward", 400);
  assert.ok((await value("Player", "position.z")) < -1);
  await sleep(300);
  const floor = await value("Player", "position.y");
  await press("jump");
  await sleep(200);
  assert.ok((await value("Player", "position.y")) > floor + 0.3);
  assert.equal(await value("Player", "get_node('CameraPivot/SpringArm3D/Camera3D').current"), true);
  await quiet();
});

test("player_3d in first person has the camera in the head", async () => {
  await godot("template.create", {
    template: "player_3d",
    folder: "res://fps",
    options: { view: "first", demo: false },
  });
  assert.equal(godot.exists("fps/player_demo.tscn"), false);
  await level("res://fps/level.tscn", { Player: "res://fps/player.tscn" }, "Node3D");
  await start("res://fps/level.tscn");
  assert.equal(await value("Player", "get_node('CameraPivot/Camera3D').current"), true);
  assert.equal(await value("Player", "get_node('Body').visible"), false);
  await hold("move_right", 200);
  assert.ok((await value("Player", "position.x")) > 0.3);
  await quiet();
});

test("enemy_2d patrols, chases and attacks", async () => {
  await godot("template.create", { template: "enemy_2d", folder: "res://foe" });
  await start("res://foe/enemy_demo.tscn");
  await sleep(500);
  assert.equal(await value("Enemy", "state"), 0);
  const first = await value("Enemy", "position.x");
  await sleep(300);
  assert.notEqual(await value("Enemy", "position.x"), first);
  await set("Target", "position", [30, 60]);
  await sleep(100);
  assert.equal(await value("Enemy", "state"), 1);
  await sleep(2500);
  assert.equal(await value("Enemy", "state"), 2);
  assert.ok((await value("Target", "health")) < 100);
  await set("Target", "position", [700, 60]);
  await sleep(200);
  assert.equal(await value("Enemy", "state"), 0);
  await quiet();
});

test("main_menu opens the game and quits", async () => {
  await godot("template.create", { template: "main_menu", options: { title: 'The "Best" Game' } });
  await start("res://main_menu/main_menu.tscn");
  assert.equal(await value("MainMenu", "get_node('Center/Buttons/Title').text"), 'The "Best" Game');
  await quiet();
  await click("Play");
  assert.equal(
    (await godot("runtime.list_nodes", { max_depth: 0 })).current_scene,
    "res://main.tscn",
  );
  await quiet("error");

  await godot("runtime.stop");
  await start("res://main_menu/main_menu.tscn");
  // The game is gone before it can answer the click.
  await godot.fails("runtime.click_ui", { selector: { text: "Quit" } }, "runtime.game_ended");
  await sleep(500);
  assert.equal((await godot("runtime.status")).running, false);

  await godot("template.create", {
    template: "main_menu",
    folder: "res://m2",
    options: { game_scene: "res://nope.tscn" },
  });
  await start("res://m2/main_menu.tscn");
  await godot.fails("runtime.click_ui", { selector: { text: "Play" } }, "runtime.ui_disabled");
});

test("pause_menu pauses and works while the game is paused", async () => {
  await godot("template.create", { template: "pause_menu" });
  await level("res://pause_menu/level.tscn", { PauseMenu: "res://pause_menu/pause_menu.tscn" });
  await start("res://pause_menu/level.tscn");
  assert.equal(await value("PauseMenu", "visible"), false);
  await tap("pause");
  assert.equal(await value("PauseMenu", "get_tree().paused"), true);
  assert.equal(await value("PauseMenu", "visible"), true);
  await godot.fails(
    "runtime.click_ui",
    { selector: { text: "Main menu" } },
    "runtime.ui_not_found",
  );
  await click("Resume");
  assert.equal(await value("PauseMenu", "get_tree().paused"), false);
  await tap("pause");
  await tap("pause");
  assert.equal(await value("PauseMenu", "get_tree().paused"), false);
  await quiet();
});

test("settings_menu changes volume and fullscreen and remembers them", async () => {
  const made = await godot("template.create", { template: "settings_menu" });
  assert.deepEqual(made.autoloads, { GameSettings: "res://settings_menu/game_settings.gd" });
  const scene = "res://settings_menu/settings_menu.tscn";
  const slider = "SettingsMenu/Center/Rows/Volumes/Master/Slider";
  await start(scene);
  assert.equal(await value(slider, "value"), 1);
  await set(slider, "value", 0.5);
  assert.ok(Math.abs((await value("/root/GameSettings", "get_volume('Master')")) - 0.5) < 0.001);
  await click("Fullscreen");
  await click("VSync");
  const vsync = await value("/root/GameSettings", "is_vsync()");
  await click("Back");
  assert.equal(await value("SettingsMenu", "visible"), false);
  await quiet();
  await godot("runtime.stop");

  await start(scene);
  assert.equal(await value(slider, "value"), 0.5);
  assert.equal(await value("/root/GameSettings", "is_fullscreen()"), true);
  assert.equal(await value("/root/GameSettings", "is_vsync()"), vsync);
  await quiet();
  await godot("runtime.stop");

  writeFileSync(join(userData, "settings.cfg"), "[audio\nMaster=");
  await start(scene);
  assert.equal(await value(slider, "value"), 1);
  rmSync(join(userData, "settings.cfg"));
});

test("hud shows health and score", async () => {
  await godot("template.create", { template: "hud", options: { max_health: 50 } });
  await level("res://hud/level.tscn", { A: "res://hud/hud.tscn", B: "res://hud/hud.tscn" });
  await start("res://hud/level.tscn");
  await value("B", "follow(get_node('../A'))");
  await godot("runtime.call_method", { path: "A", method: "take_damage", args: [20] });
  await godot("runtime.call_method", { path: "A", method: "add_score", args: [7] });
  for (const hud of ["A", "B"]) {
    assert.equal(await value(hud, "health"), 30);
    assert.equal(await value(hud, "get_node('Margin/Rows/HealthBar').value"), 30);
    assert.equal(await value(hud, "get_node('Margin/Rows/HealthBar').max_value"), 50);
    assert.equal(await value(hud, "get_node('Margin/Rows/Score').text"), "Score: 7");
  }
  await godot("runtime.call_method", { path: "A", method: "heal", args: [999] });
  assert.equal(await value("A", "health"), 50);
  await quiet();
});

test("dialogue types the text, offers choices and ends", async () => {
  await godot("template.create", { template: "dialogue" });
  await start("res://dialogue_box/dialogue_box.tscn");
  const box = "DialogueBox";
  assert.equal(await value(box, "visible"), true);
  assert.equal(await value(box, "is_typing()"), true);
  await tap("ui_accept");
  assert.equal(await value(box, "is_typing()"), false);
  assert.equal(await value(box, "line"), 0);
  await tap("ui_accept");
  assert.equal(await value(box, "line"), 1);
  await sleep(1000);
  await click("No");
  assert.equal(await value(box, "line"), 3);
  await sleep(1200);
  await tap("ui_accept");
  assert.equal(await value(box, "visible"), false);
  assert.equal(await value(box, "line"), -1);
  await quiet();
});

test("save_game saves slots and keeps a damaged file", async () => {
  const made = await godot("template.create", { template: "save_game", options: { slots: 2 } });
  assert.deepEqual(made.autoloads, { SaveGame: "res://save_game/save_game.gd" });
  await start("res://main.tscn");
  const save = "/root/SaveGame";
  assert.equal(await value(save, "save_slot(1, {'coins': 5, 'name': 'Ada'})"), 0);
  assert.deepEqual(await value(save, "load_slot(1)"), { coins: 5, name: "Ada" });
  // ERR_PARAMETER_RANGE_ERROR
  assert.equal(await value(save, "save_slot(3, {})"), 5);
  assert.deepEqual(await value(save, "load_slot(2)"), {});
  await quiet("error");

  const file = join(userData, "saves", "slot_1.json");
  for (const broken of ['{"version": 1, "da', "[1, 2]", '{"version": 99, "data": {}}', ""]) {
    writeFileSync(file, broken);
    assert.deepEqual(await value(save, "load_slot(1)"), {});
    assert.equal(await value(save, "is_damaged(1)"), true);
    // ERR_FILE_CORRUPT
    assert.equal(await value(save, "save_slot(1, {'coins': 1})"), 16);
    assert.equal(readFileSync(file, "utf8"), broken);
  }
  assert.equal(await value(save, "save_slot(1, {'coins': 1}, true)"), 0);
  assert.ok(existsSync(`${file}.damaged`));
  assert.deepEqual(await value(save, "load_slot(1)"), { coins: 1 });
  assert.equal(await value(save, "delete_slot(1)"), 0);
  assert.equal(await value(save, "has_slot(1)"), false);
  await quiet("error");
});
