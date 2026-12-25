@tool
extends "handler.gd"

const _ADDON_CONFIG := "plugin.cfg"

## Settings that need more than a value, or that only the user may change.
const _RESERVED := {
	"autoload/": "Use project_add_autoload and project_remove_autoload.",
	"input/": "Use the input tools.",
	"terravolt_mcp/": "Only the user can change this, in the project settings.",
}


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("project.info", _info)
	dispatcher.add("project.get_settings", _get_settings)
	dispatcher.add("project.set_settings", _set_settings)
	dispatcher.add("project.list_autoloads", _list_autoloads)
	dispatcher.add("project.add_autoload", _add_autoload)
	dispatcher.add("project.remove_autoload", _remove_autoload)
	dispatcher.add("project.set_main_scene", _set_main_scene)
	dispatcher.add_task("project.refresh", _refresh)


func _info(_p: Dictionary) -> Dictionary:
	var files := {}
	for path in Files.list():
		var kind := path.get_extension().to_lower()
		if not kind in ["import", "uid"]:
			files[kind] = files.get(kind, 0) + 1
	return ok(
		{
			"name": ProjectSettings.get_setting("application/config/name"),
			"version": ProjectSettings.get_setting("application/config/version"),
			"path": ProjectSettings.globalize_path("res://"),
			"user_data_path": ProjectSettings.globalize_path("user://"),
			"main_scene": _main_scene(),
			"open_scene": workspace.scene_path(),
			"features": ProjectSettings.get_setting("application/config/features"),
			"renderer": ProjectSettings.get_setting("rendering/renderer/rendering_method"),
			"autoloads": _autoloads(),
			"addons": _addons(),
			"files_by_type": files,
		}
	)


static func _main_scene() -> String:
	var path := str(ProjectSettings.get_setting("application/run/main_scene", ""))
	return ResourceUID.uid_to_path(path) if path.begins_with("uid://") else path


static func _addons() -> Array:
	var enabled: PackedStringArray = ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())
	var out := []
	for path in Files.list(["cfg"], true, "res://addons"):
		var config := ConfigFile.new()
		if path.get_file() == _ADDON_CONFIG and config.load(path) == OK:
			out.append(
				{
					"name": config.get_value("plugin", "name", ""),
					"version": config.get_value("plugin", "version", ""),
					"path": path,
					"enabled": path in enabled,
				}
			)
	return out


func _get_settings(p: Dictionary) -> Dictionary:
	var names: Array = p.get("names", [])
	for name: String in names:
		if not ProjectSettings.has_setting(name):
			return fail("project.setting_unknown", "There is no setting %s." % name)
	if names.is_empty():
		for info in ProjectSettings.get_property_list():
			var name: String = info["name"]
			var wanted := name.begins_with(p["prefix"]) if p.has("prefix") else _is_changed(name)
			if wanted and ProjectSettings.has_setting(name):
				names.append(name)
	var out := {}
	for name: String in names:
		out[name] = {
			"value": ProjectSettings.get_setting(name),
			"default": ProjectSettings.property_get_revert(name),
		}
	return ok({"settings": out})


static func _is_changed(name: String) -> bool:
	var value: Variant = ProjectSettings.get_setting(name)
	var default: Variant = ProjectSettings.property_get_revert(name)
	return typeof(value) != typeof(default) or value != default


func _set_settings(p: Dictionary) -> Dictionary:
	var settings: Dictionary = p["settings"]
	var converted := {}
	for name: String in settings:
		for prefix: String in _RESERVED:
			if name.begins_with(prefix):
				return fail("project.setting_locked", "%s can't be changed here. %s" % [name, _RESERVED[prefix]])
		if settings[name] == null:
			converted[name] = ProjectSettings.property_get_revert(name)
			continue
		var info := Values.property_info(ProjectSettings, name)
		if info.is_empty():
			info = {"name": name, "type": TYPE_NIL}
		var value := Values.convert_to(settings[name], info, ProjectSettings.get_setting(name))
		if not value["ok"]:
			return value
		converted[name] = value["result"]

	var changes := {}
	for name: String in converted:
		changes[name] = {"before": ProjectSettings.get_setting(name), "after": converted[name]}
	if p.get("dry_run", false):
		return ok({"changed": changes, "dry_run": true})
	for name: String in converted:
		ProjectSettings.set_setting(name, converted[name])
	var saved := _save()
	return ok({"changed": changes, "dry_run": false}) if saved["ok"] else saved


