@tool
extends EditorPlugin

## Runs the server inside the editor.

const Dispatcher := preload("dispatcher.gd")
const Dock := preload("editor_ui/dock.gd")
const EditorWorkspace := preload("services/editor_workspace.gd")
const Game := preload("services/game.gd")
const GodotLog := preload("services/godot_log.gd")
const Handlers := preload("handlers/all.gd")
const Logging := preload("logging.gd")
const Server := preload("mcp_server.gd")

const _AUTOLOAD := "TerravoltRuntimeBridge"
const _SETTINGS := {
	"terravolt_mcp/server/port": 6505,
	"terravolt_mcp/server/bind_address": "127.0.0.1",
	"terravolt_mcp/server/max_clients": 8,
	"terravolt_mcp/server/start_with_editor": true,
	"terravolt_mcp/security/allow_execute_script": false,
}

var _output := GodotLog.new()
var _game: Game
var _server: Server
## The dispatcher only knows the methods of the handlers, so they are kept alive here.
var _handlers: Array
var _dock: Dock


func _enter_tree() -> void:
	_define_settings()
	if not ProjectSettings.has_setting("autoload/" + _AUTOLOAD):
		add_autoload_singleton(_AUTOLOAD, _path("autoloads/runtime_bridge.gd"))
		# The editor saves this later, and a game that starts before that would have no link.
		ProjectSettings.save()
	OS.add_logger(_output)

	var logger := Logging.new(true)
	var dispatcher := Dispatcher.new(EditorWorkspace.new(), logger, _output)
	_game = Game.new()
	_handlers = Handlers.create(dispatcher, _game)
	_server = Server.new(dispatcher, logger)

	_dock = Dock.new()
	_dock.setup(_server, dispatcher)
	_dock.restart_requested.connect(_start)
	add_dock(_dock)

	if ProjectSettings.get_setting("terravolt_mcp/server/start_with_editor"):
		_start()


func _exit_tree() -> void:
	_server.stop()
	remove_dock(_dock)
	_dock.queue_free()
	OS.remove_logger(_output)


func _disable_plugin() -> void:
	remove_autoload_singleton(_AUTOLOAD)


func _process(_delta: float) -> void:
	_server.poll()
	_game.poll()


func _define_settings() -> void:
	for setting: String in _SETTINGS:
		if not ProjectSettings.has_setting(setting):
			ProjectSettings.set_setting(setting, _SETTINGS[setting])
		# A setting that has its initial value is not written to project.godot.
		ProjectSettings.set_initial_value(setting, _SETTINGS[setting])
		ProjectSettings.set_as_basic(setting, true)
	ProjectSettings.add_property_info(
		{
			"name": "terravolt_mcp/server/port",
			"type": TYPE_INT,
			"hint": PROPERTY_HINT_RANGE,
			"hint_string": "1024,65535",
		}
	)


func _start() -> void:
	var port: int = ProjectSettings.get_setting("terravolt_mcp/server/port")
	var token := OS.get_environment("TERRAVOLT_TOKEN")
	if token.is_empty():
		token = Crypto.new().generate_random_bytes(32).hex_encode()
	_server.max_clients = ProjectSettings.get_setting("terravolt_mcp/server/max_clients")
	if _server.start(ProjectSettings.get_setting("terravolt_mcp/server/bind_address"), port, token):
		_write_token(port, token)


## The MCP server runs as the same user and reads the token from this file.
func _write_token(port: int, token: String) -> void:
	var home := OS.get_environment("USERPROFILE" if OS.get_name() == "Windows" else "HOME")
	var folder := home.path_join(".terravolt-mcp")
	var path := folder.path_join("editor-%d.token" % port)
	var owner_only := FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER
	DirAccess.make_dir_recursive_absolute(folder)
	if OS.get_name() != "Windows":
		FileAccess.set_unix_permissions(folder, owner_only | FileAccess.UNIX_EXECUTE_OWNER)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("Terravolt MCP can't write %s, so MCP clients can't connect." % path)
		return
	if OS.get_name() != "Windows":
		FileAccess.set_unix_permissions(path, owner_only)
	file.store_string(token)


func _path(inside: String) -> String:
	return get_script().resource_path.get_base_dir().path_join(inside)
