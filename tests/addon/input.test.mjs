import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const hero = `extends Node


func _process(_delta: float) -> void:
	if Input.is_action_pressed("jump") or Input.is_action_just_pressed(&'jump'):
		print("jump!", "jumping") # "jump"
`;
const ui = `[gd_scene format=3]

[sub_resource type="InputEventAction" id="e"]
action = &"jump"

[node name="jump" type="Button"]
text = "jump"
metadata/action = "jump"
`;

const godot = await openProject({ files: { "res://hero.gd": hero, "res://ui.tscn": ui } });
after(() => godot.close());

const action = async (name, include_builtin = false) => {
  const { actions } = await godot("input.list_actions", { include_builtin });
  return actions.find((a) => a.name === name);
};
const events = [
  { key: "Space" },
  { key: "W", physical: true, shift: true },
  { mouse_button: "right", ctrl: true },
  { joy_button: "a" },
  { joy_axis: "left_x", direction: -1 },
];

test("lists the actions of the project, and Godot's on request", async () => {
  const { actions } = await godot("input.list_actions");
  assert.deepEqual(actions, [{ name: "jump", deadzone: 0.5, events: [], builtin: false }]);
  assert.equal((await action("ui_accept", true)).builtin, true);
});

test("adds an action whose events are saved for every device", async () => {
  const added = await godot("input.add_action", { name: "dash", events });
  assert.deepEqual(added.events, events);
  assert.equal(added.deadzone, 0.2);
  const project = godot.read("project.godot");
  assert.match(project, /dash=\{\n"deadzone": 0\.2,/);
  assert.equal(project.match(/"device": ?-1/g).length, 5);
  assert.doesNotMatch(project, /"pressed": true/);
  assert.deepEqual((await action("dash")).events, events);
  await godot.fails("input.add_action", { name: "dash" }, "input.action_exists");
  await godot.fails("input.add_action", { name: "a/b" }, "value.invalid");
  await godot.fails(
    "input.add_action",
    { name: "x", events: [{ key: "Nope" }] },
    "input.event_invalid",
  );
  await godot.fails(
    "input.add_action",
    { name: "x", events: [{ joy_button: "zz" }] },
    "input.event_invalid",
  );
});

test("replaces events and keeps the deadzone", async () => {
  const set = await godot("input.set_action_events", { name: "jump", events: [{ key: "Up" }] });
  assert.deepEqual(set, { name: "jump", deadzone: 0.5, events: [{ key: "Up" }], builtin: false });
  await godot.fails(
    "input.set_action_events",
    { name: "nope", events: [] },
    "input.action_unknown",
  );
});

test("renames an action and the whole strings that name it", async () => {
  const dry = await godot("input.rename_action", { from: "jump", to: "hop", dry_run: true });
  assert.deepEqual(
    dry.uses.map((u) => [u.file, u.line]),
    [
      ["res://hero.gd", 5],
      ["res://hero.gd", 5],
      ["res://ui.tscn", 4],
      ["res://ui.tscn", 8],
    ],
  );
  assert.equal(godot.read("hero.gd"), hero);
  await godot("input.rename_action", { from: "jump", to: "hop" });
  assert.equal(
    godot.read("hero.gd"),
    hero.replace('pressed("jump")', 'pressed("hop")').replace("&'jump'", "&'hop'"),
  );
  assert.equal(
    godot.read("ui.tscn"),
    ui.replace('&"jump"', '&"hop"').replace('action = "jump"', 'action = "hop"'),
  );
  const project = godot.read("project.godot");
  assert.match(project, /hop=\{/);
  assert.doesNotMatch(project, /\njump=/);
  await godot.fails("input.rename_action", { from: "hop", to: "dash" }, "input.action_exists");
  await godot.fails("input.rename_action", { from: "ui_accept", to: "ok" }, "input.action_builtin");
});

test("keeps an action that scripts use", async () => {
  const error = await godot.fails("input.remove_action", { name: "hop" }, "input.action_in_use");
  assert.equal(error.context.uses.length, 4);
  const removed = await godot("input.remove_action", { name: "hop", force: true });
  assert.equal(removed.still_used_in.length, 4);
  await godot("input.remove_action", { name: "dash" });
  assert.doesNotMatch(godot.read("project.godot"), /dash=|hop=/);
  await godot.fails("input.remove_action", { name: "dash" }, "input.action_unknown");
  await godot.fails("input.remove_action", { name: "ui_up" }, "input.action_builtin");
});
