extends Node2D


func _ready() -> void:
	print("main ready")
	$Actors/Player.died.connect(func(r: String) -> void: print("died of ", r))


func _on_player_died(_reason: String) -> void:
	pass
