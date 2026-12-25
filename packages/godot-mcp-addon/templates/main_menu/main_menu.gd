extends Control
## The first screen: Play opens the game, Quit closes it.

signal play_pressed

## The scene that Play opens.
@export_file("*.tscn") var game_scene := "res://main.tscn"

@onready var _play: Button = %Play


func _ready() -> void:
	if not ResourceLoader.exists(game_scene):
		_play.disabled = true
		_play.tooltip_text = "Set game_scene to the scene of your game."
	# Lets keyboard and gamepad players use the menu.
	_play.grab_focus()


func _on_play_pressed() -> void:
	play_pressed.emit()
	get_tree().change_scene_to_file(game_scene)


func _on_quit_pressed() -> void:
	get_tree().quit()
