@tool
extends "handler.gd"

## Meshes, cameras, lights, the environment and grid maps.

const Bounds := preload("../services/bounds.gd")
const Shapes := preload("../services/shapes.gd")

const _MESHES := {
	"box": "BoxMesh", "sphere": "SphereMesh", "capsule": "CapsuleMesh", "cylinder": "CylinderMesh",
	"plane": "PlaneMesh", "quad": "QuadMesh", "prism": "PrismMesh", "torus": "TorusMesh",
}
const _LIGHTS := {"directional": "DirectionalLight3D", "omni": "OmniLight3D", "spot": "SpotLight3D"}
const _TONEMAPS := ["linear", "reinhard", "filmic", "aces", "agx"]


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("scene_3d.add_mesh_instance", _add_mesh_instance)
	dispatcher.add("scene_3d.add_camera", _add_camera)
	dispatcher.add("scene_3d.add_light", _add_light)
	dispatcher.add("scene_3d.set_environment", _set_environment)
	dispatcher.add("scene_3d.add_gridmap", _add_gridmap)
	dispatcher.add("scene_3d.frame_subject", _frame_subject)


## Set the properties, give the node a free name and add it below `parent_path`.
func _place(p: Dictionary, parent: Dictionary, node: Node, default_name: String) -> Dictionary:
	node.name = Nodes.free_name(parent["node"], p.get("name", default_name))
	var changed := Values.set_properties(node, p.get("properties", {}))
	if changed["ok"] and p.has("look_at"):
		changed = _turn_to(node, parent, p["look_at"])
	if not changed["ok"]:
		node.free()
	return changed


## Turn the node so that its front, -Z, points at a position or at a node.
func _turn_to(node: Node3D, parent: Dictionary, target: Variant) -> Dictionary:
	var at: Vector3
	if target is String:
		var other := Nodes.find(parent["root"], target)
		if other == null:
			return fail("scene.node_path_not_found", "There is no node %s to look at." % target, {"path": target})
		var box: Variant = Bounds.of_3d(other)
		at = Nodes.global_transform(other, false).origin if box == null else box.get_center()
	else:
		var point := Values.convert_to(target, {"name": "look_at", "type": TYPE_VECTOR3})
		if not point["ok"]:
			return point
		at = point["result"]
	var above: Transform3D = Nodes.global_transform(parent["node"], false)
	var origin := above * node.position
	var direction := at - origin
	if direction.is_zero_approx():
		return fail("value.invalid", "look_at is where the node is. Set another position.")
	var up := Vector3.FORWARD if absf(direction.normalized().y) > 0.999 else Vector3.UP
	var turned := Transform3D(Basis.looking_at(direction, up), origin)
	var local := above.affine_inverse() * turned
	node.transform = Transform3D(local.basis.orthonormalized().scaled_local(node.scale), local.origin)
	return ok(null)


