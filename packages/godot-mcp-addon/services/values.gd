@tool
extends RefCounted

## Godot values as JSON, and back.
##
## Vectors, colors and the like become objects with their parts (`{"x": 1, "y": 2}`). A saved resource
## becomes `{"resource": "res://..."}`, one that lives inside a scene
## `{"class": "BoxShape3D", "properties": {...}}`. The same shapes are accepted when a value is written,
## and so are lists (`[1, 2]`), color names and enum names.

const _FIELDS := {
	TYPE_VECTOR2: ["x", "y"],
	TYPE_VECTOR2I: ["x", "y"],
	TYPE_VECTOR3: ["x", "y", "z"],
	TYPE_VECTOR3I: ["x", "y", "z"],
	TYPE_VECTOR4: ["x", "y", "z", "w"],
	TYPE_VECTOR4I: ["x", "y", "z", "w"],
	TYPE_QUATERNION: ["x", "y", "z", "w"],
	TYPE_COLOR: ["r", "g", "b", "a"],
	TYPE_RECT2: ["position", "size"],
	TYPE_RECT2I: ["position", "size"],
	TYPE_AABB: ["position", "size"],
	TYPE_PLANE: ["normal", "d"],
	TYPE_BASIS: ["x", "y", "z"],
	TYPE_TRANSFORM2D: ["x", "y", "origin"],
	TYPE_TRANSFORM3D: ["basis", "origin"],
	TYPE_PROJECTION: ["x", "y", "z", "w"],
}

const _NUMBERS := [TYPE_INT, TYPE_FLOAT]
const _IN_WORDS := {
	TYPE_BOOL: "true or false",
	TYPE_INT: "a whole number",
	TYPE_FLOAT: "a number",
	TYPE_STRING: "a text",
	TYPE_STRING_NAME: "a text",
	TYPE_NODE_PATH: "a node path",
	TYPE_ARRAY: "a list",
	TYPE_DICTIONARY: "an object",
	TYPE_VECTOR2: "a Vector2",
	TYPE_VECTOR3: "a Vector3",
	TYPE_COLOR: "a color, such as #ff8800",
}

const _MAX_DEPTH := 6


static func to_json(value: Variant, depth: int = 0) -> Variant:
	var type := typeof(value)
	if _FIELDS.has(type):
		var parts := {}
		for field: String in _FIELDS[type]:
			parts[field] = to_json(value[field], depth)
		return parts
	match type:
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return value
		TYPE_FLOAT:
			return null if is_nan(value) else value
		TYPE_PACKED_BYTE_ARRAY:
			return {"base64": Marshalls.raw_to_base64(value)}
		TYPE_DICTIONARY:
			var out := {}
			for key: Variant in value:
				out[str(key)] = to_json(value[key], depth)
			return out
		TYPE_OBJECT:
			return _object_to_json(value, depth)
	if type >= TYPE_ARRAY:
		var items := []
		for item: Variant in value:
			items.append(to_json(item, depth))
		return items
	return str(value)


static func _object_to_json(object: Object, depth: int) -> Variant:
	if not is_instance_valid(object):
		return null
	if object is Node:
		return {"node": str(object.get_path()) if object.is_inside_tree() else str(object.name)}
	if not object is Resource:
		return {"class": object.get_class()}
	if not object.resource_path.is_empty() and not object.resource_path.contains("::"):
		return {"resource": object.resource_path}
	var out := {"class": object.get_class()}
	if depth < _MAX_DEPTH:
		out["properties"] = changed_properties(object, depth + 1)
	return out


## The value a property has before anybody sets it.
static func default_of(object: Object, name: String) -> Variant:
	var script: Script = object.get_script()
	if script != null:
		var value: Variant = script.get_property_default_value(name)
		if value != null:
			return value
	return ClassDB.class_get_property_default_value(object.get_class(), name)


## The stored properties of `object` that differ from their default.
static func changed_properties(object: Object, depth: int = 0) -> Dictionary:
	var out := {}
	for info in object.get_property_list():
		if not info["usage"] & PROPERTY_USAGE_STORAGE or info["name"] in ["resource_path", "resource_local_to_scene"]:
			continue
		var value: Variant = object.get(info["name"])
		var default: Variant = default_of(object, info["name"])
		if typeof(value) != typeof(default) or value != default:
			out[info["name"]] = to_json(value, depth)
	return out


