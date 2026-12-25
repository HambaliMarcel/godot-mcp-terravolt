@tool
extends "handler.gd"

## Changes to many files at once.

const CodeFiles := preload("../services/code_files.gd")
const Rename := preload("../services/rename.gd")
const Source := preload("../services/source.gd")

const _TEXT := [
	"gd", "cs", "gdshader", "gdshaderinc", "tscn", "tres", "godot", "cfg", "import", "json", "txt", "md", "csv",
	"xml", "yaml", "yml", "toml", "ini", "html",
]
const _SHOWN := 5

static var _relative := RegEx.create_from_string(
	"(?:\\b(?:preload|load)\\s*\\(\\s*|\\bextends\\s+|#include\\s+)[\"']([^\"'\\n:]+)[\"']"
)


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("refactor.rename_class", _rename_class)
	dispatcher.add_task("refactor.move_folder", _move_folder)
	dispatcher.add("refactor.replace_text", _replace_text)


## Write new contents to files and tell Godot and the editor.
func _write_all(texts: Dictionary) -> Dictionary:
	var paths := PackedStringArray(texts.keys())
	for path in paths:
		var written := Files.write(path, CodeFiles.with_mark(path, texts[path]))
		if not written["ok"]:
			return written
	workspace.files_changed(paths)
	CodeFiles.reload_open_scenes(paths)
	return {"ok": true}


func _rename_class(p: Dictionary) -> Dictionary:
	var from: String = p["from"]
	var to: String = p["to"]
	var declared := ""
	for path in Files.list(["gd"], true):
		if Source.global_name(Source.code_only(CodeFiles.read(path))) == from:
			declared = path
	if declared.is_empty():
		return fail("script.class_not_found", "No GDScript file declares class_name %s." % from)
	var valid := _check_class_name(to)
	if not valid["ok"]:
		return valid

	var texts := {}
	var changes := {}
	var strings := []
	var word := RegEx.create_from_string("\\b%s\\b" % from)
	for path in Files.list(["gd"], declared.begins_with("res://addons/")):
		var text := CodeFiles.read(path)
		if not Rename.uses(path, text, to).is_empty():
			return fail("script.name_taken", "%s already uses the name %s." % [path, to], {"path": path})
		var at := Rename.uses(path, text, from)
		if not at.is_empty():
			texts[path] = Rename.replace_at(text, at, from.length(), to)
			changes[path] = at.size()
		for token in CodeFiles.tokens(path, text):
			if not token.get_string().begins_with("#") and word.search(token.get_string()) != null:
				var line := Source.line_at(text, token.get_start())
				strings.append({"path": path, "line": line, "text": CodeFiles.line_of(text, line)})
	var header := RegEx.create_from_string("(?m)^(\\[[^\\n]*?\\b(?:script_class|type)=)\"%s\"" % from)
	for path in Files.list(["tscn", "tres"], true):
		var text := CodeFiles.read(path)
		var found := header.search_all(text).size()
		if found > 0:
			texts[path] = header.sub(text, '$1"%s"' % to, true)
			changes[path] = found

	var target := declared.get_base_dir().path_join(to.to_snake_case() + ".gd")
	var rename_file: bool = p.get("rename_file", false) and target != declared
	if rename_file and Files.exists(target):
		return fail("file.exists", "%s exists, so the script can't be renamed to it." % target, {"path": target})
	var result := {
		"script": target if rename_file else declared,
		"files": changes.keys().map(func(path: String) -> Dictionary: return {"path": path, "changes": changes[path]}),
		"strings_to_check": strings,
	}
	if p.get("dry_run", false):
		return ok(result)
	var saved := CodeFiles.refuse_unsaved(PackedStringArray(texts.keys() + [declared]))
	if not saved["ok"]:
		return saved
	var written := _write_all(texts)
	if written["ok"] and rename_file:
		written = _rename_file(declared, target)
	if not written["ok"]:
		return written
	workspace.names_changed()
	return ok(result)


func _check_class_name(to: String) -> Dictionary:
	if not to.is_valid_ascii_identifier():
		return fail("value.invalid", "%s is not a valid class name." % to)
	var taken := ClassDB.class_exists(to) or ProjectSettings.has_setting("autoload/" + to)
	taken = taken or range(TYPE_MAX).any(func(type: int) -> bool: return type_string(type) == to)
	for entry in ProjectSettings.get_global_class_list():
		taken = taken or entry["class"] == to
	return fail("script.name_taken", "%s is already a class, a type or an autoload." % to) if taken else {"ok": true}


func _rename_file(from: String, to: String) -> Dictionary:
	var moved := Files.move(from, to)
	if not moved["ok"]:
		return moved
	var others := Files.replace_references(from, to, false)
	if others["ok"]:
		workspace.files_changed(PackedStringArray([to]) + others["files"])
	return others


