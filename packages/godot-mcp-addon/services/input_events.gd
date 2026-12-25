@tool
extends RefCounted

## Input events as JSON, and back: `{"type": "key", "key": "Space"}`,
## `{"type": "mouse_button", "button": "left", "position": [10, 20]}`,
## `{"type": "mouse_motion", "position": [10, 20], "relative": [1, 0]}`,
## `{"type": "joy_button", "button": 0}`, `{"type": "joy_axis", "axis": 0, "value": -1}` and
## `{"type": "action", "action": "jump"}`.
##
## Keys also take `physical`, keys and mouse buttons take `ctrl`, `shift`, `alt` and `meta`, and
## everything that can be held takes `pressed`.
##
## The short form names the input without a type, as the input tools use it: `{"key": "Space"}`,
## `{"mouse_button": "left"}`, `{"joy_button": "a"}` and `{"joy_axis": "left_x", "direction": 1}`.

const Errors := preload("../errors.gd")
const Values := preload("values.gd")

const TYPES := ["key", "mouse_button", "mouse_motion", "joy_button", "joy_axis", "action"]

const _MOUSE_BUTTONS := {
	"left": MOUSE_BUTTON_LEFT,
	"right": MOUSE_BUTTON_RIGHT,
	"middle": MOUSE_BUTTON_MIDDLE,
	"wheel_up": MOUSE_BUTTON_WHEEL_UP,
	"wheel_down": MOUSE_BUTTON_WHEEL_DOWN,
	"wheel_left": MOUSE_BUTTON_WHEEL_LEFT,
	"wheel_right": MOUSE_BUTTON_WHEEL_RIGHT,
	"extra1": MOUSE_BUTTON_XBUTTON1,
	"extra2": MOUSE_BUTTON_XBUTTON2,
}

const _MODIFIERS := {
	"ctrl": "ctrl_pressed", "shift": "shift_pressed", "alt": "alt_pressed", "meta": "meta_pressed"
}

## In the order of `JoyButton` and `JoyAxis`.
const _JOY_BUTTONS := [
	"a", "b", "x", "y", "back", "guide", "start", "left_stick", "right_stick", "left_shoulder",
	"right_shoulder", "dpad_up", "dpad_down", "dpad_left", "dpad_right", "misc1", "paddle1", "paddle2",
	"paddle3", "paddle4", "touchpad",
]
const _JOY_AXES := ["left_x", "left_y", "right_x", "right_y", "trigger_left", "trigger_right"]


static func from_json(spec: Dictionary) -> Dictionary:
	var event := _event(_long_form(spec))
	if event == null:
		return Errors.fail(
			"input.event_invalid",
			"This is not an input event. Its type is one of: %s, and a key has a name such as Space or A."
			% ", ".join(TYPES),
			{"event": spec}
		)
	if "device" in event and spec.has("device"):
		event.device = int(spec["device"])
	if event is InputEventMouse:
		for field: String in ["position", "relative"]:
			if not spec.has(field) or not field in event:
				continue
			var vector := Values.convert_to(spec[field], {"name": field, "type": TYPE_VECTOR2})
			if not vector["ok"]:
				return vector
			event.set(field, vector["result"])
		event.global_position = event.position
	return {"ok": true, "result": event}


static func _long_form(spec: Dictionary) -> Dictionary:
	if spec.has("type"):
		return spec
	var out := spec.duplicate()
	for type: String in ["key", "mouse_button", "joy_button", "joy_axis"]:
		if not spec.has(type):
			continue
		out["type"] = type
		if type == "joy_axis":
			out["axis"] = spec[type]
			out["value"] = spec.get("direction", spec.get("value", 1))
		elif type != "key":
			out["button"] = spec[type]
		break
	return out


## A number from 0 on, or a name from `names`. Returns -1 for anything else.
static func _joy_index(value: Variant, names: Array) -> int:
	if value is String:
		return names.find(value.to_lower())
	return int(value) if (value is int or value is float) and value >= 0 and value == roundf(value) else -1


