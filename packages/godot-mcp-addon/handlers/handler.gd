@tool
extends RefCounted

## Base of every handler. A handler registers its methods in `register` and answers with `ok(...)` or
## `fail(...)`.

const Errors := preload("../errors.gd")
const Dispatcher := preload("../dispatcher.gd")
const Files := preload("../services/files.gd")
const Game := preload("../services/game.gd")
const GodotLog := preload("../services/godot_log.gd")
const Nodes := preload("../services/nodes.gd")
const SceneEdit := preload("../services/scene_edit.gd")
const Values := preload("../services/values.gd")
const Workspace := preload("../services/workspace.gd")

var workspace: Workspace
var game: Game
## What Godot printed.
var output: GodotLog


func _init(dispatcher: Dispatcher, p_game: Game) -> void:
	workspace = dispatcher.workspace
	output = dispatcher.output
	game = p_game
	register(dispatcher)


func register(_dispatcher: Dispatcher) -> void:
	pass


static func ok(result: Variant) -> Dictionary:
	return {"ok": true, "result": result}


static func fail(symbol: String, hint: String, context: Dictionary = {}) -> Dictionary:
	return Errors.fail(symbol, hint, context)


## The scene a request is about, as `{"ok": true, "root": Node}`: the one at `scene_path`, or the open
## one.
func scene_of(p: Dictionary) -> Dictionary:
	if p.has("scene_path"):
		var file := existing_file(p["scene_path"], "scene.path_not_found")
		if not file["ok"]:
			return file
		var opened := workspace.open(file["path"])
		if not opened["ok"]:
			return opened
	if workspace.root() == null:
		return fail("editor.no_active_scene", "No scene is open. Open one with scene_open.")
	return {"ok": true, "root": workspace.root()}


## The node that the parameter `key` names, as `{"ok": true, "root": Node, "node": Node}`. With `type`
## it has to be of that class.
func node_of(p: Dictionary, key: String = "path", type: String = "Node") -> Dictionary:
	var scene := scene_of(p)
	if not scene["ok"]:
		return scene
	var path := str(p.get(key, "."))
	var node := Nodes.find(scene["root"], path)
	if node == null:
		return fail("scene.node_path_not_found", "There is no node %s in %s." % [path, workspace.scene_path()], {"path": path})
	if not node.is_class(type):
		return fail("node.wrong_type", "%s is a %s, not a %s." % [path, node.get_class(), type], {"path": path})
	scene["node"] = node
	return scene


## The file at `raw`, as `{"ok": true, "path": "res://..."}`, or a failure with `symbol`.
func existing_file(raw: String, symbol: String) -> Dictionary:
	var file := Files.resolve(raw)
	if file["ok"] and not Files.exists(file["path"]):
		return fail(symbol, "There is no file %s." % file["path"], {"path": file["path"]})
	return file


## A file to write, as `{"ok": true, "path": "res://..."}`. It fails when the file exists and `overwrite`
## is false, or when the extension is not one of `extensions`.
func new_file(raw: String, overwrite: bool, extensions: Array = []) -> Dictionary:
	var file := Files.resolve(raw)
	if not file["ok"]:
		return file
	var path: String = file["path"]
	if not extensions.is_empty() and not path.get_extension() in extensions:
		return fail("file.wrong_type", "The file name has to end in .%s." % " or .".join(extensions), {"path": path})
	if Files.exists(path) and not overwrite:
		return fail("file.exists", "%s exists. Choose another path, or set overwrite." % path, {"path": path})
	return file


## Add `node` below `parent` as one undo step, and return its path in the scene.
func add_to_scene(title: String, parent: Node, node: Node, index: int = -1) -> String:
	var change := workspace.edit(title)
	change.add_node(parent, node, index)
	change.commit()
	return Nodes.path_of(workspace.root(), node)
