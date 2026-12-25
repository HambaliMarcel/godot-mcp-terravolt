@tool
extends "handler.gd"

## Bodies, collision layers and rays.

const Layers := preload("../services/layers.gd")
const ProjectHandler := preload("project.gd")
const Shapes := preload("../services/shapes.gd")


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("physics.add_body", _add_body)
	dispatcher.add("physics.set_layers", _set_layers)
	dispatcher.add("physics.list_layers", _list_layers)
	dispatcher.add("physics.set_layer_name", _set_layer_name)
	dispatcher.add_task("physics.raycast", _raycast)


func _add_body(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var spec := {"type": p["type"], "name": p.get("name", p["type"]), "properties": p.get("properties", {})}
	var made := Nodes.build(spec)
	if not made["ok"]:
		return made
	var body: Node = made["node"]
	var flat := body is Node2D
	var set_up := _set_up_body(p, parent, body, flat)
	if not set_up["ok"]:
		body.free()
		return set_up
	body.name = Nodes.free_name(parent["node"], body.name)
	var path := add_to_scene("Add %s" % body.name, parent["node"], body)
	return ok({"path": path, "type": body.get_class()})


func _set_up_body(p: Dictionary, parent: Dictionary, body: Node, flat: bool) -> Dictionary:
	var kind := "2d_physics" if flat else "3d_physics"
	for key: String in ["layers", "mask"]:
		if p.has(key):
			var bits := Layers.bits(kind, p[key])
			if not bits["ok"]:
				return bits
			body.set("collision_layer" if key == "layers" else "collision_mask", bits["result"])
	var place: Variant = Nodes.global_transform(parent["node"], flat) * body.transform
	var shape := Shapes.build(p["shape"], flat, parent["root"], place)
	if not shape["ok"]:
		return shape
	shape["node"].name = "CollisionShape"
	body.add_child(shape["node"])
	return ok(null)


func _set_layers(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	if not "collision_layer" in node or not "collision_mask" in node:
		return fail("node.wrong_type", "%s is a %s, which has no collision layers." % [p["path"], node.get_class()])
	if not p.has("layers") and not p.has("mask"):
		return fail("value.invalid", "Give layers, mask or both.")
	var kind := "3d_physics" if node is Node3D else "2d_physics"
	var values := {}
	for key: String in ["layers", "mask"]:
		if p.has(key):
			var bits := Layers.bits(kind, p[key])
			if not bits["ok"]:
				return bits
			values["collision_layer" if key == "layers" else "collision_mask"] = bits["result"]
	var change := workspace.edit("Set collision layers of %s" % node.name)
	for property: String in values:
		change.set_property(node, property, values[property])
	change.commit()
	return ok(
		{
			"path": Nodes.path_of(found["root"], node),
			"layers": Layers.numbers(node.get("collision_layer")),
			"mask": Layers.numbers(node.get("collision_mask")),
		}
	)


func _list_layers(p: Dictionary) -> Dictionary:
	var out := {}
	for kind: String in [p["kind"]] if p.has("kind") else Layers.KINDS:
		var names := Layers.names(kind)
		if not names.is_empty() or p.has("kind"):
			out[kind] = names.keys().map(func(layer: int) -> Dictionary: return {"layer": layer, "name": names[layer]})
	return ok({"layers": out})


func _set_layer_name(p: Dictionary) -> Dictionary:
	var kind: String = p["kind"]
	var layer := int(p["layer"])
	var name: String = p["name"].strip_edges()
	if layer > Layers.count(kind):
		return fail("value.invalid", "%s has %d layers." % [kind, Layers.count(kind)])
	var taken: Variant = Layers.names(kind).find_key(name)
	if not name.is_empty() and taken != null and taken != layer:
		return fail("physics.layer_name_taken", "Layer %d is called %s already." % [taken, name])
	var before := str(ProjectSettings.get_setting(Layers.setting(kind, layer), ""))
	ProjectSettings.set_setting(Layers.setting(kind, layer), name)
	var saved := ProjectHandler._save()
	if not saved["ok"]:
		return saved
	return ok({"kind": kind, "layer": layer, "before": before, "after": name})


func _raycast(p: Dictionary, call: RefCounted) -> Dictionary:
	var rays: Array = p.get("rays", [p] if p.has("from") and p.has("to") else [])
	if rays.is_empty():
		return fail("value.invalid", "Give from and to, or a list of rays.")
	var flat := _is_flat(rays[0].get("from"))
	var converted := []
	for ray: Dictionary in rays:
		var ends := []
		for key: String in ["from", "to"]:
			var end := Values.convert_to(ray.get(key), {"name": key, "type": TYPE_VECTOR2 if flat else TYPE_VECTOR3})
			if not end["ok"]:
				return end
			ends.append(Values.to_json(end["result"]))
		converted.append({"from": ends[0], "to": ends[1]})
	var params := {
		"flat": flat,
		"rays": converted,
		"exclude": p.get("exclude", []),
		"hit_areas": p.get("hit_areas", false),
	}
	if p.has("mask"):
		var bits := Layers.bits("2d_physics" if flat else "3d_physics", p["mask"])
		if not bits["ok"]:
			return bits
		params["mask"] = bits["result"]
	var answer: Dictionary = await game.request("physics.raycast", params, call)
	if answer["ok"] and not p.has("rays"):
		return ok(answer["result"]["rays"][0])
	return answer


static func _is_flat(point: Variant) -> bool:
	if point is Array:
		return point.size() == 2
	return point is Dictionary and not point.has("z")
