import assert from "node:assert/strict";
import { after, before, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const arenaScript = `extends Node2D

signal scored(points: int)

var score := 0
var clicks := 0
var frames := 0
var keys: Array[String] = []
var jumps := 0


func _ready() -> void:
	scored.connect(func(points: int) -> void: score += points)
	$Start.pressed.connect(func() -> void: clicks += 1)
	print("arena ready ", OS.get_cmdline_user_args())


func _process(_delta: float) -> void:
	frames += 1
	if Input.is_action_just_pressed("jump"):
		jumps += 1


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		keys.append(OS.get_keycode_string(event.keycode))


func complain() -> void:
	push_warning("careful")
	push_error("boom")
`;
const arena = `[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://arena.gd" id="1"]

[node name="Arena" type="Node2D"]
script = ExtResource("1")

[node name="Start" type="Button" parent="."]
offset_right = 100.0
offset_bottom = 40.0
text = "Start"

[node name="Locked" type="Button" parent="."]
offset_top = 50.0
offset_right = 100.0
offset_bottom = 90.0
disabled = true
text = "Locked"

[node name="Walker" type="CharacterBody2D" parent="."]
position = Vector2(0, 200)

[node name="Goal" type="Marker2D" parent="."]
position = Vector2(100, 200)
`;

const godot = await openProject({
  files: { "arena.gd": arenaScript, "arena.tscn": arena, "garbage.tscn": "not a scene" },
});
after(async () => {
  await godot("runtime.stop");
  godot.takeErrors();
  await godot.close();
});
before(() => godot("runtime.start_headless", { scene: "arena.tscn", args: ["--level", "2"] }));

const run = (method, params) => godot(`runtime.${method}`, params);
const value = async (expression, path = "Arena") =>
  (await run("evaluate", { path, expression })).value;
const fails = (method, params, symbol) => godot.fails(`runtime.${method}`, params, symbol);

test("says that the game runs and shows its nodes", async () => {
  const status = await run("status");
  assert.equal(status.running, true);
  assert.equal(status.mode, "headless");
  assert.ok(status.pid > 0);
  const { current_scene, tree } = await run("list_nodes", { max_depth: 2 });
  assert.equal(current_scene, "res://arena.tscn");
  const scene = tree.children.find((node) => node.name === "Arena");
  assert.deepEqual(
    scene.children.map((node) => node.name),
    ["Start", "Locked", "Walker", "Goal"],
  );
  const branch = await run("list_nodes", { root: "Arena/Start" });
  assert.equal(branch.node_count, 1);
  await fails("list_nodes", { root: "Nope" }, "scene.node_path_not_found");
});

test("inspects a running node, with the variables of its script", async () => {
  const node = await run("inspect_node", { path: "/root/Arena", include_signals: true });
  assert.equal(node.script, "res://arena.gd");
  assert.equal(node.properties.score, 0);
  assert.ok(node.signals.includes("scored"));
  const asked = await run("inspect_node", { path: "Walker", properties: ["position"] });
  assert.deepEqual(asked.properties, { position: { x: 0, y: 200 } });
  await fails("inspect_node", { path: "Walker", properties: ["nope"] }, "node.property_unknown");
});

test("evaluates, sets properties and calls methods in the game, not in the file", async () => {
  const file = godot.read("arena.tscn");
  const sum = { path: "Goal", expression: "position.x + extra", inputs: { extra: 1 } };
  assert.equal((await run("evaluate", sum)).value, 101);
  await run("set_property", { path: "Goal", key: "position:x", value: 120 });
  assert.equal(await value("position.x", "Goal"), 120);
  await run("set_property", { path: "Goal", key: "position", value: [100, 200] });
  const added = await run("call_method", { path: "Arena", method: "get_child_count" });
  assert.equal(added.returned, 4);
  assert.equal(godot.read("arena.tscn"), file);

  await fails("evaluate", { path: "Arena", expression: "1 +" }, "expression.parse_error");
  await fails("evaluate", { path: "Nope", expression: "1" }, "scene.node_path_not_found");
  await fails("set_property", { path: "Goal", key: "position", value: "x" }, "value.invalid");
  await fails("call_method", { path: "Arena", method: "nope" }, "node.method_unknown");
  const extra = { path: "Arena", method: "complain", args: [1] };
  await fails("call_method", extra, "protocol.invalid_params");
});

test("emits a signal with its arguments", async () => {
  const emitted = await run("emit_signal", { path: "Arena", signal: "scored", args: [7] });
  assert.deepEqual(emitted, { emitted: true, listeners: 1 });
  assert.equal(await value("score"), 7);
  await fails("emit_signal", { path: "Arena", signal: "scored" }, "protocol.invalid_params");
  await fails("emit_signal", { path: "Arena", signal: "nope" }, "signal.unknown");
});

test("clicks a button by its text or its path", async () => {
  const clicked = await run("click_ui", { selector: { text: "Start", type: "Button" } });
  assert.equal(clicked.clicked, "/root/Arena/Start");
  await run("click_ui", { selector: { path: "Arena/Start" }, wait_after_ms: 0 });
  assert.equal(await value("clicks"), 2);
  await fails("click_ui", { selector: { text: "Locked" } }, "runtime.ui_disabled");
  await fails("click_ui", { selector: { text: "Nope" } }, "runtime.ui_not_found");
});

test("records the input that is sent and replays it", async () => {
  await fails("replay_inputs", {}, "runtime.recording_empty");
  await fails("record_inputs", { action: "stop" }, "runtime.recording_not_active");
  await run("record_inputs", { action: "start" });
  const events = [
    { type: "key", key: "A" },
    { type: "key", key: "A", pressed: false },
    { type: "key", key: "B" },
    { type: "key", key: "B", pressed: false },
  ];
  assert.equal((await run("send_input", { events, delay_between_ms: 20 })).sent, 4);
  const recorded = await run("record_inputs", { action: "stop" });
  assert.equal(recorded.event_count, 4);
  assert.equal((await run("replay_inputs", { speed: 4 })).event_count, 4);
  assert.deepEqual((await run("inspect_node", { path: "Arena" })).properties.keys, [
    "A",
    "B",
    "A",
    "B",
  ]);
  const unknown = { events: [{ type: "key", key: "NoSuchKey" }] };
  await fails("send_input", unknown, "input.event_invalid");
});

test("holds actions down one after another, or refuses the whole sequence", async () => {
  const bad = { sequence: [{ action: "jump" }, { action: "fly" }] };
  await fails("simulate_sequence", bad, "input.action_unknown");
  assert.equal(await value("jumps"), 0);
  const sequence = [
    { action: "jump", hold_ms: 100 },
    { action: "jump", hold_ms: 100 },
  ];
  const done = await run("simulate_sequence", { sequence, pace_ms: 50 });
  assert.equal(done.steps, 2);
  assert.ok(done.duration_ms >= 200);
  assert.equal(await value("jumps"), 2);
});

test("walks a node to a place or to another node", async () => {
  const target = { node_path: "Goal" };
  const walked = await run("navigate", { agent_path: "Walker", target, speed: 500 });
  assert.equal(walked.arrived, true);
  assert.ok(walked.distance > 80);
  assert.ok(Math.abs((await value("position.x", "Walker")) - 100) <= 8);
  const back = { agent_path: "Walker", target: { position: [0, 200] }, arrival_radius: 1 };
  await run("navigate", { ...back, speed: 500 });
  assert.ok((await value("position.x", "Walker")) <= 1);

  const slow = { ...back, target: { position: [900, 200] }, speed: 10, timeout_ms: 200 };
  const error = await fails("navigate", slow, "runtime.navigate_timeout");
  assert.ok(error.context.distance_left > 800);
  await fails("navigate", { agent_path: "Start", target }, "node.wrong_type");
});

test("pauses and slows the game, and says what it was before", async () => {
  const changed = await run("set_engine_param", { paused: true, time_scale: 0.5, max_fps: 30 });
  assert.equal(changed.before.paused, false);
  assert.equal(changed.before.time_scale, 1);
  const frames = await value("frames");
  assert.equal((await run("send_input", { events: [{ type: "key", key: "C" }] })).paused, true);
  assert.equal(await value("frames"), frames);
  const restored = await run("set_engine_param", {
    paused: false,
    time_scale: 1,
    max_fps: 0,
    physics_ticks_per_second: 30,
    debug_collisions: true,
  });
  assert.equal(restored.before.paused, true);
  assert.equal(restored.before.time_scale, 0.5);
  assert.equal(restored.before.max_fps, 30);
  assert.equal(restored.before.physics_ticks_per_second, 60);
  assert.equal(restored.before.debug_collisions, false);
});

test("returns what the game printed, by level and from a position", async () => {
  const { entries, position } = await run("log_tail");
  assert.ok(entries.some((e) => e.message === 'arena ready ["--level", "2"]'));
  await run("call_method", { path: "Arena", method: "complain" });
  const since = await run("log_tail", { after: position });
  assert.deepEqual(
    since.entries.map((e) => [e.level, e.message]),
    [
      ["warning", "careful"],
      ["error", "boom"],
    ],
  );
  const errors = await run("log_tail", { level: "error", lines: 1 });
  assert.deepEqual(
    errors.entries.map((e) => e.message),
    ["boom"],
  );
});

test("has no picture without a window, and can't use the play button", async () => {
  await fails("screenshot", {}, "runtime.no_picture");
  await fails("play", {}, "editor.not_available");
});

test("stops the game, after which the tools say that none runs", async () => {
  assert.deepEqual(await run("stop"), { stopped: true });
  assert.deepEqual(await run("status"), { running: false });
  assert.deepEqual(await run("stop"), { stopped: false });
  await fails("list_nodes", {}, "runtime.no_session");
  await fails("evaluate", { path: ".", expression: "1" }, "runtime.no_session");
});

test("starts the main scene, and notices when the game ends by itself", async () => {
  assert.equal((await run("start_headless")).running, true);
  assert.equal((await run("list_nodes", { max_depth: 1 })).current_scene, "res://main.tscn");
  const slow = { path: "Actors/Player", method: "slow" };
  assert.equal((await run("call_method", slow)).returned, "done");
  await run("evaluate", { path: ".", expression: "get_tree().quit()" }).catch(() => {});
  const deadline = Date.now() + 5_000;
  while ((await run("status")).running && Date.now() < deadline);
  assert.equal((await run("status")).running, false);
});

test("says why a game did not start", async () => {
  await fails("start_headless", { scene: "nope.tscn" }, "scene.path_not_found");
  const error = await fails("start_headless", { scene: "garbage.tscn" }, "runtime.spawn_failed");
  assert.match(error.hint, /garbage\.tscn/);
  assert.deepEqual(await run("status"), { running: false });
});
