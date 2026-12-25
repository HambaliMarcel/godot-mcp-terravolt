@tool
extends RefCounted

## Reading and writing the files of the project. Every path a client sends goes through `resolve`, which
## keeps it inside `res://` and `user://`.

const Errors := preload("../errors.gd")

static var _uid := RegEx.create_from_string("uid://\\w+")

## Text files that can point at other files.
const REFERENCING := ["tscn", "tres", "gd", "cs", "gdshader", "gdshaderinc", "godot", "cfg", "import"]


## A path from a client as `{"ok": true, "path": "res://..."}`. Absolute paths have to lie inside the
## project.
static func resolve(raw: String) -> Dictionary:
	var path := raw.strip_edges().replace("\\", "/")
	if path.begins_with("uid://"):
		path = ResourceUID.uid_to_path(path)
	elif path.is_absolute_path() and not path.contains("://"):
		path = ProjectSettings.localize_path(path)
	elif not path.contains("://"):
		path = "res://" + path
	var root := "user://" if path.begins_with("user://") else "res://"
	if not path.begins_with(root) or ".." in path.trim_prefix(root).split("/"):
		return Errors.fail("path.outside_project", "Use a path inside the project, such as res://scenes/main.tscn.", {"path": raw})
	return {"ok": true, "path": root + path.trim_prefix(root).simplify_path().trim_prefix(".")}


## All files below `folder` whose extension is in `extensions` (all when empty), sorted. Hidden folders
## are skipped, and so are the addons unless `with_addons` is set.
static func list(extensions: Array = [], with_addons: bool = false, folder: String = "res://") -> PackedStringArray:
	var found := PackedStringArray()
	if not DirAccess.dir_exists_absolute(folder):
		return found
	for name in DirAccess.get_files_at(folder):
		if extensions.is_empty() or name.get_extension().to_lower() in extensions:
			found.append(folder.path_join(name))
	for name in DirAccess.get_directories_at(folder):
		if name.begins_with(".") or (name == "addons" and folder == "res://" and not with_addons):
			continue
		if not FileAccess.file_exists(folder.path_join(name).path_join(".gdignore")):
			found.append_array(list(extensions, with_addons, folder.path_join(name)))
	found.sort()
	return found


## Whether `path` fits a glob such as `res://levels/**/*.tscn` or `*.png`. An empty pattern fits all.
static func matches(path: String, pattern: String) -> bool:
	if pattern.is_empty():
		return true
	var inner := path.trim_prefix("res://")
	pattern = pattern.trim_prefix("res://")
	if not pattern.contains("/"):
		return inner.get_file().match(pattern)
	return _glob(pattern).search(inner) != null


static func _glob(pattern: String) -> RegEx:
	var expression := "^"
	var i := 0
	while i < pattern.length():
		if pattern.substr(i, 3) == "**/":
			expression += "(?:.*/)?"
			i += 3
		elif pattern.substr(i, 2) == "**":
			expression += ".*"
			i += 2
		else:
			var c := pattern[i]
			expression += {"*": "[^/]*", "?": "[^/]"}.get(c, "\\" + c if c in ".+()[]{}^$|\\" else c)
			i += 1
	return RegEx.create_from_string(expression + "$")


static func exists(path: String) -> bool:
	return FileAccess.file_exists(path)


## Size, time of the last change and UID of a file.
static func info(path: String) -> Dictionary:
	return {
		"path": path,
		"uid": uid_of(path),
		"size_bytes": FileAccess.get_size(path),
		"modified_at": Time.get_datetime_string_from_unix_time(FileAccess.get_modified_time(path)) + "Z",
	}


## The `uid://` of a file, or null when it has none. It is read from the file, because Godot only knows
## the ones it had when it last looked at the whole project.
static func uid_of(path: String) -> Variant:
	var holder := path
	if not path.get_extension() in ["tscn", "tres"]:
		holder += ".uid" if exists(path + ".uid") else ".import"
	var file := FileAccess.open(holder, FileAccess.READ) if exists(holder) else null
	while file != null and not file.eof_reached():
		var line := file.get_line()
		var found := _uid.search(line)
		if found != null:
			return found.get_string()
		if holder == path and not line.is_empty():
			break
	return null


static func write(path: String, text: String) -> Dictionary:
	return write_bytes(path, text.to_utf8_buffer())


static func write_bytes(path: String, bytes: PackedByteArray) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null or not file.store_buffer(bytes):
		return Errors.fail("file.write_failed", "Godot could not write the file: %s." % error_string(FileAccess.get_open_error()), {"path": path})
	return {"ok": true}


## Delete a file together with the `.import` and `.uid` files Godot keeps next to it.
static func delete(path: String) -> Dictionary:
	var error := DirAccess.remove_absolute(path)
	if error != OK:
		return Errors.fail("file.write_failed", "Godot could not delete the file: %s." % error_string(error), {"path": path})
	for extra: String in [path + ".import", path + ".uid"]:
		if exists(extra):
			DirAccess.remove_absolute(extra)
	return {"ok": true}


