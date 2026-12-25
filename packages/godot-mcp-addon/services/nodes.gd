@tool
extends RefCounted

## Finding, describing and creating the nodes of a scene.

const Errors := preload("../errors.gd")
const Files := preload("files.gd")
const Values := preload("values.gd")


## The node at `path`, seen from the root of its scene. The name of the root may come first, so
## `Player`, `Main/Player` and `/root/Main/Player` all find it. Never leaves the scene.
static func find(root: Node, path: String) -> Node:
	var inner := path.strip_edges().trim_prefix("/root/")
	if inner.is_empty() or inner in [".", str(root.name)]:
		return root
	for candidate: String in [inner, inner.trim_prefix("%s/" % root.name)]:
		if candidate.begins_with("/"):
			continue
		var node := root.get_node_or_null(NodePath(candidate))
		if node != null and (node == root or root.is_ancestor_of(node)):
			return node
	return null


static func path_of(root: Node, node: Node) -> String:
	return str(root.get_path_to(node))


## The nodes that fit a selector: `{"path": "Player"}`, or any of `{"type", "group", "name", "below"}`.
static func select(root: Node, selector: Dictionary) -> Array[Node]:
	var start := find(root, str(selector.get("path", selector.get("below", "."))))
	if start == null:
		return []
	if selector.has("path"):
		return [start]
	var type: String = selector.get("type", "")
	var group: String = selector.get("group", "")
	var pattern: String = selector.get("name", "*")
	return walk(start).filter(
		func(node: Node) -> bool:
			return (
				(type.is_empty() or is_type(node, type))
				and (group.is_empty() or node.is_in_group(group))
				and str(node.name).matchn(pattern)
			)
	)


## `node` and everything below it, parents before children.
static func walk(node: Node) -> Array[Node]:
	var out: Array[Node] = [node]
	for child in node.get_children():
		out.append_array(walk(child))
	return out


## Whether `node` is of a built-in class, of a script class, or has the script at a `res://` path.
static func is_type(node: Node, type: String) -> bool:
	if node.is_class(type):
		return true
	var script: Script = node.get_script()
	while script != null:
		if script.get_global_name() == type or script.resource_path == type:
			return true
		script = script.get_base_script()
	return false


## A node as an outline: name, type, path, script, and its children down to `max_depth`.
static func outline(root: Node, node: Node, max_depth: int, max_children: int) -> Dictionary:
	var out := {
		"name": node.name,
		"type": node.get_class(),
		"path": path_of(root, node),
		"script": script_path(node),
		"child_count": node.get_child_count(),
	}
	if node != root and not node.scene_file_path.is_empty():
		out["instance_of"] = node.scene_file_path
	if max_depth > 0 and node.get_child_count() > 0:
		out["children"] = node.get_children().slice(0, max_children).map(
			func(child: Node) -> Dictionary: return outline(root, child, max_depth - 1, max_children)
		)
	return out


## The connections that are saved with the scene, as
## `{"from": Node, "signal", "to": Node, "method", "flags", "binds"}`.
static func connections(root: Node) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var scene := PackedScene.new()
	scene.pack(root)
	var state := scene.get_state()
	for i in state.get_connection_count():
		out.append(
			{
				"from": root.get_node(state.get_connection_source(i)),
				"signal": state.get_connection_signal(i),
				"to": root.get_node(state.get_connection_target(i)),
				"method": state.get_connection_method(i),
				"flags": state.get_connection_flags(i),
				"binds": state.get_connection_binds(i),
			}
		)
	return out


static func script_path(node: Node) -> Variant:
	var script: Script = node.get_script()
	return null if script == null else script.resource_path


