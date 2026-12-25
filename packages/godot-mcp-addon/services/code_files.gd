@tool
extends RefCounted

## The script and shader files of the project, and what the compilers of Godot say about them.

const Errors := preload("../errors.gd")
const Files := preload("files.gd")
const GodotLog := preload("godot_log.gd")
const Source := preload("source.gd")

const SCRIPTS := ["gd", "cs", "gdshader", "gdshaderinc"]
const SHADER_TYPES := ["spatial", "canvas_item", "particles", "sky", "fog", "texture_blit"]

static var _c_tokens := RegEx.create_from_string(
	"\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|//[^\\n]*|/\\*[\\s\\S]*?\\*/"
)
static var _gd_tokens := RegEx.create_from_string(
	"\"\"\"[\\s\\S]*?\"\"\"|'''[\\s\\S]*?'''|\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|#[^\\n]*"
)
static var _include := RegEx.create_from_string("(?m)^[ \\t]*#include[ \\t]+\"([^\"\\n]+)\"")
static var _shader_type := RegEx.create_from_string("\\bshader_type\\s+(\\w+)")


## The files with one of `extensions` that fit `pattern`. Addons are only listed when the pattern names them.
static func list(pattern: String, extensions: Array) -> PackedStringArray:
	var with_addons := pattern.trim_prefix("res://").begins_with("addons")
	var found := Files.list(extensions, with_addons)
	return Array(found).filter(func(path: String) -> bool: return Files.matches(path, pattern))


## The content of a text file, with its line ends as they are. A byte order mark is not part of it.
static func read(path: String) -> String:
	return FileAccess.get_file_as_bytes(path).get_string_from_utf8()


## `text` for the file at `path`, with the byte order mark when the file has one now.
static func with_mark(path: String, text: String) -> String:
	var head := FileAccess.get_file_as_bytes(path).slice(0, 3) if Files.exists(path) else PackedByteArray()
	return char(0xFEFF) + text if head == PackedByteArray([0xEF, 0xBB, 0xBF]) else text


static func revision(path: String) -> String:
	return FileAccess.get_sha256(path).left(16)


static func line_count(text: String) -> int:
	return text.count("\n") + (0 if text.is_empty() or text.ends_with("\n") else 1)


## `text` of the file at `path` with comments and strings blanked, so that only code is left.
static func code_only(path: String, text: String) -> String:
	if path.get_extension() == "gd":
		return Source.code_only(text)
	var out := PackedStringArray()
	var end := 0
	for found in _c_tokens.search_all(text):
		out.append(text.substr(end, found.get_start() - end))
		out.append(_blank(found.get_string()))
		end = found.get_end()
	out.append(text.substr(end))
	return "".join(out)


static func _blank(text: String) -> String:
	var lines := text.split("\n")
	for i in lines.size():
		lines[i] = " ".repeat(lines[i].length())
	return "\n".join(lines)


## The strings and comments of a script, as `RegExMatch`es.
static func tokens(path: String, text: String) -> Array[RegExMatch]:
	return (_gd_tokens if path.get_extension() == "gd" else _c_tokens).search_all(text)


## Line `number` of `text`, counted from 1, without the spaces around it.
static func line_of(text: String, number: int) -> String:
	return text.get_slice("\n", number - 1).strip_edges().left(200)


## The problems the compiler has with a script or shader that has this content, as `{"path", "line",
## "message"}`. `{"checked": false, "reason"}` when Godot can't check it.
static func check(path: String, text: String, output: GodotLog) -> Dictionary:
	match path.get_extension():
		"gd":
			return {"checked": true, "problems": _check_gdscript(path, text, output)}
		"gdshader":
			return {"checked": true, "problems": compile_shader(path, text, output)["problems"]}
		"gdshaderinc":
			return _check_include(path, output)
		"cs":
			return {"checked": false, "reason": "Godot can't check C#. Build the project with dotnet."}
	return {"checked": false, "reason": "This is not a script or shader file."}