func _move_folder(p: Dictionary, _call: RefCounted) -> Dictionary:
	var checked := _folders(p["from"], p["to"])
	if not checked["ok"]:
		return checked
	var from: String = checked["from"]
	var to: String = checked["to"]
	var files := _all_files(from)
	for path in files:
		var target := to + path.trim_prefix(from)
		if Files.exists(target) or DirAccess.dir_exists_absolute(target):
			return fail("file.exists", "%s exists. Nothing was moved." % target, {"path": target})
	var texts := _new_references(from, to)
	var settings := _new_settings(from, to)
	var result := {
		"moved": files.size(),
		"updated": texts.keys(),
		"settings": settings.keys(),
	}
	if p.get("dry_run", false):
		return ok(result)
	var saved := CodeFiles.refuse_unsaved(PackedStringArray(texts.keys()) + files)
	if not saved["ok"]:
		return saved
	if Engine.is_editor_hint():
		for scene in workspace.open_scenes():
			if scene.begins_with(from + "/"):
				return fail("scene.is_open", "%s is open in the editor. Close it first." % scene, {"path": scene})

	var moved := _apply_move(from, to, files, texts, settings)
	if not moved["ok"]:
		return moved
	var imported: Dictionary = await workspace.import_files()
	if not imported["ok"]:
		return imported
	# Only now, because before this Godot has the classes of the moved scripts at their old paths.
	await _until_classes_moved(from)
	var changed := PackedStringArray(texts.keys().map(
		func(path: String) -> String: return to + path.trim_prefix(from) if path.begins_with(from + "/") else path
	))
	workspace.files_changed(changed)
	CodeFiles.reload_open_scenes(changed)
	_reopen(from, to)
	return ok(result)


func _folders(raw_from: String, raw_to: String) -> Dictionary:
	var from := Files.resolve(raw_from)
	var to := Files.resolve(raw_to)
	for folder: Dictionary in [from, to]:
		if not folder["ok"]:
			return folder
	var source: String = from["path"].trim_suffix("/")
	var target: String = to["path"].trim_suffix("/")
	for path: String in [source, target]:
		if path in ["res:/", "res://", "user:/"] or path.begins_with("res://.godot"):
			return fail("value.invalid", "Name a folder inside the project.")
	if not DirAccess.dir_exists_absolute(source):
		return fail("file.folder_not_found", "There is no folder %s." % source, {"path": source})
	if target == source or target.begins_with(source + "/"):
		return fail("value.invalid", "A folder can't be moved into itself.")
	var addon: String = get_script().resource_path.get_base_dir().get_base_dir()
	if addon == source or addon.begins_with(source + "/") or source.begins_with(addon + "/"):
		return fail("value.invalid", "The folder of this addon stays where it is.")
	return {"ok": true, "from": source, "to": target}


static func _all_files(folder: String) -> PackedStringArray:
	var out := PackedStringArray()
	var directory := DirAccess.open(folder)
	if directory == null:
		return out
	directory.include_hidden = true
	for name in directory.get_files():
		out.append(folder.path_join(name))
	for name in directory.get_directories():
		out.append_array(_all_files(folder.path_join(name)))
	return out


## The files that change when `from` moves to `to`, with their new content. Keys are the paths before the
## move.
func _new_references(from: String, to: String) -> Dictionary:
	var prefix := ""
	for c in from:
		prefix += "\\" + c if c in ".+*?()[]{}^$|\\" else c
	var absolute := RegEx.create_from_string(prefix + "(?=[/\"'\\r\\n]|$)")
	var out := {}
	for path in Files.list(Files.REFERENCING, true) + PackedStringArray(["res://project.godot"]):
		if path == "res://project.godot":
			continue
		var text := CodeFiles.read(path)
		var changed := absolute.sub(text, to.replace("$", "$$"), true)
		if path.get_extension() in CodeFiles.SCRIPTS:
			changed = _fix_relative(changed, path, from, to)
		if changed != text:
			out[path] = changed
	return out


## Relative paths that would point elsewhere after the move become full ones.
static func _fix_relative(text: String, path: String, from: String, to: String) -> String:
	var moved := func(file: String) -> String: return _moved_text(file, from, to)
	var found := _relative.search_all(text)
	for i in range(found.size() - 1, -1, -1):
		var relative := found[i].get_string(1)
		var target := path.get_base_dir().path_join(relative).simplify_path()
		var new_target: String = moved.call(target)
		var new_path: String = moved.call(path)
		if Files.exists(target) and new_path.get_base_dir().path_join(relative).simplify_path() != new_target:
			text = text.substr(0, found[i].get_start(1)) + new_target + text.substr(found[i].get_end(1))
	return text


## The project settings that name something in `from`, such as autoloads, with their new values.
static func _new_settings(from: String, to: String) -> Dictionary:
	var out := {}
	for info in ProjectSettings.get_property_list():
		var name: String = info["name"]
		var value: Variant = ProjectSettings.get_setting(name)
		if value is String:
			var changed := _moved_text(value, from, to)
			if changed != value:
				out[name] = changed
		elif value is PackedStringArray:
			var items := Array(value).map(func(item: String) -> String: return _moved_text(item, from, to))
			var changed := PackedStringArray(items)
			if changed != value:
				out[name] = changed
	return out


