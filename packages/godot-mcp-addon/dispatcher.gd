@tool
extends RefCounted

## Checks JSON-RPC requests against the method registry and runs their handlers. The editor server and
## the headless driver both use it, so a method answers the same way in both.

signal answered(method: String, latency_ms: int, error: String)

const Catalog := preload("services/catalog.gd")
const Errors := preload("errors.gd")
const GodotLog := preload("services/godot_log.gd")
const Logging := preload("logging.gd")
const Schema := preload("json_schema.gd")
const Values := preload("services/values.gd")
const Workspace := preload("services/workspace.gd")

const ADDON_VERSION := "0.2.0"


## A request that is being answered. Handlers that take long look at `cancelled` now and then.
class Call:
	extends RefCounted
	var cancelled := false


var workspace: Workspace
var logger: Logging
## What Godot printed.
var output: GodotLog
var listen_address := ""

var _catalog := Catalog.new()
var _handlers := {}
var _tasks := {}
var _running := {}
var _started_ms := Time.get_ticks_msec()


func _init(p_workspace: Workspace, p_logger: Logging, p_output: GodotLog) -> void:
	workspace = p_workspace
	logger = p_logger
	output = p_output
	add("ping", _ping)
	add("server.info", func(_p: Dictionary) -> Dictionary: return {"ok": true, "result": server_info()})
	add("log.tail", _log_tail)


## Register `handler(params) -> Dictionary`, which answers with `{"ok": true, "result": ...}` or with
## `Errors.fail(...)`.
func add(method: String, handler: Callable) -> void:
	if not _catalog.methods.has(method):
		push_error("Terravolt MCP: %s is not in the catalog." % method)
	_handlers[method] = handler


## The same for a handler that waits for something: `handler(params, call) -> Dictionary`. Other requests
## run in between, so it opens and changes the scene only after its last `await`.
func add_task(method: String, handler: Callable) -> void:
	add(method, handler)
	_tasks[method] = true


## The methods of the catalog that nobody handles.
func missing() -> Array:
	return _catalog.methods.keys().filter(func(method: String) -> bool: return not _handlers.has(method))


## What a client learns about this server when it connects.
func server_info() -> Dictionary:
	return {
		"addon_version": ADDON_VERSION,
		"godot_version": Engine.get_version_info()["string"],
		"mode": "editor" if workspace.is_editor() else "headless",
		"project_path": ProjectSettings.globalize_path("res://"),
		"listen_address": listen_address,
		"uptime_sec": (Time.get_ticks_msec() - _started_ms) / 1000.0,
		"log_path": ProjectSettings.globalize_path(Logging.FILE_PATH),
		"catalog_sha256": _catalog.sha256,
	}


## Answer one JSON-RPC message of a client. The result is empty when no answer is due.
func handle(client_id: int, text: String) -> String:
	var json := JSON.new()
	if json.parse(text) != OK:
		return _reply(null, _protocol_error(-32700, "Parse error", "The message is not valid JSON."))
	if not json.data is Dictionary:
		return _reply(null, _protocol_error(-32600, "Invalid Request", "Send one JSON-RPC request at a time."))

	var request: Dictionary = json.data
	var id: Variant = request.get("id")
	var method: Variant = request.get("method")
	var params: Variant = request.get("params", {})
	if request.get("jsonrpc") != "2.0" or not method is String or not params is Dictionary:
		var hint := "A request has `jsonrpc: \"2.0\"`, a `method` and an object as `params`."
		return _reply(id, _protocol_error(-32600, "Invalid Request", hint))
	if method == "dispatch.cancel":
		_cancel(client_id, params.get("target_id"))
		return ""
	if id == null:
		return ""
	return await _answer(client_id, id, method, params)


func _answer(client_id: int, id: Variant, method: String, params: Dictionary) -> String:
	var started := Time.get_ticks_msec()
	var call := Call.new()
	var key := "%d:%s" % [client_id, id]
	_running[key] = call
	var outcome: Dictionary = await _run(method, params, call)
	_running.erase(key)

	var error: Dictionary = outcome.get("error", {})
	var latency := Time.get_ticks_msec() - started
	answered.emit(method, latency, "" if error.is_empty() else str(error["message"]))
	if not error.is_empty():
		logger.warn("call_failed", {"method": method, "ms": latency, "error": error})
	return "" if call.cancelled else _reply(id, outcome)


func _run(method: String, params: Dictionary, call: Call) -> Dictionary:
	if not _handlers.has(method):
		var unknown := "There is no method %s." % method
		return {"error": Errors.rpc_error(-32601, "Method not found", "protocol.method_not_found", unknown)}
	var entry: Dictionary = _catalog.methods[method]
	if not workspace.is_editor() and not entry["headless"]:
		return Errors.fail("editor.not_available", "%s needs the Godot editor. Open the project there and try again." % method)
	var problems := Schema.validate(params, entry["input"])
	if not problems.is_empty():
		return {"error": Errors.rpc_error(-32602, "Invalid params", "protocol.invalid_params", "; ".join(problems))}

	var handler: Callable = _handlers[method]
	var log_position := output.position()
	var outcome: Variant
	if _tasks.has(method):
		outcome = await handler.call(params, call)
	else:
		outcome = handler.call(params)
	# A function that ends with a script error returns the empty value of its type.
	if not outcome is Dictionary or not outcome.has("ok"):
		workspace.discard_changes()
		return Errors.fail("dispatch.handler_threw", output.errors_since(log_position))
	if not outcome["ok"]:
		workspace.discard_changes()
		return outcome
	var saved := workspace.keep_changes()
	return outcome if saved["ok"] else saved


func _cancel(client_id: int, id: Variant) -> void:
	var call: Call = _running.get("%d:%s" % [client_id, id])
	if call != null:
		call.cancelled = true


func _protocol_error(code: int, message: String, hint: String) -> Dictionary:
	return {"error": Errors.rpc_error(code, message, "protocol.invalid_request", hint)}


func _reply(id: Variant, outcome: Dictionary) -> String:
	var reply := {"jsonrpc": "2.0", "id": id}
	if outcome.has("error"):
		reply["error"] = Values.to_json(outcome["error"])
	else:
		reply["result"] = Values.to_json(outcome.get("result"))
	return JSON.stringify(reply, "", false)


func _ping(_p: Dictionary) -> Dictionary:
	return {"ok": true, "result": {"pong": true}}


func _log_tail(p: Dictionary) -> Dictionary:
	return {"ok": true, "result": {"entries": logger.tail(int(p.get("lines", 100)), p.get("level", "debug"))}}
