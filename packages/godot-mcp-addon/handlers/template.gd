@tool
extends "handler.gd"

## Copies the ready-made scenes and scripts of `templates/` into the project. Each template has a
## `template.json`; inside its files the folder is called `res://template/`.

const InputEvents := preload("../services/input_events.gd")

const _OPTION_TYPES := {"bool": [TYPE_BOOL], "int": [TYPE_INT, TYPE_FLOAT], "string": [TYPE_STRING]}


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("template.list", _list)
	dispatcher.add("template.create", _create)


func _folder() -> String:
	return get_script().resource_path.get_base_dir().path_join("../templates").simplify_path()


func _names() -> Array:
	return Array(DirAccess.get_directories_at(_folder()))


func _about(template: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("%s/%s/template.json" % [_folder(), template]))


func _list(_p: Dictionary) -> Dictionary:
	var out := []
	for template: String in _names():
		var about := _about(template)
		var options := {}
		for option: String in about.get("options", {}):
			var spec: Dictionary = about["options"][option]
			options[option] = {"description": spec["description"], "default": Values.untyped(spec["default"])}
			if spec.has("values"):
				options[option]["values"] = spec["values"]
		out.append(
			{
				"template": template,
				"description": about["description"],
				"name": about["name"],
				"files": about["files"].map(func(f: Dictionary) -> String: return f.get("as", f["file"])),
				"options": options,
			}
		)
	return ok({"templates": out})


## The values of all options of a template, with the defaults where the request has none.
func _options(about: Dictionary, given: Dictionary) -> Dictionary:
	var specs: Dictionary = about.get("options", {})
	for option: String in given:
		if not specs.has(option):
			return fail("template.option_unknown", "The template has no option %s." % option, {"options": specs.keys()})
	var out := {}
	for option: String in specs:
		var spec: Dictionary = specs[option]
		var value: Variant = given.get(option, spec["default"])
		if not typeof(value) in _OPTION_TYPES[spec["type"]] or (spec["type"] == "int" and value != roundf(value)):
			return fail("value.invalid", "The option %s takes a value of the type %s." % [option, spec["type"]])
		if spec.has("values") and not value in spec["values"]:
			return fail("value.invalid", "The option %s is one of: %s." % [option, ", ".join(spec["values"])])
		if spec["type"] == "int":
			if value < 1:
				return fail("value.invalid", "The option %s has to be at least 1." % option)
			value = int(value)
		out[option] = value
	return {"ok": true, "result": out}


static func _applies(entry: Dictionary, options: Dictionary) -> bool:
	var when: Dictionary = entry.get("when", {})
	return when.keys().all(func(key: String) -> bool: return options.get(key) == when[key])


