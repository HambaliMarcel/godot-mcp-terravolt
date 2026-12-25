import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(async () => {
  await godot("runtime.stop").catch(() => {});
  await godot.close();
});

const square = [
  [0, 0],
  [500, 0],
  [500, 500],
  [0, 500],
];

test("adds a 2D region that is walkable, and bakes holes for the colliders below it", async () => {
  const added = await godot("navigation.add_region", { name: "Floor", outline: square });
  assert.deepEqual(added, { path: "Floor", type: "NavigationRegion2D", polygons: 1, vertices: 4 });
  await godot("physics.add_body", {
    parent_path: "Floor",
    type: "StaticBody2D",
    name: "Block",
    properties: { position: [250, 250] },
    shape: { type: "box", size: [100, 100] },
  });
  const { baked } = await godot("navigation.bake", { path: "Floor" });
  assert.equal(baked[0].vertices, 8);
  assert.equal(baked[0].polygons, 4);
  assert.match(
    godot.read("main.tscn"),
    /\[sub_resource type="NavigationPolygon"[^\]]*\]\nvertices = PackedVector2Array\(/,
  );
  await godot("navigation.bake", { settings: { agent_radius: 30 } });
  assert.match(godot.read("main.tscn"), /agent_radius = 30\.0/);
});

test("adds a 3D region and bakes it from the meshes below it", async () => {
  await godot("scene.create", { path: "res://world.tscn", root_type: "Node3D" });
  const scene_path = "res://world.tscn";
  const added = await godot("navigation.add_region", { scene_path, name: "Ground" });
  assert.equal(added.polygons, 0);
  const error = await godot.fails("navigation.bake", { scene_path }, "navigation.nothing_baked");
  assert.match(error.hint, /children of the region/);
  await godot("node.add", {
    scene_path,
    parent_path: "Ground",
    type: "MeshInstance3D",
    properties: { mesh: { class: "PlaneMesh", properties: { size: [10, 10] } } },
  });
  const { baked } = await godot("navigation.bake", {
    scene_path,
    settings: { agent_radius: 0.25 },
  });
  assert.ok(baked[0].polygons > 0 && baked[0].vertices > 3, JSON.stringify(baked));
  assert.match(
    godot.read("world.tscn"),
    /\[sub_resource type="NavigationMesh"[^\]]*\][^[]*vertices = PackedVector3Array\(/,
  );
});

test("bakes a mesh that has its own file into that file", async () => {
  godot.write(
    "flat.tres",
    '[gd_resource type="NavigationPolygon" format=3]\n\n[resource]\noutlines = Array[PackedVector2Array]([PackedVector2Array(0, 0, 200, 0, 200, 200, 0, 200)])\n',
  );
  await godot("project.refresh");
  await godot("scene.open", { path: "res://main.tscn" });
  await godot("node.add", {
    type: "NavigationRegion2D",
    name: "Own",
    properties: { navigation_polygon: "res://flat.tres" },
  });
  await godot("navigation.bake", { path: "Own" });
  assert.match(godot.read("flat.tres"), /polygons = /);
  assert.match(godot.read("main.tscn"), /path="res:\/\/flat\.tres"/);
  await godot("node.delete", { path: "Own" });
});

test("adds agents and refuses what has no dimension", async () => {
  const agent = await godot("navigation.add_agent", {
    parent_path: "Actors/Player",
    properties: { radius: 12 },
  });
  assert.deepEqual(agent, { path: "Actors/Player/NavigationAgent2D", type: "NavigationAgent2D" });
  assert.match(godot.read("main.tscn"), /radius = 12\.0/);
  await godot("scene.create", { path: "res://plain.tscn", root_type: "Node" });
  await godot.fails(
    "navigation.add_agent",
    { scene_path: "res://plain.tscn" },
    "navigation.dimension_unknown",
  );
  await godot("navigation.add_agent", { scene_path: "res://plain.tscn", dimension: "3d" });
  await godot.fails("navigation.bake", { scene_path: "res://plain.tscn" }, "navigation.no_region");
  await godot.fails(
    "navigation.add_region",
    {
      scene_path: "res://main.tscn",
      outline: [
        [0, 0],
        [5, 0],
        [5, 5],
      ],
    },
    "navigation.nothing_baked",
  );
});

test("finds a path in the running game, around the block", async () => {
  await godot("scene.open", { path: "res://main.tscn" });
  await godot("runtime.start_headless");
  const path = await godot("navigation.path", { from: [50, 250], to: [450, 250] });
  assert.ok(path.points.length > 2, JSON.stringify(path));
  assert.ok(path.length > 400);
  assert.ok(path.end_distance_to_target < 1);
  await godot.fails(
    "navigation.path",
    { from: [50, 250], to: [450, 250], layers: 5 },
    "navigation.no_path",
  );
  await godot("runtime.stop");
});

test("finds a path in 3D, and says when the map is empty", async () => {
  await godot("runtime.start_headless", { scene: "res://world.tscn" });
  const path = await godot("navigation.path", { from: [-4, 0, -4], to: [4, 0, 4] });
  assert.ok(path.length > 10, JSON.stringify(path));
  await godot("runtime.stop");
  await godot("runtime.start_headless", { scene: "res://plain.tscn" });
  await godot.fails("navigation.path", { from: [0, 0], to: [1, 1] }, "navigation.map_empty");
});
