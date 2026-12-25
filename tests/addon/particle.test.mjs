import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(() => godot.close());

const names = ["dust", "fire", "smoke", "snow", "sparks"];

test("lists the presets", async () => {
  const { presets } = await godot("particle.list_presets");
  assert.deepEqual(
    presets.map((p) => p.name),
    names,
  );
});

test("adds every preset in 2D and 3D, on the GPU and on the CPU", async () => {
  await godot("scene.create", { path: "res://sky.tscn", root_type: "Node3D" });
  for (const preset of names) {
    for (const cpu of [false, true]) {
      const flat = await godot("particle.add_system", {
        scene_path: "res://main.tscn",
        preset,
        cpu,
      });
      assert.equal(flat.type, cpu ? "CPUParticles2D" : "GPUParticles2D");
      const solid = await godot("particle.add_system", {
        scene_path: "res://sky.tscn",
        preset,
        cpu,
      });
      assert.equal(solid.type, cpu ? "CPUParticles3D" : "GPUParticles3D");
    }
  }
  const fire = await godot("node.get", {
    scene_path: "res://main.tscn",
    path: "Fire2",
    properties: ["amount", "gravity", "color_ramp", "texture", "material"],
  });
  assert.equal(fire.properties.amount, 60);
  assert.deepEqual(fire.properties.gravity, { x: 0, y: -60 });
  assert.equal(fire.properties.color_ramp.class, "Gradient");
  assert.equal(fire.properties.material.properties.blend_mode, 1);
  const snow = await godot("node.get", {
    scene_path: "res://sky.tscn",
    path: "Snow",
    properties: ["draw_pass_1", "process_material"],
  });
  assert.equal(snow.properties.draw_pass_1.class, "QuadMesh");
  assert.equal(snow.properties.process_material.properties.emission_shape, 3);
});

test("takes own values, and lists of points for gradients and curves", async () => {
  await godot("scene.open", { path: "res://main.tscn" });
  const added = await godot("particle.add_system", {
    name: "Mine",
    properties: { amount: 5, position: [3, 4] },
    material: {
      spread: 10,
      color_ramp: [[0, "#ff0000"], { offset: 1, color: "#0000ff" }],
      scale_curve: [
        [0, 0],
        [1, 3],
      ],
    },
  });
  assert.deepEqual(added, { path: "Mine", type: "GPUParticles2D" });
  const scene = godot.read("main.tscn");
  assert.match(scene, /colors = PackedColorArray\(1, 0, 0, 1, 0, 0, 1, 1\)/);
  const { properties } = await godot("node.get", {
    path: "Mine",
    properties: ["process_material"],
  });
  assert.equal(properties.process_material.properties.scale_curve.properties.curve.class, "Curve");
  assert.match(scene, /3\.0?\b/);

  const changed = await godot("particle.set_material", {
    path: "Mine",
    properties: { spread: 33, gravity: [0, 5, 0] },
  });
  assert.deepEqual(changed, { path: "Mine", created: false, changed: ["spread", "gravity"] });
  assert.match(godot.read("main.tscn"), /spread = 33\.0/);
});

test("creates a missing material and sets values on CPU particles", async () => {
  await godot("node.add", { type: "GPUParticles2D", name: "Bare" });
  const made = await godot("particle.set_material", { path: "Bare", properties: { spread: 12 } });
  assert.equal(made.created, true);
  assert.match(godot.read("main.tscn"), /particle_flag_disable_z = true\nspread = 12\.0/);
  await godot("node.add", { type: "CPUParticles2D", name: "Cpu" });
  const cpu = await godot("particle.set_material", {
    path: "Cpu",
    properties: {
      scale_min: 2,
      color_ramp: [
        [0, "red"],
        [1, "blue"],
      ],
      emission_box_extents: [5, 6, 0],
    },
  });
  assert.deepEqual(cpu.changed, ["scale_amount_min", "color_ramp", "emission_rect_extents"]);
});

test("refuses what it can't do", async () => {
  await godot.fails("particle.add_system", { preset: "rain" }, "particle.preset_unknown");
  await godot.fails("particle.add_system", { material: { nope: 1 } }, "value.invalid");
  await godot.fails("particle.add_system", { material: { color_ramp: [[0]] } }, "value.invalid");
  await godot.fails("particle.set_material", { path: "Camera", properties: {} }, "node.wrong_type");
  await godot("scene.create", { path: "res://plain.tscn", root_type: "Node" });
  await godot.fails(
    "particle.add_system",
    { scene_path: "res://plain.tscn" },
    "particle.dimension_unknown",
  );
});
