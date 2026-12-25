@tool
extends RefCounted

## Failure answers. Clients tell them apart by the symbol, such as `scene.path_not_found`.

const APPLICATION_ERROR := -32000


## What a handler returns when it can't do its work. `hint` says what went wrong and what to do about
## it, in words the user understands.
static func fail(symbol: String, hint: String, context: Dictionary = {}) -> Dictionary:
	return {"ok": false, "error": rpc_error(APPLICATION_ERROR, symbol, symbol, hint, context)}


## The error of a JSON-RPC answer.
static func rpc_error(
	code: int, message: String, symbol: String, hint: String, context: Dictionary = {}
) -> Dictionary:
	var data := {"app_code": symbol, "hint": hint}
	if not context.is_empty():
		data["context"] = context
	return {"code": code, "message": message, "data": data}