## A new script takes the path of the file for as long as it compiles, so that relative paths and its own
## `class_name` work. A script that is loaded gets the path back and is not touched.
static func _check_gdscript(path: String, text: String, output: GodotLog) -> Array:
	var loaded: Resource = load(path) if ResourceLoader.has_cached(path) else null
	var from := output.position()
	var script := GDScript.new()
	script.source_code = text.trim_prefix(char(0xFEFF))
	script.take_over_path(path)
	var error := script.reload()
	if loaded != null:
		loaded.take_over_path(path)
	else:
		script.resource_path = ""
	var problems := _printed(path, output, from)
	var own := _unregistered_name(script.source_code)
	if not own.is_empty():
		# Godot only knows a new class_name after a restart, and until then the script can't find itself.
		var itself := "Compile Error: Identifier not found: " + own
		var others := problems.filter(func(problem: Dictionary) -> bool: return problem["message"] != itself)
		if others.size() < problems.size():
			return others
	if error != OK and problems.is_empty():
		problems.append({"path": path, "line": 0, "message": "Godot could not compile it: %s." % error_string(error)})
	return problems


static func _unregistered_name(source: String) -> String:
	var name := Source.global_name(Source.code_only(source))
	var classes := ProjectSettings.get_global_class_list()
	var known := classes.any(func(entry: Dictionary) -> bool: return entry["class"] == name)
	return "" if known else name


## Compile shader code as if it was in the file at `path`. Returns `{"shader": Shader, "problems": Array}`.
static func compile_shader(path: String, code: String, output: GodotLog) -> Dictionary:
	var shader := Shader.new()
	var found := _shader_type.search(code_only("x.gdshader", code))
	var type := "" if found == null else found.get_string(1)
	if (type.is_empty() and _include.search(code) == null) or (not type.is_empty() and not type in SHADER_TYPES):
		var hint := "The shader has to start with shader_type and one of: %s." % ", ".join(SHADER_TYPES)
		return {"shader": shader, "problems": [{"path": path, "line": 1, "message": hint}]}
	# A path in the same folder makes relative includes work.
	shader.take_over_path(path.get_base_dir().path_join("__terravolt_check__.gdshader"))
	var from := output.position()
	shader.code = code.trim_prefix(char(0xFEFF))
	# Godot compiles only when something asks about the shader.
	shader.get_shader_uniform_list()
	shader.resource_path = ""
	var problems := _printed(path, output, from)
	for problem: Dictionary in problems:
		if "Unknown character #35" in problem["message"]:
			problem["message"] += " The preprocessor refused this line: a missing include, #error or an open #if."
	return {"shader": shader, "problems": problems}


## An include can only be compiled as part of a shader that includes it.
static func _check_include(path: String, output: GodotLog) -> Dictionary:
	var problems := []
	var users := 0
	for other in Files.list(["gdshader"], true):
		if path in includes(other, read(other)):
			users += 1
			problems.append_array(compile_shader(other, read(other), output)["problems"])
	if users == 0:
		return {"checked": false, "reason": "No shader includes it, and it can't be compiled on its own."}
	return {"checked": true, "problems": problems}


## The files a shader includes, also the ones that those include.
static func includes(path: String, code: String, seen: PackedStringArray = []) -> PackedStringArray:
	for found in _include.search_all(code):
		var target := found.get_string(1)
		if not target.begins_with("res://"):
			target = path.get_base_dir().path_join(target).simplify_path()
		if not target in seen and Files.exists(target):
			seen.append(target)
			seen = includes(target, read(target), seen)
	return seen


## The errors about project files that Godot printed after `from`. Errors in shader code have no file.
static func _printed(path: String, output: GodotLog, from: int) -> Array:
	var problems := []
	for entry in output.since(from):
		if entry["level"] != "error" or not entry.has("file"):
			continue
		var file: String = entry["file"]
		if not file.is_empty() and not file.begins_with("res://"):
			continue
		var problem := {"path": path if file.is_empty() else file, "line": entry["line"], "message": entry["message"]}
		if not problem in problems:
			problems.append(problem)
	return problems


## Which of these files have changes in the editor that are not saved, as a failure. `{"ok": true}` when
## there are none.
static func refuse_unsaved(paths: PackedStringArray) -> Dictionary:
	if Engine.is_editor_hint():
		var editor := Engine.get_singleton(&"EditorInterface")
		var unsaved := Array(editor.get_unsaved_scenes()) + Array(editor.get_script_editor().get_unsaved_files())
		for path in paths:
			if path in unsaved:
				var hint := "%s has unsaved changes in the editor. Save it first." % path
				return Errors.fail("file.unsaved_changes", hint)
	return {"ok": true}


## Have the editor read open scenes again after their files changed.
static func reload_open_scenes(paths: PackedStringArray) -> void:
	if Engine.is_editor_hint():
		var editor := Engine.get_singleton(&"EditorInterface")
		for path: String in editor.get_open_scenes():
			if path in paths:
				editor.reload_scene_from_path(path)
