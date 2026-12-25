@tool
extends RefCounted

## The tracks and keys of an Animation, as JSON and back.

const Errors := preload("../errors.gd")
const Files := preload("files.gd")
const Nodes := preload("nodes.gd")
const Values := preload("values.gd")

const TYPES := {
	"value": Animation.TYPE_VALUE,
	"method": Animation.TYPE_METHOD,
	"bezier": Animation.TYPE_BEZIER,
	"audio": Animation.TYPE_AUDIO,
	"animation": Animation.TYPE_ANIMATION,
	"position_3d": Animation.TYPE_POSITION_3D,
	"rotation_3d": Animation.TYPE_ROTATION_3D,
	"scale_3d": Animation.TYPE_SCALE_3D,
	"blend_shape": Animation.TYPE_BLEND_SHAPE,
}

const _INTERPOLATIONS := ["nearest", "linear", "cubic", "linear_angle", "cubic_angle"]
const _UPDATES := ["continuous", "discrete", "capture"]


## Add the track `spec` describes, with its keys. Returns `{"ok", "track", "last_time"}`.
static func add_track(animation: Animation, spec: Dictionary, root: Node, tracks_from: Node) -> Dictionary:
	if tracks_from == null:
		return Errors.fail("animation.no_root_node", "The root_node of the player does not point at a node.")
	var type: String = spec.get("type", "value")
	var target := str(spec.get("target", ""))
	var node_path := target.get_slice(":", 0)
	var property := target.substr(node_path.length() + 1)
	var node := Nodes.find(root, node_path)
	if node == null:
		return Errors.fail("scene.node_path_not_found", "There is no node %s." % node_path, {"path": node_path})
	var problem := _check_target(type, node, property)
	if not problem.is_empty():
		return problem

	var path := str(tracks_from.get_path_to(node)) + ("" if property.is_empty() else ":" + property)
	if animation.find_track(NodePath(path), TYPES[type]) >= 0:
		var hint := "The animation has this track. Use animation_set_keyframes."
		return Errors.fail("animation.track_exists", hint, {"target": target})
	var index := animation.add_track(TYPES[type])
	animation.track_set_path(index, NodePath(path))
	if spec.has("interpolation"):
		var interpolation := _INTERPOLATIONS.find(spec["interpolation"]) as Animation.InterpolationType
		animation.track_set_interpolation_type(index, interpolation)
	if type == "value":
		var sample: Variant = node.get_indexed(NodePath(property))
		var discrete := [TYPE_BOOL, TYPE_STRING, TYPE_STRING_NAME, TYPE_OBJECT, TYPE_NODE_PATH, TYPE_NIL]
		var steps := typeof(sample) in discrete
		var update: String = spec.get("update", "discrete" if steps else "continuous")
		animation.value_track_set_update_mode(index, _UPDATES.find(update) as Animation.UpdateMode)
	var inserted := insert(animation, index, spec.get("keys", []), root, tracks_from)
	if not inserted["ok"]:
		return inserted
	inserted["track"] = index
	return inserted


static func _check_target(type: String, node: Node, property: String) -> Dictionary:
	match type:
		"value", "bezier":
			if property.is_empty():
				return Errors.fail("value.invalid", "Name a property after the node, as in Sprite2D:modulate.")
			var first := property.get_slice(":", 0)
			if Values.property_info(node, first).is_empty():
				return Errors.fail("node.property_unknown", "%s has no property %s." % [node.get_class(), first])
			if property.contains(":") and node.get_indexed(NodePath(property)) == null:
				return Errors.fail("node.property_unknown", "%s has no value %s." % [node.get_class(), property])
			if type == "bezier" and not typeof(node.get_indexed(NodePath(property))) in [TYPE_INT, TYPE_FLOAT]:
				return Errors.fail("value.invalid", "A bezier track animates one number, such as position:x.")
		"audio":
			if not (node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D):
				return Errors.fail("node.wrong_type", "An audio track needs an AudioStreamPlayer, not a %s." % node.get_class())
		"animation":
			if not node is AnimationPlayer:
				return Errors.fail("node.wrong_type", "An animation track needs an AnimationPlayer, not a %s." % node.get_class())
		"position_3d", "rotation_3d", "scale_3d":
			if not node is Node3D:
				return Errors.fail("node.wrong_type", "%s tracks need a Node3D, not a %s." % [type, node.get_class()])
			if node is Skeleton3D and not property.is_empty() and node.find_bone(property) < 0:
				return Errors.fail("value.invalid", "The skeleton has no bone %s." % property)
			if not node is Skeleton3D and not property.is_empty():
				return Errors.fail("value.invalid", "A %s track takes a node without a property." % type)
	if type in ["method", "audio", "animation"] and not property.is_empty():
		return Errors.fail("value.invalid", "A %s track takes a node without a property." % type)
	return {}


static func insert(animation: Animation, track: int, keys: Array, root: Node, tracks_from: Node) -> Dictionary:
	var path := animation.track_get_path(track)
	var node: Node = null
	if tracks_from != null:
		node = tracks_from.get_node_or_null(NodePath(str(path.get_concatenated_names())))
	if node == null:
		return Errors.fail("animation.target_missing", "The target %s of the track does not exist." % path)
	var type := animation.track_get_type(track)
	var property := str(path.get_concatenated_subnames())
	var last := 0.0
	for key: Dictionary in keys:
		var time := float(key["time"])
		var value := _value(type, key["value"], node, property, root)
		if not value["ok"]:
			return value
		var v: Variant = value["result"]
		var transition := float(key.get("transition", 1.0))
		match type:
			Animation.TYPE_BEZIER:
				animation.bezier_track_insert_key(track, time, v)
			Animation.TYPE_AUDIO:
				animation.audio_track_insert_key(track, time, v[0], v[1], v[2])
			Animation.TYPE_ANIMATION:
				animation.animation_track_insert_key(track, time, v)
			_:
				animation.track_insert_key(track, time, v, transition)
		last = maxf(last, time)
	return {"ok": true, "last_time": last}


