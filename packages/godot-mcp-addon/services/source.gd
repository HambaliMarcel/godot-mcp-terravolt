@tool
extends RefCounted

## Reads GDScript source without running it.

static var _text := RegEx.create_from_string("\"\"\"[\\s\\S]*?\"\"\"|'''[\\s\\S]*?'''|\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|#[^\\n]*")
static var _class := RegEx.create_from_string("(?m)^(?:@\\w+(?:\\([^)\\n]*\\))?\\s+)*class_name\\s+(\\w+)")


## `source` with the content of comments and strings replaced by spaces, so that a search only finds
## code. Every other character keeps its place.
static func code_only(source: String) -> String:
	var out := PackedStringArray()
	var end := 0
	for found in _text.search_all(source):
		out.append(source.substr(end, found.get_start() - end))
		var lines := found.get_string().split("\n")
		for i in lines.size():
			lines[i] = " ".repeat(lines[i].length())
		out.append("\n".join(lines))
		end = found.get_end()
	out.append(source.substr(end))
	return "".join(out)


## The string literals of `source`, with their quotes. Comments are skipped.
static func strings(source: String) -> Array[RegExMatch]:
	return _text.search_all(source).filter(func(found: RegExMatch) -> bool: return found.get_string()[0] != "#")


## Where the code of `source` uses the word `name`.
static func uses(source: String, name: String) -> Array[int]:
	var out: Array[int] = []
	for found in RegEx.create_from_string("\\b%s\\b" % name).search_all(code_only(source)):
		out.append(found.get_start())
	return out


## The line number of a position, counted from 1.
static func line_at(source: String, position: int) -> int:
	# An end of 0 would count the whole text.
	return 1 if position <= 0 else source.count("\n", 0, position) + 1


## The name after `class_name`, or an empty string.
static func global_name(source: String) -> String:
	var found := _class.search(source)
	return "" if found == null else found.get_string(1)


## The number of the line, counted from 0, before which the first member goes: after the annotations, the
## class name, the base class and the comment that describes the script.
static func first_member_line(source: String) -> int:
	var lines := source.split("\n")
	var after := 0
	for i in lines.size():
		var line := lines[i].strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var word := line.get_slice(" ", 0).get_slice("(", 0)
		if not word in ["@tool", "@icon", "@static_unload", "@abstract", "class_name", "extends"]:
			break
		after = i + 1
	while after < lines.size() and lines[after].begins_with("##"):
		after += 1
	return after
