@tool
extends RefCounted

## The game while it runs, and the link to it.
##
## The game connects to a port of this process and shows a token. It finds both in its environment: every
## game that the editor or `start_headless` launches has them, and no other program does.

const Errors := preload("../errors.gd")
const LineSocket := preload("line_socket.gd")

var _server := TCPServer.new()
var _token := Crypto.new().generate_random_bytes(32).hex_encode()
var _greeting: Array[LineSocket] = []
var _link: LineSocket
var _about := {}
var _connected_ms := 0
var _headless_pid := 0
var _log_path := OS.get_temp_dir().path_join("terravolt-game-%d.log" % OS.get_process_id())
var _next_id := 1
var _answers := {}


func _init() -> void:
	if _server.listen(0, "127.0.0.1") != OK:
		push_warning("Terravolt MCP can't listen for the running game.")
	OS.set_environment("TERRAVOLT_GAME_PORT", str(_server.get_local_port()))
	OS.set_environment("TERRAVOLT_GAME_TOKEN", _token)


func is_running() -> bool:
	return _link != null


func status() -> Dictionary:
	if _link == null:
		return {"running": false}
	var out := {"running": true, "uptime_ms": Time.get_ticks_msec() - _connected_ms}
	out.merge(_about)
	return out


## Move data. Call it every frame.
func poll() -> void:
	while _server.is_connection_available():
		_greeting.append(LineSocket.new(_server.take_connection()))
	for socket: LineSocket in _greeting.duplicate():
		var lines := socket.poll()
		if not lines.is_empty() or not socket.is_open():
			_greeting.erase(socket)
		if not lines.is_empty():
			_accept(socket, lines[0])
	if _link == null:
		return
	for line in _link.poll():
		var answer: Variant = JSON.parse_string(line)
		if answer is Dictionary and _answers.has(int(answer.get("id", 0))):
			_answers[int(answer["id"])] = _whole_numbers(answer)
	if not _link.is_open():
		_link = null


## Godot reads every number in JSON as a float. This turns 3.0 into 3 again.
static func _whole_numbers(value: Variant) -> Variant:
	match typeof(value):
		TYPE_FLOAT:
			return int(value) if value == roundf(value) and absf(value) < 1e15 else value
		TYPE_ARRAY:
			return value.map(_whole_numbers)
		TYPE_DICTIONARY:
			for key: Variant in value:
				value[key] = _whole_numbers(value[key])
	return value


func _accept(socket: LineSocket, line: String) -> void:
	var hello: Variant = JSON.parse_string(line)
	if not hello is Dictionary or hello.get("token") != _token:
		socket.close()
		return
	hello.erase("token")
	hello["pid"] = int(hello["pid"])
	_link = socket
	_about = hello
	_connected_ms = Time.get_ticks_msec()


## Run a command inside the game. `method` names the file in `game/` and its function: `runtime.navigate`
## is `do_navigate` in `game/runtime.gd`. `call` is what the handler got, and ends the wait on a cancel.
func request(method: String, params: Dictionary, call: RefCounted, timeout_ms: int = 10_000) -> Dictionary:
	if _link == null:
		return Errors.fail(
			"runtime.no_session",
			"No game is running. Start one with runtime_start_headless, or with runtime_play in the editor."
		)
	var link := _link
	var id := _next_id
	_next_id += 1
	_answers[id] = null
	link.send(JSON.stringify({"id": id, "method": method, "params": params}))
	var ended := await _wait(func() -> bool: return _answers[id] != null or _link != link, timeout_ms, call)
	var answer: Variant = _answers[id]
	_answers.erase(id)
	if answer != null:
		return answer
	if _link != link:
		return Errors.fail("runtime.game_ended", "The game ended before it answered.")
	if ended:
		return Errors.fail("dispatch.cancelled", "The call was cancelled.")
	return Errors.fail("runtime.timeout", "The game did not answer within %d ms." % timeout_ms)


## Wait until the game that was just started has connected.
func wait_for_link(timeout_ms: int, call: RefCounted) -> bool:
	await _wait(func() -> bool: return _link != null, timeout_ms, call)
	return _link != null


## Start the project as a separate process without a window. It does not need the addon.
func start_headless(scene: String, args: Array, timeout_ms: int, call: RefCounted) -> Dictionary:
	await stop(call)
	var starter: String = get_script().resource_path.get_base_dir().path_join("../game/start.gd").simplify_path()
	var command: Array = [
		"--headless",
		"--path",
		ProjectSettings.globalize_path("res://"),
		"--log-file",
		_log_path,
		"--script",
		ProjectSettings.globalize_path(starter),
		"--",
	]
	OS.set_environment("TERRAVOLT_GAME_SCENE", scene)
	_headless_pid = OS.create_process(OS.get_executable_path(), command + args.map(str))
	OS.unset_environment("TERRAVOLT_GAME_SCENE")
	if _headless_pid <= 0:
		return Errors.fail("runtime.spawn_failed", "The system could not start %s." % OS.get_executable_path())

	var pid := _headless_pid
	await _wait(func() -> bool: return _link != null or not OS.is_process_running(pid), timeout_ms, call)
	if _link != null:
		return {"ok": true, "result": status()}
	OS.kill(pid)
	_headless_pid = 0
	var output := FileAccess.get_file_as_string(_log_path).strip_edges().split("\n")
	DirAccess.remove_absolute(_log_path)
	return Errors.fail(
		"runtime.spawn_failed", "The game did not start. Its last output:\n%s" % "\n".join(output.slice(-15))
	)


## End a running game. Returns whether there was one.
func stop(call: RefCounted) -> bool:
	var was_running := _link != null or _headless_pid > 0
	if Engine.is_editor_hint():
		var editor := Engine.get_singleton(&"EditorInterface")
		if editor.is_playing_scene():
			was_running = true
			editor.stop_playing_scene()
	var link := _link
	if link != null and _headless_pid > 0:
		link.send(JSON.stringify({"id": 0, "method": "quit", "params": {}}))
	await _wait(func() -> bool: return _link == null, 2_000, call)
	if _headless_pid > 0:
		if OS.is_process_running(_headless_pid):
			OS.kill(_headless_pid)
		DirAccess.remove_absolute(_log_path)
	_headless_pid = 0
	_link = null
	return was_running


## Wait for `done`. Returns true when it ended because of `done` or a cancel, and false after `timeout_ms`.
func _wait(done: Callable, timeout_ms: int, call: RefCounted) -> bool:
	var tree: SceneTree = Engine.get_main_loop()
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not done.call():
		if call.cancelled:
			return true
		if Time.get_ticks_msec() > deadline:
			return false
		await tree.process_frame
	return true
