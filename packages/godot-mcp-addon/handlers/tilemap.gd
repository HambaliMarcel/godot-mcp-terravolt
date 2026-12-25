@tool
extends "handler.gd"

## The cells of a TileMapLayer, and tile sets. Cells are changed on a copy of the layer, and the layer
## then takes the data of the copy, so that undo brings back exactly what was there.

const _LIMIT := 100_000


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add_task("tilemap.create_tileset", _create_tileset)
	dispatcher.add("tilemap.describe", _describe)
	dispatcher.add("tilemap.tileset_info", _tileset_info)
	dispatcher.add("tilemap.set_cells", _set_cells)
	dispatcher.add("tilemap.fill", _fill)
	dispatcher.add("tilemap.query_cells", _query_cells)
	dispatcher.add("tilemap.terrain_paint", _terrain_paint)


## The TileMapLayer of `path`. With `tiles` it has to have a tile set.
func _layer(p: Dictionary, tiles: bool = true) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	if node.get_class() == "TileMap":
		return fail("tilemap.deprecated_node", "TileMap is deprecated. Use a TileMapLayer node for each layer.")
	if not node is TileMapLayer:
		return fail("node.wrong_type", "%s is a %s, not a TileMapLayer." % [p["path"], node.get_class()])
	if node != found["root"] and node.owner != found["root"]:
		return fail("node.in_instance", "The node is part of an instanced scene. Change it in that scene.")
	if tiles and node.tile_set == null:
		return fail(
			"tilemap.no_tileset",
			"The layer has no tile set. Make one with tilemap_create_tileset and "
			+ "set tile_set with node_modify."
		)
	return found


func _create_tileset(p: Dictionary, _call: RefCounted) -> Dictionary:
	var output := new_file(p["output_path"], p.get("overwrite", false), ["tres", "res"])
	if not output["ok"]:
		return output
	var texture_file := existing_file(p["texture_path"], "resource.path_not_found")
	if not texture_file["ok"]:
		return texture_file
	var sizes := {}
	for key: String in ["tile_size", "margins", "separation"]:
		var size := Values.convert_to(p.get(key, [0, 0]), {"name": key, "type": TYPE_VECTOR2I})
		if not size["ok"]:
			return size
		sizes[key] = size["result"]
	var tile: Vector2i = sizes["tile_size"]
	if tile.x < 1 or tile.y < 1:
		return fail("value.invalid", "A tile has at least one pixel in each direction.")
	var path: String = texture_file["path"]
	if not ResourceLoader.exists(path):
		var imported: Dictionary = await workspace.import_files([path])
		if not imported["ok"]:
			return imported
		_learn_uid(path)
	var texture := load(path) as Texture2D if ResourceLoader.exists(path) else null
	if texture == null:
		return fail("file.wrong_type", "%s is not a texture that loads." % path)
	var image := texture.get_image()
	if image == null:
		return fail("file.wrong_type", "Godot can't read the pixels of %s." % path)
	if image.is_compressed():
		image.decompress()

	var tile_set := TileSet.new()
	tile_set.tile_size = tile
	var source := TileSetAtlasSource.new()
	source.texture = texture
	source.margins = sizes["margins"]
	source.separation = sizes["separation"]
	source.texture_region_size = tile
	tile_set.add_source(source)
	if p.get("physics", false):
		tile_set.add_physics_layer()
	var half := Vector2(tile) / 2
	var square := PackedVector2Array([-half, Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)])
	var grid := source.get_atlas_grid_size()
	for y in grid.y:
		for x in grid.x:
			var at := Vector2i(x, y)
			var region := Rect2i(source.margins + at * (tile + source.separation), tile)
			if image.get_region(region).is_invisible():
				continue
			source.create_tile(at)
			if p.get("physics", false):
				var data := source.get_tile_data(at, 0)
				data.add_collision_polygon(0)
				data.set_collision_polygon_points(0, 0, square)
	if source.get_tiles_count() == 0:
		return fail("tilemap.no_tiles", "There is no tile of %s x %s pixels that is not empty." % [tile.x, tile.y])
	var saved := Files.save_resource(tile_set, output["path"])
	if not saved["ok"]:
		return saved
	workspace.files_changed([output["path"]])
	var out := Files.info(output["path"])
	out["tiles"] = source.get_tiles_count()
	return ok(out)


## Headless Godot reads the list of UIDs when it starts, and has to be told about a file that was
## imported later.
static func _learn_uid(path: String) -> void:
	var uid: Variant = Files.uid_of(path)
	if uid != null and not ResourceUID.has_id(ResourceUID.text_to_id(uid)):
		ResourceUID.add_id(ResourceUID.text_to_id(uid), path)


