@tool
extends "handler.gd"

## The audio buses. They are changed in the AudioServer of this process, and its layout is saved to the
## bus layout file of the project.


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("audio.list_buses", _list_buses)
	dispatcher.add("audio.add_bus", _add_bus)
	dispatcher.add("audio.remove_bus", _remove_bus)
	dispatcher.add("audio.set_bus", _set_bus)
	dispatcher.add("audio.add_effect", _add_effect)


func _list_buses(_p: Dictionary) -> Dictionary:
	_read_layout()
	return ok({"layout": _layout_path(), "buses": range(AudioServer.bus_count).map(_describe)})


func _add_bus(p: Dictionary) -> Dictionary:
	_read_layout()
	var name: String = p["name"]
	if AudioServer.get_bus_index(name) >= 0:
		return fail("audio.bus_exists", "There is a bus %s already." % name)
	var index := int(p.get("index", AudioServer.bus_count))
	if index > AudioServer.bus_count:
		return fail("value.invalid", "The index is at most %d." % AudioServer.bus_count)
	var send: String = p.get("send_to", "Master")
	var target := _send_target(send, index)
	if not target["ok"]:
		return target
	AudioServer.add_bus(index if index < AudioServer.bus_count else -1)
	AudioServer.set_bus_name(index, name)
	AudioServer.set_bus_send(index, send)
	AudioServer.set_bus_volume_db(index, p.get("volume_db", 0.0))
	return _saved(index)


func _remove_bus(p: Dictionary) -> Dictionary:
	_read_layout()
	var found := _bus(p)
	if not found["ok"]:
		return found
	var index: int = found["index"]
	if index == 0:
		return fail("audio.master_bus", "The Master bus can't be removed.")
	var name := AudioServer.get_bus_name(index)
	var senders := range(1, AudioServer.bus_count).filter(
		func(i: int) -> bool: return AudioServer.get_bus_send(i) == name
	)
	var send: String = p.get("send_to", String(AudioServer.get_bus_send(index)))
	if AudioServer.get_bus_index(send) < 0 and not p.has("send_to"):
		send = "Master"
	if send == name:
		return fail("audio.send_invalid", "The buses can't send to the bus that is removed.")
	var limit: int = senders.min() if not senders.is_empty() else AudioServer.bus_count
	var target := _send_target(send, limit)
	if not target["ok"]:
		return target
	var rerouted := senders.map(func(i: int) -> String: return AudioServer.get_bus_name(i))
	for i: int in senders:
		AudioServer.set_bus_send(i, send)
	AudioServer.remove_bus(index)
	var saved := _save_layout()
	return ok({"removed": name, "rerouted": rerouted, "send_to": send}) if saved["ok"] else saved


func _set_bus(p: Dictionary) -> Dictionary:
	_read_layout()
	var found := _bus(p)
	if not found["ok"]:
		return found
	var index: int = found["index"]
	var old_name := AudioServer.get_bus_name(index)
	var name: String = p.get("name", old_name)
	if name != old_name:
		if index == 0:
			return fail("audio.master_bus", "The Master bus can't be renamed.")
		if AudioServer.get_bus_index(name) >= 0:
			return fail("audio.bus_exists", "There is a bus %s already." % name)
	if p.has("send_to"):
		if index == 0:
			return fail("audio.master_bus", "The Master bus sends to the speakers.")
		var target := _send_target(p["send_to"], index)
		if not target["ok"]:
			return target

	if name != old_name:
		# Godot keeps the sends by name and does not update them.
		for i in range(1, AudioServer.bus_count):
			if AudioServer.get_bus_send(i) == old_name:
				AudioServer.set_bus_send(i, name)
		AudioServer.set_bus_name(index, name)
	if p.has("send_to"):
		AudioServer.set_bus_send(index, p["send_to"])
	if p.has("volume_db"):
		AudioServer.set_bus_volume_db(index, p["volume_db"])
	if p.has("mute"):
		AudioServer.set_bus_mute(index, p["mute"])
	if p.has("solo"):
		AudioServer.set_bus_solo(index, p["solo"])
	if p.has("bypass_effects"):
		AudioServer.set_bus_bypass_effects(index, p["bypass_effects"])
	return _saved(index)


