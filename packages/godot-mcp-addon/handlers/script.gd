@tool
extends "handler.gd"

## Script and shader files: reading, writing, checking, searching and renaming.

const CodeFiles := preload("../services/code_files.gd")
const Rename := preload("../services/rename.gd")
const Source := preload("../services/source.gd")

const _KEYWORDS := [
	"if", "elif", "else", "for", "while", "match", "when", "break", "continue", "pass", "return", "class", "class_name",
	"extends", "is", "in", "as", "self", "super", "signal", "func", "static", "const", "enum", "var", "breakpoint",
	"preload", "await", "yield", "assert", "void", "PI", "TAU", "INF", "NAN", "true", "false", "null", "not", "and",
	"or", "get", "set",
]
const _LIMIT := 200

static var _declared := (
	"(?m)\\b(?:var|const|func|signal|enum|class|for)\\s+%s\\b"
	+ "|\\bfunc\\b[^(\\n]*\\([^)]*\\b%s\\b|\\benum\\b[^{]*\\{[^}]*\\b%s\\b"
)
static var _member := "(?m)^(?:@\\w+(?:\\([^)\\n]*\\))?[ \\t]+)*(?:static[ \\t]+)?(?:var|const|func|signal)[ \\t]+%s\\b"


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("script.list", _list)
	dispatcher.add("script.read", _read)
	dispatcher.add("script.write", _write)
	dispatcher.add("script.patch", _patch)
	dispatcher.add("script.validate", _validate)
	dispatcher.add("script.find_usages", _find_usages)
	dispatcher.add("script.rename_symbol", _rename_symbol)


func _list(p: Dictionary) -> Dictionary:
	var out := []
	for path in CodeFiles.list(p.get("pattern", ""), CodeFiles.SCRIPTS):
		var text := CodeFiles.read(path)
		var entry := {"path": path, "language": {"gd": "gdscript", "cs": "csharp"}.get(path.get_extension(), "shader")}
		entry.merge(_declaration(path, text))
		entry["lines"] = CodeFiles.line_count(text)
		out.append(entry)
	return ok({"scripts": out})


## `class_name` and `extends` of a script, as far as it has them.
static func _declaration(path: String, text: String) -> Dictionary:
	var out := {}
	var code := CodeFiles.code_only(path, text)
	if path.get_extension() == "gd":
		var name := Source.global_name(code)
		var base := RegEx.create_from_string("(?m)^(?:.*\\s)?extends[ \\t]+").search(code)
		if not name.is_empty():
			out["class_name"] = name
		if base != null:
			out["extends"] = text.substr(base.get_end()).get_slice("\n", 0).get_slice("#", 0).strip_edges()
	elif path.get_extension() == "cs":
		var found := RegEx.create_from_string("\\bclass\\s+(\\w+)(?:\\s*:\\s*([\\w.]+))?").search(code)
		if found != null:
			if code.contains("[GlobalClass"):
				out["class_name"] = found.get_string(1)
			if not found.get_string(2).is_empty():
				out["extends"] = found.get_string(2)
	return out


func _script_file(raw: String) -> Dictionary:
	var file := existing_file(raw, "script.path_not_found")
	if file["ok"] and not file["path"].get_extension() in CodeFiles.SCRIPTS:
		var hint := "This works with .%s files." % ", .".join(CodeFiles.SCRIPTS)
		return fail("file.wrong_type", hint, {"path": file["path"]})
	return file


func _read(p: Dictionary) -> Dictionary:
	var file := _script_file(p["path"])
	if not file["ok"]:
		return file
	var path: String = file["path"]
	var text := CodeFiles.read(path)
	var total := CodeFiles.line_count(text)
	if p.has("from_line") or p.has("to_line"):
		var first := int(p.get("from_line", 1))
		var last := mini(int(p.get("to_line", total)), total)
		if first > total or last < first:
			return fail("script.line_out_of_range", "The file has %d lines." % total, {"total_lines": total})
		var lines := text.split("\n")
		var part := "\n".join(lines.slice(first - 1, last))
		text = part + ("\n" if last < lines.size() else "")
	return ok({"path": path, "text": text, "total_lines": total, "revision": CodeFiles.revision(path)})