func _describe(p: Dictionary) -> Dictionary:
	var found := _layer(p, false)
	if not found["ok"]:
		return found
	var layer: TileMapLayer = found["node"]
	var out := {
		"path": Nodes.path_of(found["root"], layer),
		"tile_set": null,
		"used_rect": _rect(layer.get_used_rect()),
		"cell_count": layer.get_used_cells().size(),
		"enabled": layer.enabled,
	}
	var tile_set := layer.tile_set
	if tile_set != null:
		out["tile_set"] = tile_set.resource_path
		out["tile_size"] = Values.to_json(tile_set.tile_size)
		out["sources"] = _source_ids(tile_set)
		out["terrains"] = _terrains(tile_set)
	return ok(out)


static func _rect(rect: Rect2i) -> Array:
	return [rect.position.x, rect.position.y, rect.size.x, rect.size.y]


static func _source_ids(tile_set: TileSet) -> Array:
	return range(tile_set.get_source_count()).map(func(i: int) -> int: return tile_set.get_source_id(i))


static func _terrains(tile_set: TileSet) -> Array:
	var out := []
	for set_index in tile_set.get_terrain_sets_count():
		for i in tile_set.get_terrains_count(set_index):
			out.append({"terrain_set": set_index, "terrain": i, "name": tile_set.get_terrain_name(set_index, i)})
	return out


func _tileset_info(p: Dictionary) -> Dictionary:
	var tile_set: TileSet
	if p.has("tileset_path") == p.has("path"):
		return fail("protocol.invalid_params", "Give either tileset_path or path.")
	if p.has("path"):
		var found := _layer(p)
		if not found["ok"]:
			return found
		tile_set = found["node"].tile_set
	else:
		var file := existing_file(p["tileset_path"], "resource.path_not_found")
		if not file["ok"]:
			return file
		tile_set = load(file["path"]) as TileSet if ResourceLoader.exists(file["path"]) else null
		if tile_set == null:
			return fail("file.wrong_type", "%s is not a tile set that loads." % file["path"])

	var sources := []
	for id: int in _source_ids(tile_set):
		sources.append(_source(tile_set, id))
	var physics := range(tile_set.get_physics_layers_count()).map(
		func(i: int) -> Dictionary:
			return {
				"collision_layer": tile_set.get_physics_layer_collision_layer(i),
				"collision_mask": tile_set.get_physics_layer_collision_mask(i),
			}
	)
	var custom := range(tile_set.get_custom_data_layers_count()).map(
		func(i: int) -> Dictionary:
			return {
				"name": tile_set.get_custom_data_layer_name(i),
				"type": type_string(tile_set.get_custom_data_layer_type(i)),
			}
	)
	return ok(
		{
			"tile_size": Values.to_json(tile_set.tile_size),
			"sources": sources,
			"terrains": _terrains(tile_set),
			"physics_layers": physics,
			"custom_data_layers": custom,
		}
	)


static func _source(tile_set: TileSet, id: int) -> Dictionary:
	var source := tile_set.get_source(id)
	var out := {"source": id, "type": source.get_class()}
	if source is TileSetScenesCollectionSource:
		var scenes := []
		for i in source.get_scene_tiles_count():
			var scene_id: int = source.get_scene_tile_id(i)
			var scene: PackedScene = source.get_scene_tile_scene(scene_id)
			scenes.append({"alternative": scene_id, "scene": "" if scene == null else scene.resource_path})
		out["scenes"] = scenes
		return out
	if not source is TileSetAtlasSource:
		return out
	var atlas: TileSetAtlasSource = source
	out["texture"] = "" if atlas.texture == null else atlas.texture.resource_path
	out["tile_count"] = atlas.get_tiles_count()
	var tiles := []
	for i in mini(atlas.get_tiles_count(), 500):
		var at := atlas.get_tile_id(i)
		var data := atlas.get_tile_data(at, 0)
		var tile := {"at": [at.x, at.y]}
		if atlas.get_tile_size_in_atlas(at) != Vector2i.ONE:
			tile["size"] = Values.to_json(atlas.get_tile_size_in_atlas(at))
		var alternatives := []
		for a in range(1, atlas.get_alternative_tiles_count(at)):
			alternatives.append(atlas.get_alternative_tile_id(at, a))
		if not alternatives.is_empty():
			tile["alternatives"] = alternatives
		if data.terrain_set >= 0 and data.terrain >= 0:
			tile["terrain"] = tile_set.get_terrain_name(data.terrain_set, data.terrain)
		for layer in tile_set.get_physics_layers_count():
			if data.get_collision_polygons_count(layer) > 0:
				tile["collision"] = true
		for layer in tile_set.get_custom_data_layers_count():
			var value: Variant = data.get_custom_data_by_layer_id(layer)
			if value != type_convert(null, typeof(value)):
				tile.get_or_add("custom_data", {})[tile_set.get_custom_data_layer_name(layer)] = Values.to_json(value)
		tiles.append(tile)
	out["tiles"] = tiles
	return out


