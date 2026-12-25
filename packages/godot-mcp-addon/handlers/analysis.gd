@tool
extends "handler.gd"

## Numbers about the project and its scenes.

const CodeFiles := preload("../services/code_files.gd")
const Source := preload("../services/source.gd")

const _ASSETS := {
	"texture": ["png", "jpg", "jpeg", "webp", "svg", "bmp", "tga", "exr", "hdr", "dds", "ktx"],
	"audio": ["wav", "ogg", "mp3"],
	"model": ["glb", "gltf", "fbx", "obj", "blend", "dae"],
	"font": ["ttf", "otf", "woff", "woff2", "fnt"],
	"video": ["ogv"],
}

static var _signal := RegEx.create_from_string("(?m)^[ \\t]*signal[ \\t]+(\\w+)")
static var _block_comment := RegEx.create_from_string("/\\*[\\s\\S]*?\\*/")


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("analysis.scene_complexity", _scene_complexity)
	dispatcher.add("analysis.signal_flow", _signal_flow)
	dispatcher.add("analysis.metrics", _metrics)


func _scene_complexity(p: Dictionary) -> Dictionary:
	if p.has("scene_path"):
		var file := existing_file(p["scene_path"], "scene.path_not_found")
		if not file["ok"]:
			return file
		var measured := _measure(file["path"])
		if measured.is_empty():
			return fail("scene.open_failed", "Godot could not load the scene.", {"path": file["path"]})
		return ok({"scenes": [measured]})
	var scenes := []
	var failed := []
	for path in CodeFiles.list(p.get("pattern", ""), ["tscn", "scn"]):
		var measured := _measure(path)
		if measured.is_empty():
			failed.append(path)
		else:
			scenes.append(measured)
	scenes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["nodes"] > b["nodes"])
	var result := {"scene_count": scenes.size(), "scenes": scenes.slice(0, int(p.get("limit", 10)))}
	if not failed.is_empty():
		result["failed_to_load"] = failed
	return ok(result)


## The numbers of one scene, with the nodes of its instances. Empty when it does not load.
static func _measure(path: String) -> Dictionary:
	var scene := load(path) as PackedScene
	var root: Node = null if scene == null else scene.instantiate()
	if root == null:
		return {}
	var nodes := Nodes.walk(root)
	var depth := 0
	var instances := {}
	var parents := []
	for node in nodes:
		var steps := 0
		var above := node
		while above != root:
			above = above.get_parent()
			steps += 1
		depth = maxi(depth, steps)
		if node != root and not node.scene_file_path.is_empty():
			instances[node.scene_file_path] = instances.get(node.scene_file_path, 0) + 1
		if node.get_child_count() > 0:
			parents.append({"path": Nodes.path_of(root, node), "children": node.get_child_count()})
	parents.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["children"] > b["children"])
	root.free()
	var instanced := instances.keys().map(
		func(file: String) -> Dictionary: return {"path": file, "count": instances[file]}
	)
	return {
		"path": path,
		"nodes": nodes.size(),
		"depth": depth,
		"most_children": parents.slice(0, 5),
		"instances": instanced,
	}


func _signal_flow(_p: Dictionary) -> Dictionary:
	var sources := {}
	for path in CodeFiles.list("", ["gd", "cs"]):
		sources[path] = CodeFiles.read(path)
	var connected := {}
	var broken := []
	var unchecked := []
	for path in CodeFiles.list("", ["tscn", "scn"]):
		_check_connections(path, connected, broken, unchecked)
	var unused := []
	for path: String in sources:
		if path.get_extension() != "gd":
			continue
		var code := Source.code_only(sources[path])
		for found in _signal.search_all(code):
			var name := found.get_string(1)
			if not connected.has(name) and not _is_used(name, sources):
				unused.append({"path": path, "line": Source.line_at(code, found.get_start(1)), "signal": name})
	var result := {"unused_signals": unused, "broken_connections": broken}
	if not unchecked.is_empty():
		result["unchecked_connections"] = unchecked
	return ok(result)


## Whether any script names the signal outside of declarations, in code or in a string.
static func _is_used(name: String, sources: Dictionary) -> bool:
	var word := RegEx.create_from_string("\\b%s\\b" % name)
	var declaration := RegEx.create_from_string("\\bsignal[ \\t]+%s\\b" % name)
	for path: String in sources:
		var text: String = sources[path]
		var code := declaration.sub(CodeFiles.code_only(path, text), "", true)
		if word.search(code) != null:
			return true
		for token in CodeFiles.tokens(path, text):
			var part := token.get_string()
			if not part.begins_with("#") and not part.begins_with("/") and word.search(part) != null:
				return true
	return false


static func _check_connections(path: String, connected: Dictionary, broken: Array, unchecked: Array) -> void:
	var scene := load(path) as PackedScene
	var root: Node = null if scene == null else scene.instantiate()
	if root == null:
		return
	var state := scene.get_state()
	for i in state.get_connection_count():
		var name := str(state.get_connection_signal(i))
		var method := str(state.get_connection_method(i))
		connected[name] = true
		var target := root.get_node_or_null(state.get_connection_target(i))
		var to := str(state.get_connection_target(i))
		var entry := {"scene": path, "signal": name, "target_path": to, "method": method}
		if target == null:
			entry["problem"] = "The target node does not exist."
			broken.append(entry)
		elif not _has_method(target, method):
			var script: Script = target.get_script()
			if script != null and script.get_script_method_list().is_empty() and not script.can_instantiate():
				entry["problem"] = "The script of the target does not compile."
				unchecked.append(entry)
			else:
				entry["problem"] = "The target has no such method."
				broken.append(entry)
	root.free()


## Also works in the editor, where scripts that are not tools have no instance.
static func _has_method(node: Node, method: String) -> bool:
	if node.has_method(method) or ClassDB.class_has_method(node.get_class(), method):
		return true
	var script: Script = node.get_script()
	if script == null:
		return false
	return script.get_script_method_list().any(func(info: Dictionary) -> bool: return info["name"] == method)


func _metrics(_p: Dictionary) -> Dictionary:
	var scripts := {}
	var largest := []
	for path in CodeFiles.list("", CodeFiles.SCRIPTS):
		var language: String = {"gd": "gdscript", "cs": "csharp"}.get(path.get_extension(), "shader")
		var lines := _lines_of_code(path, CodeFiles.read(path))
		if not scripts.has(language):
			scripts[language] = {"files": 0, "lines_of_code": 0}
		scripts[language]["files"] += 1
		scripts[language]["lines_of_code"] += lines
		largest.append({"path": path, "lines_of_code": lines})
	largest.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["lines_of_code"] > b["lines_of_code"])
	var assets := {}
	for type: String in _ASSETS:
		var files := CodeFiles.list("", _ASSETS[type])
		if not files.is_empty():
			var bytes := 0
			for path in files:
				bytes += FileAccess.get_size(path)
			assets[type] = {"files": files.size(), "size_bytes": bytes}
	return ok(
		{
			"scripts": scripts,
			"scenes": CodeFiles.list("", ["tscn", "scn"]).size(),
			"resources": CodeFiles.list("", ["tres", "res"]).size(),
			"assets": assets,
			"largest_scripts": largest.slice(0, 5),
		}
	)


## The lines that are not blank and not only a comment.
static func _lines_of_code(path: String, text: String) -> int:
	var marker := "#" if path.get_extension() == "gd" else "//"
	if marker == "//":
		text = _block_comment.sub(text, "", true)
	var count := 0
	for line in text.split("\n"):
		var content := line.strip_edges()
		if not content.is_empty() and not content.begins_with(marker):
			count += 1
	return count