func _create(p: Dictionary) -> Dictionary:
	var template: String = p["template"]
	if not template in _names():
		return fail("template.unknown", "There is no template %s." % template, {"templates": _names()})
	var about := _about(template)
	var chosen := _options(about, p.get("options", {}))
	if not chosen["ok"]:
		return chosen
	var options: Dictionary = chosen["result"]
	var name: String = p.get("name", about["name"])
	if not name.is_valid_ascii_identifier():
		return fail("value.invalid", "%s is not a name. Use letters, digits and underscores." % name)
	var folder := Files.resolve(p.get("folder", "res://" + name.to_snake_case()))
	if not folder["ok"]:
		return folder

	# Where each file goes.
	var base: String = about["name"].to_snake_case()
	var targets := {}
	var paths := {}
	for entry: Dictionary in about["files"]:
		var file: String = entry.get("as", entry["file"])
		if file.begins_with(base):
			file = name.to_snake_case() + file.trim_prefix(base)
		var path: String = folder["path"].path_join(file)
		paths["res://template/" + entry.get("as", entry["file"])] = path
		if _applies(entry, options):
			targets[entry["file"]] = path
	var existing := targets.values().filter(Files.exists)
	if not existing.is_empty() and not p.get("overwrite", false):
		return fail("file.exists", "These files exist. Choose another folder, or set overwrite.", {"files": existing})

	var autoloads := {}
	for key: String in about.get("autoloads", {}):
		var autoload: String = key.replace("{name}", name)
		var path: String = paths["res://template/" + about["autoloads"][key]]
		var taken := str(ProjectSettings.get_setting("autoload/" + autoload, "")).trim_prefix("*")
		if taken != path and not p.get("overwrite", false):
			if not taken.is_empty() or _is_taken(autoload):
				return fail("project.autoload_name_taken", "%s is already the name of an autoload or a class." % autoload)
		autoloads[autoload] = path
	var actions: Dictionary = about.get("inputs", {})
	var added := actions.keys().filter(func(a: String) -> bool: return not ProjectSettings.has_setting("input/" + a))
	var changes_settings := not autoloads.is_empty() or not added.is_empty()
	if changes_settings and not Engine.is_editor_hint() and Files.exists("res://override.cfg"):
		var hint := "The settings in override.cfg would end up in project.godot. Do this in the editor."
		return fail("project.has_override", hint)

	for file: String in targets:
		var source := "%s/%s/%s" % [_folder(), template, file]
		var text := FileAccess.get_file_as_string(source).replace("\r", "")
		if text.is_empty():
			return fail("template.broken", "The file %s of the addon can't be read." % source)
		var written := Files.write(targets[file], _fill(text, file, about, options, name, paths))
		if not written["ok"]:
			return written

	for action: String in added:
		var events := []
		for spec: Dictionary in actions[action]:
			var event: InputEvent = InputEvents.from_json(spec)["result"]
			# Every gamepad, not only the first one.
			event.device = -1
			events.append(event)
		ProjectSettings.set_setting("input/" + action, {"deadzone": 0.2, "events": events})
	for autoload: String in autoloads:
		ProjectSettings.set_setting("autoload/" + autoload, "*" + autoloads[autoload])
	if not added.is_empty() or not autoloads.is_empty():
		var error := ProjectSettings.save()
		if error != OK:
			return fail("file.write_failed", "Godot could not write project.godot: %s." % error_string(error))
	workspace.files_changed(PackedStringArray(targets.values()))
	if not autoloads.is_empty():
		workspace.names_changed()

	var out := {"files": targets.values()}
	if not added.is_empty():
		out["added_input_actions"] = added
	var kept := actions.keys().filter(func(a: String) -> bool: return not a in added)
	if not kept.is_empty():
		out["kept_input_actions"] = kept
	if not autoloads.is_empty():
		out["autoloads"] = autoloads
	return ok(out)


## Whether a class or a singleton has this name.
static func _is_taken(name: String) -> bool:
	var classes := ProjectSettings.get_global_class_list()
	var is_class := classes.any(func(c: Dictionary) -> bool: return c["class"] == name)
	return is_class or ClassDB.class_exists(name) or Engine.has_singleton(name)


## The text of a template file with the folder, the name and the options filled in.
func _fill(
	text: String, file: String, about: Dictionary, options: Dictionary, name: String, paths: Dictionary
) -> String:
	for removal: Dictionary in about.get("remove_nodes", []):
		if removal["file"] == file and _applies(removal, options):
			text = _without_node(text, removal["node"])
	for placeholder: String in paths:
		text = text.replace('"%s"' % placeholder, '"%s"' % paths[placeholder].c_escape())
	if file.get_extension() == "tscn":
		text = text.replace('[node name="%s"' % about["name"], '[node name="%s"' % name)
	for option: String in about.get("options", {}):
		var spec: Dictionary = about["options"][option]
		if not spec.has("replace"):
			continue
		var default := str(spec["default"]) if spec["type"] != "int" else str(int(spec["default"]))
		var value := str(options[option])
		if value == "{main_scene}":
			value = str(ProjectSettings.get_setting("application/run/main_scene", "res://main.tscn"))
			if value.begins_with("uid://"):
				value = ResourceUID.uid_to_path(value)
		if spec["type"] == "string":
			value = value.c_escape()
		# The file has its own value where the default is made from the project.
		var written := "res://main.tscn" if default == "{main_scene}" else default
		text = text.replace(spec["replace"].replace("{value}", written), spec["replace"].replace("{value}", value))
	return text


## A scene file without the section of one node.
static func _without_node(text: String, node: String) -> String:
	var start := text.find('[node name="%s"' % node)
	if start < 0:
		return text
	var next := text.find("\n[", start + 1)
	return text.left(start).strip_edges(false) + "\n" + ("" if next < 0 else text.substr(next))
