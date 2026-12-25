extends CanvasLayer
## Pauses the game on the action "pause". The root has Process Mode "Always", so the menu keeps working
## while everything else stands still.

signal pause_changed(paused: bool)

## The main menu. Leave it empty to hide the button for it.
@export_file("*.tscn") var menu_scene := ""


func _ready() -> void:
	hide()
	%MainMenu.visible = not menu_scene.is_empty()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		set_paused(not get_tree().paused)
		get_viewport().set_input_as_handled()


func _exit_tree() -> void:
	# Never leave the game paused when the level is closed.
	if visible:
		get_tree().paused = false


func set_paused(paused: bool) -> void:
	get_tree().paused = paused
	visible = paused
	if paused:
		%Resume.grab_focus()
	pause_changed.emit(paused)


func _on_resume_pressed() -> void:
	set_paused(false)


func _on_main_menu_pressed() -> void:
	set_paused(false)
	get_tree().change_scene_to_file(menu_scene)


func _on_quit_pressed() -> void:
	get_tree().quit()
