@tool
extends RefCounted

## The methods, from the files in `catalog/`. The MCP server reads the same files to build its tools.

## method -> {"input": JSON Schema, "headless": bool}
var methods := {}

## Tells the MCP server whether it has the same files as this addon.
var sha256 := ""


func _init() -> void:
	var folder: String = get_script().resource_path.get_base_dir().path_join("../catalog").simplify_path()
	var names := Array(DirAccess.get_files_at(folder)).filter(
		func(name: String) -> bool: return name.ends_with(".json")
	)
	names.sort()
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	for name: String in names:
		var text := FileAccess.get_file_as_string(folder.path_join(name)).replace("\r", "")
		hash.update(text.to_utf8_buffer())
		var entries: Dictionary = JSON.parse_string(text)
		for method: String in entries:
			methods[method] = _method(entries[method])
	sha256 = hash.finish().hex_encode()


static func _method(entry: Dictionary) -> Dictionary:
	return {
		"headless": not entry.get("editorOnly", false),
		"input":
		{
			"type": "object",
			"properties": entry.get("properties", {}),
			"required": entry.get("required", []),
			"additionalProperties": false,
		},
	}
