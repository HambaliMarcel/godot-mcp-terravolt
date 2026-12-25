@tool
extends RefCounted

## The named layers of the project settings. Layers are numbered from 1, as in the editor.

const Errors := preload("../errors.gd")

const KINDS := ["2d_physics", "3d_physics", "2d_render", "3d_render", "2d_navigation", "3d_navigation", "avoidance"]


static func count(kind: String) -> int:
	return 20 if kind.ends_with("_render") else 32


static func setting(kind: String, layer: int) -> String:
	return "layer_names/%s/layer_%d" % [kind, layer]


## The layers that have a name, as number -> name.
static func names(kind: String) -> Dictionary:
	var out := {}
	for layer in range(1, count(kind) + 1):
		var name := str(ProjectSettings.get_setting(setting(kind, layer), ""))
		if not name.is_empty():
			out[layer] = name
	return out


## A number, a name, or a list of both, as `{"ok": true, "result": bits}`.
static func bits(kind: String, value: Variant) -> Dictionary:
	var known := names(kind)
	var result := 0
	for entry: Variant in value if value is Array else [value]:
		var layer := 0
		if entry is String:
			var found: Variant = known.find_key(entry)
			layer = 0 if found == null else int(found)
		elif (entry is int or entry is float) and entry == roundf(entry):
			layer = int(entry)
		if layer < 1 or layer > count(kind):
			var listed := ", ".join(known.keys().map(func(n: int) -> String: return "%d %s" % [n, known[n]]))
			return Errors.fail(
				"physics.layer_unknown",
				"%s is not a %s layer. Use a number from 1 to %d, or a name: %s."
				% [entry, kind, count(kind), listed if not listed.is_empty() else "none has a name yet"],
				{"known": known.values()}
			)
		result |= 1 << (layer - 1)
	return {"ok": true, "result": result}


static func numbers(mask: int) -> Array:
	return range(1, 33).filter(func(layer: int) -> bool: return bool(mask & (1 << (layer - 1))))
