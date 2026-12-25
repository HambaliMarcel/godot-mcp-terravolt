extends Node

## The game's end of the link to the MCP server. It runs the commands from the files in this folder.

const Errors := preload("../errors.gd")
const GodotLog := preload("../services/godot_log.gd")
const LineSocket := preload("../services/line_socket.gd")
const Values := preload("../services/values.gd")

var output := GodotLog.new()

var _socket: LineSocket
var _commands := {}


func _init() -> void:
	name = "TerravoltBridge"
	process_mode = PROCESS_MODE_ALWAYS
	OS.add_logger(output)


func _ready() -> void:
	var peer := StreamPeerTCP.new()
	peer.connect_to_host("127.0.0.1", int(OS.get_environment("TERRAVOLT_GAME_PORT")))
	_socket = LineSocket.new(peer)
	_socket.send(
		JSON.stringify(
			{
				"token": OS.get_environment("TERRAVOLT_GAME_TOKEN"),
				"pid": OS.get_process_id(),
				"mode": "headless" if _is_headless() else "window",
			}
		)
	)


func _exit_tree() -> void:
	OS.remove_logger(output)


func _process(_delta: float) -> void:
	for line in _socket.poll():
		_answer(JSON.parse_string(line))
	if not _socket.is_open():
		set_process(false)
		# Nobody can see or end a headless game once its starter is gone.
		if _is_headless():
			get_tree().quit()


func _answer(request: Dictionary) -> void:
	var method: String = request["method"]
	if method == "quit":
		get_tree().quit()
		return
	var from := output.position()
	var outcome: Variant = await _run(method.get_slice(".", 0), "do_" + method.get_slice(".", 1), request["params"])
	if not outcome is Dictionary or not outcome.has("ok"):
		outcome = Errors.fail("dispatch.handler_threw", output.errors_since(from))
	var answer := {"id": request["id"], "ok": outcome["ok"]}
	for key: String in ["result", "error"]:
		if outcome.has(key):
			answer[key] = Values.to_json(outcome[key])
	_socket.send(JSON.stringify(answer, "", false))


func _run(file: String, function: String, params: Dictionary) -> Variant:
	if not _commands.has(file):
		var folder: String = get_script().resource_path.get_base_dir()
		_commands[file] = load(folder.path_join(file.validate_filename() + ".gd")).new(self)
	return await _commands[file].call(function, params)


static func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"
