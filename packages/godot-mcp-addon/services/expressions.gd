@tool
extends RefCounted

## Evaluates an expression on a node, such as `position.x + width / 2`. Godot lets an expression use the
## node, its methods and built-in functions, but no classes and no singletons such as `OS`.

const Errors := preload("../errors.gd")
const Values := preload("values.gd")


## `inputs` are names the expression can use, with their values.
static func evaluate(node: Node, text: String, inputs: Dictionary = {}) -> Dictionary:
	var expression := Expression.new()
	if expression.parse(text, PackedStringArray(inputs.keys())) != OK:
		return Errors.fail("expression.parse_error", expression.get_error_text(), {"expression": text})
	var value: Variant = expression.execute(Values.untyped(inputs.values()), node, false)
	if expression.has_execute_failed():
		return Errors.fail("expression.execute_error", expression.get_error_text(), {"expression": text})
	return {"ok": true, "result": {"value": Values.to_json(value), "type": type_string(typeof(value))}}