func _changed(path: String, expected: String) -> Dictionary:
	if Files.exists(path) and CodeFiles.revision(path) == expected:
		return {"ok": true}
	return fail("script.changed", "%s is not the file you read. Read it again with script_read." % path, {"path": path})


func _write(p: Dictionary) -> Dictionary:
	var overwrite: bool = p.get("overwrite", false) or p.has("if_revision")
	var file := new_file(p["path"], overwrite, CodeFiles.SCRIPTS)
	if not file["ok"]:
		return file
	var path: String = file["path"]
	if p.has("if_revision"):
		var same := _changed(path, p["if_revision"])
		if not same["ok"]:
			return same
	var written := workspace.write_text(path, CodeFiles.with_mark(path, p["content"]))
	if not written["ok"]:
		return written
	var result := {"path": path, "revision": CodeFiles.revision(path)}
	result.merge(_problems(path, p["content"]))
	return ok(result)


## The part of an answer that says what the compiler thinks of a file.
func _problems(path: String, text: String) -> Dictionary:
	if path.get_extension() == "gdshaderinc" and CodeFiles.read(path) != text:
		return {"unchecked": "An include is checked after it is written."}
	var checked := CodeFiles.check(path, text, output)
	return {"problems": checked["problems"]} if checked["checked"] else {"unchecked": checked["reason"]}


func _patch(p: Dictionary) -> Dictionary:
	var file := _script_file(p["path"])
	if not file["ok"]:
		return file
	var path: String = file["path"]
	if p.has("if_revision"):
		var same := _changed(path, p["if_revision"])
		if not same["ok"]:
			return same
	var text := CodeFiles.read(path)
	var crlf := text.contains("\r\n")
	var ranges: Array[Vector2i] = []
	for i: int in p["edits"].size():
		var edit: Dictionary = p["edits"][i]
		var old: String = edit["old_text"]
		var new: String = edit["new_text"]
		if crlf:
			old = old.replace("\r\n", "\n").replace("\n", "\r\n")
			new = new.replace("\r\n", "\n").replace("\n", "\r\n")
		var at: Array[int] = []
		var next := text.find(old)
		while next >= 0:
			at.append(next)
			next = text.find(old, next + old.length())
		if at.is_empty():
			return fail("script.text_not_found", "Edit %d: the old_text is not in the file." % i, {"edit": i})
		if at.size() > 1 and not edit.get("all", false):
			var lines := at.map(func(position: int) -> int: return Source.line_at(text, position))
			var hint := "Edit %d: the old_text occurs %d times. Make it longer, or set all." % [i, at.size()]
			return fail("script.text_not_unique", hint, {"edit": i, "lines": lines})
		for n in range(at.size() - 1, -1, -1):
			text = text.substr(0, at[n]) + new + text.substr(at[n] + old.length())
			ranges = _moved(ranges, at[n], old.length(), new.length())

	ranges.sort()
	var changed := []
	for range_ in ranges:
		var lines := [Source.line_at(text, range_.x), Source.line_at(text, maxi(range_.x, range_.y - 1))]
		if not changed.is_empty() and lines[0] <= changed[-1][1] + 1:
			changed[-1][1] = maxi(changed[-1][1], lines[1])
		else:
			changed.append(lines)
	var result := {"path": path, "changed_lines": changed}
	if not p.get("dry_run", false):
		var written := workspace.write_text(path, CodeFiles.with_mark(path, text))
		if not written["ok"]:
			return written
		result["revision"] = CodeFiles.revision(path)
	result.merge(_problems(path, text))
	return ok(result)