## The properties the inspector shows, as JSON. Only the ones that were changed, unless `all` is set.
## `with_variables` adds the variables of the script that are not exported.
static func properties(node: Object, all: bool = false, with_variables: bool = false) -> Dictionary:
	var shown := PROPERTY_USAGE_EDITOR | (PROPERTY_USAGE_SCRIPT_VARIABLE if with_variables else 0)
	var out := {}
	for info in node.get_property_list():
		var name: String = info["name"]
		if info["usage"] & shown and (all or node.get(name) != Values.default_of(node, name)):
			out[name] = Values.to_json(node.get(name))
	return out


## The properties with these names. They can go into a value, as in `position:x`.
static func named_properties(node: Object, names: Array) -> Dictionary:
	var out := {}
	for name: String in names:
		if Values.property_info(node, name.get_slice(":", 0)).is_empty():
			return Errors.fail("node.property_unknown", "%s has no property %s." % [node.get_class(), name])
		out[name] = Values.to_json(node.get_indexed(NodePath(name)))
	return {"ok": true, "result": out}


## A new node from a class name, a script class, a scene file or a script file.
static func create(type: String) -> Dictionary:
	if type.contains("/"):
		return _create_from_file(type)
	for entry in ProjectSettings.get_global_class_list():
		if entry["class"] == type:
			return _create_from_file(entry["path"])
	if ClassDB.is_parent_class(type, "Node") and ClassDB.can_instantiate(type):
		return {"ok": true, "node": ClassDB.instantiate(type)}
	return Errors.fail(
		"node.type_unknown",
		"%s is not a node class that can be created. If its script is new, use project_refresh first." % type,
		{"type": type}
	)


static func _create_from_file(raw: String) -> Dictionary:
	var file := Files.resolve(raw)
	if not file["ok"]:
		return file
	var resource: Resource = load(file["path"]) if ResourceLoader.exists(file["path"]) else null
	if resource is PackedScene:
		var instance: Node = resource.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
		if instance != null:
			return {"ok": true, "node": instance}
	elif resource is Script and ClassDB.is_parent_class(resource.get_instance_base_type(), "Node"):
		var node: Node = ClassDB.instantiate(resource.get_instance_base_type())
		node.set_script(resource)
		return {"ok": true, "node": node}
	return Errors.fail("node.type_unknown", "%s is not a scene or a node script that loads." % file["path"], {"type": raw})


## New nodes from `{"type", "name", "properties", "groups", "children"}`. Only the type is needed.
static func build(spec: Dictionary) -> Dictionary:
	var made := create(str(spec.get("type", "")))
	if not made["ok"]:
		return made
	var node: Node = made["node"]
	node.name = str(spec.get("name", _default_name(node))).validate_node_name()
	var changed := Values.set_properties(node, spec.get("properties", {}))
	if not changed["ok"]:
		node.free()
		return changed
	for group: String in spec.get("groups", []):
		node.add_to_group(group, true)
	for child: Dictionary in spec.get("children", []):
		var below := build(child)
		if not below["ok"]:
			node.free()
			return below
		node.add_child(below["node"], true)
	return made


static func _default_name(node: Node) -> String:
	if not node.scene_file_path.is_empty():
		return node.name
	var script: Script = node.get_script()
	return node.get_class() if script == null or script.get_global_name().is_empty() else str(script.get_global_name())


## `wanted`, or `wanted2`, `wanted3` and so on when a child of `parent` already has that name.
static func free_name(parent: Node, wanted: String, except: Node = null) -> String:
	var base := wanted.validate_node_name()
	var name := base
	var number := 2
	while parent.get_children().any(func(child: Node) -> bool: return child != except and child.name == name):
		name = "%s%d" % [base, number]
		number += 1
	return name


## Where a `Node2D` or `Node3D` is in the world. Also works while the scene is not in the tree, as in
## headless Godot. Any other node counts as the origin.
static func global_transform(node: Node, flat: bool) -> Variant:
	var transform: Variant = Transform2D.IDENTITY if flat else Transform3D.IDENTITY
	while node is Node2D if flat else node is Node3D:
		transform = node.transform * transform
		if node.top_level:
			break
		node = node.get_parent()
	return transform