## The JSON value of a key as what this kind of track stores.
static func _value(type: int, raw: Variant, node: Node, property: String, root: Node) -> Dictionary:
	match type:
		Animation.TYPE_VALUE:
			return Values.for_property(node, property, raw)
		Animation.TYPE_BEZIER, Animation.TYPE_BLEND_SHAPE:
			return Values.convert_to(raw, {"name": "value", "type": TYPE_FLOAT})
		Animation.TYPE_METHOD:
			return _call(raw, node, root)
		Animation.TYPE_AUDIO:
			return _sound(raw)
		Animation.TYPE_ANIMATION:
			if raw is String and (raw == "[stop]" or node.has_animation(raw)):
				return {"ok": true, "result": StringName(raw)}
			return Errors.fail("animation.not_found", "%s has no animation %s." % [node.name, raw])
		Animation.TYPE_ROTATION_3D:
			if raw is Dictionary and raw.has("w"):
				return Values.convert_to(raw, {"name": "value", "type": TYPE_QUATERNION})
			var degrees := Values.convert_to(raw, {"name": "value", "type": TYPE_VECTOR3})
			if degrees["ok"]:
				var d: Vector3 = degrees["result"]
				degrees["result"] = Quaternion.from_euler(Vector3(deg_to_rad(d.x), deg_to_rad(d.y), deg_to_rad(d.z)))
			return degrees
		_:
			return Values.convert_to(raw, {"name": "value", "type": TYPE_VECTOR3})


static func _call(raw: Variant, node: Node, root: Node) -> Dictionary:
	if not raw is Dictionary or not raw.has("method"):
		return Errors.fail("value.invalid", "A key of a method track is {\"method\": \"name\", \"args\": []}.")
	var method := str(raw["method"])
	var given: Array = raw.get("args", [])
	for info in node.get_method_list():
		if info["name"] != method:
			continue
		var infos: Array = info["args"]
		var vararg: bool = info["flags"] & METHOD_FLAG_VARARG
		if given.size() < infos.size() - info["default_args"].size() or (given.size() > infos.size() and not vararg):
			return Errors.fail("value.invalid", "%s takes %d values, not %d." % [method, infos.size(), given.size()])
		var args := []
		for i in given.size():
			var converted := Values.convert_to(given[i], infos[i] if i < infos.size() else {"type": TYPE_NIL}, null, root)
			if not converted["ok"]:
				return converted
			args.append(converted["result"])
		return {"ok": true, "result": {"method": StringName(method), "args": args}}
	# A script that is not a tool script does not list its methods in the editor.
	var script: Script = node.get_script()
	while script != null:
		if script.get_script_method_list().any(func(m: Dictionary) -> bool: return m["name"] == method):
			return {"ok": true, "result": {"method": StringName(method), "args": Values.untyped(given)}}
		script = script.get_base_script()
	return Errors.fail("node.method_unknown", "%s has no method %s." % [node.name, method])


static func _sound(raw: Variant) -> Dictionary:
	var spec: Dictionary = raw if raw is Dictionary else {"stream": raw}
	var file := Files.resolve(str(spec.get("stream", "")))
	if not file["ok"]:
		return file
	var stream: AudioStream = load(file["path"]) as AudioStream if ResourceLoader.exists(file["path"]) else null
	if stream == null:
		return Errors.fail("value.invalid", "%s is not an audio file that loads." % file["path"])
	return {"ok": true, "result": [stream, float(spec.get("start_offset", 0)), float(spec.get("end_offset", 0))]}


## The target of a track as a path in the scene, or the stored path when it leads nowhere.
static func target_of(animation: Animation, track: int, root: Node, tracks_from: Node) -> String:
	var path := animation.track_get_path(track)
	var node: Node = null
	if tracks_from != null:
		node = tracks_from.get_node_or_null(NodePath(str(path.get_concatenated_names())))
	if node == null:
		return str(path)
	var property := str(path.get_concatenated_subnames())
	return Nodes.path_of(root, node) + ("" if property.is_empty() else ":" + property)


static func describe(animation: Animation, track: int, root: Node, tracks_from: Node) -> Dictionary:
	var type := animation.track_get_type(track)
	var out := {
		"index": track,
		"type": TYPES.find_key(type),
		"target": target_of(animation, track, root, tracks_from),
		"interpolation": _INTERPOLATIONS[animation.track_get_interpolation_type(track)],
	}
	if type == Animation.TYPE_VALUE:
		out["update"] = _UPDATES[animation.value_track_get_update_mode(track)]
	if not animation.track_is_enabled(track):
		out["enabled"] = false
	var keys := []
	for i in animation.track_get_key_count(track):
		var key := {"time": animation.track_get_key_time(track, i)}
		match type:
			Animation.TYPE_BEZIER:
				key["value"] = animation.bezier_track_get_key_value(track, i)
			Animation.TYPE_AUDIO:
				var stream := animation.audio_track_get_key_stream(track, i)
				key["value"] = {
					"stream": stream.resource_path if stream != null else "",
					"start_offset": animation.audio_track_get_key_start_offset(track, i),
					"end_offset": animation.audio_track_get_key_end_offset(track, i),
				}
			Animation.TYPE_ANIMATION:
				key["value"] = animation.animation_track_get_key_animation(track, i)
			_:
				key["value"] = Values.to_json(animation.track_get_key_value(track, i))
				key["transition"] = animation.track_get_key_transition(track, i)
		keys.append(key)
	out["keys"] = keys
	return out