## The changed ranges after `old` characters at `at` were replaced by `new` ones, with that change added.
static func _moved(ranges: Array[Vector2i], at: int, old: int, new: int) -> Array[Vector2i]:
	var added := Vector2i(at, at + new)
	var out: Array[Vector2i] = []
	for range_ in ranges:
		if range_.y <= at:
			out.append(range_)
		elif range_.x >= at + old:
			out.append(range_ + Vector2i(new - old, new - old))
		else:
			added = Vector2i(mini(added.x, range_.x), maxi(added.y, range_.y + new - old))
	out.append(added)
	return out


func _validate(p: Dictionary) -> Dictionary:
	var paths := PackedStringArray()
	if p.has("path"):
		var file := _script_file(p["path"])
		if not file["ok"]:
			return file
		paths.append(file["path"])
	else:
		paths = CodeFiles.list(p.get("pattern", ""), CodeFiles.SCRIPTS)
	var problems := []
	var unchecked := []
	var checked := 0
	for path in paths:
		var found := CodeFiles.check(path, CodeFiles.read(path), output)
		if not found["checked"]:
			if p.has("path"):
				return fail("script.cannot_check", found["reason"], {"path": path})
			unchecked.append({"path": path, "reason": found["reason"]})
			continue
		checked += 1
		for problem: Dictionary in found["problems"]:
			if not problem in problems:
				problems.append(problem)
	var result := {"valid": problems.is_empty(), "checked": checked, "problems": problems.slice(0, _LIMIT)}
	if problems.size() > _LIMIT:
		result["problem_count"] = problems.size()
	if not unchecked.is_empty():
		result["unchecked"] = unchecked
	return ok(result)


func _find_usages(p: Dictionary) -> Dictionary:
	var symbol: String = p["symbol"]
	if not symbol.is_valid_ascii_identifier():
		return fail("value.invalid", "%s is not a name." % symbol)
	var others: bool = p.get("include_strings", false)
	var pattern: String = p.get("pattern", "")
	var word := RegEx.create_from_string("\\b%s\\b" % symbol)
	var uses := []
	var mentions := []
	for path in CodeFiles.list(pattern, CodeFiles.SCRIPTS):
		var text := CodeFiles.read(path)
		var code := CodeFiles.code_only(path, text)
		for found in word.search_all(code):
			_add_line(uses, path, text, found.get_start())
		if others:
			for token in CodeFiles.tokens(path, text):
				for found in word.search_all(token.get_string()):
					_add_line(mentions, path, text, token.get_start() + found.get_start())
	if others:
		for path in CodeFiles.list(pattern, ["tscn", "tres"]):
			var text := CodeFiles.read(path)
			for found in word.search_all(text):
				_add_line(mentions, path, text, found.get_start())
	var result := {"uses": uses.slice(0, _LIMIT), "use_lines": uses.size()}
	if others:
		result["mentions"] = mentions.slice(0, _LIMIT)
		result["mention_lines"] = mentions.size()
	return ok(result)


static func _add_line(out: Array, path: String, text: String, position: int) -> void:
	var line := Source.line_at(text, position)
	if out.is_empty() or out[-1]["path"] != path or out[-1]["line"] != line:
		out.append({"path": path, "line": line, "text": CodeFiles.line_of(text, line)})


