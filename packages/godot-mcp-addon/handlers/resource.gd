@tool
extends "handler.gd"

## Resource files, and moving or deleting any file of the project.

const References := preload("../services/references.gd")
const Source := preload("../services/source.gd")

const _RESOURCES := ["tres", "res"]
const _LOADABLE := ["tscn", "scn", "tres", "res", "gd", "gdshader"]
## Base classes whose resources can stand in for each other.
const _FAMILIES := [
	"Texture2D", "Texture3D", "AudioStream", "Font", "Mesh", "Material", "PackedScene", "Script", "Shader",
	"Shape2D", "Shape3D", "Theme", "StyleBox", "Animation", "AnimationLibrary",
]


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("resource.list", _list)
	dispatcher.add("resource.get", _get_resource)
	dispatcher.add_task("resource.create", _create)
	dispatcher.add("resource.update", _update)
	dispatcher.add_task("resource.duplicate", _duplicate)
	dispatcher.add_task("resource.delete", _delete)
	dispatcher.add_task("resource.rename", _rename)
	dispatcher.add("resource.get_dependencies", _get_dependencies)
	dispatcher.add("resource.get_dependents", _get_dependents)
	dispatcher.add_task("resource.replace_references", _replace_references)
	dispatcher.add("resource.validate", _validate)


func _list(p: Dictionary) -> Dictionary:
	var wanted: String = p.get("type", "")
	var classes := {}
	for entry in ProjectSettings.get_global_class_list():
		classes[entry["class"]] = entry["base"]
	if not wanted.is_empty() and not ClassDB.class_exists(wanted) and not classes.has(wanted):
		return fail("resource.type_unknown", "%s is neither an engine class nor a script class." % wanted)
	var out := []
	for path in Files.list(_RESOURCES):
		if not Files.matches(path, p.get("pattern", "")):
			continue
		var entry := _header(path)
		if wanted.is_empty() or _fits(entry, wanted, classes):
			out.append(entry)
	return ok({"resources": out})


## `{path, type, script_class}` of a resource file. A text file only has its first line read.
func _header(path: String) -> Dictionary:
	var out := {"path": path, "type": null}
	if path.get_extension() == "tres":
		var file := FileAccess.open(path, FileAccess.READ)
		var line := "" if file == null else file.get_line()
		for pair: Array in [["type", "type"], ["script_class", "script_class"]]:
			var found := RegEx.create_from_string(' %s="([^"]*)"' % pair[0]).search(line)
			if found != null:
				out[pair[1]] = found.get_string(1)
		return out
	var resource := _load(path)
	if resource != null:
		out["type"] = resource.get_class()
		var script: Script = resource.get_script()
		if script != null and script.get_global_name() != &"":
			out["script_class"] = str(script.get_global_name())
	return out


static func _fits(entry: Dictionary, wanted: String, classes: Dictionary) -> bool:
	var type: String = entry.get("script_class", "")
	while classes.has(type):
		if type == wanted:
			return true
		type = classes[type]
	return entry["type"] != null and ClassDB.class_exists(wanted) and ClassDB.is_parent_class(entry["type"], wanted)


## The resource as it is on disk, or null.
func _load(path: String) -> Resource:
	if not ResourceLoader.exists(path):
		return null
	# The editor keeps its loaded resources up to date itself, headless Godot does not.
	var keep := workspace.is_editor() or Files.exists(path + ".import")
	var mode := ResourceLoader.CACHE_MODE_REUSE if keep else ResourceLoader.CACHE_MODE_REPLACE
	return ResourceLoader.load(path, "", mode)


func _loaded(raw: String, extensions: Array = []) -> Dictionary:
	var file := existing_file(raw, "resource.path_not_found")
	if not file["ok"]:
		return file
	var path: String = file["path"]
	if not extensions.is_empty() and not path.get_extension() in extensions:
		return fail("file.wrong_type", "%s is not a .%s file." % [path, " or .".join(extensions)], {"path": path})
	var from := output.position()
	var resource := _load(path)
	if resource == null:
		var errors := output.errors_since(from)
		return fail("resource.load_failed", "Godot could not load %s.\n%s" % [path, errors], {"path": path})
	return {"ok": true, "path": path, "resource": resource}


