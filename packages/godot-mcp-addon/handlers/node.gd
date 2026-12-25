@tool
extends "handler.gd"

const Expressions := preload("../services/expressions.gd")
const NodePaths := preload("../services/node_paths.gd")


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("node.add", _add)
	dispatcher.add("node.delete", _delete)
	dispatcher.add("node.duplicate", _duplicate)
	dispatcher.add("node.move", _move)
	dispatcher.add("node.rename", _rename)
	dispatcher.add("node.get", _get_node)
	dispatcher.add("node.modify", _modify)
	dispatcher.add("node.list_groups", _list_groups)
	dispatcher.add("node.attach_script", _attach_script)
	dispatcher.add("node.detach_script", _detach_script)
	dispatcher.add("node.evaluate_expression", _evaluate_expression)


func _add(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var made := Nodes.build(p)
	if not made["ok"]:
		return made
	var node: Node = made["node"]
	var change := workspace.edit("Add %s" % node.name)
	change.add_node(parent["node"], node, int(p.get("index", -1)))
	if p.get("unique_name", false):
		change.set_property(node, &"unique_name_in_owner", true)
	change.commit()
	return ok({"path": Nodes.path_of(parent["root"], node), "type": node.get_class()})


func _delete(p: Dictionary) -> Dictionary:
	var found := _child_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var path := Nodes.path_of(found["root"], node)
	var count := Nodes.walk(node).size()
	var change := workspace.edit("Delete %s" % node.name)
	var cut := change.remove_node(node).map(SceneEdit.describe_connection.bind(found["root"]))
	change.commit()
	return ok({"deleted": path, "node_count": count, "removed_connections": cut})


func _duplicate(p: Dictionary) -> Dictionary:
	var found := _child_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var parent := node.get_parent()
	if p.has("parent_path"):
		parent = Nodes.find(found["root"], p["parent_path"])
		if parent == null:
			return fail("scene.node_path_not_found", "There is no node %s." % p["parent_path"])
	var copy := node.duplicate()
	copy.name = Nodes.free_name(parent, p.get("name", node.name))
	var index := node.get_index() + 1 if parent == node.get_parent() else -1
	return ok({"path": add_to_scene("Duplicate %s" % node.name, parent, copy, index)})


func _move(p: Dictionary) -> Dictionary:
	var found := _child_of(p)
	if not found["ok"]:
		return found
	var root: Node = found["root"]
	var node: Node = found["node"]
	var parent := Nodes.find(root, p["parent_path"]) if p.has("parent_path") else node.get_parent()
	if parent == null:
		return fail("scene.node_path_not_found", "There is no node %s." % p["parent_path"])
	if parent == node or node.is_ancestor_of(parent):
		return fail("node.cycle_detected", "A node can't be moved below itself.")

	var change := workspace.edit("Move %s" % node.name)
	var updated := 0
	var name := str(node.name)
	if parent != node.get_parent():
		name = Nodes.free_name(parent, name)
		updated = NodePaths.new(root, node, parent, name).update(change)
		if name != node.name:
			change.set_property(node, &"name", name)
	change.move_node(node, parent, int(p.get("index", -1)))
	if p.get("keep_global_transform", true) and (node is Node2D or node is Node3D):
		var flat := node is Node2D
		var there: Variant = Nodes.global_transform(parent, flat)
		if not node.top_level:
			change.set_property(node, &"transform", there.affine_inverse() * Nodes.global_transform(node, flat))
	change.commit()
	return ok({"path": Nodes.path_of(root, node), "index": node.get_index(), "updated_paths": updated})


func _rename(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var root: Node = found["root"]
	var node: Node = found["node"]
	var old_name := str(node.name)
	var name: String = p["new_name"].validate_node_name()
	var change := workspace.edit("Rename %s" % old_name)
	var updated := 0
	if node != root:
		if Nodes.free_name(node.get_parent(), name, node) != name:
			return fail("node.name_collision", "Another child of the same parent is called %s." % name)
		updated = NodePaths.new(root, node, node.get_parent(), name).update(change)
	change.set_property(node, &"name", name)
	change.commit()
	return ok(
		{
			"path": Nodes.path_of(root, node),
			"updated_paths": updated,
			"scripts_that_name_it": _scripts_that_name(root, old_name),
		}
	)


## The scripts of the scene with a path such as `$Old/Child` or `get_node("Old")`.
static func _scripts_that_name(root: Node, name: String) -> PackedStringArray:
	var found := PackedStringArray()
	var mention := RegEx.create_from_string("[$%%/\"']%s(?![\\w])" % name)
	for node in Nodes.walk(root):
		var script: Script = node.get_script()
		if script != null and not script.resource_path in found and mention.search(script.source_code) != null:
			found.append(script.resource_path)
	return found


func _get_node(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var properties := {}
	if p.has("properties"):
		var named := Nodes.named_properties(node, p["properties"])
		if not named["ok"]:
			return named
		properties = named["result"]
	else:
		properties = Nodes.properties(node, p.get("all_properties", false))
	var out := Nodes.outline(found["root"], node, 0, 0)
	out["inherits"] = _ancestry(node)
	out["groups"] = node.get_groups().filter(func(group: StringName) -> bool: return not str(group).begins_with("_"))
	out["unique_name"] = node.unique_name_in_owner
	out["children"] = node.get_children().map(func(child: Node) -> StringName: return child.name)
	out["properties"] = properties
	var metadata := {}
	for key in node.get_meta_list():
		if not str(key).begins_with("_"):
			metadata[key] = node.get_meta(key)
	if not metadata.is_empty():
		out["metadata"] = metadata
	return ok(out)


static func _ancestry(node: Node) -> PackedStringArray:
	var out := PackedStringArray()
	var type := ClassDB.get_parent_class(node.get_class())
	while type != &"Object":
		out.append(type)
		type = ClassDB.get_parent_class(type)
	return out


func _modify(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var change := workspace.edit("Change %s" % node.name)
	var changed := change.set_properties(node, p.get("properties", {}))
	if not changed["ok"]:
		return changed
	for group: String in p.get("add_groups", []):
		if not node.is_in_group(group):
			change.call_method(node, &"add_to_group", [group, true], &"remove_from_group", [group])
	for group: String in p.get("remove_groups", []):
		if node.is_in_group(group):
			change.call_method(node, &"remove_from_group", [group], &"add_to_group", [group, true])
	for key: String in p.get("metadata", {}):
		if not key.is_valid_ascii_identifier():
			return fail("value.invalid", "%s is not a name for metadata. Use letters, digits and underscores." % key)
		var before: Variant = node.get_meta(key) if node.has_meta(key) else null
		# Metadata that is set to null is removed.
		change.call_method(node, &"set_meta", [key, Values.untyped(p["metadata"][key])], &"set_meta", [key, before])
	if p.has("unique_name"):
		if node == found["root"]:
			return fail("node.is_root", "The root can't have a unique name.")
		change.set_property(node, &"unique_name_in_owner", p["unique_name"])
	change.commit()
	return ok({"path": Nodes.path_of(found["root"], node), "changed": changed["result"], "groups": node.get_groups()})


func _list_groups(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var groups := {}
	for node in Nodes.walk(found["node"]):
		for group in node.get_groups():
			if not str(group).begins_with("_"):
				groups.get_or_add(group, []).append(Nodes.path_of(found["root"], node))
	return ok({"scene": workspace.scene_path(), "groups": groups})


func _attach_script(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var file := existing_file(p["script_path"], "script.path_not_found")
	if not file["ok"]:
		return file
	var script := load(file["path"]) as Script
	if script == null:
		return fail("script.invalid", "%s is not a script that loads." % file["path"])
	if node.get_script() != null and not p.get("replace", false):
		return fail("node.script_already_attached", "The node has the script %s. Set replace to exchange it." % Nodes.script_path(node))
	if not node.is_class(script.get_instance_base_type()):
		return fail(
			"node.wrong_type",
			"The script is for a %s, and the node is a %s." % [script.get_instance_base_type(), node.get_class()]
		)
	var change := workspace.edit("Attach script")
	change.set_property(node, &"script", script)
	change.commit()
	return ok({"path": Nodes.path_of(found["root"], node), "script": file["path"]})


func _detach_script(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var script: Variant = Nodes.script_path(node)
	if script == null:
		return fail("node.no_script", "The node has no script.")
	var change := workspace.edit("Detach script")
	change.set_property(node, &"script", null)
	change.commit()
	return ok({"path": Nodes.path_of(found["root"], node), "detached": script})


func _evaluate_expression(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var outcome := Expressions.evaluate(found["node"], p["expression"], p.get("inputs", {}))
	# The expression may have called a method that changes the scene.
	workspace.discard_changes()
	return outcome


func _child_of(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if found["ok"] and found["node"] == found["root"]:
		return fail("node.is_root", "This can't be done with the root of the scene.")
	return found
