@tool
extends EditorDock

## Shows whether the server runs, how many clients are connected and what they called.

signal restart_requested

const Dispatcher := preload("../dispatcher.gd")
const Logging := preload("../logging.gd")
const Server := preload("../mcp_server.gd")

const _ROWS := 100

var _server: Server
var _state := Label.new()
var _calls := Tree.new()


func setup(server: Server, dispatcher: Dispatcher) -> void:
	_server = server
	server.changed.connect(_show_state)
	dispatcher.answered.connect(_add_call)

	title = "Terravolt MCP"
	default_slot = DOCK_SLOT_BOTTOM
	available_layouts = DOCK_LAYOUT_VERTICAL | DOCK_LAYOUT_HORIZONTAL | DOCK_LAYOUT_FLOATING

	var bar := HBoxContainer.new()
	_state.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_state.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	bar.add_child(_state)
	_add_button(bar, "Restart", restart_requested.emit)
	_add_button(bar, "Stop", server.stop)
	_add_button(bar, "Open log", OS.shell_open.bind(ProjectSettings.globalize_path(Logging.FILE_PATH)))

	_calls.columns = 4
	_calls.hide_root = true
	_calls.column_titles_visible = true
	for column: Array in [[0, "Time", 90], [1, "Method", 0], [2, "Duration", 90], [3, "Result", 0]]:
		_calls.set_column_title(column[0], column[1])
		_calls.set_column_title_alignment(column[0], HORIZONTAL_ALIGNMENT_LEFT)
		_calls.set_column_expand(column[0], column[2] == 0)
		_calls.set_column_custom_minimum_width(column[0], column[2])
	_calls.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_calls.custom_minimum_size.y = 120
	_calls.create_item()

	var layout := VBoxContainer.new()
	layout.add_child(bar)
	layout.add_child(_calls)
	add_child(layout)
	_show_state()


func _add_button(bar: HBoxContainer, text: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	bar.add_child(button)


func _show_state() -> void:
	if not _server.problem.is_empty():
		_state.text = "Not running: %s" % _server.problem
	elif not _server.is_listening():
		_state.text = "Stopped"
	else:
		var count := _server.client_count()
		var clients := "no client connected" if count == 0 else "1 client" if count == 1 else "%d clients" % count
		_state.text = "Listening on %s, %s" % [_server.address, clients]


func _add_call(method: String, latency_ms: int, error: String) -> void:
	var root := _calls.get_root()
	var row := _calls.create_item(root, 0)
	row.set_text(0, Time.get_time_string_from_system())
	row.set_text(1, method)
	row.set_text(2, "%d ms" % latency_ms)
	row.set_text(3, "ok" if error.is_empty() else error)
	if not error.is_empty():
		row.set_custom_color(3, EditorInterface.get_editor_theme().get_color("error_color", "Editor"))
	if root.get_child_count() > _ROWS:
		root.get_child(-1).free()