func _get_resource(p: Dictionary) -> Dictionary:
	var loaded := _loaded(p["path"])
	if not loaded["ok"]:
		return loaded
	var resource: Resource = loaded["resource"]
	# Values stops showing resources in place at depth 6.
	var depth := 6 - int(p.get("max_depth", 3))
	var properties := {}
	if p.has("properties"):
		for name: String in p["properties"]:
			if Values.property_info(resource, name.get_slice(":", 0)).is_empty():
				return fail("resource.property_unknown", "%s has no property %s." % [resource.get_class(), name])
			properties[name] = Values.to_json(resource.get_indexed(NodePath(name)), depth)
	else:
		properties = Values.changed_properties(resource, depth)
		properties.erase("script")
	var out := {"path": loaded["path"], "type": resource.get_class(), "properties": properties}
	var script: Script = resource.get_script()
	if script != null:
		out["script"] = script.resource_path
		if script.get_global_name() != &"":
			out["script_class"] = str(script.get_global_name())
	return ok(out)


static func _instance_of(type: String) -> Resource:
	var script_path := type if type.contains("/") else ""
	for entry in ProjectSettings.get_global_class_list():
		if entry["class"] == type:
			script_path = entry["path"]
	if script_path.is_empty():
		if not ClassDB.is_parent_class(type, "Resource") or not ClassDB.can_instantiate(type):
			return null
		return ClassDB.instantiate(type)
	var script := load(script_path) as GDScript if Files.exists(script_path) else null
	if script == null or not ClassDB.is_parent_class(script.get_instance_base_type(), "Resource"):
		return null
	# In the editor a script that is not a tool can't run, but the resource can still hold its values.
	if not script.can_instantiate() and Engine.is_editor_hint():
		var resource: Resource = ClassDB.instantiate(script.get_instance_base_type())
		resource.set_script(script)
		return resource
	return script.new() if script.can_instantiate() else null


func _create(p: Dictionary, _call: RefCounted) -> Dictionary:
	var file := new_file(p["path"], p.get("overwrite", false), _RESOURCES)
	if not file["ok"]:
		return file
	var resource := _instance_of(p["type"])
	if resource == null:
		var hint := "%s is not a resource class that can be created. A script class has to extend Resource and compile."
		return fail("resource.type_unknown", hint % p["type"], {"type": p["type"]})
	var changed := Values.set_properties(resource, p.get("properties", {}))
	if not changed["ok"]:
		return changed
	var path: String = file["path"]
	var saved := Files.save_resource(resource, path)
	if not saved["ok"]:
		return saved
	if ResourceLoader.has_cached(path):
		resource.take_over_path(path)
	await _announce([path])
	return ok(Files.info(path))


## Tell Godot about new or removed files. The editor also has to look at the folders again.
func _announce(paths: PackedStringArray) -> void:
	workspace.files_changed(paths)
	if workspace.is_editor():
		await workspace.import_files()


func _update(p: Dictionary) -> Dictionary:
	var loaded := _loaded(p["path"], _RESOURCES)
	if not loaded["ok"]:
		return loaded
	var path: String = loaded["path"]
	var resource: Resource = loaded["resource"]
	var values: Dictionary = p["properties"]
	for name: String in values:
		var parts := name.split(":")
		for i in range(1, parts.size()):
			var inner: Variant = resource.get_indexed(NodePath(":".join(parts.slice(0, i))))
			if inner is Resource and not inner.resource_path.is_empty() and not inner.resource_path.contains("::"):
				var hint := "%s is the file %s. Update that file." % [":".join(parts.slice(0, i)), inner.resource_path]
				return fail("value.invalid", hint, {"path": inner.resource_path})
	var dry: bool = p.get("dry_run", false)
	if dry:
		resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	var changed := Values.set_properties(resource, values)
	if not changed["ok"]:
		return changed
	if dry:
		return ok({"changed": changed["result"], "dry_run": true})
	var saved := Files.save_resource(resource, path)
	if not saved["ok"]:
		return saved
	resource.emit_changed()
	workspace.files_changed([path])
	return ok({"changed": changed["result"]})


