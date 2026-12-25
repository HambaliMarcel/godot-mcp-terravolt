import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(() => godot.close());

const scene_path = "res://room.tscn";
await godot("scene.create", { path: scene_path, root_type: "Node3D" });
const get = async (path, properties) => (await godot("node.get", { path, properties })).properties;

test("adds primitives with material and collision", async () => {
  const added = await godot("scene_3d.add_mesh_instance", {
    scene_path,
    name: "Crate",
    mesh: { type: "box", size: [2, 4, 6] },
    material: "#ff0000",
    collision: true,
    properties: { position: [0, 2, 0] },
  });
  assert.deepEqual(added, { path: "Crate", type: "MeshInstance3D" });
  assert.deepEqual(
    (await get("Crate/StaticBody3D/CollisionShape3D", ["shape"])).shape.properties.size,
    { x: 2, y: 4, z: 6 },
  );
  assert.equal(
    (await get("Crate", ["material_override"])).material_override.properties.albedo_color.r,
    1,
  );
  await godot("scene_3d.add_mesh_instance", {
    mesh: { type: "sphere", radius: 2 },
    collision: true,
    material: { roughness: 0.2 },
  });
  assert.equal(
    (await get("Sphere/StaticBody3D/CollisionShape3D", ["shape"])).shape.properties.radius,
    2,
  );
  await godot("scene_3d.add_mesh_instance", { mesh: { type: "torus" }, collision: true });
  assert.equal(
    (await get("Torus/StaticBody3D/CollisionShape3D", ["shape"])).shape.class,
    "ConcavePolygonShape3D",
  );
  assert.match(godot.read("room.tscn"), /parent="Crate\/StaticBody3D"/);
});

test("adds a mesh file and a model", async () => {
  godot.write(
    "tri.tres",
    '[gd_resource type="BoxMesh" format=3]\n\n[resource]\nsize = Vector3(1, 1, 1)\n',
  );
  godot.write("tree.obj", "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n");
  await godot("project.refresh");
  await godot("scene_3d.add_mesh_instance", { mesh: "res://tri.tres", name: "FromFile" });
  assert.equal((await get("FromFile", ["mesh"])).mesh.resource, "res://tri.tres");
  await godot("scene_3d.add_mesh_instance", {
    mesh: "res://tree.obj",
    name: "Obj",
    collision: true,
  });
  assert.equal(
    (await get("Obj/StaticBody3D/CollisionShape3D", ["shape"])).shape.class,
    "ConcavePolygonShape3D",
  );

  await godot("scene.create", {
    path: "res://model.tscn",
    root_type: "Node3D",
    children: [
      {
        type: "MeshInstance3D",
        name: "Part",
        properties: { mesh: { class: "BoxMesh" }, position: [0, 3, 0] },
      },
    ],
  });
  await godot("scene.open", { path: scene_path });
  const model = await godot("scene_3d.add_mesh_instance", {
    mesh: "res://model.tscn",
    name: "Statue",
    collision: true,
  });
  assert.equal(model.path, "Statue");
  assert.match(godot.read("room.tscn"), /name="Statue" [^\]]*instance=ExtResource/);
  assert.match(godot.read("room.tscn"), /parent="Statue\/StaticBody3D"/);
  await godot.fails(
    "scene_3d.add_mesh_instance",
    { mesh: "res://model.tscn", material: "red" },
    "scene_3d.material_needs_mesh",
  );
  await godot.fails("scene_3d.add_mesh_instance", { mesh: { type: "blob" } }, "value.invalid");
  await godot.fails("scene_3d.add_mesh_instance", { mesh: "res://no.tres" }, "file.not_found");
  await godot.fails(
    "scene_3d.add_mesh_instance",
    { mesh: { type: "box" }, material: "res://no.tres" },
    "file.not_found",
  );
});

test("adds cameras and lights that look at things", async () => {
  await godot("scene_3d.add_camera", {
    name: "First",
    current: true,
    properties: { position: [0, 2, 10] },
    look_at: [0, 2, 0],
  });
  assert.equal((await get("First", ["rotation"])).rotation.y, 0);
  await godot("scene_3d.add_camera", {
    name: "Second",
    current: true,
    properties: { position: [10, 2, 0] },
    look_at: "Crate",
  });
  assert.ok(Math.abs((await get("Second", ["rotation_degrees"])).rotation_degrees.y - 90) < 0.01);
  assert.equal((await get("First", ["current"])).current, false);
  assert.equal((await get("Second", ["current"])).current, true);
  const light = await godot("scene_3d.add_light", {
    type: "directional",
    color: "#ffcc88",
    energy: 2,
    shadows: true,
    look_at: [0, -1, 0],
    properties: { position: [0, 5, 0] },
  });
  assert.equal(light.type, "DirectionalLight3D");
  assert.ok(Math.abs((await get(light.path, ["rotation_degrees"])).rotation_degrees.x + 90) < 0.01);
  await godot("scene_3d.add_light", { type: "omni", properties: { omni_range: 9 } });
  assert.match(godot.read("room.tscn"), /omni_range = 9\.0/);
  await godot.fails("scene_3d.add_camera", { look_at: [0, 0, 0] }, "value.invalid");
});

