@tool
extends "handler.gd"

const CodeFiles := preload("../services/code_files.gd")

const _SCENES := ["tscn", "scn"]
const _MODELS := ["glb", "gltf", "fbx", "blend", "dae"]


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("scene.list", _list)
	dispatcher.add("scene.get", _get_scene)
	dispatcher.add("scene.open", _open)
	dispatcher.add("scene.close", _close)
	dispatcher.add("scene.save", _save)
	dispatcher.add("scene.save_as", _save_as)
	dispatcher.add("scene.create", _create)
	dispatcher.add("scene.delete", _delete)
	dispatcher.add("scene.instantiate", _instantiate)
	dispatcher.add("scene.pack", _pack)
	dispatcher.add("scene.get_tree", _get_tree)
	dispatcher.add("scene.find_in_tree", _find_in_tree)
	dispatcher.add("scene.validate", _validate)
	dispatcher.add("scene.replace", _replace)


func _list(p: Dictionary) -> Dictionary:
	var scenes := []
	for path in Files.list(_SCENES + (_MODELS if p.get("include_imported", false) else [])):
		if Files.matches(path, p.get("pattern", "")):
			scenes.append(Files.info(path))
	return ok({"scenes": scenes, "total": scenes.size(), "open": workspace.scene_path()})


func _get_scene(p: Dictionary) -> Dictionary:
	var file := _scene_file(p["path"])
	if not file["ok"]:
		return file
	var scene := load(file["path"]) as PackedScene
	if scene == null:
		return fail("scene.open_failed", "%s is not a scene that loads." % file["path"])
	var state := scene.get_state()
	var out := Files.info(file["path"])
	out["root_name"] = state.get_node_name(0)
	out["root_type"] = state.get_node_type(0)
	if state.get_node_instance(0) != null:
		out["inherits"] = state.get_node_instance(0).resource_path
	out["node_count"] = state.get_node_count()
	out["dependencies"] = Files.dependencies(file["path"])
	return ok(out)


func _open(p: Dictionary) -> Dictionary:
	var file := _scene_file(p["path"])
	if not file["ok"]:
		return file
	var opened := workspace.open(file["path"])
	return ok(_about_open()) if opened["ok"] else opened


func _close(p: Dictionary) -> Dictionary:
	if workspace.has_unsaved_changes():
		if not p.has("unsaved"):
			return fail("scene.unsaved", "%s has unsaved changes. Choose to save or to discard them." % workspace.scene_path())
		if p["unsaved"] == "save":
			var saved := workspace.save()
			if not saved["ok"]:
				return saved
	var path := workspace.scene_path()
	var closed := workspace.close()
	return ok({"closed": path, "still_open": workspace.open_scenes()}) if closed["ok"] else closed


func _save(p: Dictionary) -> Dictionary:
	var scene := scene_of(p)
	if not scene["ok"]:
		return scene
	var saved := workspace.save()
	return ok(Files.info(workspace.scene_path())) if saved["ok"] else saved


func _save_as(p: Dictionary) -> Dictionary:
	var scene := scene_of({})
	if not scene["ok"]:
		return scene
	var file := new_file(p["path"], p.get("overwrite", false), _SCENES)
	if not file["ok"]:
		return file
	var saved := workspace.save(file["path"])
	return ok(Files.info(file["path"])) if saved["ok"] else saved


func _create(p: Dictionary) -> Dictionary:
	var file := new_file(p["path"], p.get("overwrite", false), _SCENES)
	if not file["ok"]:
		return file
	var made := Nodes.build(
		{
			"type": p.get("root_type", "Node2D"),
			"name": p.get("root_name", file["path"].get_file().get_basename().to_pascal_case()),
			"properties": p.get("properties", {}),
			"children": p.get("children", []),
		}
	)
	if not made["ok"]:
		return made
	var root: Node = made["node"]
	var written := _write_branch(root, file["path"])
	var count := Nodes.walk(root).size()
	root.free()
	if not written["ok"]:
		return written
	if file["path"] == workspace.scene_path():
		workspace.reload()
	var out := Files.info(file["path"])
	out["node_count"] = count
	return ok(out)


