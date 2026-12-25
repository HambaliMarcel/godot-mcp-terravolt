import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(() => godot.close());

const anim = { path: "Anim", animation: "walk" };

test("lists the players with their animations and reads the tracks", async () => {
  const { players } = await godot("animation.list");
  assert.deepEqual(players[0].animations, [{ name: "walk", length: 1, loop: "none", tracks: 1 }]);
  const walk = await godot("animation.get", anim);
  assert.equal(walk.tracks[0].target, "Actors/Player:position");
  assert.deepEqual(walk.tracks[0].keys[1], { time: 1, value: { x: 100, y: 0 }, transition: 1 });
  await godot.fails("animation.get", { path: "Anim", animation: "nope" }, "animation.not_found");
  await godot.fails("animation.get", { path: "Camera", animation: "walk" }, "node.wrong_type");
});

test("creates an animation with tracks in a new library, saved with the scene", async () => {
  const made = await godot("animation.create", {
    path: "Anim",
    animation: "fx/blink",
    loop: "pingpong",
    tracks: [
      {
        target: "Camera:zoom",
        keys: [
          { time: 0, value: [1, 1] },
          { time: 0.5, value: [2, 2], transition: 0.5 },
        ],
      },
      { target: "UI/Start:visible", keys: [{ time: 0.25, value: false }] },
      { target: "Camera:offset:x", type: "bezier", keys: [{ time: 0, value: 3 }] },
      {
        target: "Actors/Player",
        type: "method",
        keys: [{ time: 0.1, value: { method: "set_process", args: [false] } }],
      },
    ],
  });
  assert.deepEqual(made, { animation: "fx/blink", length: 0.5, tracks: 4 });
  const scene = godot.read("main.tscn");
  assert.match(scene, /libraries\/fx = /);
  assert.match(scene, /NodePath\("Camera:zoom"\)/);
  assert.match(scene, /loop_mode = 2/);
  const blink = await godot("animation.get", { path: "Anim", animation: "fx/blink" });
  assert.deepEqual(
    blink.tracks.map((t) => t.type),
    ["value", "value", "bezier", "method"],
  );
  assert.equal(blink.tracks[1].update, "discrete");
  assert.deepEqual(blink.tracks[0].keys[1].value, { x: 2, y: 2 });
  assert.deepEqual(blink.tracks[3].keys[0].value, { method: "set_process", args: [false] });
  await godot.fails(
    "animation.create",
    { path: "Anim", animation: "walk" },
    "animation.name_exists",
  );
});

test("refuses targets and values that don't fit, and leaves the animation as it was", async () => {
  const add = (extra) => ({ ...anim, keys: [{ time: 0, value: 1 }], ...extra });
  await godot.fails(
    "animation.add_track",
    add({ target: "Nope:position" }),
    "scene.node_path_not_found",
  );
  await godot.fails("animation.add_track", add({ target: "Camera:nope" }), "node.property_unknown");
  await godot.fails("animation.add_track", add({ target: "Camera:zoom" }), "value.invalid");
  await godot.fails(
    "animation.add_track",
    add({ target: "Camera", type: "audio" }),
    "node.wrong_type",
  );
  await godot.fails(
    "animation.add_track",
    add({ target: "Actors/Player:position" }),
    "animation.track_exists",
  );
  await godot.fails(
    "animation.add_track",
    { ...anim, target: "Camera:zoom", keys: [{ time: 2, value: [1, 1] }] },
    "animation.key_after_end",
  );
  assert.equal((await godot("animation.get", anim)).tracks.length, 1);
});

test("adds a track and sets keys by index or target", async () => {
  const added = await godot("animation.add_track", {
    ...anim,
    target: "Camera:position:x",
    interpolation: "nearest",
    keys: [{ time: 0, value: 4 }],
  });
  assert.deepEqual(added, { track: 1, keys: 1 });
  let set = await godot("animation.set_keyframes", {
    ...anim,
    track: "Camera:position:x",
    keys: [
      { time: 0, value: 5 },
      { time: 1.5, value: 6 },
    ],
    length: 2,
  });
  assert.deepEqual(set, { track: 1, keys: 2, length: 2 });
  set = await godot("animation.set_keyframes", {
    ...anim,
    track: 1,
    keys: [{ time: 1, value: 9 }],
    replace: true,
  });
  assert.equal(set.keys, 1);
  const walk = await godot("animation.get", anim);
  assert.equal(walk.tracks[1].interpolation, "nearest");
  assert.deepEqual(walk.tracks[1].keys, [{ time: 1, value: 9, transition: 1 }]);
  assert.equal(walk.tracks[0].keys.length, 2);
  assert.match(godot.read("main.tscn"), /NodePath\("Camera:position:x"\)/);
  await godot.fails(
    "animation.set_keyframes",
    { ...anim, track: 7, keys: [] },
    "animation.track_not_found",
  );
});

test("plays, pauses, seeks and stops in the running game", async () => {
  await godot("runtime.start_headless", { scene: "res://main.tscn" });
  const player = { path: "Anim" };
  let now = await godot("animation.play", { ...player, animation: "walk", speed: 0.5 });
  assert.equal(now.animation, "walk");
  assert.equal(now.playing, true);
  assert.equal(now.speed, 0.5);
  now = await godot("animation.play", { ...player, action: "pause" });
  assert.equal(now.playing, false);
  assert.ok(now.position >= 0);
  now = await godot("animation.play", { ...player, action: "seek", seek: 0.75 });
  assert.equal(now.position, 0.75);
  now = await godot("animation.play", { ...player, action: "stop" });
  assert.equal(now.playing, false);
  now = await godot("animation.play", { ...player, animation: "walk", backwards: true });
  assert.equal(now.playing, true);
  assert.ok(now.position > 1, `position ${now.position}`);
  assert.equal(now.speed, -1);
  await godot.fails("animation.play", { ...player, animation: "nope" }, "animation.not_found");
  await godot("runtime.stop");
});
