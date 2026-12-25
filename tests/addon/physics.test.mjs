import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(async () => {
  await godot("runtime.stop").catch(() => {});
  await godot.close();
});

test("adds a body with a shape, layers by name and the scene file has them", async () => {
  await godot("physics.set_layer_name", { kind: "2d_physics", layer: 3, name: "walls" });
  assert.match(godot.read("project.godot"), /2d_physics\/layer_3="walls"/);
  const added = await godot("physics.add_body", {
    parent_path: ".",
    type: "StaticBody2D",
    name: "Wall",
    properties: { position: [100, 50] },
    shape: { type: "box", size: [20, 40] },
    layers: ["walls", 1],
    mask: 2,
  });
  assert.deepEqual(added, { path: "Wall", type: "StaticBody2D" });
  const scene = godot.read("main.tscn");
  assert.match(
    scene,
    /\[node name="Wall" type="StaticBody2D" parent="\."[^\]]*\]\nposition = Vector2\(100, 50\)\ncollision_layer = 5\ncollision_mask = 2/,
  );
  assert.match(scene, /\[node name="CollisionShape" type="CollisionShape2D" parent="Wall"/);
  assert.match(scene, /size = Vector2\(20, 40\)/);
});

test("fits a shape to a sprite, with its scale and place", async () => {
  const texture = { class: "GradientTexture2D", properties: { width: 40, height: 20 } };
  await godot("node.add", {
    type: "Sprite2D",
    name: "Art",
    properties: { texture, position: [10, 0], scale: [2, 2] },
  });
  await godot("physics.add_body", {
    type: "Area2D",
    name: "Hit",
    properties: { position: [4, 0] },
    shape: { fit: "Art" },
  });
  const shape = await godot("node.get", {
    path: "Hit/CollisionShape",
    properties: ["position", "shape"],
  });
  assert.deepEqual(shape.properties.position, { x: 6, y: 0 });
  assert.deepEqual(shape.properties.shape.properties.size, { x: 80, y: 40 });
  await godot("physics.add_body", {
    type: "Area2D",
    name: "Round",
    shape: { type: "circle", fit: "Art" },
  });
  const round = await godot("node.get", { path: "Round/CollisionShape", properties: ["shape"] });
  assert.equal(round.properties.shape.properties.radius, 40);
});

test("makes 3D bodies and polygon shapes", async () => {
  await godot("scene.create", {
    path: "res://solid.tscn",
    root_type: "Node3D",
    children: [
      {
        type: "MeshInstance3D",
        name: "Crate",
        properties: { mesh: { class: "BoxMesh", properties: { size: [2, 4, 6] } } },
      },
    ],
  });
  await godot("physics.add_body", {
    scene_path: "res://solid.tscn",
    type: "RigidBody3D",
    shape: { fit: "Crate" },
  });
  const shape = await godot("node.get", {
    scene_path: "res://solid.tscn",
    path: "RigidBody3D/CollisionShape",
    properties: ["shape"],
  });
  assert.deepEqual(shape.properties.shape.properties.size, { x: 2, y: 4, z: 6 });
  await godot("scene.open", { path: "res://main.tscn" });
  await godot("physics.add_body", {
    type: "StaticBody2D",
    name: "Ramp",
    shape: {
      type: "polygon",
      points: [
        [0, 0],
        [10, 0],
        [10, 10],
      ],
    },
  });
  assert.match(
    godot.read("main.tscn"),
    /type="CollisionPolygon2D" parent="Ramp"[^\]]*\]\npolygon = PackedVector2Array\(0, 0, 10, 0, 10, 10\)/,
  );
});

test("refuses shapes and layers it doesn't know", async () => {
  const body = { type: "StaticBody2D", shape: { type: "box", size: [1, 1] } };
  await godot.fails(
    "physics.add_body",
    { ...body, shape: { type: "sphere", radius: 1 } },
    "value.invalid",
  );
  await godot.fails("physics.add_body", { ...body, shape: { type: "box" } }, "value.invalid");
  await godot.fails(
    "physics.add_body",
    { ...body, shape: { fit: "Nope" } },
    "scene.node_path_not_found",
  );
  const error = await godot.fails(
    "physics.add_body",
    { ...body, layers: "water" },
    "physics.layer_unknown",
  );
  assert.deepEqual(error.context.known, ["walls"]);
  assert.doesNotMatch(godot.read("main.tscn"), /StaticBody2D\d?" type/);
});

test("sets and lists layers", async () => {
  const set = await godot("physics.set_layers", { path: "Wall", mask: ["walls", 4] });
  assert.deepEqual(set, { path: "Wall", layers: [1, 3], mask: [3, 4] });
  assert.match(godot.read("main.tscn"), /collision_mask = 12/);
  await godot.fails("physics.set_layers", { path: "Camera", mask: 1 }, "node.wrong_type");
  await godot.fails(
    "physics.set_layer_name",
    { kind: "2d_physics", layer: 4, name: "walls" },
    "physics.layer_name_taken",
  );
  const { layers } = await godot("physics.list_layers", { kind: "2d_physics" });
  assert.deepEqual(layers, { "2d_physics": [{ layer: 3, name: "walls" }] });
  assert.ok("2d_physics" in (await godot("physics.list_layers")).layers);
});

test("casts rays in the running game", async () => {
  await godot.fails("physics.raycast", { from: [0, 0], to: [1, 1] }, "runtime.no_session");
  await godot("runtime.start_headless");
  const hit = await godot("physics.raycast", { from: [100, -100], to: [100, 200], mask: "walls" });
  assert.equal(hit.hit, true);
  assert.match(hit.collider, /\/Wall$/);
  assert.match(hit.shape_owner, /\/Wall\/CollisionShape$/);
  assert.deepEqual(hit.point, { x: 100, y: 30 });
  assert.deepEqual(hit.normal, { x: 0, y: -1 });
  const { rays } = await godot("physics.raycast", {
    rays: [
      { from: [100, -100], to: [100, 200] },
      { from: [500, 0], to: [600, 0] },
    ],
    exclude: ["Wall"],
  });
  assert.deepEqual(rays, [{ hit: false }, { hit: false }]);
  await godot("runtime.stop");
});

test("casts rays in 3D", async () => {
  await godot("scene.create", { path: "res://floor.tscn", root_type: "Node3D" });
  await godot("physics.add_body", {
    scene_path: "res://floor.tscn",
    type: "StaticBody3D",
    name: "Floor",
    shape: { type: "box", size: [10, 1, 10] },
  });
  await godot("runtime.start_headless", { scene: "res://floor.tscn" });
  const hit = await godot("physics.raycast", { from: [0, 5, 0], to: [0, -5, 0] });
  assert.equal(hit.hit, true);
  assert.equal(Math.round(hit.point.y * 100) / 100, 0.5);
});