static func _moved_text(value: String, from: String, to: String) -> String:
	var star := "*" if value.begins_with("*") else ""
	var path := value.trim_prefix("*")
	return star + to + path.trim_prefix(from) if path == from or path.begins_with(from + "/") else value


func _apply_move(
	from: String, to: String, files: PackedStringArray, texts: Dictionary, settings: Dictionary
) -> Dictionary:
	for path: String in texts:
		var written := Files.write(path, CodeFiles.with_mark(path, texts[path]))
		if not written["ok"]:
			return written
	var uids := {}
	for path in files:
		var uid: Variant = Files.uid_of(path) if not path.get_extension() in ["uid", "import"] else null
		if uid != null:
			uids[path] = ResourceUID.text_to_id(uid)
	for path in files:
		var target := to + path.trim_prefix(from)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var error := DirAccess.rename_absolute(path, target)
		if error != OK:
			var hint := "Godot could not move %s: %s." % [path, error_string(error)]
			return fail("file.write_failed", hint, {"path": path})
	for path: String in uids:
		if ResourceUID.has_id(uids[path]):
			ResourceUID.set_id(uids[path], to + path.trim_prefix(from))
	_remove_empty(from)
	if not settings.is_empty():
		for name: String in settings:
			ProjectSettings.set_setting(name, settings[name])
		var error := ProjectSettings.save()
		if error != OK:
			return fail("file.write_failed", "Godot could not save the project settings: %s." % error_string(error))
	return {"ok": true}


static func _remove_empty(folder: String) -> void:
	for name in DirAccess.get_directories_at(folder):
		_remove_empty(folder.path_join(name))
	DirAccess.remove_absolute(folder)


## The editor updates its list of classes a little after the scan.
static func _until_classes_moved(folder: String) -> void:
	if not Engine.is_editor_hint():
		return
	var tree: SceneTree = Engine.get_main_loop()
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline and ProjectSettings.get_global_class_list().any(
		func(entry: Dictionary) -> bool: return entry["path"].begins_with(folder + "/")
	):
		await tree.process_frame


## Headless Godot still knows the old paths, so it starts again, with the same scene open.
func _reopen(from: String, to: String) -> void:
	if Engine.is_editor_hint():
		return
	var scene := workspace.scene_path()
	if scene.begins_with(from + "/"):
		# It is not loaded here: this process still knows the classes at their old paths.
		workspace.scene_moved(to + scene.trim_prefix(from))
	workspace.names_changed()


func _replace_text(p: Dictionary) -> Dictionary:
	var search: String = p["find"]
	if not p.get("regex", false):
		var escaped := ""
		for c in search:
			escaped += "\\" + c if c in ".+*?()[]{}^$|\\" else c
		search = escaped
	var expression := RegEx.new()
	if expression.compile(("" if p.get("case_sensitive", true) else "(?i)") + search, false) != OK:
		return fail("value.invalid", "%s is not a regular expression that Godot can use." % p["find"])
	var replacement: String = p["replace"]
	if not p.get("regex", false):
		replacement = replacement.replace("$", "$$")

	var texts := {}
	var files := []
	var skipped := []
	var total := 0
	for path in CodeFiles.list(p["pattern"], _TEXT):
		if path == "res://project.godot":
			continue
		var text := CodeFiles.read(path)
		var found := expression.search_all(text)
		if found.is_empty():
			continue
		if found.any(func(match_: RegExMatch) -> bool: return match_.get_string().is_empty()):
			return fail("value.invalid", "The expression can match nothing at all. Make it match some text.")
		if CodeFiles.with_mark(path, text).to_utf8_buffer() != FileAccess.get_file_as_bytes(path):
			skipped.append(path)
			continue
		var changed := expression.sub(text, replacement, true)
		if changed == text:
			continue
		texts[path] = changed
		total += found.size()
		var lines := _changed_lines(text, found, expression, replacement)
		files.append({"path": path, "count": found.size(), "lines": lines})
	var limit := int(p.get("limit", 1000))
	if total > limit:
		var hint := "That would be %d changes, more than the limit of %d. Nothing was written." % [total, limit]
		return fail("refactor.too_many_changes", hint, {"total": total, "files": files.size()})
	var result := {"total": total, "files": files}
	if not skipped.is_empty():
		result["skipped_not_utf8"] = skipped
	if not p.get("dry_run", false):
		var saved := CodeFiles.refuse_unsaved(PackedStringArray(texts.keys()))
		if not saved["ok"]:
			return saved
		var written := _write_all(texts)
		if not written["ok"]:
			return written
	return ok(result)


## The first lines with a match, as they are afterwards.
static func _changed_lines(text: String, found: Array[RegExMatch], expression: RegEx, replacement: String) -> Array:
	var out := []
	var last := 0
	for match_ in found:
		var line := Source.line_at(text, match_.get_start())
		if line == last:
			continue
		last = line
		var after := expression.sub(text.get_slice("\n", line - 1), replacement, true)
		out.append({"line": line, "text": after.strip_edges().left(200)})
		if out.size() == _SHOWN:
			break
	return out
