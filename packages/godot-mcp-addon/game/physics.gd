extends "command.gd"


func do_raycast(p: Dictionary) -> Dictionary:
	# The space can only be asked during a physics frame, and a body that was just added is in it after one.
	await tree.physics_frame
	await tree.physics_frame
	var excluded: Array[RID] = []
	for path: String in p["exclude"]:
		var found := node_of({"path": path})
		if not found["ok"]:
			return found
		if not found["node"] is CollisionObject2D and not found["node"] is CollisionObject3D:
			return fail("node.wrong_type", "%s is not a body or an area." % path)
		excluded.append(found["node"].get_rid())

	var flat: bool = p["flat"]
	var space: Object
	if flat:
		space = tree.root.find_world_2d().direct_space_state
	else:
		space = tree.root.find_world_3d().direct_space_state
	var out := []
	for ray: Dictionary in p["rays"]:
		var query: Object = PhysicsRayQueryParameters2D.new() if flat else PhysicsRayQueryParameters3D.new()
		for key: String in ["from", "to"]:
			var point: Dictionary = ray[key]
			query.set(key, Vector2(point.x, point.y) if flat else Vector3(point.x, point.y, point.z))
		query.exclude = excluded
		query.collide_with_areas = p["hit_areas"]
		if p.has("mask"):
			query.collision_mask = int(p["mask"])
		out.append(_describe(space.intersect_ray(query)))
	return ok({"rays": out})


func _describe(hit: Dictionary) -> Dictionary:
	if hit.is_empty():
		return {"hit": false}
	var collider: Object = hit["collider"]
	var out := {
		"hit": true,
		"collider": str(collider.get_path()) if collider is Node else str(collider),
		"point": hit["position"],
		"normal": hit["normal"],
		"shape": hit["shape"],
	}
	if collider is CollisionObject2D or collider is CollisionObject3D:
		var holder: Object = collider.shape_owner_get_owner(collider.shape_find_owner(hit["shape"]))
		if holder is Node:
			out["shape_owner"] = str(holder.get_path())
	return out