## An image as part of an answer. The MCP server turns `image_base64` into a picture the client can see.
static func picture(image: Image, max_size: int = 1024) -> Dictionary:
	if image.is_compressed():
		image.decompress()
	var longest := maxi(image.get_width(), image.get_height())
	if longest > max_size:
		var size := Vector2i(Vector2(image.get_size()) * max_size / longest).max(Vector2i.ONE)
		image.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS)
	return {
		"image_base64": Marshalls.raw_to_base64(image.save_png_to_buffer()),
		"mime": "image/png",
		"width": image.get_width(),
		"height": image.get_height(),
	}


## Set several properties from JSON. Nothing is set when one of them doesn't fit.
## Returns `{"ok": true, "result": {name: {"before", "after"}}}`.
static func set_properties(object: Object, values: Dictionary) -> Dictionary:
	var converted := {}
	for name: String in values:
		var value := for_property(object, name, values[name])
		if not value["ok"]:
			return value
		converted[name] = value["result"]
	var changes := {}
	for name: String in converted:
		var before: Variant = object.get_indexed(NodePath(name))
		object.set_indexed(NodePath(name), converted[name])
		changes[name] = {"before": to_json(before), "after": to_json(object.get_indexed(NodePath(name)))}
	return {"ok": true, "result": changes}


## The JSON `value` as the type that the property `name` of `object` has. `name` can go into a value,
## as in `position:x`.
static func for_property(object: Object, name: String, value: Variant) -> Dictionary:
	var info := property_info(object, name)
	if info.is_empty():
		var current: Variant = object.get_indexed(NodePath(name)) if name.contains(":") else null
		if current == null:
			return _fail("%s has no property %s." % [object.get_class(), name], {"property": name})
		info = {"name": name, "type": typeof(current)}
	return convert_to(value, info, object.get_indexed(NodePath(name)), object)


static func property_info(object: Object, name: String) -> Dictionary:
	for info in object.get_property_list():
		if info["name"] == name and not info["usage"] & (PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP):
			return info
	return {}


## The JSON `value` as the type in `info`, which has the form of an entry of `get_property_list()`.
## `current` is the value that will be replaced: it tells what a typed array holds.
static func convert_to(value: Variant, info: Dictionary, current: Variant = null, object: Object = null) -> Dictionary:
	var type: int = info.get("type", TYPE_NIL)
	var hint: int = info.get("hint", PROPERTY_HINT_NONE)
	if type == TYPE_NIL:
		return _ok(untyped(value))
	if typeof(value) == type and not type in [TYPE_ARRAY, TYPE_DICTIONARY]:
		return _ok(value)
	if _FIELDS.has(type):
		return _compound(value, type, info)

	match type:
		TYPE_BOOL:
			pass
		TYPE_INT:
			if typeof(value) in _NUMBERS and value == roundf(value):
				return _ok(int(value))
			if value is String and hint == PROPERTY_HINT_ENUM:
				return _enum_value(value, info)
		TYPE_FLOAT:
			if typeof(value) in _NUMBERS:
				return _ok(float(value))
		TYPE_STRING:
			if value is StringName or value is NodePath:
				return _ok(str(value))
		TYPE_STRING_NAME:
			if value is String:
				return _ok(StringName(value))
		TYPE_NODE_PATH:
			if value is String:
				return _ok(NodePath(value))
		TYPE_OBJECT:
			return _to_object(value, info, object)
		TYPE_DICTIONARY:
			if value is Dictionary:
				var out: Dictionary = current.duplicate() if current is Dictionary else {}
				out.clear()
				for key: Variant in value:
					out[key] = untyped(value[key])
				return _ok(out)
		TYPE_PACKED_BYTE_ARRAY:
			if value is Dictionary and value.has("base64"):
				return _ok(Marshalls.base64_to_raw(value["base64"]))
	if type >= TYPE_ARRAY and value is Array:
		return _to_array(value, type, info, current, object)
	return _mismatch(value, info)


