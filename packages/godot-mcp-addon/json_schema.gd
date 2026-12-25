@tool
extends RefCounted

## Checks values against the part of JSON Schema that the method registry uses: type, properties,
## required, additionalProperties, items, minItems, maxItems, enum, minLength, minimum and maximum.

const _TYPES := {
	"object": [TYPE_DICTIONARY],
	"array": [TYPE_ARRAY],
	"string": [TYPE_STRING],
	"boolean": [TYPE_BOOL],
	"number": [TYPE_INT, TYPE_FLOAT],
	"integer": [TYPE_INT, TYPE_FLOAT],
}

## The problems found, in words. Empty when the value is fine.
static func validate(value: Variant, schema: Dictionary, path: String = "params") -> PackedStringArray:
	if schema.has("type") and not _has_type(value, schema["type"]):
		return ["%s must be of type %s" % [path, schema["type"]]]
	if schema.has("enum") and not value in schema["enum"]:
		return ["%s must be one of: %s" % [path, ", ".join(schema["enum"].map(str))]]

	match typeof(value):
		TYPE_STRING:
			if value.length() < int(schema.get("minLength", 0)):
				return ["%s must not be empty" % path]
		TYPE_INT, TYPE_FLOAT:
			if schema.has("minimum") and value < schema["minimum"]:
				return ["%s must be at least %s" % [path, schema["minimum"]]]
			if schema.has("maximum") and value > schema["maximum"]:
				return ["%s must be at most %s" % [path, schema["maximum"]]]
		TYPE_DICTIONARY:
			return _check_object(value, schema, path)
		TYPE_ARRAY:
			return _check_array(value, schema, path)
	return []


static func _has_type(value: Variant, type: String) -> bool:
	if not typeof(value) in _TYPES[type]:
		return false
	return type != "integer" or value == roundf(value)


static func _check_array(value: Array, schema: Dictionary, path: String) -> PackedStringArray:
	if value.size() < int(schema.get("minItems", 0)):
		return ["%s must have at least %d items" % [path, schema["minItems"]]]
	if schema.has("maxItems") and value.size() > schema["maxItems"]:
		return ["%s must have at most %d items" % [path, schema["maxItems"]]]
	var problems := PackedStringArray()
	if schema.has("items"):
		for i in value.size():
			problems.append_array(validate(value[i], schema["items"], "%s[%d]" % [path, i]))
	return problems


static func _check_object(value: Dictionary, schema: Dictionary, path: String) -> PackedStringArray:
	var problems := PackedStringArray()
	var properties: Dictionary = schema.get("properties", {})
	for key: String in schema.get("required", []):
		if not value.has(key):
			problems.append("%s.%s is missing" % [path, key])
	for key: String in value:
		if properties.has(key):
			problems.append_array(validate(value[key], properties[key], "%s.%s" % [path, key]))
		elif not schema.get("additionalProperties", true):
			problems.append("%s.%s is not a known parameter" % [path, key])
	return problems
