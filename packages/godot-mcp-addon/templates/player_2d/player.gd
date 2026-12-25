extends CharacterBody2D
## A platformer character: it runs, jumps, and forgives a jump pressed a little too late or too early.

signal jumped

@export var speed := 220.0
@export var acceleration := 1800.0
@export var jump_velocity := -420.0
## For this long after walking off a ledge a jump still works ("coyote time").
@export var coyote_time := 0.1
## A jump pressed this long before landing happens on landing ("jump buffer").
@export var jump_buffer_time := 0.12

var _coyote_left := 0.0
var _buffer_left := 0.0


func _physics_process(delta: float) -> void:
	if is_on_floor():
		_coyote_left = coyote_time
	else:
		_coyote_left -= delta
		velocity += get_gravity() * delta

	if Input.is_action_just_pressed("jump"):
		_buffer_left = jump_buffer_time
	else:
		_buffer_left -= delta
	if _buffer_left > 0.0 and _coyote_left > 0.0:
		jump()
	# Letting go early makes a lower jump.
	if Input.is_action_just_released("jump") and velocity.y < 0.0:
		velocity.y *= 0.5

	var direction := Input.get_axis("move_left", "move_right")
	velocity.x = move_toward(velocity.x, direction * speed, acceleration * delta)
	move_and_slide()


func jump() -> void:
	velocity.y = jump_velocity
	_coyote_left = 0.0
	_buffer_left = 0.0
	jumped.emit()