## Move a file together with its `.import` and `.uid` files.
static func move(from: String, to: String) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(to.get_base_dir())
	for extra: String in ["", ".import", ".uid"]:
		if not exists(from + extra):
			continue
		var error := DirAccess.rename_absolute(from + extra, to + extra)
		if error != OK:
			return Errors.fail("file.write_failed", "Godot could not move the file: %s." % error_string(error), {"from": from, "to": to})
	return {"ok": true}


## The files that `path` loads, as `res://` paths.
static func dependencies(path: String) -> PackedStringArray:
	var out := PackedStringArray()
	for entry in ResourceLoader.get_dependencies(path):
		# An entry is a path, or "uid::type::path".
		var parts := entry.split("::")
		var target := parts[-1]
		if parts.size() > 1 and parts[0].begins_with("uid://"):
			var by_uid := ResourceUID.uid_to_path(parts[0]) if ResourceUID.has_id(ResourceUID.text_to_id(parts[0])) else ""
			if not by_uid.is_empty():
				target = by_uid
		if not target.is_empty() and not target in out:
			out.append(target)
	return out


## The files that `path` loads, and the ones that those load.
static func all_dependencies(path: String) -> PackedStringArray:
	var out := PackedStringArray()
	var todo := dependencies(path)
	while not todo.is_empty():
		var file := todo[-1]
		todo.remove_at(todo.size() - 1)
		if file != path and not file in out:
			out.append(file)
			if exists(file):
				todo.append_array(dependencies(file))
	return out


## The files that mention `path`, by its path or its UID.
static func users_of(path: String) -> PackedStringArray:
	var uid: Variant = uid_of(path)
	var out := PackedStringArray()
	for other in list(REFERENCING, true) + PackedStringArray(["res://project.godot"]):
		if other == path or other in [path + ".import", path + ".uid"] or other in out:
			continue
		var text := FileAccess.get_file_as_string(other)
		if _mentions(text, path) or (uid != null and text.contains('"%s"' % uid)):
			out.append(other)
	return out


## Point every file that mentions `from` at `to`. Returns the files that change.
static func replace_references(from: String, to: String, dry_run: bool, skip: Callable = Callable()) -> Dictionary:
	var changed := PackedStringArray()
	for other in list(REFERENCING, true) + PackedStringArray(["res://project.godot"]):
		if other in changed or (skip.is_valid() and skip.call(other)):
			continue
		var text := FileAccess.get_file_as_string(other)
		if not _mentions(text, from):
			continue
		changed.append(other)
		if not dry_run:
			var written := write(other, _reference(from).sub(text, to.replace("$", "$$"), true))
			if not written["ok"]:
				return written
	return {"ok": true, "files": changed}


static func _mentions(text: String, path: String) -> bool:
	return text.contains(path) and _reference(path).search(text) != null


## Finds `path`, but not a longer path that starts with it.
static func _reference(path: String) -> RegEx:
	var escaped := ""
	for c in path:
		escaped += "\\" + c if c in ".+*?()[]{}^$|\\" else c
	return RegEx.create_from_string(escaped + "(?![\\w./-])")


## Save a resource and keep the UIDs in the file. The editor writes them itself, headless Godot does not.
static func save_resource(resource: Resource, path: String) -> Dictionary:
	var uid: Variant = uid_of(path) if exists(path) else null
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var error := ResourceSaver.save(resource, path)
	if error != OK:
		return Errors.fail("file.write_failed", "Godot could not save the resource: %s." % error_string(error), {"path": path})
	if not Engine.is_editor_hint() and path.get_extension() in ["tscn", "tres"]:
		if uid == null:
			uid = ResourceUID.id_to_text(ResourceUID.create_id())
		var id := ResourceUID.text_to_id(uid)
		if ResourceUID.has_id(id):
			ResourceUID.set_id(id, path)
		else:
			ResourceUID.add_id(id, path)
		return write(path, _with_uids(FileAccess.get_file_as_string(path), uid))
	return {"ok": true}


static func _with_uids(text: String, own: String) -> String:
	var lines := text.split("\n")
	lines[0] = lines[0].trim_suffix("]") + ' uid="%s"]' % own
	for i in range(1, lines.size()):
		if not lines[i].begins_with("[ext_resource ") or lines[i].contains(" uid="):
			continue
		var path := lines[i].get_slice(' path="', 1).get_slice('"', 0)
		var uid: Variant = uid_of(path)
		if uid != null:
			# Assets that were imported after this process started are not known to it yet.
			if not ResourceUID.has_id(ResourceUID.text_to_id(uid)):
				ResourceUID.add_id(ResourceUID.text_to_id(uid), path)
			lines[i] = lines[i].replace(' path="', ' uid="%s" path="' % uid)
	return "\n".join(lines)
