@tool
extends RefCounted

## Which files point at which. It reads the paths and UIDs in text files, the paths that `preload`,
## `load`, `extends` and `#include` take relative to their script, the class names that scripts use, and
## what Godot says binary resources and imported models load. Paths that a script puts together while it
## runs are not seen.

const Files := preload("files.gd")
const Source := preload("source.gd")

const TEXT := ["tscn", "tres", "gd", "cs", "gdshader", "gdshaderinc", "godot", "cfg", "import", "gdextension", "json"]
const _CODE := ["gd", "gdshader", "gdshaderinc"]
## Imported files that can load other files of the project.
const _LOADING := ["gltf", "glb", "fbx", "blend", "dae", "obj", "fnt"]

static var _quoted := RegEx.create_from_string("\"\\*?((?:res|uid)://[^\"\\n]*)\"")
static var _token := RegEx.create_from_string("\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|#[^\\n]*")
static var _include := RegEx.create_from_string("(?m)^\\s*#include\\s+\"([^\"\\n]+)\"")
static var _loads := RegEx.create_from_string("(?:\\b(?:preload|load)\\s*\\(|\\bextends)\\s*$")
static var _word := RegEx.create_from_string("\\b[A-Za-z_]\\w*\\b")


## The whole project, addons included, as far as it can point at other files.
static func files() -> PackedStringArray:
	var out := PackedStringArray()
	for path in Files.list([], true):
		var type := path.get_extension().to_lower()
		if type in TEXT or (type in _LOADING and Files.exists(path + ".import")) or is_binary(path):
			out.append(path)
	return out


static func is_binary(path: String) -> bool:
	if Files.exists(path + ".import"):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	return file != null and file.get_buffer(4).get_string_from_ascii() in ["RSRC", "RSCC"]


## The files that `path` points at. A UID that Godot does not know stays a `uid://`.
static func of(path: String, classes: Dictionary = class_scripts()) -> PackedStringArray:
	var out := PackedStringArray()
	var type := path.get_extension().to_lower()
	if not type in TEXT:
		return Files.dependencies(path)
	var text := FileAccess.get_file_as_string(path)
	if type == "gd":
		for literal in _literals(text):
			if literal["text"].begins_with("res://") or literal["text"].begins_with("uid://"):
				out.append(_target(literal["text"]))
			elif literal["loaded"]:
				out.append(_relative(path, literal["text"]))
		for found in _word.search_all(Source.code_only(text)):
			var script: String = classes.get(found.get_string(), "")
			if not script.is_empty() and script != path and not script in out:
				out.append(script)
	else:
		for found in _quoted.search_all(text):
			out.append(_target(found.get_string(1)))
		if type in _CODE:
			for found in _include.search_all(text):
				out.append(_relative(path, found.get_string(1)))
	if type == "import":
		# Import settings name their own file.
		var own := path.trim_suffix(".import")
		var uid: Variant = Files.uid_of(own)
		return Array(out).filter(func(target: String) -> bool: return target != own and target != uid)
	return out


static func class_scripts() -> Dictionary:
	var out := {}
	for entry in ProjectSettings.get_global_class_list():
		out[entry["class"]] = entry["path"]
	return out


## The other files that point at `path`, by its path, its UID or its class name.
static func users_of(path: String) -> PackedStringArray:
	var uid: Variant = Files.uid_of(path)
	var classes := class_scripts()
	var out := PackedStringArray()
	for other in files():
		if other == path:
			continue
		var found := of(other, classes)
		if path in found or (uid != null and uid in found):
			out.append(other)
	return out


## `text` of the file at `file` with every mention of `from` changed to `to`. `uid` and `new_uid` are the
## old and the new one, and `new_type` is set when the new file is of another class.
static func rewrite(
	file: String, text: String, from: String, to: String, uid: Variant = null, new_uid: Variant = null, new_type := ""
) -> String:
	if file.get_extension() in _CODE:
		text = absolute_paths(file, text, from, to)
	if file.get_extension() in ["tscn", "tres"] and (uid != new_uid or not new_type.is_empty()):
		var lines := text.split("\n")
		for i in lines.size():
			if lines[i].begins_with("[ext_resource ") and lines[i].contains(' path="%s"' % from):
				lines[i] = _attribute(lines[i], "uid", "" if new_uid == null else new_uid)
				if not new_type.is_empty():
					lines[i] = _attribute(lines[i], "type", new_type)
		text = "\n".join(lines)
	if uid != null and uid != new_uid:
		text = _exactly(uid).sub(text, to if new_uid == null else new_uid, true)
	return _exactly(from).sub(text, to.replace("$", "$$"), true)


## Relative paths in code become full ones: those that lead to `from` become `to`. With `from` empty all
## of them are written out, for a file that moves to another folder.
static func absolute_paths(file: String, text: String, from: String = "", to: String = "") -> String:
	var spots: Array[Dictionary] = []
	if file.get_extension() == "gd":
		spots = _literals(text).filter(func(l: Dictionary) -> bool: return l["loaded"])
	else:
		for found in _include.search_all(text):
			spots.append({"text": found.get_string(1), "start": found.get_start(1)})
	spots.reverse()
	for spot in spots:
		var written: String = spot["text"]
		if written.contains("://") or written.begins_with("/"):
			continue
		var target := _relative(file, written)
		if from.is_empty() or target == from:
			var full := target if from.is_empty() else to
			text = text.left(spot["start"]) + full + text.substr(spot["start"] + written.length())
	return text


## The string literals of a script: `{"text", "start", "loaded"}`, where `loaded` says that the script
## loads it as a file.
static func _literals(text: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for found in _token.search_all(text):
		var token := found.get_string()
		if token.begins_with("#"):
			continue
		var before := text.substr(maxi(0, found.get_start() - 24), mini(24, found.get_start()))
		out.append(
			{
				"text": token.substr(1, token.length() - 2),
				"start": found.get_start() + 1,
				"loaded": _loads.search(before) != null,
			}
		)
	return out


static func _relative(file: String, path: String) -> String:
	if path.contains("://"):
		return _target(path)
	return path if path.begins_with("/") else file.get_base_dir().path_join(path).simplify_path()


static func _target(written: String) -> String:
	if written.begins_with("uid://"):
		var id := ResourceUID.text_to_id(written)
		return ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else written
	return written.get_slice("::", 0)


static func _attribute(line: String, name: String, value: String) -> String:
	var found := RegEx.create_from_string(' %s="[^"]*"' % name).search(line)
	var written := "" if value.is_empty() else ' %s="%s"' % [name, value]
	if found != null:
		return line.left(found.get_start()) + written + line.substr(found.get_end())
	return line.replace(' path="', written + ' path="')


## Finds `path`, but not a longer path that starts with it.
static func _exactly(path: String) -> RegEx:
	var escaped := ""
	for c in path:
		escaped += "\\" + c if c in ".+*?()[]{}^$|\\" else c
	return RegEx.create_from_string(escaped + "(?![\\w./-])")
