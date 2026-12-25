extends SceneTree

## Runs the project as a game that the MCP server can talk to, without a change to the project.
## `services/game.gd` starts it.

const Bridge := preload("bridge.gd")


func _initialize() -> void:
	# The autoload of an installed addon has made the link already.
	if not root.has_node("TerravoltRuntimeBridge"):
		root.add_child(Bridge.new())
	# A headless window has 64 x 64 pixels, and clicks outside of it reach no control.
	# Godot sets that size in the first frame, so this comes after it.
	if DisplayServer.get_name() == "headless":
		await process_frame
		root.size = Vector2i(
			ProjectSettings.get_setting("display/window/size/viewport_width"),
			ProjectSettings.get_setting("display/window/size/viewport_height")
		)
	var error := change_scene_to_file(OS.get_environment("TERRAVOLT_GAME_SCENE"))
	if error != OK:
		quit(1)