static func _save() -> Dictionary:
	if not Engine.is_editor_hint() and Files.exists("res://override.cfg"):
		return fail("project.has_override", "The settings in override.cfg would end up in project.godot. Do this in the editor.")
	var error := ProjectSettings.save()
	if error != OK:
		return fail("file.write_failed", "Godot could not write project.godot: %s." % error_string(error))
	return ok(null)


static func _autoloads() -> Array:
	var out := []
	for info in ProjectSettings.get_property_list():
		var name: String = info["name"]
		if not name.begins_with("autoload/"):
			continue
		var value: String = ProjectSettings.get_setting(name)
		var path := value.trim_prefix("*")
		out.append(
			{
				"name": name.trim_prefix("autoload/"),
				"path": ResourceUID.uid_to_path(path) if path.begins_with("uid://") else path,
				"singleton": value.begins_with("*"),
			}
		)
	return out


func _list_autoloads(_p: Dictionary) -> Dictionary:
	return ok({"autoloads": _autoloads()})


func _add_autoload(p: Dictionary) -> Dictionary:
	var name: String = p["name"]
	var setting := "autoload/" + name
	if not name.is_valid_ascii_identifier():
		return fail("project.autoload_name_invalid", "%s is not a name that scripts can use." % name)
	var is_class := ProjectSettings.get_global_class_list().any(func(c: Dictionary) -> bool: return c["class"] == name)
	if ProjectSettings.has_setting(setting) or ClassDB.class_exists(name) or Engine.has_singleton(name) or is_class:
		return fail("project.autoload_name_taken", "%s is already the name of an autoload or a class." % name)
	var file := existing_file(p["path"], "project.autoload_path_not_found")
	if not file["ok"]:
		return file
	var resource := load(file["path"]) if ResourceLoader.exists(file["path"]) else null
	var is_node_script: bool = resource is Script and ClassDB.is_parent_class(resource.get_instance_base_type(), "Node")
	if not resource is PackedScene and not is_node_script:
		return fail("project.autoload_invalid", "An autoload is a scene, or a script that extends Node.")
	ProjectSettings.set_setting(setting, ("*" if p.get("singleton", true) else "") + file["path"])
	var saved := _save()
	if not saved["ok"]:
		return saved
	workspace.names_changed()
	return ok({"autoloads": _autoloads()})


func _remove_autoload(p: Dictionary) -> Dictionary:
	var setting := "autoload/" + str(p["name"])
	if not ProjectSettings.has_setting(setting):
		return fail("project.autoload_unknown", "There is no autoload %s." % p["name"])
	ProjectSettings.set_setting(setting, null)
	var saved := _save()
	if not saved["ok"]:
		return saved
	workspace.names_changed()
	return ok({"autoloads": _autoloads()})


func _set_main_scene(p: Dictionary) -> Dictionary:
	var file := existing_file(p["path"], "scene.path_not_found")
	if not file["ok"]:
		return file
	var before := _main_scene()
	ProjectSettings.set_setting("application/run/main_scene", file["path"])
	var saved := _save()
	return ok({"before": before, "after": file["path"]}) if saved["ok"] else saved


func _refresh(p: Dictionary, _call: RefCounted) -> Dictionary:
	var imported: Dictionary = await workspace.import_files()
	if not imported["ok"]:
		return imported
	if p.get("reload_scene", false) and workspace.root() != null:
		workspace.reload()
	return ok({"scene": workspace.scene_path(), "scene_reloaded": p.get("reload_scene", false)})