func _duplicate(p: Dictionary, _call: RefCounted) -> Dictionary:
	var source := existing_file(p["path"], "resource.path_not_found")
	if not source["ok"]:
		return source
	var from: String = source["path"]
	var target := new_file(p["new_path"], p.get("overwrite", false), [from.get_extension()])
	if not target["ok"]:
		return target
	var to: String = target["path"]
	if from == to:
		return fail("file.exists", "path and new_path are the same file.", {"path": to})
	DirAccess.make_dir_recursive_absolute(to.get_base_dir())
	var out := {}
	var imported := Files.exists(from + ".import")
	var id := ResourceUID.create_id()
	var uid := ResourceUID.id_to_text(id)
	var written := {"ok": true}
	if from.get_extension() in ["tscn", "tres"]:
		var lines := FileAccess.get_file_as_string(from).split("\n")
		lines[0] = lines[0].get_slice(" uid=", 0).trim_suffix("]") + ' uid="%s"]' % uid
		written = Files.write(to, "\n".join(lines))
	elif from.get_extension() in ["gd", "gdshader", "gdshaderinc"]:
		var text := FileAccess.get_file_as_string(from)
		if from.get_base_dir() != to.get_base_dir():
			text = References.absolute_paths(from, text)
		var name := Source.global_name(text) if from.get_extension() == "gd" else ""
		if not name.is_empty():
			# Two scripts can't have the same class name.
			text = RegEx.create_from_string("\\bclass_name\\s+%s[ \\t]*\\n?" % name).sub(text, "")
			out["removed_class_name"] = name
		written = Files.write(to, text)
	elif References.is_binary(from):
		var resource := ResourceLoader.load(from, "", ResourceLoader.CACHE_MODE_IGNORE)
		var error := ERR_CANT_OPEN if resource == null else ResourceSaver.save(resource, to)
		if error == OK:
			error = ResourceSaver.set_uid(to, id)
		if error != OK:
			return fail("file.write_failed", "Godot could not copy the resource: %s." % error_string(error), {"path": to})
	else:
		written = Files.write_bytes(to, FileAccess.get_file_as_bytes(from))
		if written["ok"] and imported:
			written = _copy_import(from, to, uid)
	if not written["ok"]:
		return written
	if imported or from.get_extension() in ["tscn", "tres"] or References.is_binary(to):
		ResourceUID.add_id(id, to)
	if imported:
		var done: Dictionary = await workspace.import_files([to])
		if not done["ok"]:
			return done
	await _announce([to])
	out.merge(Files.info(to))
	return ok(out)


## The import settings of `from` for its copy. Godot writes the rest when it imports it.
func _copy_import(from: String, to: String, uid: String) -> Dictionary:
	var config := ConfigFile.new()
	var error := config.load(from + ".import")
	if error == OK:
		config.set_value("remap", "uid", uid)
		config.set_value("deps", "source_file", to)
		for key in config.get_section_keys("remap"):
			if key == "valid" or key.begins_with("path"):
				config.erase_section_key("remap", key)
		if config.has_section_key("deps", "dest_files"):
			config.erase_section_key("deps", "dest_files")
		error = config.save(to + ".import")
	if error != OK:
		return fail("file.write_failed", "Godot could not copy the import settings: %s." % error_string(error))
	return {"ok": true}


## A file that may be moved or deleted.
func _changeable(raw: String) -> Dictionary:
	var file := existing_file(raw, "resource.path_not_found")
	if not file["ok"]:
		return file
	var path: String = file["path"]
	if path == "res://project.godot" or path.begins_with("res://.godot/") or path.get_extension() in ["import", "uid"]:
		return fail("file.wrong_type", "%s belongs to Godot and can't be moved or deleted." % path, {"path": path})
	return file


## The editor keeps open scenes and scripts in memory, and would write the old content back.
func _editor_holds(path: String, changed: PackedStringArray) -> Dictionary:
	if not workspace.is_editor():
		return {"ok": true}
	if path in workspace.open_scenes():
		return fail("resource.scene_open", "%s is open in the editor. Close it first." % path, {"path": path})
	var editor := Engine.get_singleton(&"EditorInterface")
	var unsaved: PackedStringArray = editor.get_unsaved_scenes() + editor.get_script_editor().get_unsaved_files()
	for file in unsaved:
		if file == path or file in changed:
			var hint := "%s has unsaved changes in the editor. Save it first." % file
			return fail("file.unsaved_changes", hint, {"path": file})
	return {"ok": true}


