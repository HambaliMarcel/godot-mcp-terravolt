extends CanvasLayer
## A dialogue box. Give start() a list of lines:
##   {"speaker": "Ada", "text": "Hello!"}
##   {"text": "Tea?", "choices": [{"text": "Yes", "next": 2}, {"text": "No", "next": 3}]}
## "next" is the number of the line that follows, counted from 0. Without it the next one follows,
## and a number past the end (or -1) ends the dialogue.
## Enter, Space or a click shows the whole line, and once more goes on.

signal choice_made(line: int, choice: String)
signal finished

const SAMPLE := [
	{"speaker": "Guide", "text": "Welcome! This box types its text letter by letter."},
	{"speaker": "Guide", "text": "Do you like it?", "choices": [{"text": "Yes", "next": 2}, {"text": "No", "next": 3}]},
	{"speaker": "Guide", "text": "Great.", "next": -1},
	{"speaker": "Guide", "text": "Then change it as you like."},
]

@export var characters_per_second := 40.0

var line := -1
var _lines: Array = []
var _typed := 0.0

@onready var _speaker: Label = %Speaker
@onready var _text: RichTextLabel = %Text
@onready var _choices: VBoxContainer = %Choices


func _ready() -> void:
	hide()
	set_process(false)
	if get_tree().current_scene == self:
		start(SAMPLE)


func start(lines: Array) -> void:
	_lines = lines
	show()
	_show_line(0)


func is_typing() -> bool:
	return is_processing()


func _process(delta: float) -> void:
	_typed += characters_per_second * delta
	_text.visible_characters = int(_typed)
	if _text.visible_characters >= _text.get_total_character_count():
		_finish_line()


func _unhandled_input(event: InputEvent) -> void:
	var click: bool = event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT
	if not visible or not (click or event.is_action_pressed("ui_accept")):
		return
	get_viewport().set_input_as_handled()
	if is_typing():
		_finish_line()
	elif _choices.get_child_count() == 0:
		_show_line(int(_lines[line].get("next", line + 1)))


func _show_line(index: int) -> void:
	for button in _choices.get_children():
		_choices.remove_child(button)
		button.queue_free()
	if index < 0 or index >= _lines.size():
		hide()
		set_process(false)
		line = -1
		finished.emit()
		return
	line = index
	_speaker.text = str(_lines[index].get("speaker", ""))
	_speaker.visible = not _speaker.text.is_empty()
	_text.text = str(_lines[index].get("text", ""))
	_text.visible_characters = 0
	_typed = 0.0
	set_process(true)


func _finish_line() -> void:
	set_process(false)
	_text.visible_characters = -1
	for choice: Dictionary in _lines[line].get("choices", []):
		var button := Button.new()
		button.text = str(choice["text"])
		button.pressed.connect(_choose.bind(choice))
		_choices.add_child(button)
	if _choices.get_child_count() > 0:
		_choices.get_child(0).grab_focus()


func _choose(choice: Dictionary) -> void:
	choice_made.emit(line, str(choice["text"]))
	_show_line(int(choice.get("next", line + 1)))
