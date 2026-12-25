extends "command.gd"

## Looking at the running game, playing it and changing it.

const Expressions := preload("../services/expressions.gd")
const InputEvents := preload("../services/input_events.gd")

const _VSYNC := ["disabled", "enabled", "adaptive", "mailbox"]

var _recording: Array[Dictionary] = []
var _recording_since := -1


func do_list_nodes(p: Dictionary) -> Dictionary:
	var start := find(str(p.get("root", ".")))
	if start == null:
		return node_of(p, "root")
	return ok(
		{
			"current_scene": tree.current_scene.scene_file_path if tree.current_scene != null else null,
			"node_count": Nodes.walk(start).size(),
			"tree": Nodes.outline(tree.root, start, int(p.get("max_depth", 4)), int(p.get("max_children", 50))),
		}
	)


func do_inspect_node(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var named := Nodes.named_properties(node, p.get("properties", []))
	if not named["ok"]:
		return named
	var out := {
		"path": str(node.get_path()),
		"type": node.get_class(),
		"script": Nodes.script_path(node),
		"groups": node.get_groups(),
		"properties": named["result"] if p.has("properties") else Nodes.properties(node, false, true),
	}
	if p.get("include_signals", false):
		out["signals"] = node.get_signal_list().map(func(s: Dictionary) -> String: return s["name"])
	return ok(out)


func do_evaluate(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	return Expressions.evaluate(found["node"], p["expression"], p.get("inputs", {})) if found["ok"] else found


func do_set_property(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var changed := Values.set_properties(found["node"], {p["key"]: p["value"]})
	return ok({"path": str(found["node"].get_path()), "changed": changed["result"]}) if changed["ok"] else changed


func do_call_method(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var info := _find_named(node.get_method_list(), p["method"])
	if info.is_empty():
		return fail("node.method_unknown", "%s has no method %s." % [node.get_path(), p["method"]])
	var args := _arguments(p.get("args", []), info["args"], info["default_args"].size(), info["flags"] & METHOD_FLAG_VARARG)
	if not args["ok"]:
		return args
	var value: Variant = await node.callv(p["method"], args["result"])
	return ok({"returned": value})


func do_emit_signal(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var info := _find_named(node.get_signal_list(), p["signal"])
	if info.is_empty():
		return fail("signal.unknown", "%s has no signal %s." % [node.get_path(), p["signal"]])
	var args := _arguments(p.get("args", []), info["args"], 0, false)
	if not args["ok"]:
		return args
	node.callv(&"emit_signal", [p["signal"]] + args["result"])
	return ok({"emitted": true, "listeners": node.get_signal_connection_list(p["signal"]).size()})


static func _find_named(list: Array[Dictionary], name: String) -> Dictionary:
	for info in list:
		if info["name"] == name:
			return info
	return {}


## The JSON `values` as the types that a method or a signal takes.
func _arguments(values: Array, infos: Array, optional: int, more_allowed: bool) -> Dictionary:
	if values.size() < infos.size() - optional or (values.size() > infos.size() and not more_allowed):
		var names := ", ".join(infos.map(func(i: Dictionary) -> String: return "%s: %s" % [i["name"], type_string(i["type"])]))
		return fail("protocol.invalid_params", "It takes (%s), not %d values." % [names, values.size()])
	var out := []
	for i in values.size():
		var info: Dictionary = infos[i] if i < infos.size() else {"type": TYPE_NIL}
		var converted := Values.convert_to(values[i], info, null, tree.root)
		if not converted["ok"]:
			return converted
		out.append(converted["result"])
	return ok(out)


func do_send_input(p: Dictionary) -> Dictionary:
	var events: Array[InputEvent] = []
	for spec: Dictionary in p["events"]:
		var made := InputEvents.from_json(spec)
		if not made["ok"]:
			return made
		events.append(made["result"])
	for event in events:
		Input.parse_input_event(event)
		await wait(p.get("delay_between_ms", 0))
	return ok({"sent": events.size(), "paused": tree.paused})


## Hold down actions one after another.
func do_simulate_sequence(p: Dictionary) -> Dictionary:
	var started := Time.get_ticks_msec()
	for step: Dictionary in p["sequence"]:
		if not InputMap.has_action(step["action"]):
			return fail("input.action_unknown", "The project has no input action %s." % step["action"])
	for step: Dictionary in p["sequence"]:
		_press(step["action"], true)
		await wait(step.get("hold_ms", 100))
		if step.get("then_release", true):
			_press(step["action"], false)
		await wait(p.get("pace_ms", 16))
	return ok({"steps": p["sequence"].size(), "duration_ms": Time.get_ticks_msec() - started})


static func _press(action: String, pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	Input.parse_input_event(event)


func do_click_ui(p: Dictionary) -> Dictionary:
	var selector: Dictionary = p["selector"]
	var target := _control(selector)
	if target == null:
		return fail("runtime.ui_not_found", "No visible control fits the selector.", {"selector": selector})
	if target is BaseButton and target.disabled:
		return fail("runtime.ui_disabled", "%s is disabled." % target.get_path())
	var parent := target.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			parent.ensure_control_visible(target)
			await tree.process_frame
		parent = parent.get_parent()

	var at := target.get_viewport().get_screen_transform() * target.get_global_transform_with_canvas() * (target.size / 2)
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)
	for pressed: bool in [true, false]:
		await tree.process_frame
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		click.position = at
		click.global_position = at
		click.pressed = pressed
		Input.parse_input_event(click)
	var path := str(target.get_path())
	await wait(p.get("wait_after_ms", 250))
	return ok({"clicked": path, "position": at})


## The control with the path, or the first visible one with the text (and the class) of the selector.
func _control(selector: Dictionary) -> Control:
	if selector.has("path"):
		var node := find(selector["path"])
		return node as Control if node is Control and node.is_visible_in_tree() else null
	for control: Control in tree.root.find_children("*", selector.get("type", "Control"), true, false):
		if control.is_visible_in_tree() and str(control.get("text")) == str(selector.get("text")):
			return control
	return null


## Walk a node to a place. A child `NavigationAgent2D` or `NavigationAgent3D` finds the way around
## obstacles, without one the node goes straight.
func do_navigate(p: Dictionary) -> Dictionary:
	var found := node_of(p, "agent_path")
	if not found["ok"]:
		return found
	var mover: Node = found["node"]
	if not mover is Node2D and not mover is Node3D:
		return fail("node.wrong_type", "%s has no position in the world." % mover.get_path())
	var flat := mover is Node2D
	var goal := _goal(p["target"], flat)
	if not goal["ok"]:
		return goal
	var target: Variant = goal["result"]

	var agents := mover.find_children("*", "NavigationAgent2D" if flat else "NavigationAgent3D", true, false)
	if not agents.is_empty():
		agents[0].target_position = target
	var speed := float(p.get("speed", 200.0 if flat else 5.0))
	var radius := float(p.get("arrival_radius", 8.0 if flat else 0.5))
	var started := Time.get_ticks_msec()
	var start: Variant = mover.global_position
	var travelled := 0.0
	while is_instance_valid(mover) and mover.is_inside_tree():
		var here: Variant = mover.global_position
		if here.distance_to(target) <= radius:
			break
		if Time.get_ticks_msec() - started > int(p.get("timeout_ms", 10_000)):
			return fail(
				"runtime.navigate_timeout",
				"%s did not arrive in time." % mover.get_path(),
				{"position": here, "distance_left": here.distance_to(target)}
			)
		var next: Variant = target if agents.is_empty() else agents[0].get_next_path_position()
		# At high speed the last step is shorter, so that the node does not jump over the target.
		var step: Variant = ((next - here) * Engine.physics_ticks_per_second).limit_length(speed)
		if mover is CharacterBody2D or mover is CharacterBody3D:
			if not flat:
				step.y = mover.velocity.y
			mover.velocity = step
			mover.move_and_slide()
		else:
			mover.global_position = here + step / Engine.physics_ticks_per_second
		await tree.physics_frame
		if is_instance_valid(mover):
			travelled += here.distance_to(mover.global_position)
	if not is_instance_valid(mover) or not mover.is_inside_tree():
		return fail("runtime.navigate_failed", "The node left the game on the way.")
	return ok(
		{
			"arrived": true,
			"start_position": start,
			"end_position": mover.global_position,
			"distance": travelled,
			"duration_ms": Time.get_ticks_msec() - started,
		}
	)


func _goal(target: Dictionary, flat: bool) -> Dictionary:
	if target.has("node_path"):
		var other := node_of(target, "node_path")
		if not other["ok"]:
			return other
		if flat != other["node"] is Node2D or not (flat or other["node"] is Node3D):
			return fail("node.wrong_type", "%s is not in the same world as the agent." % other["node"].get_path())
		return ok(other["node"].global_position)
	return Values.convert_to(
		target.get("position"), {"name": "position", "type": TYPE_VECTOR2 if flat else TYPE_VECTOR3}
	)


func do_record_inputs(p: Dictionary) -> Dictionary:
	if p["action"] == "start":
		_recording = []
		_recording_since = Time.get_ticks_msec()
		if not tree.root.window_input.is_connected(_record):
			tree.root.window_input.connect(_record)
		return ok({"recording": true})
	if _recording_since < 0:
		return fail("runtime.recording_not_active", "Nothing is being recorded. Start with the action start.")
	tree.root.window_input.disconnect(_record)
	var duration := Time.get_ticks_msec() - _recording_since
	_recording_since = -1
	return ok({"recording": false, "event_count": _recording.size(), "duration_ms": duration})


func _record(event: InputEvent) -> void:
	_recording.append({"at": Time.get_ticks_msec() - _recording_since, "event": event.duplicate()})


func do_replay_inputs(p: Dictionary) -> Dictionary:
	if _recording_since >= 0 or _recording.is_empty():
		return fail("runtime.recording_empty", "There is no finished recording. Record one with runtime_record_inputs.")
	var speed := maxf(float(p.get("speed", 1.0)), 0.01)
	var started := Time.get_ticks_msec()
	for entry in _recording:
		var due: float = entry["at"] / speed
		if due > Time.get_ticks_msec() - started:
			await wait(due - (Time.get_ticks_msec() - started))
		Input.parse_input_event(entry["event"].duplicate())
	return ok({"event_count": _recording.size(), "duration_ms": Time.get_ticks_msec() - started})


func do_log_tail(p: Dictionary) -> Dictionary:
	var entries: Array = bridge.output.tail(int(p.get("lines", 100)), p.get("level", "info"), int(p.get("after", 0)))
	return ok({"entries": entries, "position": bridge.output.position()})


func do_screenshot(p: Dictionary) -> Dictionary:
	if DisplayServer.get_name() == "headless":
		return fail("runtime.no_picture", "A headless game draws nothing. Start it with runtime_play in the editor.")
	await RenderingServer.frame_post_draw
	return ok(Values.picture(tree.root.get_texture().get_image(), int(p.get("max_size", 1024))))


func do_set_engine_param(p: Dictionary) -> Dictionary:
	var before := {}
	for key: String in ["time_scale", "physics_ticks_per_second", "max_fps"]:
		if p.has(key):
			before[key] = Engine.get(key)
			Engine.set(key, p[key])
	if p.has("paused"):
		before["paused"] = tree.paused
		tree.paused = p["paused"]
	if p.has("vsync"):
		before["vsync"] = _VSYNC[DisplayServer.window_get_vsync_mode()]
		DisplayServer.window_set_vsync_mode(_VSYNC.find(p["vsync"]))
	if p.has("debug_collisions"):
		before["debug_collisions"] = tree.debug_collisions_hint
		tree.debug_collisions_hint = p["debug_collisions"]
		for type: String in ["CollisionShape2D", "CollisionPolygon2D", "RayCast2D", "ShapeCast2D"]:
			for node: Node2D in tree.root.find_children("*", type, true, false):
				node.queue_redraw()
	return ok({"before": before})