func _add_effect(p: Dictionary) -> Dictionary:
	_read_layout()
	var found := _bus(p)
	if not found["ok"]:
		return found
	var index: int = found["index"]
	var type := _effect_class(p["type"])
	if type.is_empty():
		var known := ", ".join(_effects())
		return fail("audio.effect_unknown", "There is no effect %s. Use one of: %s." % [p["type"], known])
	var made := Values.new_resource(type, p.get("properties", {}))
	if not made["ok"]:
		return made
	var position := int(p.get("index", AudioServer.get_bus_effect_count(index)))
	if position > AudioServer.get_bus_effect_count(index):
		return fail("value.invalid", "The index is at most %d." % AudioServer.get_bus_effect_count(index))
	AudioServer.add_bus_effect(index, made["result"], position)
	return _saved(index)


static func _bus(p: Dictionary) -> Dictionary:
	var index := AudioServer.get_bus_index(p["bus"])
	if index < 0:
		var names := range(AudioServer.bus_count).map(func(i: int) -> String: return AudioServer.get_bus_name(i))
		return fail("audio.bus_unknown", "There is no bus %s. The buses are: %s." % [p["bus"], ", ".join(names)])
	return {"ok": true, "index": index}


## A bus can only send to a bus that comes before it.
static func _send_target(name: String, sender_index: int) -> Dictionary:
	var index := AudioServer.get_bus_index(name)
	if index < 0:
		return fail("audio.bus_unknown", "There is no bus %s." % name)
	if index >= sender_index:
		return fail("audio.send_invalid", "A bus can only send to a bus before it, and %s is not before it." % name)
	return ok(null)


static func _effects() -> Array:
	return Array(ClassDB.get_inheriters_from_class("AudioEffect")).filter(
		func(type: String) -> bool: return ClassDB.can_instantiate(type)
	)


## `Reverb`, `low_pass_filter` and `AudioEffectReverb` are all accepted.
static func _effect_class(raw: String) -> String:
	var wanted := raw.to_lower().replace("_", "").replace(" ", "").trim_prefix("audioeffect")
	for type: String in _effects():
		if type.to_lower().trim_prefix("audioeffect") == wanted:
			return type
	return ""


static func _describe(index: int) -> Dictionary:
	var effects := []
	for i in AudioServer.get_bus_effect_count(index):
		var effect := AudioServer.get_bus_effect(index, i)
		effects.append(
			{
				"type": effect.get_class(),
				"enabled": AudioServer.is_bus_effect_enabled(index, i),
				"properties": Values.changed_properties(effect),
			}
		)
	return {
		"name": AudioServer.get_bus_name(index),
		"index": index,
		"send_to": AudioServer.get_bus_send(index),
		"volume_db": snappedf(AudioServer.get_bus_volume_db(index), 0.001),
		"mute": AudioServer.is_bus_mute(index),
		"solo": AudioServer.is_bus_solo(index),
		"bypass_effects": AudioServer.is_bus_bypassing_effects(index),
		"effects": effects,
	}


static func _layout_path() -> String:
	var path: String = ProjectSettings.get_setting("audio/buses/default_bus_layout", "res://default_bus_layout.tres")
	return ResourceUID.uid_to_path(path) if path.begins_with("uid://") else path


## Without the editor the file is the truth, and it may have changed since Godot started. The editor has
## the buses in memory, with changes that are not saved yet.
func _read_layout() -> void:
	if workspace.is_editor() or not Files.exists(_layout_path()):
		return
	var layout := ResourceLoader.load(_layout_path(), "", ResourceLoader.CACHE_MODE_IGNORE) as AudioBusLayout
	if layout != null:
		AudioServer.set_bus_layout(layout)


func _saved(index: int) -> Dictionary:
	var saved := _save_layout()
	return ok(_describe(index)) if saved["ok"] else saved


func _save_layout() -> Dictionary:
	var path := _layout_path()
	var saved := Files.save_resource(AudioServer.generate_bus_layout(), path)
	if not saved["ok"]:
		return saved
	workspace.files_changed([path])
	if workspace.is_editor():
		# The audio panel only redraws for this signal.
		AudioServer.bus_layout_changed.emit()
	return saved
