extends "command.gd"

## How long the navigation map may take until it knows the regions of the scene.
const _SYNC_MS := 3_000


func do_path(p: Dictionary) -> Dictionary:
	var flat: bool = not p["from"].has("z")
	var server: Object = NavigationServer2D if flat else NavigationServer3D
	var map: RID
	if flat:
		map = tree.root.find_world_2d().navigation_map
	else:
		map = tree.root.find_world_3d().navigation_map
	var from: Variant = _point(p["from"])
	var to: Variant = _point(p["to"])
	var layers := int(p.get("layers", 0xFFFFFFFF))
	var points: Variant = null
	var deadline := Time.get_ticks_msec() + _SYNC_MS
	# The server adds regions a few frames after they appear, and may do so on another thread.
	while Time.get_ticks_msec() < deadline:
		await tree.physics_frame
		if server.map_get_iteration_id(map) > 0 and not server.map_get_regions(map).is_empty():
			points = server.map_get_path(map, from, to, p["optimize"], layers)
			if not points.is_empty():
				break

	if server.map_get_iteration_id(map) == 0:
		return fail("navigation.map_not_ready", "The navigation map is not ready yet. Try again.")
	if server.map_get_regions(map).is_empty():
		return fail("navigation.map_empty", "The running scene has no navigation region on its map.")
	if points == null or points.is_empty():
		return fail(
			"navigation.no_path",
			"No path was found. Check that the regions are baked, and that their navigation_layers fit layers."
		)
	var length := 0.0
	for i in range(1, points.size()):
		length += points[i - 1].distance_to(points[i])
	return ok(
		{
			"points": Array(points),
			"length": snappedf(length, 0.001),
			# A path ends at the closest place it can get to.
			"end_distance_to_target": snappedf(points[-1].distance_to(to), 0.001),
		}
	)


static func _point(raw: Dictionary) -> Variant:
	if raw.has("z"):
		return Vector3(raw.x, raw.y, raw.z)
	return Vector2(raw.x, raw.y)
