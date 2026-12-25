extends CanvasLayer
## Shows health and score. It keeps both numbers, and tells when they change.

signal health_changed(health: int, max_health: int)
signal score_changed(score: int)
signal died

@export var max_health := 100

var health := 0
var score := 0

@onready var _bar: ProgressBar = %HealthBar
@onready var _label: Label = %Score


func _ready() -> void:
	set_health(max_health)
	set_score(0)


func set_health(value: int) -> void:
	var was_alive := health > 0
	health = clampi(value, 0, max_health)
	_bar.max_value = max_health
	_bar.value = health
	health_changed.emit(health, max_health)
	if was_alive and health == 0:
		died.emit()


func take_damage(amount: int) -> void:
	set_health(health - amount)


func heal(amount: int) -> void:
	set_health(health + amount)


func set_score(value: int) -> void:
	score = value
	_label.text = "Score: %d" % score
	score_changed.emit(score)


func add_score(points: int) -> void:
	set_score(score + points)


## Show the numbers of a node that has the signals health_changed(health, max_health) or
## score_changed(score).
func follow(source: Node) -> void:
	if source.has_signal("health_changed"):
		source.connect("health_changed", _on_health_changed)
	if source.has_signal("score_changed"):
		source.connect("score_changed", set_score)


func _on_health_changed(value: int, maximum: int) -> void:
	max_health = maximum
	set_health(value)
