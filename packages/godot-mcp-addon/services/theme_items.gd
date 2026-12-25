@tool
extends RefCounted

## The items of Godot themes: which names a type has, what a control really uses, and style boxes as JSON.

const Errors := preload("../errors.gd")
const Files := preload("files.gd")
const Values := preload("values.gd")

const KINDS := {
	"colors": Theme.DATA_TYPE_COLOR,
	"constants": Theme.DATA_TYPE_CONSTANT,
	"font_sizes": Theme.DATA_TYPE_FONT_SIZE,
	"fonts": Theme.DATA_TYPE_FONT,
	"styleboxes": Theme.DATA_TYPE_STYLEBOX,
}

const _SIDES := ["left", "top", "right", "bottom"]
const _CORNERS := ["top_left", "top_right", "bottom_right", "bottom_left"]
const _BOX_PARTS := {
	"border_width": _SIDES,
	"corner_radius": _CORNERS,
	"content_margin": _SIDES,
	"expand_margin": _SIDES,
}
const _BOX_VALUES := ["bg_color", "border_color", "shadow_color", "shadow_size", "draw_center"]


## The themes every control falls back to.
static func global_themes() -> Array[Theme]:
	var out: Array[Theme] = []
	if ThemeDB.get_project_theme() != null:
		out.append(ThemeDB.get_project_theme())
	out.append(ThemeDB.get_default_theme())
	return out


## `type`, the types it is a variation of, and the classes above them.
static func chain(type: StringName, themes: Array[Theme]) -> Array[StringName]:
	var out: Array[StringName] = []
	while type != &"" and not type in out:
		out.append(type)
		var base := &""
		for theme in themes:
			if base == &"":
				base = theme.get_type_variation_base(type)
		if base == &"" and ClassDB.class_exists(type):
			base = ClassDB.get_parent_class(type)
			if base == &"Node":
				base = &""
		type = base
	return out


static func knows_type(type: StringName, themes: Array[Theme]) -> bool:
	if ClassDB.class_exists(type):
		return ClassDB.is_parent_class(type, "Control") or ClassDB.is_parent_class(type, "Window")
	return themes.any(
		func(theme: Theme) -> bool: return theme.get_type_variation_base(type) != &"" or type in theme.get_type_list()
	)


## The item names that `types` have in the themes Godot and the project come with.
static func names(kind: String, types: Array[StringName]) -> Array:
	var found := {}
	for theme in global_themes():
		for type in types:
			for name in theme.get_theme_item_list(KINDS[kind], type):
				found[name] = true
	var out := found.keys()
	out.sort()
	return out


## The value a control gets for an item, looked up as Godot does it. Also works while the scene is not
## in the tree, as in headless Godot.
static func effective(control: Control, kind: String, name: String) -> Variant:
	var data_type: Theme.DataType = KINDS[kind]
	var override := override_property(kind, name)
	if control.get(override) != null:
		return control.get(override)
	var themes: Array[Theme] = []
	var node: Node = control
	while node is Control or node is Window:
		if node.theme != null:
			themes.append(node.theme)
		node = node.get_parent()
	themes.append_array(global_themes())
	var own := control.theme_type_variation if control.theme_type_variation != &"" else StringName(control.get_class())
	var types := chain(own, themes)
	if not StringName(control.get_class()) in types:
		types.append_array(chain(control.get_class(), themes))
	for theme in themes:
		for type in types:
			if theme.has_theme_item(data_type, name, type):
				return theme.get_theme_item(data_type, name, type)
	return ThemeDB.get_default_theme().get_theme_item(data_type, name, control.get_class())


static func override_property(kind: String, name: String) -> String:
	return "theme_override_%s/%s" % ["styles" if kind == "styleboxes" else kind, name]


## An item value as short JSON.
static func to_json(value: Variant) -> Variant:
	if value is Color:
		return "#" + value.to_html(value.a < 1.0)
	if value is StyleBoxFlat:
		var out := {"bg_color": to_json(value.bg_color)}
		for part: String in _BOX_PARTS:
			var sides := {}
			for side: String in _BOX_PARTS[part]:
				sides[side] = value.get("%s_%s" % [part, side])
			var same: bool = sides.values().all(func(v: float) -> bool: return v == sides.values()[0])
			var unset: float = -1.0 if part == "content_margin" else 0.0
			if not same:
				out[part] = sides
			elif sides.values()[0] != unset:
				out[part] = sides.values()[0]
		if out.has("border_width"):
			out["border_color"] = to_json(value.border_color)
		if value.shadow_size > 0:
			out["shadow_size"] = value.shadow_size
			out["shadow_color"] = to_json(value.shadow_color)
		if not value.draw_center:
			out["draw_center"] = false
		return out
	if value is Resource:
		if not value.resource_path.is_empty() and not value.resource_path.contains("::"):
			return value.resource_path
		return {"class": value.get_class()}
	return value


## The JSON `raw` as the value of an item of this kind. `current` is the style box it changes.
static func from_json(kind: String, name: String, raw: Variant, current: Variant) -> Dictionary:
	match kind:
		"colors":
			return Values.convert_to(raw, {"name": name, "type": TYPE_COLOR})
		"constants", "font_sizes":
			return Values.convert_to(raw, {"name": name, "type": TYPE_INT})
		"fonts":
			return resource(str(raw), "Font")
	if raw is String:
		return resource(raw, "StyleBox")
	if raw is Dictionary:
		return _flat_box(raw, current)
	return Errors.fail("value.invalid", "%s takes a path or an object that describes a flat style box." % name)


static func resource(raw: String, type: String) -> Dictionary:
	var file := Files.resolve(raw)
	if not file["ok"]:
		return file
	var found: Resource = load(file["path"]) if ResourceLoader.exists(file["path"]) else null
	if found == null or not found.is_class(type):
		return Errors.fail("value.invalid", "%s is not a %s that loads." % [file["path"], type])
	return {"ok": true, "result": found}


static func _flat_box(spec: Dictionary, current: Variant) -> Dictionary:
	var box: StyleBoxFlat = current.duplicate() if current is StyleBoxFlat else StyleBoxFlat.new()
	for key: String in spec:
		var properties: Array = []
		if _BOX_PARTS.has(key):
			var sides: Array = _BOX_PARTS[key]
			if spec[key] is Dictionary:
				for side: String in spec[key]:
					if not side in sides:
						return Errors.fail("value.invalid", "%s has the parts %s." % [key, ", ".join(sides)])
					properties.append(["%s_%s" % [key, side], spec[key][side]])
			else:
				properties = sides.map(func(side: String) -> Array: return ["%s_%s" % [key, side], spec[key]])
		elif key in _BOX_VALUES:
			properties.append([key, spec[key]])
		else:
			return Errors.fail(
				"value.invalid",
				"A style box has no %s. It takes: %s." % [key, ", ".join(_BOX_VALUES + _BOX_PARTS.keys())]
			)
		for property: Array in properties:
			var value := Values.for_property(box, property[0], property[1])
			if not value["ok"]:
				return value
			box.set(property[0], value["result"])
	return {"ok": true, "result": box}
