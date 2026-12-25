extends Node

## Links a game that the editor starts to the MCP server. It does nothing in a release build, or when the
## game is started in another way.


func _ready() -> void:
	if OS.is_debug_build() and OS.has_environment("TERRAVOLT_GAME_TOKEN"):
		var folder: String = get_script().resource_path.get_base_dir()
		add_child(load(folder.path_join("../game/bridge.gd").simplify_path()).new())
	else:
		queue_free()
