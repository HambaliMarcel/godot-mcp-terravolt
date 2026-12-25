import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(() => godot.close());

const tree = { path: "Tree" };

test("gives a tree without a root a state machine and adds states", async () => {
  await godot("node.add", {
    type: "AnimationTree",
    name: "Tree",
    properties: { anim_player: "../Anim" },
  });
  assert.equal((await godot("animation_tree.describe", tree)).root, null);
  const first = await godot("animation_tree.add_state", {
    ...tree,
    name: "idle",
    animation: "walk",
  });
  assert.equal(first.created_root, true);
  await godot("animation_tree.add_state", {
    ...tree,
    name: "run",
    animation: "walk",
    position: [600, 200],
  });
  await godot("animation_tree.add_state", { ...tree, name: "air", type: "state_machine" });
  await godot("animation_tree.add_state", {
    ...tree,
    name: "jump",
    animation: "walk",
    machine: "air",
  });
  await godot("animation_tree.add_state", { ...tree, name: "mix", type: "blend_tree" });
  await godot.fails(
    "animation_tree.add_state",
    { ...tree, name: "idle", animation: "walk" },
    "animation_tree.state_exists",
  );
  await godot.fails(
    "animation_tree.add_state",
    { ...tree, name: "x", animation: "nope" },
    "animation.not_found",
  );
  await godot.fails("animation_tree.add_state", { ...tree, name: "x" }, "protocol.invalid_params");
  await godot.fails(
    "animation_tree.add_state",
    { ...tree, name: "x", animation: "walk", machine: "mix" },
    "animation_tree.not_a_state_machine",
  );
  assert.match(godot.read("main.tscn"), /states\/run\/position = Vector2\(600, 200\)/);
});

test("adds transitions and describes the whole tree", async () => {
  await godot("animation_tree.add_transition", {
    ...tree,
    from: "Start",
    to: "idle",
    advance_mode: "auto",
  });
  const run = await godot("animation_tree.add_transition", {
    ...tree,
    from: "idle",
    to: "run",
    advance_condition: "moving",
    xfade_time: 0.25,
  });
  assert.equal(run.advance_mode, "auto");
  await godot("animation_tree.add_transition", {
    ...tree,
    from: "run",
    to: "idle",
    switch_mode: "at_end",
  });
  await godot("animation_tree.add_transition", {
    ...tree,
    from: "Start",
    to: "jump",
    machine: "air",
  });
  await godot.fails(
    "animation_tree.add_transition",
    { ...tree, from: "idle", to: "run" },
    "animation_tree.transition_exists",
  );
  await godot.fails(
    "animation_tree.add_transition",
    { ...tree, from: "idle", to: "nope" },
    "animation_tree.state_not_found",
  );
  await godot.fails(
    "animation_tree.add_transition",
    { ...tree, from: "End", to: "run" },
    "value.invalid",
  );

  const described = await godot("animation_tree.describe", tree);
  assert.equal(described.root, "state_machine");
  assert.equal(described.parameters["parameters/conditions/moving"], false);
  assert.deepEqual(
    described.graphs.map((g) => g.path),
    ["", "air", "mix"],
  );
  const [root, air] = described.graphs;
  assert.deepEqual(root.states.map((s) => s.name).sort(), ["air", "idle", "mix", "run"]);
  assert.deepEqual(root.transitions[1], {
    from: "idle",
    to: "run",
    advance_mode: "auto",
    switch_mode: "immediate",
    xfade_time: 0.25,
    advance_condition: "moving",
  });
  assert.equal(air.states[0].animation, "walk");
});

test("node.modify sets parameters of the tree and they are saved", async () => {
  await godot("node.modify", { ...tree, properties: { "parameters/conditions/moving": true } });
  assert.match(godot.read("main.tscn"), /parameters\/conditions\/moving = true/);
  assert.equal(
    (await godot("animation_tree.describe", tree)).parameters["parameters/conditions/moving"],
    true,
  );
  await godot("node.modify", { ...tree, properties: { "parameters/conditions/moving": false } });
});

test("travels in the running game and tells where it is", async () => {
  await godot("runtime.start_headless", { scene: "res://main.tscn" });
  let now = await godot("animation_tree.travel", tree);
  assert.equal(now.state, "idle");
  assert.equal(now.playing, true);
  now = await godot("animation_tree.travel", { ...tree, state: "run", wait_ms: 500 });
  assert.equal(now.state, "run");
  assert.ok(now.position > 0);
  await godot.fails(
    "animation_tree.travel",
    { ...tree, state: "nope" },
    "animation_tree.state_not_found",
  );
  await godot.fails(
    "animation_tree.travel",
    { ...tree, machine: "mix" },
    "animation_tree.not_a_state_machine",
  );
  await godot("runtime.stop");
});

test("removes transitions and states", async () => {
  await godot("animation_tree.remove_transition", { ...tree, from: "run", to: "idle" });
  await godot.fails(
    "animation_tree.remove_transition",
    { ...tree, from: "run", to: "idle" },
    "animation_tree.transition_not_found",
  );
  const removed = await godot("animation_tree.remove_state", { ...tree, name: "run" });
  assert.deepEqual(removed.removed_transitions, [{ from: "idle", to: "run" }]);
  assert.doesNotMatch(godot.read("main.tscn"), /states\/run\//);
  await godot.fails(
    "animation_tree.remove_state",
    { ...tree, name: "Start" },
    "animation_tree.state_not_found",
  );
});
