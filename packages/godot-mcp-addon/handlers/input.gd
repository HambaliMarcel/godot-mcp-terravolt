@tool
extends "handler.gd"

## The input map: the actions of the project and the events that trigger them.

const InputEvents := preload("../services/input_events.gd")
const ProjectHandler := preload("project.gd")
const Source := preload("../services/source.gd")

## The deadzone the editor gives a new action.
const _DEADZONE := 0.2
const _CODE := ["gd", "cs"]
const _SCENES := ["tscn", "tres"]
## Properties of scenes and resources whose text is something else than the name of an action.
const _NOT_ACTIONS := [
	"text", "tooltip_text", "placeholder_text", "title", "name", "resource_name", "animation",
	"current_animation", "autoplay", "bus", "theme_type_variation",
]


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("input.list_actions", _list_actions)
	dispatcher.add("input.add_action", _add_action)
	dispatcher.add("input.remove_action", _remove_action)
	dispatcher.add("input.set_action_events", _set_action_events)
	dispatcher.add("input.rename_action", _rename_action)


func _list_actions(p: Dictionary) -> Dictionary:
	var out := []
	for info in ProjectSettings.get_property_list():
		var setting: String = info["name"]
		if not setting.begins_with("input/"):
			continue
		var name := setting.trim_prefix("input/")
		if p.get("include_builtin", false) or not _is_builtin(name):
			out.append(_describe(name))
	return ok({"actions": out})


func _add_action(p: Dictionary) -> Dictionary:
	var name: String = p["name"]
	var valid := _check_new_name(name)
	if not valid["ok"]:
		return valid
	var events := _events(p.get("events", []))
	if not events["ok"]:
		return events
	return _store(name, p.get("deadzone", _DEADZONE), events["result"])


func _set_action_events(p: Dictionary) -> Dictionary:
	var name: String = p["name"]
	if not ProjectSettings.has_setting("input/" + name):
		return _unknown(name)
	var events := _events(p["events"])
	if not events["ok"]:
		return events
	var current: Dictionary = ProjectSettings.get_setting("input/" + name)
	var deadzone: float = p.get("deadzone", current.get("deadzone", _DEADZONE))
	return _store(name, deadzone, events["result"])


func _remove_action(p: Dictionary) -> Dictionary:
	var name: String = p["name"]
	if not ProjectSettings.has_setting("input/" + name):
		return _unknown(name)
	if _is_builtin(name):
		return fail("input.action_builtin", "%s is part of Godot and can't be removed." % name)
	var uses := _references(name)
	if not uses.is_empty() and not p.get("force", false):
		return fail("input.action_in_use", "These lines still use %s. Change them, or set force." % name, {"uses": uses})
	ProjectSettings.set_setting("input/" + name, null)
	var saved := ProjectHandler._save()
	if not saved["ok"]:
		return saved
	if InputMap.has_action(name):
		InputMap.erase_action(name)
	return ok({"removed": name, "still_used_in": uses})


func _rename_action(p: Dictionary) -> Dictionary:
	var from: String = p["from"]
	var to: String = p["to"]
	if not ProjectSettings.has_setting("input/" + from):
		return _unknown(from)
	if _is_builtin(from):
		return fail("input.action_builtin", "%s is part of Godot and can't be renamed." % from)
	var valid := _check_new_name(to)
	if not valid["ok"]:
		return valid
	var uses := _references(from)
	if p.get("dry_run", false):
		return ok({"from": from, "to": to, "uses": uses, "dry_run": true})

	var files := {}
	for use: Dictionary in uses:
		files[use["file"]] = true
	var open := Array(workspace.open_scenes()).filter(func(path: String) -> bool: return files.has(path))
	if workspace.is_editor():
		for path: String in open:
			if path in EditorInterface.get_unsaved_scenes():
				return fail("file.unsaved_changes", "%s uses the action and has unsaved changes. Save it first." % path)
		var edited := EditorInterface.get_script_editor().get_unsaved_files()
		for path: String in files:
			if path in edited:
				return fail("file.unsaved_changes", "%s has unsaved changes in the script editor. Save it first." % path)

	var setting: Dictionary = ProjectSettings.get_setting("input/" + from)
	var order := ProjectSettings.get_order("input/" + from)
	ProjectSettings.set_setting("input/" + to, setting)
	ProjectSettings.set_order("input/" + to, order)
	ProjectSettings.set_setting("input/" + from, null)
	var saved := ProjectHandler._save()
	if not saved["ok"]:
		return saved
	if InputMap.has_action(from):
		InputMap.erase_action(from)
	_apply(to, setting)

	for path: String in files:
		var written := workspace.write_text(path, _renamed(path, from, to))
		if not written["ok"]:
			return written
	for path: String in open:
		if workspace.is_editor():
			EditorInterface.reload_scene_from_path(path)
		else:
			workspace.reload()
	return ok({"from": from, "to": to, "uses": uses, "dry_run": false})


