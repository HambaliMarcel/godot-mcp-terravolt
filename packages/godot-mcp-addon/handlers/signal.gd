@tool
extends "handler.gd"

const Source := preload("../services/source.gd")


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("signal.list_declared", _list_declared)
	dispatcher.add("signal.add_declaration", _add_declaration)
	dispatcher.add("signal.remove_declaration", _remove_declaration)
	dispatcher.add("signal.connect", _connect)
	dispatcher.add("signal.disconnect", _disconnect)
	dispatcher.add("signal.list_connections", _list_connections)
	dispatcher.add("signal.bulk_connect", _bulk_connect)
	dispatcher.add("signal.bulk_disconnect", _bulk_disconnect)
	dispatcher.add("signal.graph", _graph)


func _list_declared(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var out := []
	if node.get_script() != null:
		for info: Dictionary in node.get_script().get_script_signal_list():
			out.append({"name": info["name"], "arguments": _arguments(info), "builtin": false})
	if p.get("include_builtin", false):
		for info in ClassDB.class_get_signal_list(node.get_class()):
			out.append({"name": info["name"], "arguments": _arguments(info), "builtin": true})
	return ok({"path": Nodes.path_of(found["root"], node), "signals": out})


static func _arguments(info: Dictionary) -> Array:
	return info["args"].map(
		func(arg: Dictionary) -> Dictionary:
			var type: String = arg["class_name"]
			if type.is_empty():
				type = "Variant" if arg["type"] == TYPE_NIL else type_string(arg["type"])
			return {"name": arg["name"], "type": type}
	)


func _add_declaration(p: Dictionary) -> Dictionary:
	var file := _script_file(p)
	if not file["ok"]:
		return file
	var name: String = p["name"]
	var arguments := PackedStringArray()
	for argument: Dictionary in p.get("arguments", []):
		var type := str(argument.get("type", ""))
		arguments.append(str(argument.get("name", "")) + ("" if type.is_empty() else ": " + type))
	for word in [name] + Array(arguments).map(func(a: String) -> String: return a.get_slice(":", 0)):
		if not word.is_valid_ascii_identifier():
			return fail("value.invalid", "%s is not a valid name." % word)
	var source: String = file["source"]
	if _declaration(source, name) >= 0:
		return fail("signal.name_exists", "The script already declares the signal %s." % name)

	var lines := source.split("\n")
	var at := Source.first_member_line(source)
	var code := Source.code_only(source).split("\n")
	for i in code.size():
		if code[i].begins_with("signal "):
			at = i + 1
	var added := PackedStringArray()
	if at > 0 and not code[at - 1].begins_with("signal ") and not lines[at - 1].is_empty():
		added.append("")
	for line in str(p.get("comment", "")).split("\n", false):
		added.append("## " + line)
	added.append("signal %s(%s)" % [name, ", ".join(arguments)] if not arguments.is_empty() else "signal " + name)
	if at < lines.size() and not lines[at].is_empty() and not code[at].begins_with("signal "):
		added.append("")
	var written := workspace.write_text(file["path"], "\n".join(lines.slice(0, at) + added + lines.slice(at)))
	if not written["ok"]:
		return written
	return ok({"script": file["path"], "declaration": added[-1] if not added[-1].is_empty() else added[-2]})


func _remove_declaration(p: Dictionary) -> Dictionary:
	var file := _script_file(p)
	if not file["ok"]:
		return file
	var name: String = p["name"]
	var source: String = file["source"]
	var line := _declaration(source, name)
	if line < 0:
		return fail("signal.unknown", "The script does not declare the signal %s." % name)
	var used_in := []
	for position in Source.uses(source, name):
		if Source.line_at(source, position) != line + 1:
			used_in.append(Source.line_at(source, position))
	if not used_in.is_empty() and not p.get("force", false):
		return fail("signal.in_use", "The script still uses the signal.", {"lines": used_in})

	var lines := source.split("\n")
	var first := line
	while first > 0 and lines[first - 1].begins_with("##"):
		first -= 1
	var after := line + 1
	if first > 0 and after < lines.size() and lines[first - 1].is_empty() and lines[after].is_empty():
		after += 1
	var written := workspace.write_text(file["path"], "\n".join(lines.slice(0, first) + lines.slice(after)))
	return ok({"script": file["path"], "removed": lines[line], "still_used_in_lines": used_in}) if written["ok"] else written


func _script_file(p: Dictionary) -> Dictionary:
	var file := existing_file(p["script_path"], "script.path_not_found")
	if file["ok"]:
		if file["path"].get_extension() != "gd":
			return fail("script.not_gdscript", "This works with GDScript files only.")
		file["source"] = FileAccess.get_file_as_string(file["path"])
	return file


## The line that declares the signal, counted from 0, or -1.
static func _declaration(source: String, name: String) -> int:
	var found := RegEx.create_from_string("(?m)^signal\\s+%s\\b" % name).search(Source.code_only(source))
	return -1 if found == null else Source.line_at(source, found.get_start()) - 1


func _connect(p: Dictionary) -> Dictionary:
	return _change_connections(p, [p], true)


func _bulk_connect(p: Dictionary) -> Dictionary:
	return _change_connections(p, p["connections"], true)


func _disconnect(p: Dictionary) -> Dictionary:
	return _change_connections(p, [p], false)


func _bulk_disconnect(p: Dictionary) -> Dictionary:
	return _change_connections(p, p["connections"], false)


func _change_connections(p: Dictionary, specs: Array, connect: bool) -> Dictionary:
	var scene := scene_of(p)
	if not scene["ok"]:
		return scene
	var change := workspace.edit("Connect signals" if connect else "Disconnect signals")
	var done := []
	for spec: Dictionary in specs:
		var ends := _ends(scene["root"], spec)
		if not ends["ok"]:
			return ends
		var from: Node = ends["from"]
		var name: String = spec["signal"]
		var existing: Dictionary = ends["existing"]
		if connect:
			if not existing.is_empty():
				return fail("signal.already_connected", "%s is already connected to %s." % [name, spec["method"]])
			var target := Callable(ends["to"], spec["method"])
			if spec.has("binds"):
				target = target.bindv(Values.untyped(spec["binds"]))
			var flags := CONNECT_PERSIST
			flags |= CONNECT_DEFERRED if spec.get("deferred", false) else 0
			flags |= CONNECT_ONE_SHOT if spec.get("one_shot", false) else 0
			change.call_method(from, &"connect", [name, target, flags], &"disconnect", [name, target])
		else:
			if existing.is_empty():
				return fail("signal.not_connected", "%s is not connected to %s." % [name, spec["method"]])
			var target: Callable = existing["callable"]
			change.call_method(from, &"disconnect", [name, target], &"connect", [name, target, existing["flags"]])
		done.append(
			{
				"path": Nodes.path_of(scene["root"], from),
				"signal": name,
				"target_path": Nodes.path_of(scene["root"], ends["to"]),
				"method": spec["method"],
			}
		)
	change.commit()
	return ok({"connected" if connect else "disconnected": done})


## The two nodes of a connection, and the connection itself when it exists.
static func _ends(root: Node, spec: Dictionary) -> Dictionary:
	var from := Nodes.find(root, spec["path"])
	var to := Nodes.find(root, spec["target_path"])
	if from == null or to == null:
		return fail("scene.node_path_not_found", "There is no node %s." % spec["path" if from == null else "target_path"])
	if not from.has_signal(spec["signal"]):
		return fail("signal.unknown", "%s has no signal %s." % [spec["path"], spec["signal"]])
	var existing := {}
	for connection in from.get_signal_connection_list(spec["signal"]):
		var target: Callable = connection["callable"]
		if target.get_object() == to and target.get_method() == spec["method"]:
			existing = connection
	if existing.is_empty() and not to.has_method(spec["method"]):
		return fail("signal.method_unknown", "%s has no method %s. Add it to its script first." % [spec["target_path"], spec["method"]])
	return {"ok": true, "from": from, "to": to, "existing": existing}


func _list_connections(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var out := []
	for connection in Nodes.connections(found["root"]):
		if p.has("path") and not found["node"] in [connection["from"], connection["to"]]:
			continue
		if p.has("signal") and connection["signal"] != p["signal"]:
			continue
		out.append(
			{
				"path": Nodes.path_of(found["root"], connection["from"]),
				"signal": connection["signal"],
				"target_path": Nodes.path_of(found["root"], connection["to"]),
				"method": connection["method"],
				"deferred": bool(connection["flags"] & CONNECT_DEFERRED),
				"one_shot": bool(connection["flags"] & CONNECT_ONE_SHOT),
				"binds": connection["binds"],
				"method_exists": connection["to"].has_method(connection["method"]),
			}
		)
	return ok({"scene": workspace.scene_path(), "connections": out})


func _graph(p: Dictionary) -> Dictionary:
	var scene := scene_of(p)
	if not scene["ok"]:
		return scene
	var root: Node = scene["root"]
	var dot: bool = p.get("format", "mermaid") == "dot"
	var ids := {}
	var nodes := PackedStringArray()
	var arrows := PackedStringArray()
	for connection in Nodes.connections(root):
		for node: Node in [connection["from"], connection["to"]]:
			if ids.has(node):
				continue
			ids[node] = "n%d" % ids.size()
			var label := "%s (%s)" % [root.name if node == root else Nodes.path_of(root, node), node.get_class()]
			nodes.append(('  %s [label="%s"];' if dot else '  %s["%s"]') % [ids[node], label])
		var label := "%s: %s" % [connection["signal"], connection["method"]]
		var arrow := '  %s -> %s [label="%s"];' if dot else '  %s -->|"%s"| %s'
		var parts := [ids[connection["from"]], ids[connection["to"]], label]
		arrows.append(arrow % (parts if dot else [parts[0], parts[2], parts[1]]))
	var lines := ["digraph signals {" if dot else "flowchart LR"] + Array(nodes) + Array(arrows) + (["}"] if dot else [])
	return ok({"scene": workspace.scene_path(), "connection_count": arrows.size(), "graph": "\n".join(lines)})