## The `tile`, `source` and `alternative` of a request as `"source"`, `"tile"` and `"alternative"`, in the
## form `set_cell` takes. A null tile gives the values that clear a cell.
func _tile(spec: Dictionary, tile_set: TileSet) -> Dictionary:
	if spec["tile"] == null:
		return {"ok": true, "source": -1, "tile": Vector2i(-1, -1), "alternative": -1}
	var at := Values.convert_to(spec["tile"], {"name": "tile", "type": TYPE_VECTOR2I})
	if not at["ok"]:
		return at
	var ids := _source_ids(tile_set)
	if not spec.has("source") and ids.size() != 1:
		return fail("tilemap.source_needed", "The tile set has %d sources. Name one in source." % ids.size(), {"sources": ids})
	var id := int(spec.get("source", ids[0] if not ids.is_empty() else -1))
	var alternative := int(spec.get("alternative", 0))
	var tile: Vector2i = at["result"]
	var source := tile_set.get_source(id) if tile_set.has_source(id) else null
	var found := false
	if source is TileSetAtlasSource:
		# The high bits of an alternative only flip and turn it.
		found = source.has_tile(tile) and source.has_alternative_tile(tile, alternative & 0xfff)
	elif source is TileSetScenesCollectionSource:
		found = tile == Vector2i.ZERO and source.has_scene_tile_id(alternative)
	if not found:
		return fail(
			"tilemap.tile_unknown",
			"The tile set has no tile %s with alternative %d in source %d. Look at tilemap_tileset_info."
			% [tile, alternative, id]
		)
	return {"ok": true, "source": id, "tile": tile, "alternative": alternative}


static func _copy_of(layer: TileMapLayer) -> TileMapLayer:
	var copy := TileMapLayer.new()
	copy.tile_set = layer.tile_set
	copy.tile_map_data = layer.tile_map_data
	return copy


## The number of cells that differ between the two layers.
static func _differences(before: TileMapLayer, after: TileMapLayer) -> int:
	var cells := {}
	for cell in before.get_used_cells() + after.get_used_cells():
		cells[cell] = true
	return cells.keys().filter(
		func(cell: Vector2i) -> bool:
			return (
				before.get_cell_source_id(cell) != after.get_cell_source_id(cell)
				or before.get_cell_atlas_coords(cell) != after.get_cell_atlas_coords(cell)
				or before.get_cell_alternative_tile(cell) != after.get_cell_alternative_tile(cell)
			)
	).size()


## Give the layer the cells of `copy`, as one undo step, and free the copy.
func _take(title: String, layer: TileMapLayer, copy: TileMapLayer) -> int:
	var changed := _differences(layer, copy)
	if changed > 0:
		var change := workspace.edit(title)
		change.set_property(layer, &"tile_map_data", copy.tile_map_data)
		change.commit()
	copy.free()
	return changed


## Cells as `Vector2i`, from a list of `[x, y]`.
static func _cells(list: Array) -> Dictionary:
	var out: Array[Vector2i] = []
	for raw: Variant in list:
		var cell := Values.convert_to(raw, {"name": "cell", "type": TYPE_VECTOR2I})
		if not cell["ok"]:
			return cell
		out.append(cell["result"])
	return {"ok": true, "result": out}


func _set_cells(p: Dictionary) -> Dictionary:
	var found := _layer(p)
	if not found["ok"]:
		return found
	var layer: TileMapLayer = found["node"]
	var copy := _copy_of(layer)
	for spec: Dictionary in p["cells"]:
		var at := Values.convert_to(spec["at"], {"name": "at", "type": TYPE_VECTOR2I})
		var tile := _tile(spec, layer.tile_set) if at["ok"] else at
		if not tile["ok"]:
			copy.free()
			return tile
		copy.set_cell(at["result"], tile["source"], tile["tile"], tile["alternative"])
	return ok({"changed": _take("Set tiles", layer, copy)})


func _fill(p: Dictionary) -> Dictionary:
	var found := _layer(p)
	if not found["ok"]:
		return found
	var layer: TileMapLayer = found["node"]
	var tile := _tile(p, layer.tile_set)
	if not tile["ok"]:
		return tile
	var area := _area(p)
	if not area["ok"]:
		return area
	var copy := _copy_of(layer)
	for cell: Vector2i in area["result"]:
		copy.set_cell(cell, tile["source"], tile["tile"], tile["alternative"])
	return ok({"cells": area["result"].size(), "changed": _take("Fill tiles", layer, copy)})