static func _compound(value: Variant, type: int, info: Dictionary) -> Dictionary:
	if type == TYPE_COLOR and value is String:
		var color := Color.from_string(value, Color(-1, 0, 0))
		return _mismatch(value, info) if color.r < 0 else _ok(color)
	if type in [TYPE_TRANSFORM2D, TYPE_TRANSFORM3D] and value is Dictionary and not value.has("origin"):
		return transform_2d(value) if type == TYPE_TRANSFORM2D else transform_3d(value)

	var fields: Array = _FIELDS[type]
	var result: Variant = type_convert(null, type)
	if value is Array and type in [TYPE_RECT2, TYPE_RECT2I] and value.size() == 4:
		value = {"position": value.slice(0, 2), "size": value.slice(2)}
	if value is Array:
		if value.size() != fields.size() and not (type == TYPE_COLOR and value.size() == 3):
			return _mismatch(value, info)
		var named := {}
		for i: int in value.size():
			named[fields[i]] = value[i]
		value = named
	if not value is Dictionary:
		return _mismatch(value, info)
	for field: String in fields:
		if not value.has(field):
			if type == TYPE_COLOR and field == "a":
				result.a = 1.0
				continue
			return _mismatch(value, info)
		var part := convert_to(value[field], {"name": "%s.%s" % [info.get("name", "value"), field], "type": typeof(result[field])})
		if not part["ok"]:
			return part
		result[field] = part["result"]
	return _ok(result)


## `{"position", "rotation_degrees", "scale"}`, all optional, as a transform.
static func transform_2d(parts: Dictionary) -> Dictionary:
	var position := convert_to(parts.get("position", [0, 0]), {"name": "position", "type": TYPE_VECTOR2})
	var scale := convert_to(parts.get("scale", [1, 1]), {"name": "scale", "type": TYPE_VECTOR2})
	var rotation: Variant = parts.get("rotation_degrees", 0)
	for part: Dictionary in [position, scale]:
		if not part["ok"]:
			return part
	if not typeof(rotation) in _NUMBERS:
		return _mismatch(rotation, {"name": "rotation_degrees", "type": TYPE_FLOAT})
	return _ok(Transform2D(deg_to_rad(rotation), scale["result"], 0.0, position["result"]))


static func transform_3d(parts: Dictionary) -> Dictionary:
	var vectors := []
	for part: Array in [["position", [0, 0, 0]], ["rotation_degrees", [0, 0, 0]], ["scale", [1, 1, 1]]]:
		var vector := convert_to(parts.get(part[0], part[1]), {"name": part[0], "type": TYPE_VECTOR3})
		if not vector["ok"]:
			return vector
		vectors.append(vector["result"])
	var degrees: Vector3 = vectors[1]
	var turn := Vector3(deg_to_rad(degrees.x), deg_to_rad(degrees.y), deg_to_rad(degrees.z))
	return _ok(Transform3D(Basis.from_euler(turn).scaled_local(vectors[2]), vectors[0]))


static func _to_array(value: Array, type: int, info: Dictionary, current: Variant, object: Object) -> Dictionary:
	var item := {"name": "%s item" % info.get("name", "value"), "type": TYPE_NIL}
	var out: Variant = type_convert([], type)
	if type == TYPE_ARRAY:
		if current is Array and current.is_typed():
			out = Array([], current.get_typed_builtin(), current.get_typed_class_name(), current.get_typed_script())
			item["type"] = current.get_typed_builtin()
			item["class_name"] = current.get_typed_class_name()
	else:
		item["type"] = {
			TYPE_PACKED_BYTE_ARRAY: TYPE_INT,
			TYPE_PACKED_INT32_ARRAY: TYPE_INT,
			TYPE_PACKED_INT64_ARRAY: TYPE_INT,
			TYPE_PACKED_FLOAT32_ARRAY: TYPE_FLOAT,
			TYPE_PACKED_FLOAT64_ARRAY: TYPE_FLOAT,
			TYPE_PACKED_STRING_ARRAY: TYPE_STRING,
			TYPE_PACKED_VECTOR2_ARRAY: TYPE_VECTOR2,
			TYPE_PACKED_VECTOR3_ARRAY: TYPE_VECTOR3,
			TYPE_PACKED_VECTOR4_ARRAY: TYPE_VECTOR4,
			TYPE_PACKED_COLOR_ARRAY: TYPE_COLOR,
		}[type]
	for entry: Variant in value:
		var converted := convert_to(entry, item, null, object)
		if not converted["ok"]:
			return converted
		out.append(converted["result"])
	return _ok(out)


