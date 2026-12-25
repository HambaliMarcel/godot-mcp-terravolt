extends SceneTree

## Runs the tools without the editor. The MCP server starts Godot with this script and talks to it over
## TCP, one JSON message per line. The project does not need the addon.

const Dispatcher := preload("../dispatcher.gd")
const Errors := preload("../errors.gd")
const Game := preload("../services/game.gd")
const GodotLog := preload("../services/godot_log.gd")
const Handlers := preload("../handlers/all.gd")
const HeadlessWorkspace := preload("../services/headless_workspace.gd")
const LineSocket := preload("../services/line_socket.gd")
const Logging := preload("../logging.gd")

## Godot ends when nobody connects for this long.
const _WAIT_MS := 15_000
## Tools that work on text or in the running game. All others may load a script, and it has to be the
## current one.
const _LOAD_NO_SCRIPT := ["ping", "runtime", "script", "server"]


class Client:
	extends RefCounted
	var id: int
	var socket: LineSocket
	var trusted := false


var _token := OS.get_environment("TERRAVOLT_HEADLESS_TOKEN")
var _output := GodotLog.new()
var _game := Game.new()
var _workspace := HeadlessWorkspace.new(OS.get_environment("TERRAVOLT_HEADLESS_SCENE"))
var _dispatcher: Dispatcher
var _handlers: Array
var _server := TCPServer.new()
var _clients: Array[Client] = []
var _next_id := 1
var _started_ms := 0
var _was_used := false
var _import_started := false
var _import_done := false


func _init() -> void:
	OS.add_logger(_output)


func _initialize() -> void:
	Engine.max_fps = 100
	if _token.is_empty() or _server.listen(0, "127.0.0.1") != OK:
		printerr("The headless driver is started by the MCP server, with a token.")
		quit(1)
		return
	_dispatcher = Dispatcher.new(_workspace, Logging.new(false), _output)
	_handlers = Handlers.create(_dispatcher, _game)
	_started_ms = Time.get_ticks_msec()
	printerr("TERRAVOLT_HEADLESS_PORT=%d" % _server.get_local_port())


func _process(_delta: float) -> bool:
	_game.poll()
	while _server.is_connection_available():
		var client := Client.new()
		client.id = _next_id
		client.socket = LineSocket.new(_server.take_connection())
		_next_id += 1
		_clients.append(client)
	for client: Client in _clients.duplicate():
		for line in client.socket.poll():
			_read(client, line)
		if not client.socket.is_open():
			_clients.erase(client)
	# The MCP server keeps its connection. When that is gone, nobody needs this process any more.
	var in_use := _clients.any(func(client: Client) -> bool: return client.trusted)
	if _was_used:
		return not in_use
	_was_used = in_use
	return Time.get_ticks_msec() - _started_ms > _WAIT_MS


## Every line carries the token. A program that does not know it is cut off.
func _read(client: Client, line: String) -> void:
	var message: Variant = JSON.parse_string(line)
	if not message is Dictionary or message.get("token") != _token:
		client.socket.close()
		return
	client.trusted = true
	var category := str(message.get("method")).get_slice(".", 0)
	if _workspace.restart_needed or (not category in _LOAD_NO_SCRIPT and _workspace.scripts_changed()):
		await _ask_for_restart(client, message.get("id"))
		return
	var answer: String = await _dispatcher.handle(client.id, line)
	if not answer.is_empty():
		client.socket.send(answer)


## The request was not run. The MCP server sends it again to a new Godot with the same scene open.
func _ask_for_restart(client: Client, id: Variant) -> void:
	if _workspace.restart_needed:
		await _import_once()
	var error: Dictionary = Errors.fail(
		"headless.restart_needed", "Godot has to start again.", {"scene": _workspace.scene_path()}
	)["error"]
	client.socket.send(JSON.stringify({"jsonrpc": "2.0", "id": id, "error": error}))


## The import updates the list of classes that Godot reads at the start. In a big project that was never
## opened it takes minutes, so a call that comes meanwhile waits for the same import.
func _import_once() -> void:
	if not _import_started:
		_import_started = true
		await _workspace.import_files()
		_import_done = true
	while not _import_done:
		await process_frame
