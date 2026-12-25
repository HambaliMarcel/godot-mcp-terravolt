import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { after, test } from "node:test";

import { png } from "../lib/png.mjs";
import { godotBinary, openProject } from "../lib/project.mjs";

// Three tiles by two, the last one of the second row is empty.
const texture = png(48, 32, (x, y) => (x >= 32 && y >= 16 ? [0, 0, 0, 0] : [200, 80, 40, 255]));
const godot = await openProject({ files: { "tiles.png": texture } });
after(() => godot.close());

const layer = { path: "Ground" };

test("creates a tile set from a texture, without the empty tiles", async () => {
  const made = await godot("tilemap.create_tileset", {
    output_path: "ground.tres",
    texture_path: "tiles.png",
    tile_size: [16, 16],
    physics: true,
  });
  assert.equal(made.tiles, 5);
  const info = await godot("tilemap.tileset_info", { tileset_path: "ground.tres" });
  assert.deepEqual(info.tile_size, { x: 16, y: 16 });
  assert.equal(info.sources[0].tile_count, 5);
  assert.deepEqual(info.sources[0].tiles[0], { at: [0, 0], collision: true });
  assert.equal(info.physics_layers.length, 1);
  await godot.fails(
    "tilemap.create_tileset",
    { output_path: "ground.tres", texture_path: "tiles.png", tile_size: [16, 16] },
    "file.exists",
  );
  await godot.fails(
    "tilemap.create_tileset",
    { output_path: "x.tres", texture_path: "nope.png", tile_size: [16, 16] },
    "resource.path_not_found",
  );
});

test("sets, fills, reads and clears cells", async () => {
  await godot("node.add", { type: "TileMapLayer", name: "Ground" });
  await godot.fails(
    "tilemap.set_cells",
    { ...layer, cells: [{ at: [0, 0], tile: [0, 0] }] },
    "tilemap.no_tileset",
  );
  await godot("node.modify", { ...layer, properties: { tile_set: "res://ground.tres" } });
  assert.deepEqual(
    await godot("tilemap.set_cells", { ...layer, cells: [{ at: [0, 0], tile: [1, 1] }] }),
    { changed: 1 },
  );
  await godot.fails(
    "tilemap.set_cells",
    {
      ...layer,
      cells: [
        { at: [1, 0], tile: [0, 0] },
        { at: [2, 0], tile: [2, 1] },
      ],
    },
    "tilemap.tile_unknown",
  );
  assert.equal((await godot("tilemap.query_cells", layer)).total, 1);
  assert.deepEqual(await godot("tilemap.fill", { ...layer, rect: [0, 1, 4, 2], tile: [0, 0] }), {
    cells: 8,
    changed: 8,
  });
  const triangle = await godot("tilemap.fill", {
    ...layer,
    polygon: [
      [10, 0],
      [14, 0],
      [10, 4],
    ],
    tile: [2, 0],
  });
  assert.equal(triangle.cells, 10);
  const read = await godot("tilemap.query_cells", { ...layer, rect: [0, 0, 2, 2], limit: 2 });
  assert.equal(read.total, 3);
  assert.deepEqual(read.cells[0], { at: [0, 0], tile: [1, 1], source: 0 });
  await godot("tilemap.set_cells", { ...layer, cells: [{ at: [0, 0], tile: null }] });
  await godot("tilemap.fill", { ...layer, rect: [0, 0, 20, 20], tile: null });
  assert.equal((await godot("tilemap.query_cells", layer)).total, 0);
  await godot("tilemap.set_cells", { ...layer, cells: [{ at: [3, 3], tile: [0, 1] }] });
  assert.match(godot.read("main.tscn"), /tile_map_data = PackedByteArray/);
  const described = await godot("tilemap.describe", layer);
  assert.deepEqual(described.used_rect, [3, 3, 1, 1]);
  assert.equal(described.tile_set, "res://ground.tres");
});

test("paints terrain by name", async () => {
  godot.write(
    "terrain.gd",
    `extends SceneTree
func _initialize():
	var tiles: TileSet = load("res://ground.tres")
	tiles.add_terrain_set()
	tiles.set_terrain_set_mode(0, TileSet.TERRAIN_MODE_MATCH_SIDES)
	tiles.add_terrain(0)
	tiles.set_terrain_name(0, 0, "grass")
	var data: TileData = tiles.get_source(0).get_tile_data(Vector2i(1, 0), 0)
	data.terrain_set = 0
	data.terrain = 0
	ResourceSaver.save(tiles, "res://terrain.tres")
	quit()
`,
  );
  const run = spawnSync(
    godotBinary(),
    ["--headless", "--path", godot.folder, "--script", "res://terrain.gd"],
    { timeout: 60000 },
  );
  assert.equal(run.status, 0);
  assert.match(
    godot.read("terrain.tres"),
    /terrain_0\/name = "grass"/,
    `${run.stdout}${run.stderr}`,
  );
  await godot("node.modify", { ...layer, properties: { tile_set: "res://terrain.tres" } });
  const painted = await godot("tilemap.terrain_paint", {
    ...layer,
    cells: [
      [5, 5],
      [6, 5],
    ],
    terrain: "grass",
  });
  assert.equal(painted.changed, 2);
  assert.deepEqual(
    (await godot("tilemap.query_cells", { ...layer, rect: [5, 5, 1, 1] })).cells[0].tile,
    [1, 0],
  );
  await godot.fails(
    "tilemap.terrain_paint",
    { ...layer, cells: [[0, 0]], terrain: "sand" },
    "tilemap.terrain_unknown",
  );
});

test("refuses the old TileMap node and other nodes", async () => {
  await godot("node.add", { type: "TileMap", name: "Old" });
  await godot.fails("tilemap.describe", { path: "Old" }, "tilemap.deprecated_node");
  await godot.fails("tilemap.describe", { path: "Camera" }, "node.wrong_type");
});