static func _set_modifiers(event: InputEvent, spec: Dictionary) -> void:
	for modifier: String in _MODIFIERS:
		event.set(_MODIFIERS[modifier], spec.get(modifier, false))


static func _event(spec: Dictionary) -> InputEvent:
	var pressed: bool = spec.get("pressed", true)
	match spec.get("type"):
		"key":
			var key := InputEventKey.new()
			var code := OS.find_keycode_from_string(str(spec.get("key", "")))
			if code == KEY_NONE:
				return null
			if spec.get("physical", false):
				key.physical_keycode = code
			else:
				key.keycode = code
				key.unicode = code if code < 128 else 0
			key.pressed = pressed
			_set_modifiers(key, spec)
			return key
		"mouse_button":
			var button: Variant = spec.get("button", "left")
			if not _MOUSE_BUTTONS.has(button):
				return null
			var click := InputEventMouseButton.new()
			click.button_index = _MOUSE_BUTTONS[button]
			click.pressed = pressed
			click.double_click = spec.get("double_click", false)
			_set_modifiers(click, spec)
			return click
		"mouse_motion":
			return InputEventMouseMotion.new()
		"joy_button":
			var joy := InputEventJoypadButton.new()
			var index := _joy_index(spec.get("button", 0), _JOY_BUTTONS)
			if index < 0:
				return null
			joy.button_index = index as JoyButton
			joy.pressed = pressed
			return joy
		"joy_axis":
			var axis := InputEventJoypadMotion.new()
			var number := _joy_index(spec.get("axis", 0), _JOY_AXES)
			if number < 0:
				return null
			axis.axis = number as JoyAxis
			axis.axis_value = float(spec.get("value", 0.0))
			return axis
		"action":
			if not InputMap.has_action(str(spec.get("action", ""))):
				return null
			var action := InputEventAction.new()
			action.action = spec["action"]
			action.pressed = pressed
			action.strength = float(spec.get("strength", 1.0 if pressed else 0.0))
			return action
	return null


## The short form of an event. Kinds that have none keep the form of `to_json`.
static func to_short(event: InputEvent) -> Dictionary:
	var out := to_json(event)
	match out["type"]:
		"key":
			out.erase("type")
		"mouse_button":
			out = {"mouse_button": out["button"]}
			for modifier: String in _MODIFIERS:
				if event.get(_MODIFIERS[modifier]):
					out[modifier] = true
		"joy_button":
			var button: int = out["button"]
			out = {"joy_button": _JOY_BUTTONS[button] if button >= 0 and button < _JOY_BUTTONS.size() else button}
		"joy_axis":
			var axis: int = out["axis"]
			out = {
				"joy_axis": _JOY_AXES[axis] if axis >= 0 and axis < _JOY_AXES.size() else axis,
				"direction": int(out["value"]),
			}
	return out


static func to_json(event: InputEvent) -> Dictionary:
	if event is InputEventKey:
		var physical: bool = event.keycode == KEY_NONE
		var out := {
			"type": "key",
			"key": OS.get_keycode_string(event.physical_keycode if physical else event.keycode),
		}
		if physical:
			out["physical"] = true
		for modifier: String in _MODIFIERS:
			if event.get(_MODIFIERS[modifier]):
				out[modifier] = true
		return out
	if event is InputEventMouseButton:
		return {"type": "mouse_button", "button": _MOUSE_BUTTONS.find_key(event.button_index)}
	if event is InputEventJoypadButton:
		return {"type": "joy_button", "button": event.button_index}
	if event is InputEventJoypadMotion:
		return {"type": "joy_axis", "axis": event.axis, "value": signf(event.axis_value)}
	if event is InputEventAction:
		return {"type": "action", "action": event.action}
	return {"type": event.get_class(), "text": event.as_text()}
