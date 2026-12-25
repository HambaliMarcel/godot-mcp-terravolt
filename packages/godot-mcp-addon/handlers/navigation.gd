@tool
extends "handler.gd"

## Navigation regions, agents and paths.

const Layers := preload("../services/layers.gd")

const _HINT := (
	"Source geometry is the meshes and the static collision shapes that are children of the region, unless "
	+ "the settings source_geometry_mode or geometry_source_geometry_mode say otherwise. A 2D region also needs "
	+ "an outline."
)


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("navigation.add_region", _add_region)
	dispatcher.add("navigation.bake", _bake)
	dispatcher.add("navigation.add_agent", _add_agent)
	dispatcher.add_task("navigation.path", _path)


func _add_region(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var shape := _outline(p)
	if not shape["ok"]:
		return shape
	var points: Array = shape["points"]
	var dimension := _dimension(p, parent["node"], points)
	if not dimension["ok"]:
		return dimension
	var flat: bool = dimension["flat"]
	var region: Node = NavigationRegion2D.new() if flat else NavigationRegion3D.new()
	region.name = Nodes.free_name(parent["node"], p.get("name", region.get_class()))
	var changed := Values.set_properties(region, p.get("properties", {}))
	if changed["ok"]:
		changed = _give_mesh(region, points)
	if not changed["ok"]:
		region.free()
		return changed
	var path := add_to_scene("Add %s" % region.name, parent["node"], region)
	var out := {"path": path, "type": region.get_class()}
	out.merge(_size_of(_mesh_of(region)))
	return ok(out)


## The corners of `outline` or `size`, as a list that is empty when neither was given. Points of the
## ground of a 3D region may leave out the height.
func _outline(p: Dictionary) -> Dictionary:
	if p.has("size"):
		var size := Values.convert_to(p["size"], {"name": "size", "type": TYPE_VECTOR2})
		if not size["ok"]:
			return size
		var half: Vector2 = size["result"] / 2.0
		return {"ok": true, "points": [[-half.x, -half.y], [half.x, -half.y], [half.x, half.y], [-half.x, half.y]]}
	var points: Array = p.get("outline", [])
	if not points.is_empty() and points.size() < 3:
		return fail("value.invalid", "An outline has at least 3 points.")
	return {"ok": true, "points": points}


func _dimension(p: Dictionary, parent: Node, points: Array) -> Dictionary:
	var wanted: String = p.get("dimension", "")
	if wanted.is_empty():
		if parent is Node2D or parent is Control:
			wanted = "2d"
		elif parent is Node3D:
			wanted = "3d"
		elif not points.is_empty() and points[0] is Array and points[0].size() == 3:
			wanted = "3d"
		else:
			return fail("navigation.dimension_unknown", "%s is neither 2D nor 3D. Set dimension." % parent.name)
	return {"ok": true, "flat": wanted == "2d"}


func _give_mesh(region: Node, points: Array) -> Dictionary:
	var corners2 := PackedVector2Array()
	var corners3 := PackedVector3Array()
	for entry: Variant in points:
		var raw: Variant = entry
		if region is NavigationRegion3D and entry is Array and entry.size() == 2:
			raw = [entry[0], 0, entry[1]]
		var type := TYPE_VECTOR2 if region is NavigationRegion2D else TYPE_VECTOR3
		var point := Values.convert_to(raw, {"name": "outline", "type": type})
		if not point["ok"]:
			return point
		if region is NavigationRegion2D:
			corners2.append(point["result"])
		else:
			corners3.append(point["result"])
	if region is NavigationRegion2D:
		var polygon := NavigationPolygon.new()
		if not corners2.is_empty():
			polygon.add_outline(corners2)
			NavigationServer2D.bake_from_source_geometry_data(polygon, NavigationMeshSourceGeometryData2D.new())
			if polygon.get_polygon_count() == 0:
				return fail(
					"navigation.nothing_baked",
					"The outline gives no polygon. It must not cross itself, and it shrinks by agent_radius (%s) "
					% polygon.agent_radius + "on every side."
				)
		region.navigation_polygon = polygon
	else:
		var mesh := NavigationMesh.new()
		if not corners3.is_empty():
			# The outline is used as it is. A bake replaces it with the geometry it finds.
			mesh.vertices = corners3
			mesh.add_polygon(PackedInt32Array(range(corners3.size())))
		region.navigation_mesh = mesh
	return ok(null)


static func _mesh_of(region: Node) -> Resource:
	return region.navigation_polygon if region is NavigationRegion2D else region.navigation_mesh


static func _size_of(mesh: Resource) -> Dictionary:
	return {"polygons": mesh.get_polygon_count(), "vertices": mesh.get_vertices().size()}


func _bake(p: Dictionary) -> Dictionary:
	var scene := scene_of(p)
	if not scene["ok"]:
		return scene
	var root: Node = scene["root"]
	var regions: Array = Nodes.walk(root)
	if p.has("path"):
		var found := node_of(p)
		if not found["ok"]:
			return found
		regions = [found["node"]]
		if not regions[0] is NavigationRegion2D and not regions[0] is NavigationRegion3D:
			return fail("node.wrong_type", "%s is not a navigation region." % p["path"])
	regions = regions.filter(
		func(node: Node) -> bool: return node is NavigationRegion2D or node is NavigationRegion3D
	)
	if regions.is_empty():
		return fail("navigation.no_region", "The scene has no navigation region. Add one with navigation_add_region.")

	var baked := []
	for region: Node in regions:
		var mesh := _mesh_of(region)
		var fresh: Resource
		if mesh != null:
			fresh = mesh.duplicate()
		else:
			fresh = NavigationPolygon.new() if region is NavigationRegion2D else NavigationMesh.new()
		var settings := Values.set_properties(fresh, p.get("settings", {}))
		if not settings["ok"]:
			return settings
		_bake_into(fresh, root, region)
		if fresh.get_polygon_count() == 0:
			return fail(
				"navigation.nothing_baked",
				"Nothing was baked for %s. %s" % [Nodes.path_of(root, region), _HINT],
				{"path": Nodes.path_of(root, region)}
			)
		baked.append([region, mesh, fresh])

	var change := workspace.edit("Bake navigation")
	var out := []
	for entry: Array in baked:
		_put(change, entry[0], entry[1], entry[2], p.get("settings", {}))
		var report := {"path": Nodes.path_of(root, entry[0])}
		report.merge(_size_of(entry[2]))
		out.append(report)
	change.commit()
	return ok({"baked": out})


## A mesh with a file of its own keeps it, and gets the new content. Otherwise the region gets `fresh`.
func _put(change: SceneEdit, region: Node, mesh: Resource, fresh: Resource, settings: Dictionary) -> void:
	var property := &"navigation_polygon" if region is NavigationRegion2D else &"navigation_mesh"
	if mesh == null or mesh.resource_path.is_empty() or mesh.resource_path.contains("::"):
		change.set_property(region, property, fresh)
		return
	for name: String in ["vertices", "polygons"] + settings.keys():
		change.set_property(mesh, name, fresh.get(name))
	change.touch(mesh)


## The geometry can only be read from nodes that are in the tree. Without the editor a copy of the scene,
## with none of its scripts, is put there for as long as that takes.
func _bake_into(mesh: Resource, root: Node, region: Node) -> void:
	var copy: Node = null
	var source_node := region
	if not root.is_inside_tree():
		copy = root.duplicate(Node.DUPLICATE_GROUPS)
		var tree: SceneTree = Engine.get_main_loop()
		tree.root.add_child(copy)
		source_node = copy.get_node(root.get_path_to(region))
	# Godot warns that it reads meshes back from the renderer. That only matters while a game runs.
	var printing := Engine.print_error_messages
	Engine.print_error_messages = copy == null and printing
	if mesh is NavigationPolygon:
		var flat := NavigationMeshSourceGeometryData2D.new()
		NavigationServer2D.parse_source_geometry_data(mesh, flat, source_node)
		NavigationServer2D.bake_from_source_geometry_data(mesh, flat)
	else:
		var solid := NavigationMeshSourceGeometryData3D.new()
		NavigationServer3D.parse_source_geometry_data(mesh, solid, source_node)
		mesh.clear()
		if solid.has_data():
			NavigationServer3D.bake_from_source_geometry_data(mesh, solid)
	Engine.print_error_messages = printing
	if copy != null:
		copy.free()


func _add_agent(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var dimension := _dimension(p, parent["node"], [])
	if not dimension["ok"]:
		return dimension
	var agent: Node = NavigationAgent2D.new() if dimension["flat"] else NavigationAgent3D.new()
	agent.name = Nodes.free_name(parent["node"], agent.get_class())
	var changed := Values.set_properties(agent, p.get("properties", {}))
	if not changed["ok"]:
		agent.free()
		return changed
	var path := add_to_scene("Add %s" % agent.name, parent["node"], agent)
	return ok({"path": path, "type": agent.get_class()})


func _path(p: Dictionary, call: RefCounted) -> Dictionary:
	var params := {"optimize": p.get("optimize", true)}
	var from: Variant = p["from"]
	var flat: bool = (from is Array and from.size() == 2) or (from is Dictionary and not from.has("z"))
	for key: String in ["from", "to"]:
		var point := Values.convert_to(p[key], {"name": key, "type": TYPE_VECTOR2 if flat else TYPE_VECTOR3})
		if not point["ok"]:
			return point
		params[key] = Values.to_json(point["result"])
	if p.has("layers"):
		var bits := Layers.bits("2d_navigation" if flat else "3d_navigation", p["layers"])
		if not bits["ok"]:
			return bits
		params["layers"] = bits["result"]
	return await game.request("navigation.path", params, call)
