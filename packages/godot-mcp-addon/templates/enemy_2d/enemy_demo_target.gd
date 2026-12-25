extends CharacterBody2D
## Stands in for the player in the demo. Walk with the arrow keys.

var health := 100


func _physics_process(delta: float) -> void:
	velocity += get_gravity() * delta
	velocity.x = Input.get_axis("ui_left", "ui_right") * 160.0
	move_and_slide()


func take_damage(amount: int) -> void:
	health -= amount
	print("Target health: ", health)
