extends CharacterBody3D
## A 3D character. It walks where the camera looks and jumps. The mouse turns the camera.

@export var speed := 5.0
@export var acceleration := 30.0
@export var jump_velocity := 4.5
@export var mouse_sensitivity := 0.003
## How far the body turns toward the walking direction per second.
@export var turn_speed := 12.0

@onready var _pivot: Node3D = $CameraPivot
@onready var _body: Node3D = $Body


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# In third person the camera arm must not hit the player itself.
	var arm := _pivot.get_node_or_null("SpringArm3D") as SpringArm3D
	if arm != null:
		arm.add_excluded_object(get_rid())


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_pivot.rotation.y -= event.relative.x * mouse_sensitivity
		_pivot.rotation.x = clampf(_pivot.rotation.x - event.relative.y * mouse_sensitivity, -1.2, 1.2)


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity += get_gravity() * delta
	elif Input.is_action_just_pressed("jump"):
		velocity.y = jump_velocity

	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := Vector3(input.x, 0.0, input.y).rotated(Vector3.UP, _pivot.rotation.y)
	velocity.x = move_toward(velocity.x, direction.x * speed, acceleration * delta)
	velocity.z = move_toward(velocity.z, direction.z * speed, acceleration * delta)
	if direction != Vector3.ZERO:
		var angle := atan2(-direction.x, -direction.z)
		_body.rotation.y = lerp_angle(_body.rotation.y, angle, turn_speed * delta)
	move_and_slide()
