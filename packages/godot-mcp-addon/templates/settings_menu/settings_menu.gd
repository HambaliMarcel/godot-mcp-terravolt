extends Control
## The settings screen. The values live in the autoload GameSettings.

## Back was pressed. Close or hide the screen here.
signal closed


func _ready() -> void:
	for bus in AudioServer.bus_count:
		_add_volume_row(AudioServer.get_bus_name(bus))
	%Fullscreen.button_pressed = GameSettings.is_fullscreen()
	%VSync.button_pressed = GameSettings.is_vsync()
	# Connected after the values are set, so that opening the screen saves nothing.
	%Fullscreen.toggled.connect(GameSettings.set_fullscreen)
	%VSync.toggled.connect(GameSettings.set_vsync)
	%Back.pressed.connect(_on_back_pressed)
	%Back.grab_focus()


func _add_volume_row(bus_name: String) -> void:
	var row := HBoxContainer.new()
	row.name = bus_name
	var label := Label.new()
	label.text = bus_name
	label.custom_minimum_size.x = 100
	var slider := HSlider.new()
	slider.name = "Slider"
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = GameSettings.get_volume(bus_name)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(func(value: float) -> void: GameSettings.set_volume(bus_name, value))
	row.add_child(label)
	row.add_child(slider)
	%Volumes.add_child(row)


func _on_back_pressed() -> void:
	closed.emit()
	hide()