func _add_mesh_instance(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var made := _mesh_node(p["mesh"])
	if not made["ok"]:
		return made
	var node: Node3D = made["node"]
	var changed := _place(p, parent, node, made["name"])
	if not changed["ok"]:
		return changed
	if p.has("material"):
		if not node is MeshInstance3D:
			node.free()
			return fail("scene_3d.material_needs_mesh", "A model brings its own materials. Leave material out.")
		var material := _material(p["material"])
		if not material["ok"]:
			node.free()
			return material
		node.material_override = material["result"]
	if p.get("collision", false):
		var body := _collision_for(node, p["mesh"])
		if not body["ok"]:
			node.free()
			return body
		node.add_child(body["node"])
	var path := add_to_scene("Add %s" % node.name, parent["node"], node)
	return ok({"path": path, "type": node.get_class()})


## A `MeshInstance3D` for a primitive or a mesh file, or the instance of a model.
func _mesh_node(spec: Variant) -> Dictionary:
	var mesh: Mesh
	var name := "Mesh"
	if spec is String:
		var file := existing_file(spec, "file.not_found")
		if not file["ok"]:
			return file
		var resource: Resource = load(file["path"]) if ResourceLoader.exists(file["path"]) else null
		name = file["path"].get_file().get_basename().to_pascal_case()
		if resource is PackedScene:
			var model: Node = resource.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
			if not model is Node3D:
				model.free()
				return fail("file.wrong_type", "%s is not a 3D model or scene." % file["path"])
			return {"ok": true, "node": model, "name": str(model.name)}
		if not resource is Mesh:
			return fail("file.wrong_type", "%s is not a mesh or a model that Godot has imported." % file["path"])
		mesh = resource
	elif spec is Dictionary and _MESHES.has(spec.get("type")):
		var values: Dictionary = spec.duplicate()
		values.erase("type")
		var type: String = spec["type"]
		if type == "sphere" and values.has("radius") and not values.has("height"):
			values["height"] = values["radius"] * 2.0
		if type == "cylinder" and values.has("radius"):
			values.merge({"top_radius": values["radius"], "bottom_radius": values["radius"]})
			values.erase("radius")
		var made := Values.new_resource(_MESHES[type], values)
		if not made["ok"]:
			return made
		mesh = made["result"]
		name = type.capitalize()
	else:
		var types := ", ".join(_MESHES.keys())
		return fail("value.invalid", "mesh is the path of a mesh or model, or {\"type\"} with one of: %s." % types)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	return {"ok": true, "node": node, "name": name}


func _material(spec: Variant) -> Dictionary:
	if spec is Dictionary:
		if spec.has("class") or spec.has("resource"):
			return Values.convert_to(spec, {"name": "material", "type": TYPE_OBJECT, "class_name": "Material"})
		return Values.new_resource("StandardMaterial3D", spec)
	if not spec is String:
		return fail("value.invalid", "material is a path, a color or properties of a StandardMaterial3D.")
	if spec.contains("/") or spec.get_extension() in ["tres", "res", "material"]:
		var file := existing_file(spec, "file.not_found")
		if not file["ok"]:
			return file
		return Values.convert_to(file["path"], {"name": "material", "type": TYPE_OBJECT, "class_name": "Material"})
	return Values.new_resource("StandardMaterial3D", {"albedo_color": spec})


## A static body with shapes that fit, to be a child of the mesh or model.
func _collision_for(node: Node3D, spec: Variant) -> Dictionary:
	var body := StaticBody3D.new()
	body.name = "StaticBody3D"
	var type: String = spec.get("type", "") if spec is Dictionary else ""
	if type in ["box", "sphere", "capsule", "cylinder"]:
		var mesh: Mesh = node.mesh
		var sizes := {"type": type}
		if type == "box":
			sizes["size"] = mesh.size
		else:
			sizes["radius"] = mesh.top_radius if type == "cylinder" else mesh.radius
			sizes["height"] = mesh.height
		var shape := Shapes.build(sizes, false, node, Transform3D.IDENTITY)
		if not shape["ok"]:
			body.free()
			return shape
		shape["node"].name = "CollisionShape3D"
		body.add_child(shape["node"])
		return {"ok": true, "node": body}

	# Any other shape follows the triangles of each mesh.
	for item in Nodes.walk(node):
		if not item is MeshInstance3D or item.mesh == null:
			continue
		var holder := CollisionShape3D.new()
		holder.name = "CollisionShape3D"
		holder.shape = item.mesh.create_trimesh_shape()
		var there: Transform3D = Nodes.global_transform(node, false)
		if item != node:
			holder.transform = there.affine_inverse() * Nodes.global_transform(item, false)
		body.add_child(holder, true)
	if body.get_child_count() == 0:
		body.free()
		return fail("scene_3d.no_mesh", "The model has no mesh to make a collision shape from.")
	return {"ok": true, "node": body}


func _add_camera(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var camera := Camera3D.new()
	var projection: int = ["perspective", "orthogonal", "frustum"].find(p.get("projection", "perspective"))
	camera.projection = projection as Camera3D.ProjectionType
	var changed := _place(p, parent, camera, "Camera3D")
	if not changed["ok"]:
		return changed
	var change := workspace.edit("Add %s" % camera.name)
	if p.get("current", false):
		camera.current = true
		for other in Nodes.walk(parent["root"]):
			if other is Camera3D and other.current and other.owner in [parent["root"], null]:
				change.set_property(other, &"current", false)
	change.add_node(parent["node"], camera)
	change.commit()
	return ok({"path": Nodes.path_of(parent["root"], camera), "type": "Camera3D"})


func _add_light(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var light: Light3D = ClassDB.instantiate(_LIGHTS[p["type"]])
	if p.has("color"):
		var color := Values.convert_to(p["color"], {"name": "color", "type": TYPE_COLOR})
		if not color["ok"]:
			light.free()
			return color
		light.light_color = color["result"]
	light.light_energy = p.get("energy", light.light_energy)
	light.shadow_enabled = p.get("shadows", false)
	var changed := _place(p, parent, light, light.get_class())
	if not changed["ok"]:
		return changed
	var path := add_to_scene("Add %s" % light.name, parent["node"], light)
	return ok({"path": path, "type": light.get_class()})


func _set_environment(p: Dictionary) -> Dictionary:
	var scene := scene_of(p)
	if not scene["ok"]:
		return scene
	var root: Node = scene["root"]
	var holders := Nodes.walk(root).filter(
		func(node: Node) -> bool: return node is WorldEnvironment and (node == root or node.owner == root)
	)
	var holder: WorldEnvironment = null if holders.is_empty() else holders[0]
	var environment: Environment = null if holder == null else holder.environment
	var values := _environment_values(p)
	if not values["ok"]:
		return values

	var created := environment == null
	if created:
		environment = Environment.new()
	var change := workspace.edit("Set the environment")
	var changed := change.set_properties(environment, values["result"])
	if not changed["ok"]:
		return changed
	if holder == null:
		holder = WorldEnvironment.new()
		holder.name = Nodes.free_name(root, "WorldEnvironment")
		holder.environment = environment
		change.add_node(root, holder)
	elif created:
		change.set_property(holder, &"environment", environment)
	else:
		change.touch(environment)
	change.commit()
	return ok({"path": Nodes.path_of(root, holder), "created": created, "changed": changed["result"].keys()})


## The parameters as properties of an `Environment`. `properties` comes last and wins.
func _environment_values(p: Dictionary) -> Dictionary:
	var out := {}
	if p.has("sky"):
		var sky := _sky(str(p["sky"]))
		if not sky["ok"]:
			return sky
		out.merge(sky["result"])
	if p.has("ambient_color"):
		out["ambient_light_source"] = Environment.AMBIENT_SOURCE_COLOR
		out["ambient_light_color"] = p["ambient_color"]
	if p.has("ambient_energy"):
		out["ambient_light_energy"] = p["ambient_energy"]
	if p.has("fog"):
		out["fog_enabled"] = p["fog"] > 0
		if p["fog"] > 0:
			out["fog_density"] = p["fog"]
	if p.has("fog_color"):
		out["fog_light_color"] = p["fog_color"]
	if p.has("tonemap"):
		out["tonemap_mode"] = _TONEMAPS.find(p["tonemap"])
	if p.has("glow"):
		out["glow_enabled"] = p["glow"]
	if p.has("ssao"):
		out["ssao_enabled"] = p["ssao"]
	out.merge(p.get("properties", {}), true)
	return ok(out)


## `procedural`, `none`, a color, or the path of a panorama picture.
func _sky(value: String) -> Dictionary:
	if value == "none":
		return ok({"background_mode": Environment.BG_CLEAR_COLOR, "sky": null})
	var sky := Sky.new()
	if value == "procedural":
		sky.sky_material = ProceduralSkyMaterial.new()
	elif value.contains("/") or not value.get_extension().is_empty():
		var file := existing_file(value, "file.not_found")
		if not file["ok"]:
			return file
		var picture := load(file["path"]) as Texture2D if ResourceLoader.exists(file["path"]) else null
		if picture == null:
			return fail("file.wrong_type", "%s is not a picture that Godot has imported." % file["path"])
		sky.sky_material = PanoramaSkyMaterial.new()
		sky.sky_material.panorama = picture
	else:
		return ok({"background_mode": Environment.BG_COLOR, "background_color": value})
	return ok({"background_mode": Environment.BG_SKY, "sky": sky})


func _add_gridmap(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var file := existing_file(p["mesh_library_path"], "file.not_found")
	if not file["ok"]:
		return file
	var library := load(file["path"]) as MeshLibrary if ResourceLoader.exists(file["path"]) else null
	if library == null:
		return fail("file.wrong_type", "%s is not a MeshLibrary." % file["path"])
	var grid := GridMap.new()
	grid.mesh_library = library
	if p.has("cell_size"):
		var size := Values.convert_to(p["cell_size"], {"name": "cell_size", "type": TYPE_VECTOR3})
		if not size["ok"]:
			grid.free()
			return size
		grid.cell_size = size["result"]
	for cell: Dictionary in p.get("cells", []):
		var set_up := _set_cell(grid, library, cell)
		if not set_up["ok"]:
			grid.free()
			return set_up
	var changed := _place(p, parent, grid, "GridMap")
	if not changed["ok"]:
		return changed
	var count := grid.get_used_cells().size()
	var path := add_to_scene("Add %s" % grid.name, parent["node"], grid)
	return ok({"path": path, "type": "GridMap", "cells": count})


func _set_cell(grid: GridMap, library: MeshLibrary, cell: Dictionary) -> Dictionary:
	var at := Values.convert_to(cell.get("at"), {"name": "at", "type": TYPE_VECTOR3I})
	if not at["ok"]:
		return at
	var raw: Variant = cell.get("item")
	var item := -1
	if raw is String:
		item = library.find_item_by_name(raw)
	elif (raw is float or raw is int) and int(raw) in library.get_item_list():
		item = int(raw)
	if item < 0:
		var names := Array(library.get_item_list()).map(
			func(id: int) -> String: return "%d %s" % [id, library.get_item_name(id)]
		)
		return fail("scene_3d.item_unknown", "The library has no item %s. It has: %s." % [raw, ", ".join(names)])
	var turn: Variant = cell.get("rotation", 0)
	if turn is float or turn is int:
		turn = [0, turn, 0]
	var degrees := Values.convert_to(turn, {"name": "rotation", "type": TYPE_VECTOR3})
	if not degrees["ok"]:
		return degrees
	var radians: Vector3 = degrees["result"] * (PI / 180.0)
	grid.set_cell_item(at["result"], item, grid.get_orthogonal_index_from_basis(Basis.from_euler(radians)))
	return ok(null)


func _frame_subject(p: Dictionary) -> Dictionary:
	var found := node_of(p, "camera_path", "Camera3D")
	if not found["ok"]:
		return found
	var camera: Camera3D = found["node"]
	if camera.projection == Camera3D.PROJECTION_FRUSTUM:
		return fail("scene_3d.projection_unsupported", "This works with perspective and orthogonal cameras.")
	var root: Node = found["root"]
	var box: Variant = null
	for path: String in p.get("subjects", ["."]):
		var subject := Nodes.find(root, path)
		if subject == null:
			return fail("scene.node_path_not_found", "There is no node %s." % path, {"path": path})
		var part: Variant = Bounds.of_3d(subject)
		if part == null:
			if p.has("subjects"):
				var hint := "%s shows nothing with a size, such as a mesh." % path
				return fail("scene_3d.no_bounds", hint, {"path": path})
			continue
		box = part if box == null else box.merge(part)
	if box == null:
		return fail("scene_3d.no_bounds", "The scene shows nothing with a size to frame.")

	var pitch := deg_to_rad(-p.get("pitch_deg", 20.0))
	var turn := Basis.from_euler(Vector3(pitch, deg_to_rad(p.get("yaw_deg", 0.0)), 0.0))
	var margin: float = p.get("margin", 1.1)
	var width: float = ProjectSettings.get_setting("display/window/size/viewport_width")
	var height: float = ProjectSettings.get_setting("display/window/size/viewport_height")
	var aspect := width / height
	# Half of the view, as the tangent of the angle or as a size, across and upwards.
	var half := tan(deg_to_rad(camera.fov) / 2.0)
	var view := Vector2(half * aspect, half)
	if camera.keep_aspect == Camera3D.KEEP_WIDTH:
		view = Vector2(half, half / aspect)

	var distance := 0.0
	var reach := Vector2.ZERO
	var near_side := 0.0
	var far_side := 0.0
	for i in 8:
		var corner: Vector3 = turn.inverse() * (box.get_endpoint(i) - box.get_center())
		reach = reach.max(Vector2(absf(corner.x), absf(corner.y)))
		near_side = maxf(near_side, corner.z)
		far_side = minf(far_side, corner.z)
		var needed := maxf(absf(corner.x) / view.x, absf(corner.y) / view.y) * margin
		distance = maxf(distance, corner.z + needed)
	var orthogonal := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	if orthogonal:
		distance = near_side + maxf(box.size.length(), 1.0)
	distance = maxf(distance, near_side + camera.near * 2.0)

	var target: Vector3 = box.get_center()
	var global := Transform3D(turn, target + turn.z * distance)
	var parent_global: Transform3D = Transform3D.IDENTITY
	if camera != root and not camera.top_level:
		parent_global = Nodes.global_transform(camera.get_parent(), false)
	var change := workspace.edit("Frame with %s" % camera.name)
	change.set_property(camera, &"transform", parent_global.affine_inverse() * global)
	var out := {"path": Nodes.path_of(root, camera), "position": global.origin, "distance": snappedf(distance, 0.001)}
	if orthogonal:
		var across := reach.x * 2.0
		var up := reach.y * 2.0
		var wide := camera.keep_aspect == Camera3D.KEEP_WIDTH
		var size := maxf(across, up * aspect) if wide else maxf(up, across / aspect)
		change.set_property(camera, &"size", size * margin)
		out["size"] = snappedf(size * margin, 0.001)
	if distance - far_side > camera.far:
		change.set_property(camera, &"far", (distance - far_side) * 1.5)
	change.commit()
	return ok(out)