func _rename_symbol(p: Dictionary) -> Dictionary:
	var from: String = p["from"]
	var to: String = p["to"]
	var valid := _check_names(from, to)
	if not valid["ok"]:
		return valid
	var sources := {}
	var member_of := PackedStringArray()
	var declared := false
	for path in CodeFiles.list(p.get("pattern", ""), ["gd"]):
		var text := CodeFiles.read(path)
		sources[path] = text
		var code := Source.code_only(text)
		declared = declared or RegEx.create_from_string(_declared % [from, from, from]).search(code) != null
		if RegEx.create_from_string(_member % from).search(code) != null:
			member_of.append(path)
		if not Rename.uses(path, text, to).is_empty():
			return fail("script.name_taken", "%s already uses the name %s." % [path, to], {"path": path})
	if not declared:
		return fail("script.symbol_not_declared", "No GDScript file that fits declares %s." % from)
	var native := _check_native(member_of, from, to)
	if not native["ok"]:
		return native

	var edits := {}
	var strings := []
	var word := RegEx.create_from_string("\\b%s\\b" % from)
	for path: String in sources:
		var text: String = sources[path]
		var at := Rename.uses(path, text, from)
		if not at.is_empty():
			edits[path] = {"text": Rename.replace_at(text, at, from.length(), to), "changes": at.size()}
		for token in CodeFiles.tokens(path, text):
			if not token.get_string().begins_with("#") and word.search(token.get_string()) != null:
				_add_line(strings, path, text, token.get_start())
	if not member_of.is_empty():
		var found := Rename.scene_uses(member_of, from)
		var resources := Array(Files.list(["tscn", "tres"]))
		for path: String in resources:
			var text := CodeFiles.read(path)
			var changed := Rename.in_resource(path, text, member_of, from, to, found)
			if changed != text:
				edits[path] = {"text": changed, "changes": _different_lines(text, changed)}
	return _apply(edits, p.get("dry_run", false), {"strings_to_check": strings.slice(0, _LIMIT)})


static func _different_lines(before: String, after: String) -> int:
	var old := before.split("\n")
	var new := after.split("\n")
	return range(old.size()).filter(func(i: int) -> bool: return old[i] != new[i]).size()


func _check_names(from: String, to: String) -> Dictionary:
	for name: String in [from, to]:
		if not name.is_valid_ascii_identifier() or name in _KEYWORDS:
			return fail("value.invalid", "%s is not a name a script can use." % name)
	if from == to:
		return fail("value.invalid", "The new name is the old one.")
	for entry in ProjectSettings.get_global_class_list():
		if entry["class"] == from:
			return fail("script.is_class_name", "%s is a class name. Rename it with refactor_rename_class." % from)
		if entry["class"] == to:
			return fail("script.name_taken", "%s is the name of a class." % to)
	if ClassDB.class_exists(to) or ProjectSettings.has_setting("autoload/" + to) or _is_type_name(to):
		return fail("script.name_taken", "%s is the name of a class, a type or an autoload." % to)
	return {"ok": true}


static func _is_type_name(name: String) -> bool:
	return range(TYPE_MAX).any(func(type: int) -> bool: return type_string(type) == name)


## A member can't take or lose a name that the class of its script has already.
func _check_native(scripts: PackedStringArray, from: String, to: String) -> Dictionary:
	for path in scripts:
		var script := load(path) as GDScript
		if script == null:
			continue
		var base := script.get_instance_base_type()
		for name: String in [from, to]:
			if _is_native_member(base, name):
				var hint := "%s is a member of %s, the class that %s extends." % [name, base, path]
				return fail("script.builtin_name", hint, {"path": path})
	return {"ok": true}


static func _is_native_member(base: StringName, name: String) -> bool:
	return (
		ClassDB.class_has_method(base, name)
		or ClassDB.class_has_signal(base, name)
		or ClassDB.class_get_property_list(base).any(func(info: Dictionary) -> bool: return info["name"] == name)
	)


## Write the new contents, unless `dry_run`, and answer with what changes.
func _apply(edits: Dictionary, dry_run: bool, more: Dictionary) -> Dictionary:
	var paths := PackedStringArray(edits.keys())
	if not dry_run:
		var saved := CodeFiles.refuse_unsaved(paths)
		if not saved["ok"]:
			return saved
		for path in paths:
			var written := Files.write(path, CodeFiles.with_mark(path, edits[path]["text"]))
			if not written["ok"]:
				return written
		workspace.files_changed(paths)
		CodeFiles.reload_open_scenes(paths)
	var files := Array(paths).map(
		func(path: String) -> Dictionary: return {"path": path, "changes": edits[path]["changes"]}
	)
	var result := {"files": files}
	result.merge(more)
	return ok(result)
