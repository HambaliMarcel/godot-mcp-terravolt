@tool
extends "handler.gd"

## Theme files and the theme overrides of controls.

const Items := preload("../services/theme_items.gd")

const _PREVIEW_SIZE := Vector2i(640, 520)


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("theme_ui.describe", _describe)
	dispatcher.add("theme_ui.set", _set_items)
	dispatcher.add_task("theme_ui.preview", _preview)


func _theme_file(raw: String) -> Dictionary:
	var file := existing_file(raw, "resource.path_not_found")
	if not file["ok"]:
		return file
	var theme: Theme = load(file["path"]) as Theme if ResourceLoader.exists(file["path"]) else null
	if theme == null:
		return fail("file.wrong_type", "%s is not a theme that loads." % file["path"])
	return {"ok": true, "path": file["path"], "theme": theme}


func _describe(p: Dictionary) -> Dictionary:
	if p.has("theme_path") == p.has("path"):
		return fail("protocol.invalid_params", "Give either theme_path or path.")
	if p.has("path"):
		return _describe_control(p)
	var file := _theme_file(p["theme_path"])
	if not file["ok"]:
		return file
	var theme: Theme = file["theme"]
	var types := {}
	for type in theme.get_type_list():
		var entry := {}
		if theme.get_type_variation_base(type) != &"":
			entry["base_type"] = theme.get_type_variation_base(type)
		for kind: String in Items.KINDS:
			for name in theme.get_theme_item_list(Items.KINDS[kind], type):
				var value: Variant = theme.get_theme_item(Items.KINDS[kind], name, type)
				entry.get_or_add(kind, {})[name] = Items.to_json(value)
		if not theme.get_icon_list(type).is_empty():
			entry["icons"] = theme.get_icon_list(type)
		types[type] = entry
	var out := {"path": file["path"], "types": types}
	if theme.has_default_font():
		out["default_font"] = Items.to_json(theme.default_font)
	if theme.has_default_font_size():
		out["default_font_size"] = theme.default_font_size
	return ok(out)


func _describe_control(p: Dictionary) -> Dictionary:
	var found := node_of(p, "path", "Control")
	if not found["ok"]:
		return found
	var control: Control = found["node"]
	var types := Items.chain(control.get_class(), Items.global_themes())
	var overrides := {}
	var effective := {}
	for kind: String in Items.KINDS:
		for name: String in Items.names(kind, types):
			var override: Variant = control.get(Items.override_property(kind, name))
			if override != null:
				overrides.get_or_add(kind, {})[name] = Items.to_json(override)
			effective.get_or_add(kind, {})[name] = Items.to_json(Items.effective(control, kind, name))
	var theme: Variant = null
	var node: Node = control
	while theme == null and node is Control:
		if node.theme != null:
			theme = node.theme.resource_path
		node = node.get_parent()
	return ok(
		{
			"path": Nodes.path_of(found["root"], control),
			"type": control.get_class(),
			"type_variation": control.theme_type_variation,
			"theme": theme,
			"overrides": overrides,
			"effective": effective,
		}
	)


func _set_items(p: Dictionary) -> Dictionary:
	if p.has("theme_path") == p.has("path"):
		return fail("protocol.invalid_params", "Give either theme_path or path.")
	var given := Items.KINDS.keys().any(func(kind: String) -> bool: return not p.get(kind, {}).is_empty())
	if not given and not (p.has("default_font") or p.has("default_font_size") or p.has("base_type")):
		return fail("protocol.invalid_params", "Name something to set.")
	return _set_overrides(p) if p.has("path") else _set_in_file(p, given)


## A failure when `type` has no item with one of the names in the request.
func _check_names(p: Dictionary, types: Array[StringName]) -> Dictionary:
	for kind: String in Items.KINDS:
		var known := Items.names(kind, types)
		for name: String in p.get(kind, {}):
			if not name in known:
				return fail(
					"theme_ui.item_unknown",
					"%s has no %s item %s. It has: %s." % [types[0], kind, name, ", ".join(known) if not known.is_empty() else "none"]
				)
	return {}


func _set_overrides(p: Dictionary) -> Dictionary:
	for key: String in ["type", "base_type", "default_font", "default_font_size"]:
		if p.has(key):
			return fail("protocol.invalid_params", "%s is for theme files, not for a single control." % key)
	var found := node_of(p, "path", "Control")
	if not found["ok"]:
		return found
	var control: Control = found["node"]
	if control != found["root"] and control.owner != found["root"]:
		return fail("node.in_instance", "The node is part of an instanced scene. Change it in that scene.")
	var unknown := _check_names(p, Items.chain(control.get_class(), Items.global_themes()))
	if not unknown.is_empty():
		return unknown
	var change := workspace.edit("Theme overrides of %s" % control.name)
	var changed := []
	for kind: String in Items.KINDS:
		for name: String in p.get(kind, {}):
			var property := Items.override_property(kind, name)
			var value: Variant = null
			if p[kind][name] != null:
				var converted := Items.from_json(kind, name, p[kind][name], control.get(property))
				if not converted["ok"]:
					return converted
				value = converted["result"]
			change.set_property(control, property, value)
			changed.append("%s/%s" % [kind, name])
	change.commit()
	return ok({"path": Nodes.path_of(found["root"], control), "changed": changed})


