extends "command.gd"

## Checking the running game for tests.

const Expressions := preload("../services/expressions.gd")


func do_check(p: Dictionary) -> Dictionary:
	var results := []
	for check: Dictionary in p["checks"]:
		results.append(_one(check))
	return ok({"passed": results.all(func(r: Dictionary) -> bool: return r["holds"]), "checks": results})


func _one(check: Dictionary) -> Dictionary:
	var out := {"path": check.get("path", "."), "expression": check["expression"], "holds": false}
	var node := find(str(out["path"]))
	if node == null:
		out["error"] = "The running game has no node %s." % out["path"]
		return out
	var answer := Expressions.evaluate(node, check["expression"])
	if not answer["ok"]:
		out["error"] = answer["error"]["data"]["hint"]
		return out
	var value: Variant = answer["result"]["value"]
	out["value"] = value
	if check.has("is_true"):
		out["holds"] = value is bool and value == check["is_true"]
	elif check.has("near"):
		out["holds"] = _same(value, check["near"], float(check.get("tolerance", 0.001)))
	else:
		out["holds"] = _same(value, check["equals"], 0.0)
	return out


## Whether a value as JSON is the expected one. Numbers may differ by `tolerance`, and a list can stand for
## the parts of a vector or a color.
static func _same(value: Variant, expected: Variant, tolerance: float) -> bool:
	if typeof(value) in [TYPE_INT, TYPE_FLOAT] and typeof(expected) in [TYPE_INT, TYPE_FLOAT]:
		return absf(value - expected) <= tolerance or is_equal_approx(value, expected)
	if value is Dictionary and expected is Array:
		value = value.values()
	if value is Array and expected is Array:
		return value.size() == expected.size() and range(value.size()).all(
			func(i: int) -> bool: return _same(value[i], expected[i], tolerance)
		)
	if value is Dictionary and expected is Dictionary:
		return value.size() == expected.size() and value.keys().all(
			func(key: Variant) -> bool: return expected.has(key) and _same(value[key], expected[key], tolerance)
		)
	return typeof(value) == typeof(expected) and value == expected


func do_wait(p: Dictionary) -> Dictionary:
	await wait(p["ms"])
	return ok({})


func do_wait_until(p: Dictionary) -> Dictionary:
	var started := Time.get_ticks_msec()
	while true:
		var node := find(str(p["path"]))
		var answer := {}
		if node != null:
			answer = Expressions.evaluate(node, p["expression"])
			if answer["ok"] and answer["result"]["value"] is bool and answer["result"]["value"]:
				return ok({"waited_ms": Time.get_ticks_msec() - started})
		if Time.get_ticks_msec() - started >= int(p["timeout_ms"]):
			var why := "%s was not true within %d ms." % [p["expression"], p["timeout_ms"]]
			if node == null:
				why = "The node %s did not appear." % p["path"]
			elif not answer["ok"]:
				why = answer["error"]["data"]["hint"]
			return fail("testing.wait_timeout", why)
		await tree.process_frame
	return ok({})