## The cells of `rect` or `polygon`.
func _area(p: Dictionary) -> Dictionary:
	if p.has("rect") == p.has("polygon"):
		return fail("protocol.invalid_params", "Give either rect or polygon.")
	var rect: Rect2i
	var corners := PackedVector2Array()
	if p.has("rect"):
		var given := Values.convert_to(p["rect"], {"name": "rect", "type": TYPE_RECT2I})
		if not given["ok"]:
			return given
		rect = given["result"]
	else:
		for raw: Variant in p["polygon"]:
			var corner := Values.convert_to(raw, {"name": "corner", "type": TYPE_VECTOR2})
			if not corner["ok"]:
				return corner
			corners.append(corner["result"])
		var bounds := Rect2(corners[0], Vector2.ZERO)
		for corner in corners:
			bounds = bounds.expand(corner)
		rect = Rect2i(Vector2i(bounds.position.floor()), Vector2i(bounds.end.ceil() - bounds.position.floor()))
	if rect.size.x < 1 or rect.size.y < 1 or rect.size.x * rect.size.y > _LIMIT:
		return fail("value.invalid", "The area has to hold between 1 and %d cells." % _LIMIT)
	var cells: Array[Vector2i] = []
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			if corners.is_empty() or Geometry2D.is_point_in_polygon(Vector2(x + 0.5, y + 0.5), corners):
				cells.append(Vector2i(x, y))
	return {"ok": true, "result": cells}


func _query_cells(p: Dictionary) -> Dictionary:
	var found := _layer(p, false)
	if not found["ok"]:
		return found
	var layer: TileMapLayer = found["node"]
	var cells := layer.get_used_cells()
	if p.has("rect"):
		var rect := Values.convert_to(p["rect"], {"name": "rect", "type": TYPE_RECT2I})
		if not rect["ok"]:
			return rect
		cells = cells.filter(func(cell: Vector2i) -> bool: return rect["result"].has_point(cell))
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	var out := []
	for cell in cells.slice(0, int(p.get("limit", 500))):
		var tile := layer.get_cell_atlas_coords(cell)
		var entry := {"at": [cell.x, cell.y], "tile": [tile.x, tile.y], "source": layer.get_cell_source_id(cell)}
		if layer.get_cell_alternative_tile(cell) != 0:
			entry["alternative"] = layer.get_cell_alternative_tile(cell)
		out.append(entry)
	return ok({"cells": out, "total": cells.size()})


func _terrain_paint(p: Dictionary) -> Dictionary:
	var found := _layer(p)
	if not found["ok"]:
		return found
	var layer: TileMapLayer = found["node"]
	var terrain := _terrain(layer.tile_set, p)
	if not terrain["ok"]:
		return terrain
	var cells := _cells(p["cells"])
	if not cells["ok"]:
		return cells
	var painted: Array[Vector2i] = cells["result"]
	var copy := _copy_of(layer)
	copy.set_cells_terrain_connect(painted, terrain["terrain_set"], terrain["terrain"], false)
	var missing := painted.filter(
		func(cell: Vector2i) -> bool:
			var data := copy.get_cell_tile_data(cell)
			return data == null or data.terrain != terrain["terrain"] or data.terrain_set != terrain["terrain_set"]
	)
	if missing.size() == painted.size():
		copy.free()
		var hint := "Godot found no tile for this terrain. Check the terrain bits of the tiles."
		return fail("tilemap.terrain_without_tiles", hint)
	var out := {"changed": _take("Paint terrain", layer, copy)}
	if not missing.is_empty():
		out["cells_without_a_fitting_tile"] = missing.map(func(cell: Vector2i) -> Array: return [cell.x, cell.y])
	return ok(out)


## The terrain of a request as `"terrain_set"` and `"terrain"`.
func _terrain(tile_set: TileSet, p: Dictionary) -> Dictionary:
	var wanted: Variant = p["terrain"]
	for entry: Dictionary in _terrains(tile_set):
		if p.has("terrain_set") and entry["terrain_set"] != int(p["terrain_set"]):
			continue
		var fits: bool = (
			entry["name"] == wanted
			if wanted is String
			else entry["terrain"] == int(wanted) and entry["terrain_set"] == int(p.get("terrain_set", 0))
		)
		if fits:
			return {"ok": true, "terrain_set": entry["terrain_set"], "terrain": entry["terrain"]}
	return fail("tilemap.terrain_unknown", "The tile set has no terrain %s." % wanted, {"terrains": _terrains(tile_set)})
