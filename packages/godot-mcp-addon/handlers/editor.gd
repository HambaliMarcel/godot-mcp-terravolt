@tool
extends "handler.gd"

const _ALLOW_CODE := "terravolt_mcp/security/allow_execute_script"


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("editor.screenshot", _screenshot)
	dispatcher.add("editor.focus_node", _focus_node)
	dispatcher.add("editor.open_script", _open_script)
	dispatcher.add("editor.run_undo", _run_undo)
	dispatcher.add("editor.run_redo", _run_redo)
	dispatcher.add_task("editor.execute_script", _execute_script)
	dispatcher.add("editor.error_log_tail", _error_log_tail)


func _screenshot(p: Dictionary) -> Dictionary:
	if DisplayServer.get_name() == "headless":
		return fail("editor.no_picture", "This editor runs without a window.")
	var viewport: Viewport
	match p.get("target", "editor"):
		"2d":
			viewport = EditorInterface.get_editor_viewport_2d()
		"3d":
			viewport = EditorInterface.get_editor_viewport_3d()
		_:
			viewport = EditorInterface.get_base_control().get_viewport()
	var image := viewport.get_texture().get_image()
	if image == null or image.is_empty():
		return fail("editor.no_picture", "The editor has not drawn this view.")
	return ok(Values.picture(image, int(p.get("max_size", 1024))))


func _focus_node(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(found["node"])
	EditorInterface.edit_node(found["node"])
	return ok({"selected": Nodes.path_of(found["root"], found["node"])})


func _open_script(p: Dictionary) -> Dictionary:
	var file := existing_file(p["path"], "script.path_not_found")
	if not file["ok"]:
		return file
	var script := load(file["path"]) as Script
	if script == null:
		return fail("script.invalid", "%s is not a script that loads." % file["path"])
	EditorInterface.edit_script(script, int(p.get("line", 1)), int(p.get("column", 0)))
	EditorInterface.set_main_screen_editor("Script")
	return ok({"opened": file["path"]})


func _run_undo(p: Dictionary) -> Dictionary:
	return _walk_history(int(p.get("steps", 1)), false)


func _run_redo(p: Dictionary) -> Dictionary:
	return _walk_history(int(p.get("steps", 1)), true)


func _walk_history(steps: int, forward: bool) -> Dictionary:
	var scene := scene_of({})
	if not scene["ok"]:
		return scene
	var manager := EditorInterface.get_editor_undo_redo()
	var history := manager.get_history_undo_redo(manager.get_object_history_id(scene["root"]))
	var done := PackedStringArray()
	for i in steps:
		if not (history.has_redo() if forward else history.has_undo()):
			break
		if forward:
			history.redo()
			done.append(history.get_current_action_name())
		else:
			done.append(history.get_current_action_name())
			history.undo()
	return ok({"redone" if forward else "undone": done})


func _execute_script(p: Dictionary, _call: RefCounted) -> Dictionary:
	if not ProjectSettings.get_setting(_ALLOW_CODE, false):
		return fail("editor.execute_script_disabled", "The user has not allowed this. The project setting is %s." % _ALLOW_CODE)
	var from := output.position()
	var script := GDScript.new()
	script.source_code = "@tool\nextends RefCounted\n\n\nfunc run(root: Node) -> Variant:\n%s\n\treturn null\n" % p["code"].indent("\t")
	if script.reload() != OK:
		return fail("script.invalid", output.errors_since(from))
	var value: Variant = await script.new().run(workspace.root())
	return ok({"returned": value, "output": output.since(from)})


func _error_log_tail(p: Dictionary) -> Dictionary:
	var entries := output.tail(int(p.get("lines", 50)), p.get("level", "warning"), int(p.get("after", 0)))
	return ok({"entries": entries, "position": output.position()})
