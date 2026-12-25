extends Node
## Autoload "GameSettings": remembers volume, fullscreen and vsync, and applies them at the start.
## Only what the player has changed is saved. Everything else stays as the project has it.

const PATH := "user://settings.cfg"

var _config := ConfigFile.new()


func _ready() -> void:
	if FileAccess.file_exists(PATH) and _config.load(PATH) != OK:
		push_warning("The settings file is damaged, so the defaults are used.")
		_config = ConfigFile.new()
		return
	for bus in AudioServer.bus_count:
		var bus_name := AudioServer.get_bus_name(bus)
		if _config.has_section_key("audio", bus_name):
			AudioServer.set_bus_volume_linear(bus, float(_config.get_value("audio", bus_name)))
	if _config.has_section_key("video", "fullscreen"):
		_apply_fullscreen(bool(_config.get_value("video", "fullscreen")))
	if _config.has_section_key("video", "vsync"):
		_apply_vsync(bool(_config.get_value("video", "vsync")))


## Volume from 0 (silent) to 1 (full).
func get_volume(bus_name: String) -> float:
	return AudioServer.get_bus_volume_linear(AudioServer.get_bus_index(bus_name))


func set_volume(bus_name: String, volume: float) -> void:
	AudioServer.set_bus_volume_linear(AudioServer.get_bus_index(bus_name), volume)
	_store("audio", bus_name, volume)


func is_fullscreen() -> bool:
	var now := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	return bool(_config.get_value("video", "fullscreen", now))


func set_fullscreen(on: bool) -> void:
	_apply_fullscreen(on)
	_store("video", "fullscreen", on)


func is_vsync() -> bool:
	var now := DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED
	return bool(_config.get_value("video", "vsync", now))


func set_vsync(on: bool) -> void:
	_apply_vsync(on)
	_store("video", "vsync", on)


func _apply_fullscreen(on: bool) -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if on else DisplayServer.WINDOW_MODE_WINDOWED)


func _apply_vsync(on: bool) -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if on else DisplayServer.VSYNC_DISABLED)


func _store(section: String, key: String, value: Variant) -> void:
	_config.set_value(section, key, value)
	var error := _config.save(PATH)
	if error != OK:
		push_warning("The settings could not be saved: %s" % error_string(error))