static func _describe(name: String) -> Dictionary:
	var setting: Dictionary = ProjectSettings.get_setting("input/" + name)
	return {
		"name": name,
		"deadzone": snappedf(setting.get("deadzone", _DEADZONE), 0.001),
		"events": setting.get("events", []).map(
			func(event: InputEvent) -> Dictionary: return InputEvents.to_short(event)
		),
		"builtin": _is_builtin(name),
	}


## Godot declares its own actions with a default value, the ones of a project have none.
static func _is_builtin(name: String) -> bool:
	return ProjectSettings.property_get_revert("input/" + name.get_slice(".", 0)) != null


static func _unknown(name: String) -> Dictionary:
	return fail("input.action_unknown", "There is no action %s. See input_list_actions." % name)


static func _check_new_name(name: String) -> Dictionary:
	if name.strip_edges() != name or name.contains("/") or name.contains(":") or name.contains("\""):
		return fail("value.invalid", "An action name has no / : or quotes, and no spaces at its ends.")
	if ProjectSettings.has_setting("input/" + name):
		return fail("input.action_exists", "There is an action %s already." % name)
	return ok(null)


static func _events(specs: Array) -> Dictionary:
	var out := []
	for spec: Variant in specs:
		if not spec is Dictionary:
			return fail("value.invalid", "An event is an object, such as {\"key\": \"Space\"}.")
		var made := InputEvents.from_json(spec)
		if not made["ok"]:
			return made
		var event: InputEvent = made["result"]
		# An action reacts to every device unless one is named. New events have device 0.
		event.device = int(spec.get("device", -1))
		# The rest as the editor saves it.
		if event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton:
			event.pressed = false
		if event is InputEventKey:
			event.unicode = 0
		out.append(event)
	return ok(out)


func _store(name: String, deadzone: float, events: Array) -> Dictionary:
	var setting := {"deadzone": deadzone, "events": events}
	ProjectSettings.set_setting("input/" + name, setting)
	var saved := ProjectHandler._save()
	if not saved["ok"]:
		return saved
	_apply(name, setting)
	return ok(_describe(name))


static func _apply(name: String, setting: Dictionary) -> void:
	if InputMap.has_action(name):
		InputMap.erase_action(name)
	InputMap.add_action(name, setting.get("deadzone", _DEADZONE))
	for event: InputEvent in setting.get("events", []):
		InputMap.action_add_event(name, event)


## Where scripts and scenes have the name as a whole string, as `{"file", "line", "text"}`.
static func _references(name: String) -> Array:
	var out := []
	for path in Files.list(_CODE + _SCENES):
		var source := FileAccess.get_file_as_string(path)
		for found in _places(path, source, name):
			var line := Source.line_at(source, found.get_start())
			out.append({"file": path, "line": line, "text": source.get_slice("\n", line - 1).strip_edges().left(120)})
	return out


static func _places(path: String, source: String, name: String) -> Array:
	if not source.contains(name):
		return []
	var scene := path.get_extension() in _SCENES
	return Source.strings(source).filter(
		func(found: RegExMatch) -> bool:
			var literal := found.get_string()
			if literal != "\"%s\"" % name and literal != "'%s'" % name:
				return false
			return not scene or _can_name_action(source, found)
	)


## In a scene, not the parts of a section header, a key, or a property that holds another kind of name.
static func _can_name_action(source: String, found: RegExMatch) -> bool:
	var line_start := source.rfind("\n", found.get_start()) + 1
	var before := source.substr(line_start, found.get_start() - line_start)
	if before.begins_with("[") or source.substr(found.get_end()).strip_edges(true, false).begins_with(":"):
		return false
	return not before.get_slice("=", 0).strip_edges() in _NOT_ACTIONS


static func _renamed(path: String, from: String, to: String) -> String:
	var source := FileAccess.get_file_as_string(path)
	var places := _places(path, source, from)
	places.reverse()
	for found: RegExMatch in places:
		source = source.left(found.get_start() + 1) + to + source.substr(found.get_end() - 1)
	return source
