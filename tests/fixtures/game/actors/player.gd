class_name Player
extends CharacterBody2D
## The hero.

signal died(reason: String)
signal unused

@export var speed := 300.0
@export var camera_path: NodePath
@export var tint: Color = Color.WHITE

var lives := 3


func _ready() -> void:
	print("player ready ", speed)


func hurt(amount: int, reason := "none") -> int:
	lives -= amount
	if lives <= 0:
		died.emit(reason) # died here
	return lives


func _on_button_pressed() -> void:
	hurt(1, "button")


func slow() -> String:
	await get_tree().create_timer(0.2).timeout
	return "done"