## Have open scenes read their files again.
func _reload(changed: PackedStringArray) -> void:
	if not workspace.is_editor():
		if not workspace.scene_path().is_empty():
			workspace.reload()
		return
	for scene in workspace.open_scenes():
		if scene in changed:
			Engine.get_singleton(&"EditorInterface").reload_scene_from_path(scene)


func _delete(p: Dictionary, _call: RefCounted) -> Dictionary:
	var file := _changeable(p["path"])
	if not file["ok"]:
		return file
	var path: String = file["path"]
	var users := References.users_of(path)
	if not users.is_empty() and not p.get("force", false):
		var hint := "%s is used by %s. Change them first, or set force." % [path, ", ".join(users)]
		return fail("resource.in_use", hint, {"path": path, "users": users})
	var free := _editor_holds(path, [])
	if not free["ok"]:
		return free
	var uid: Variant = Files.uid_of(path)
	var deleted := [path]
	for extra: String in [path + ".import", path + ".uid"]:
		if Files.exists(extra):
			deleted.append(extra)
	var open := not workspace.is_editor() and path == workspace.scene_path()
	if open:
		workspace.close()
	var gone := Files.delete(path)
	if not gone["ok"]:
		return gone
	if uid != null and ResourceUID.has_id(ResourceUID.text_to_id(uid)):
		ResourceUID.remove_id(ResourceUID.text_to_id(uid))
	await _announce([path])
	var out := {"deleted": deleted}
	if not users.is_empty():
		out["still_used_by"] = users
	return ok(out)


## The files that have to change when `from` gets another path.
func _mentioning(from: String) -> Dictionary:
	var text := PackedStringArray()
	var binary := PackedStringArray()
	for other in References.files():
		if other == from + ".import":
			continue
		if other.get_extension().to_lower() in References.TEXT:
			var content := FileAccess.get_file_as_string(other)
			if other != from and References.rewrite(other, content, from, from + "~") != content:
				text.append(other)
		elif other != from and References.is_binary(other) and from in Files.dependencies(other):
			binary.append(other)
	return {"text": text, "binary": binary}


func _rename(p: Dictionary, _call: RefCounted) -> Dictionary:
	var source := _changeable(p["from"])
	if not source["ok"]:
		return source
	var from: String = source["path"]
	var target := new_file(p["to"], p.get("overwrite", false), [from.get_extension()])
	if not target["ok"]:
		return target
	var to: String = target["path"]
	if from == to:
		return fail("file.exists", "from and to are the same file.", {"path": to})
	var users := _mentioning(from)
	var changed: PackedStringArray = users["text"] + users["binary"]
	if p.get("dry_run", false):
		return ok({"from": from, "to": to, "updated": changed, "dry_run": true})
	var free := _editor_holds(from, changed)
	if not free["ok"]:
		return free

	var uid: Variant = Files.uid_of(from)
	var imported := Files.exists(from + ".import")
	var named := from.get_extension() == "gd" and not Source.global_name(FileAccess.get_file_as_string(from)).is_empty()
	# Binary files are loaded while the old path still works, and saved again after the move.
	var held: Array[Resource] = []
	for path: String in users["binary"]:
		var resource := ResourceLoader.load(path)
		if resource == null:
			return fail("resource.load_failed", "%s uses the file, but Godot can't load it." % path, {"path": path})
		held.append(resource)
	var moving: Resource = null
	if not held.is_empty() or ResourceLoader.has_cached(from):
		moving = ResourceLoader.load(from)
	var open := not workspace.is_editor() and from == workspace.scene_path()
	if open:
		workspace.close()
	if Files.exists(to):
		var gone := Files.delete(to)
		if not gone["ok"]:
			return gone
	var moved := Files.move(from, to)
	if not moved["ok"]:
		return moved
	if moving != null:
		moving.take_over_path(to)
	if uid != null:
		var id := ResourceUID.text_to_id(uid)
		if ResourceUID.has_id(id):
			ResourceUID.set_id(id, to)
		else:
			ResourceUID.add_id(id, to)

	var rewrite: PackedStringArray = users["text"].duplicate()
	if imported:
		rewrite.append(to + ".import")
	if from.get_base_dir() != to.get_base_dir() and to.get_extension() in ["gd", "gdshader", "gdshaderinc"]:
		rewrite.append(to)
	for path in rewrite:
		var text := FileAccess.get_file_as_string(path)
		if path == to:
			text = References.absolute_paths(from, text)
		var written := Files.write(path, References.rewrite(path, text, from, to))
		if not written["ok"]:
			return written
	for i in held.size():
		var error := ResourceSaver.save(held[i], users["binary"][i])
		if error != OK:
			return fail("file.write_failed", "Godot could not save the resource: %s." % error_string(error))
	if "res://project.godot" in users["text"]:
		_move_settings(from, to)
	if imported:
		var done: Dictionary = await workspace.import_files([to])
		if not done["ok"]:
			return done
	await _finish_move(from, to, changed, named)
	if open:
		workspace.open(to)
	return ok({"from": from, "to": to, "updated": changed})