func _set_in_file(p: Dictionary, has_items: bool) -> Dictionary:
	var type: String = p.get("type", "")
	if type.is_empty() and (has_items or p.has("base_type")):
		return fail("protocol.invalid_params", "Name the type the items are for, such as Button.")
	var file := new_file(p["theme_path"], true, ["tres", "res", "theme"])
	if not file["ok"]:
		return file
	var theme := Theme.new()
	var created := not Files.exists(file["path"])
	if not created:
		var loaded := _theme_file(file["path"])
		if not loaded["ok"]:
			return loaded
		theme = loaded["theme"]

	# Everything is checked and converted before the theme changes.
	var values := []
	if not type.is_empty():
		var themes: Array[Theme] = [theme]
		themes.append_array(Items.global_themes())
		if p.has("base_type"):
			if ClassDB.class_exists(type) or not Items.knows_type(p["base_type"], themes):
				return fail("theme_ui.type_unknown", "A variation is a new name for a class, such as base_type Button.")
		elif not Items.knows_type(type, themes):
			return fail("theme_ui.type_unknown", "%s is not a control class. For a type variation give base_type." % type)
		var types := Items.chain(p.get("base_type", type), themes)
		if p.has("base_type"):
			types.push_front(StringName(type))
		var unknown := _check_names(p, types)
		if not unknown.is_empty():
			return unknown
		for kind: String in Items.KINDS:
			for name: String in p.get(kind, {}):
				var value: Variant = null
				if p[kind][name] != null:
					var data_type: Theme.DataType = Items.KINDS[kind]
					var current: Variant = null
					if theme.has_theme_item(data_type, name, type):
						current = theme.get_theme_item(data_type, name, type)
					var converted := Items.from_json(kind, name, p[kind][name], current)
					if not converted["ok"]:
						return converted
					value = converted["result"]
				values.append([kind, name, value])
	var font: Font = null
	if p.has("default_font"):
		var loaded := Items.resource(p["default_font"], "Font")
		if not loaded["ok"]:
			return loaded
		font = loaded["result"]

	var changed := []
	if p.has("base_type"):
		theme.set_type_variation(type, p["base_type"])
	for entry: Array in values:
		var data_type: Theme.DataType = Items.KINDS[entry[0]]
		if entry[2] != null:
			theme.set_theme_item(data_type, entry[1], type, entry[2])
		elif theme.has_theme_item(data_type, entry[1], type):
			theme.clear_theme_item(data_type, entry[1], type)
		changed.append("%s/%s/%s" % [type, entry[0], entry[1]])
	if font != null:
		theme.default_font = font
		changed.append("default_font")
	if p.has("default_font_size"):
		theme.default_font_size = p["default_font_size"]
		changed.append("default_font_size")
	var saved := Files.save_resource(theme, file["path"])
	if not saved["ok"]:
		return saved
	workspace.files_changed([file["path"]])
	return ok({"path": file["path"], "created": created, "changed": changed})


func _preview(p: Dictionary, _call: RefCounted) -> Dictionary:
	var file := _theme_file(p["theme_path"])
	if not file["ok"]:
		return file
	# The controls get one theme with everything, so that nothing of the editor's theme shows.
	var theme: Theme = ThemeDB.get_default_theme().duplicate()
	if ThemeDB.get_project_theme() != null:
		theme.merge_with(ThemeDB.get_project_theme())
	theme.merge_with(file["theme"])
	var viewport := SubViewport.new()
	viewport.size = _PREVIEW_SIZE
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.add_child(_sample(theme))
	EditorInterface.get_base_control().add_child(viewport)
	var picture: Image = null
	if DisplayServer.get_name() != "headless":
		for frame in 3:
			await RenderingServer.frame_post_draw
		picture = viewport.get_texture().get_image()
	viewport.queue_free()
	if picture == null:
		return fail("theme_ui.no_picture", "An editor without a window draws nothing.")
	return ok(Values.picture(picture, int(p.get("max_size", 1024))))


static func _sample(theme: Theme) -> Control:
	var panel := PanelContainer.new()
	panel.theme = theme
	panel.size = _PREVIEW_SIZE
	var margin := MarginContainer.new()
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	panel.add_child(margin)
	var column := VBoxContainer.new()
	margin.add_child(column)
	var row := HBoxContainer.new()
	column.add_child(row)
	for text: String in ["Button", "Pressed", "Disabled"]:
		var button := Button.new()
		button.text = text
		button.toggle_mode = text == "Pressed"
		button.button_pressed = text == "Pressed"
		button.disabled = text == "Disabled"
		row.add_child(button)
	var label := Label.new()
	label.text = "Label: The quick brown fox jumps over the lazy dog."
	column.add_child(label)
	var edit := LineEdit.new()
	edit.text = "LineEdit"
	column.add_child(edit)
	for box: Button in [CheckBox.new(), CheckButton.new()]:
		box.text = box.get_class()
		box.button_pressed = true
		column.add_child(box)
	var options := OptionButton.new()
	options.add_item("OptionButton")
	column.add_child(options)
	var spin := SpinBox.new()
	spin.value = 42
	column.add_child(spin)
	for bar: Range in [HSlider.new(), ProgressBar.new()]:
		bar.value = 60
		column.add_child(bar)
	var list := ItemList.new()
	list.custom_minimum_size.y = 80
	for item: String in ["ItemList", "Second item", "Third item"]:
		list.add_item(item)
	list.select(0)
	column.add_child(list)
	var tabs := TabContainer.new()
	tabs.custom_minimum_size.y = 80
	for title: String in ["Tab one", "Tab two"]:
		var page := Label.new()
		page.name = title
		page.text = "Page of " + title
		tabs.add_child(page)
	column.add_child(tabs)
	return panel