test("adds an environment once and changes it after that", async () => {
  const first = await godot("scene_3d.set_environment", {
    sky: "procedural",
    tonemap: "filmic",
    glow: true,
  });
  assert.equal(first.created, true);
  const second = await godot("scene_3d.set_environment", {
    ambient_color: "#202040",
    fog: 0.02,
    ssao: true,
    properties: { ssr_enabled: true },
  });
  assert.equal(second.created, false);
  assert.equal(second.path, first.path);
  const scene = godot.read("room.tscn");
  assert.equal(scene.match(/type="WorldEnvironment"/g).length, 1);
  for (const line of [
    /tonemap_mode = 2/,
    /glow_enabled = true/,
    /fog_enabled = true/,
    /ssr_enabled = true/,
    /ProceduralSkyMaterial/,
  ]) {
    assert.match(scene, line);
  }
  await godot("scene_3d.set_environment", { sky: "#000000" });
  assert.match(godot.read("room.tscn"), /background_mode = 1/);
});

test("adds a grid map with cells", async () => {
  godot.write(
    "lib.tres",
    '[gd_resource type="MeshLibrary" format=3]\n\n[sub_resource type="BoxMesh" id="m"]\n\n[resource]\nitem/0/name = "Wall"\nitem/0/mesh = SubResource("m")\n',
  );
  await godot("project.refresh");
  const added = await godot("scene_3d.add_gridmap", {
    mesh_library_path: "res://lib.tres",
    cell_size: [1, 1, 1],
    cells: [
      { at: [0, 0, 0], item: "Wall" },
      { at: [1, 0, 0], item: 0, rotation: 90 },
    ],
  });
  assert.equal(added.cells, 2);
  assert.match(godot.read("room.tscn"), /"cells": PackedInt32Array\(/);
  await godot.fails(
    "scene_3d.add_gridmap",
    { mesh_library_path: "res://lib.tres", cells: [{ at: [0, 0, 0], item: "Door" }] },
    "scene_3d.item_unknown",
  );
  await godot.fails(
    "scene_3d.add_gridmap",
    { mesh_library_path: "res://tri.tres" },
    "file.wrong_type",
  );
});

test("frames subjects from their real bounds", async () => {
  await godot("scene.create", {
    path: "res://shot.tscn",
    root_type: "Node3D",
    children: [
      {
        type: "Node3D",
        name: "Holder",
        properties: { position: [100, 0, 0] },
        children: [
          {
            type: "MeshInstance3D",
            name: "Cube",
            properties: { mesh: { class: "BoxMesh", properties: { size: [2, 2, 2] } } },
          },
        ],
      },
      { type: "Camera3D", name: "Cam" },
    ],
  });
  await godot("scene.open", { path: "res://shot.tscn" });
  const framed = await godot("scene_3d.frame_subject", {
    camera_path: "Cam",
    pitch_deg: 0,
    margin: 1,
  });
  // A cube of 2 in a view of 75 degrees: the near face has to fit the height.
  const expected = 1 + 1 / Math.tan((75 / 2) * (Math.PI / 180));
  assert.ok(Math.abs(framed.distance - expected) < 0.01, JSON.stringify(framed));
  assert.deepEqual([framed.position.x, framed.position.y], [100, 0]);
  const side = await godot("scene_3d.frame_subject", {
    camera_path: "Cam",
    subjects: ["Holder"],
    yaw_deg: 90,
    pitch_deg: 0,
  });
  assert.ok(side.position.x > 102 && Math.abs(side.position.z) < 0.001);
  await godot("node.modify", { path: "Cam", properties: { projection: 1 } });
  const flat = await godot("scene_3d.frame_subject", {
    camera_path: "Cam",
    pitch_deg: 0,
    margin: 1,
  });
  assert.equal(flat.size, 2);
  await godot("node.add", { type: "Node3D", name: "Empty" });
  await godot.fails(
    "scene_3d.frame_subject",
    { camera_path: "Cam", subjects: ["Empty"] },
    "scene_3d.no_bounds",
  );
  await godot.fails("scene_3d.frame_subject", { camera_path: "Holder" }, "node.wrong_type");
});