static func _to_object(value: Variant, info: Dictionary, object: Object) -> Dictionary:
	if value == null:
		return _ok(null)
	var wanted: String = info.get("class_name", "")
	if wanted.is_empty():
		wanted = info.get("hint_string", "")
	if value is String and info.get("hint", 0) == PROPERTY_HINT_NODE_TYPE and object is Node:
		var node: Node = object.get_node_or_null(NodePath(value))
		return _ok(node) if node != null else _fail("There is no node %s." % value, {"path": value})

	var resource: Resource
	if value is String or (value is Dictionary and value.has("resource")):
		var path := str(value) if value is String else str(value["resource"])
		if not path.begins_with("res://") or not ResourceLoader.exists(path):
			return _fail("There is no resource %s." % path, {"path": path})
		resource = load(path)
	elif value is Dictionary and value.has("class"):
		var made := new_resource(str(value["class"]), value.get("properties", {}))
		if not made["ok"]:
			return made
		resource = made["result"]
	if resource == null:
		return _mismatch(value, info)
	for type_name in wanted.split(",", false):
		if resource.is_class(type_name) or _script_extends(resource.get_script(), type_name):
			return _ok(resource)
	if wanted.is_empty():
		return _ok(resource)
	return _fail("%s takes a resource of the type %s, not %s." % [info.get("name", "This"), wanted, resource.get_class()])


## A new resource of a built-in class, with its properties set from JSON.
static func new_resource(type_name: String, properties: Dictionary = {}) -> Dictionary:
	if not ClassDB.is_parent_class(type_name, "Resource") or not ClassDB.can_instantiate(type_name):
		return _fail("%s is not a resource class that can be created." % type_name, {"class": type_name})
	var resource: Resource = ClassDB.instantiate(type_name)
	var changed := set_properties(resource, properties)
	return _ok(resource) if changed["ok"] else changed


static func _script_extends(script: Script, type_name: String) -> bool:
	while script != null:
		if script.get_global_name() == type_name:
			return true
		script = script.get_base_script()
	return false


## A value from JSON that has no type to follow. Whole numbers become integers, because JSON does not
## tell them apart, and `{"type": "Vector2", "value": {...}}` gives any other type.
static func untyped(value: Variant) -> Variant:
	if value is float and value == roundf(value):
		return int(value)
	if value is Array:
		return value.map(untyped)
	if not value is Dictionary:
		return value
	if value.size() == 2 and value.has("type") and value.has("value"):
		for type in range(1, TYPE_MAX):
			if type != TYPE_OBJECT and type_string(type) == value["type"]:
				var converted := convert_to(value["value"], {"name": "value", "type": type})
				if converted["ok"]:
					return converted["result"]
	var out := {}
	for key: Variant in value:
		out[key] = untyped(value[key])
	return out


static func _enum_value(name: String, info: Dictionary) -> Dictionary:
	var next := 0
	for entry: String in str(info["hint_string"]).split(","):
		var parts := entry.split(":")
		if parts.size() > 1:
			next = int(parts[1])
		if parts[0].to_snake_case() == name.to_snake_case():
			return _ok(next)
		next += 1
	return _fail("%s takes one of: %s." % [info["name"], info["hint_string"]], {"value": name})


static func _ok(value: Variant) -> Dictionary:
	return {"ok": true, "result": value}


static func _mismatch(value: Variant, info: Dictionary) -> Dictionary:
	var type: int = info["type"]
	var expected: String = _IN_WORDS.get(type, "a value of the type " + type_string(type))
	if _FIELDS.has(type):
		expected += ", as an object with %s" % ", ".join(_FIELDS[type])
	return _fail("%s takes %s." % [info.get("name", "This"), expected], {"value": value})


static func _fail(hint: String, context: Dictionary = {}) -> Dictionary:
	return preload("../errors.gd").fail("value.invalid", hint, context)