func _finish_move(from: String, to: String, changed: PackedStringArray, named: bool) -> void:
	if named:
		# Godot reads class names when it starts. Loading the script at its new path before that fails,
		# so headless Godot starts again, and the editor scans first.
		workspace.names_changed()
		if workspace.is_editor():
			await workspace.import_files()
			_reload(changed)
		return
	workspace.files_changed(changed + PackedStringArray([to, from]))
	if workspace.is_editor():
		await workspace.import_files()
	_reload(changed)


## The settings in memory have to follow project.godot, or the next save would bring the old path back.
static func _move_settings(from: String, to: String) -> void:
	for info in ProjectSettings.get_property_list():
		var value: Variant = ProjectSettings.get_setting(info["name"])
		if value is String and value.trim_prefix("*") == from:
			ProjectSettings.set_setting(info["name"], value.replace(from, to))
		elif value is PackedStringArray and from in value:
			var list: PackedStringArray = value.duplicate()
			list[list.find(from)] = to
			ProjectSettings.set_setting(info["name"], list)


func _get_dependencies(p: Dictionary) -> Dictionary:
	var file := existing_file(p["path"], "resource.path_not_found")
	if not file["ok"]:
		return file
	var found: Array[String] = []
	var missing: Array[String] = []
	var todo: Array[String] = [file["path"]]
	var classes := References.class_scripts()
	while not todo.is_empty():
		var path: String = todo.pop_front()
		var type := path.get_extension()
		var direct := (
			References.of(path, classes) if type in ["gd", "gdshader", "gdshaderinc", "godot", "cfg"]
			else Files.dependencies(path)
		)
		for other in direct:
			if other == file["path"] or other in found or other in missing:
				continue
			# Text such as "res://levels/" names a folder, not a file.
			if DirAccess.dir_exists_absolute(other):
				continue
			if not Files.exists(other):
				missing.append(other)
				continue
			found.append(other)
			if p.get("deep", false):
				todo.append(other)
	return ok({"dependencies": found, "missing": missing})


func _get_dependents(p: Dictionary) -> Dictionary:
	var file := existing_file(p["path"], "resource.path_not_found")
	if not file["ok"]:
		return file
	return ok({"dependents": References.users_of(file["path"])})


static func _family(resource: Resource) -> String:
	for family: String in _FAMILIES:
		if resource.is_class(family):
			return family
	return resource.get_class()


## Whether `other` can take the place of `resource`. Returns a warning, or a failure.
func _compare(resource: Resource, other: Resource) -> Dictionary:
	if _family(resource) != _family(other):
		var hint := "A %s can't take the place of a %s." % [other.get_class(), resource.get_class()]
		return fail("resource.type_mismatch", hint)
	var wanted: Script = resource.get_script()
	var script: Script = other.get_script()
	while script != null and script != wanted:
		script = script.get_base_script()
	if wanted != null and script != wanted:
		return {"ok": true, "warning": "The new file does not have the script %s." % wanted.resource_path}
	return {"ok": true}


