extends CharacterBody2D
## An enemy with three states: it patrols, chases the player when the player is near, and attacks.
## The player is the first node in the group "player". If it has take_damage(amount), it gets hurt.

signal state_changed(state: State)
signal attacked(target: Node2D)

enum State { PATROL, CHASE, ATTACK }

@export var patrol_speed := 60.0
@export var chase_speed := 110.0
## How far to each side of the starting place it walks.
@export var patrol_distance := 100.0
@export var detect_range := 220.0
@export var attack_range := 40.0
@export var attack_damage := 10
@export var attack_cooldown := 1.0

var state := State.PATROL
var _direction := 1.0
var _cooldown_left := 0.0
@onready var _home := global_position


func _physics_process(delta: float) -> void:
	_cooldown_left -= delta
	if not is_on_floor():
		velocity += get_gravity() * delta

	var target := get_tree().get_first_node_in_group("player") as Node2D
	_change_to(_pick_state(target))
	match state:
		State.PATROL:
			_patrol()
		State.CHASE:
			velocity.x = signf(target.global_position.x - global_position.x) * chase_speed
		State.ATTACK:
			velocity.x = 0.0
			_attack(target)
	move_and_slide()


func _pick_state(target: Node2D) -> State:
	if target == null:
		return State.PATROL
	var distance := global_position.distance_to(target.global_position)
	if distance <= attack_range:
		return State.ATTACK
	return State.CHASE if distance <= detect_range else State.PATROL


func _change_to(next: State) -> void:
	if next != state:
		state = next
		state_changed.emit(state)


func _patrol() -> void:
	var offset := global_position.x - _home.x
	if absf(offset) >= patrol_distance:
		_direction = -signf(offset)
	elif is_on_wall():
		_direction = -_direction
	velocity.x = _direction * patrol_speed


func _attack(target: Node2D) -> void:
	if _cooldown_left > 0.0:
		return
	_cooldown_left = attack_cooldown
	if target.has_method("take_damage"):
		target.take_damage(attack_damage)
	attacked.emit(target)
