extends CharacterBody2D
## A character seen from above that walks in all directions.

@export var speed := 200.0
@export var acceleration := 1600.0

## Where the player looked last, for attacks or talking to things.
var facing := Vector2.DOWN


func _physics_process(delta: float) -> void:
	# get_vector keeps diagonal walking as fast as straight walking.
	var direction := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if direction != Vector2.ZERO:
		facing = direction.normalized()
	velocity = velocity.move_toward(direction * speed, acceleration * delta)
	move_and_slide()
	$Nose.position = facing * 12.0