## Save `root` and the nodes below it as a scene. The nodes must not belong to another scene.
func _write_branch(root: Node, path: String) -> Dictionary:
	for node in SceneEdit.own_nodes(root):
		if node != root:
			node.owner = root
	var scene := PackedScene.new()
	var error := scene.pack(root)
	if error != OK:
		return fail("scene.save_failed", "Godot could not pack the nodes: %s." % error_string(error))
	var saved := Files.save_resource(scene, path)
	if saved["ok"]:
		workspace.files_changed([path])
	return saved


func _delete(p: Dictionary) -> Dictionary:
	var file := _scene_file(p["path"])
	if not file["ok"]:
		return file
	var users := Files.users_of(file["path"])
	if not users.is_empty() and not p.get("force", false):
		return fail("resource.dependency_block", "Other files use this scene.", {"used_by": users})
	if file["path"] in workspace.open_scenes():
		workspace.open(file["path"])
		workspace.close()
	var deleted := Files.delete(file["path"])
	if not deleted["ok"]:
		return deleted
	workspace.files_changed([file["path"]])
	return ok({"deleted": file["path"], "was_used_by": users})


func _instantiate(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var file := _scene_file(p["source_path"])
	if not file["ok"]:
		return file
	if _contains(file["path"], workspace.scene_path()):
		return fail("scene.cycle", "%s contains the scene it would be placed in." % file["path"])
	var spec := {"type": file["path"], "properties": p.get("properties", {})}
	if p.has("name"):
		spec["name"] = p["name"]
	var made := Nodes.build(spec)
	if not made["ok"]:
		return made
	return ok({"path": add_to_scene("Add %s" % file["path"].get_file(), parent["node"], made["node"], int(p.get("index", -1)))})


## Whether the scene at `path` is `wanted` or uses it at any depth.
static func _contains(path: String, wanted: String) -> bool:
	var todo := [path]
	var seen := {}
	while not todo.is_empty():
		var next: String = todo.pop_back()
		if next == wanted:
			return true
		if not seen.has(next) and next.get_extension() in _SCENES:
			seen[next] = true
			todo.append_array(Files.dependencies(next))
	return false


func _pack(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var file := new_file(p["output_path"], p.get("overwrite", false), _SCENES)
	if not file["ok"]:
		return file
	if p.get("replace", false) and node == found["root"]:
		return fail("node.is_root", "The root can't be replaced by an instance of itself.")
	var copy := _copy_branch(node)
	var written := _write_branch(copy, file["path"])
	copy.free()
	if not written["ok"]:
		return written
	var out := Files.info(file["path"])
	if p.get("replace", false):
		var instance: Node = load(file["path"]).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
		instance.name = node.name
		var change := workspace.edit("Save branch as scene")
		var cut := change.remove_node(node)
		change.add_node(node.get_parent(), instance, node.get_index())
		out["lost_connections"] = change.connect_again(cut, node, instance)
		change.commit()
		out["replaced"] = Nodes.path_of(found["root"], instance)
	return ok(out)


## A copy of a node and everything below it, without the connections that lead out of the copy.
static func _copy_branch(node: Node) -> Node:
	var copy := node.duplicate()
	for item in Nodes.walk(copy):
		for info in item.get_signal_list():
			for connection in item.get_signal_connection_list(info["name"]):
				var target: Object = connection["callable"].get_object()
				if target is Node and target != copy and not copy.is_ancestor_of(target):
					item.disconnect(info["name"], connection["callable"])
	return copy


func _get_tree(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	return ok(
		{
			"scene": workspace.scene_path(),
			"node_count": Nodes.walk(found["node"]).size(),
			"tree": Nodes.outline(found["root"], found["node"], int(p.get("max_depth", 4)), int(p.get("max_children", 50))),
		}
	)


func _find_in_tree(p: Dictionary) -> Dictionary:
	var scene := scene_of(p)
	if not scene["ok"]:
		return scene
	var nodes := Nodes.select(scene["root"], p)
	var matches := []
	for node in nodes.slice(0, int(p.get("limit", 50))):
		var entry := {"path": Nodes.path_of(scene["root"], node), "type": node.get_class()}
		if node.get_script() != null:
			entry["script"] = Nodes.script_path(node)
		if p.get("include_properties", false):
			entry["properties"] = Nodes.properties(node)
		matches.append(entry)
	return ok({"scene": workspace.scene_path(), "matches": matches, "total": nodes.size()})


func _validate(p: Dictionary) -> Dictionary:
	var path := workspace.scene_path()
	if p.has("scene_path"):
		var file := _scene_file(p["scene_path"])
		if not file["ok"]:
			return file
		path = file["path"]
	var problems := []
	for used in Files.all_dependencies(path):
		if not ResourceLoader.exists(used):
			problems.append({"problem": "missing file", "file": used})
		elif used.get_extension() == "gd":
			for found: Dictionary in CodeFiles.check(used, CodeFiles.read(used), output)["problems"]:
				problems.append(
					{
						"problem": "script with errors",
						"file": found["path"],
						"line": found["line"],
						"message": found["message"],
					}
				)
	var scene := scene_of(p)
	if not scene["ok"]:
		# A scene with a missing file does not always open, and then the missing file is the answer.
		return scene if problems.is_empty() else ok({"scene": path, "valid": false, "problems": problems})

	var root: Node = scene["root"]
	for connection in Nodes.connections(root):
		if not connection["to"].has_method(connection["method"]):
			problems.append(
				{
					"problem": "signal connected to a missing method",
					"node": Nodes.path_of(root, connection["from"]),
					"signal": connection["signal"],
					"target": Nodes.path_of(root, connection["to"]),
					"method": connection["method"],
				}
			)
	return ok({"scene": workspace.scene_path(), "valid": problems.is_empty(), "problems": problems})


func _replace(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var old: Node = found["node"]
	if old == found["root"]:
		return fail("node.is_root", "The root can't be replaced. Create a new scene instead.")
	var made := Nodes.build({"type": p["type"], "name": str(old.name)})
	if not made["ok"]:
		return made
	var node: Node = made["node"]
	for info in old.get_property_list():
		var name: String = info["name"]
		var stored: bool = info["usage"] & PROPERTY_USAGE_STORAGE and not name in ["script", "scene_file_path"]
		if stored and typeof(node.get(name)) == typeof(old.get(name)):
			node.set(name, old.get(name))
	for group in old.get_groups():
		if not str(group).begins_with("_"):
			node.add_to_group(group, true)
	node.unique_name_in_owner = false

	var children: Array[Node] = []
	if p.get("keep_children", true):
		children = old.get_children().filter(func(child: Node) -> bool: return child.owner == old.owner)
	var change := workspace.edit("Replace %s" % old.name)
	var cut := change.remove_node(old, children)
	change.add_node(old.get_parent(), node, old.get_index())
	for child in children:
		change.move_node(child, node)
	if old.unique_name_in_owner:
		change.set_property(node, &"unique_name_in_owner", true)
	var lost := change.connect_again(cut, old, node)
	change.commit()
	return ok({"path": Nodes.path_of(found["root"], node), "type": node.get_class(), "lost_connections": lost})


func _scene_file(raw: String) -> Dictionary:
	return existing_file(raw, "scene.path_not_found")


func _about_open() -> Dictionary:
	return {
		"scene": workspace.scene_path(),
		"root_type": workspace.root().get_class(),
		"node_count": Nodes.walk(workspace.root()).size(),
		"open_scenes": workspace.open_scenes(),
	}