func _replace_references(p: Dictionary, _call: RefCounted) -> Dictionary:
	var old := _loaded(p["from"])
	if not old["ok"]:
		return old
	var new := _loaded(p["to"])
	if not new["ok"]:
		return new
	var from: String = old["path"]
	var to: String = new["path"]
	if from == to:
		return fail("protocol.invalid_params", "from and to are the same file.")
	var fit := _compare(old["resource"], new["resource"])
	if not fit["ok"]:
		return fit
	var uid: Variant = Files.uid_of(from)
	var new_uid: Variant = Files.uid_of(to)
	var type: String = new["resource"].get_class()
	if type == old["resource"].get_class() or new["resource"] is Script:
		type = ""

	var changes := {}
	var binary := PackedStringArray()
	for path in References.files():
		if path in [from, to, from + ".import", to + ".import"] or not Files.matches(path, p.get("pattern", "")):
			continue
		if path.get_extension().to_lower() in References.TEXT:
			var text := FileAccess.get_file_as_string(path)
			var result := References.rewrite(path, text, from, to, uid, new_uid, type)
			if result != text:
				changes[path] = result
		elif References.is_binary(path) and from in Files.dependencies(path):
			binary.append(path)
	var changed := PackedStringArray(changes.keys()) + binary
	var out := {"files": changed}
	if fit.has("warning"):
		out["warning"] = fit["warning"]
	if p.get("dry_run", false):
		out["dry_run"] = true
		return ok(out)
	var free := _editor_holds("", changed)
	if not free["ok"]:
		return free

	for path: String in changes:
		var written := Files.write(path, changes[path])
		if not written["ok"]:
			return written
	for path in binary:
		var rewritten := _rewrite_binary(path, from, to, uid, new_uid)
		if not rewritten["ok"]:
			return rewritten
	if "res://project.godot" in changed:
		_move_settings(from, to)
		if uid != null:
			_move_settings(uid, to if new_uid == null else new_uid)
	await _announce(changed)
	_reload(changed)
	return ok(out)


## A binary resource is changed as text: saved as such, edited, loaded and saved as binary again.
func _rewrite_binary(path: String, from: String, to: String, uid: Variant, new_uid: Variant) -> Dictionary:
	var own := ResourceLoader.get_resource_uid(path)
	var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var temp := "user://terravolt_rewrite." + ("tscn" if resource is PackedScene else "tres")
	var error := ERR_CANT_OPEN if resource == null else ResourceSaver.save(resource, temp)
	if error == OK:
		var text := FileAccess.get_file_as_string(temp)
		Files.write(temp, References.rewrite(temp, text, from, to, uid, new_uid))
		resource = ResourceLoader.load(temp, "", ResourceLoader.CACHE_MODE_IGNORE)
		error = ERR_PARSE_ERROR if resource == null else ResourceSaver.save(resource, path)
	if error == OK and own != ResourceUID.INVALID_ID:
		error = ResourceSaver.set_uid(path, own)
	DirAccess.remove_absolute(temp)
	if error != OK:
		var hint := "Godot could not rewrite %s: %s." % [path, error_string(error)]
		return fail("file.write_failed", hint, {"path": path})
	return {"ok": true}


func _validate(p: Dictionary) -> Dictionary:
	var paths := PackedStringArray()
	if p.has("path"):
		var file := existing_file(p["path"], "resource.path_not_found")
		if not file["ok"]:
			return file
		paths = [file["path"]]
	elif p.has("pattern"):
		for path in Files.list():
			var loadable := path.get_extension() in _LOADABLE or Files.exists(path + ".import")
			if loadable and Files.matches(path, p["pattern"]):
				paths.append(path)
	else:
		return fail("protocol.invalid_params", "Give a path or a pattern.")
	var problems := []
	for path in paths:
		var missing := Array(Files.dependencies(path)).filter(
			func(other: String) -> bool: return not Files.exists(other)
		)
		var from := output.position()
		var resource: Resource = null
		if ResourceLoader.exists(path):
			resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		var errors := output.errors_since(from)
		if resource == null and errors.is_empty():
			errors = "Godot can't load this file."
		if not missing.is_empty() or not errors.is_empty():
			problems.append({"path": path, "missing": missing, "errors": errors.split("\n", false)})
	return ok({"checked": paths.size(), "problems": problems})
