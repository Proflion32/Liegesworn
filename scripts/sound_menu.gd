extends "res://scripts/settings_window.gd"

const Settings = preload("res://scripts/sound_settings.gd")

const TRY_OUT := {"Master": "ui_confirm", "SFX": "blade_armour", "Voice": "cry_bastion", "UI": "ui_confirm"}

var _sliders := {}


func _ready() -> void:
	var body := _open("Sound", Vector2(520, 0), 14, _reset)
	for channel: String in Settings.CHANNELS:
		_add_slider(body, channel)


func _add_slider(body: Control, channel: String) -> void:
	var row := Ui.row(body, 14)
	Ui.label(row, Settings.CHANNELS[channel]).custom_minimum_size.x = 130
	var slider := HSlider.new()
	slider.max_value = 100
	slider.step = 5
	slider.value = Settings.level(channel) * 100.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var number := Ui.label(row, "%d%%" % slider.value)
	number.custom_minimum_size.x = 56
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	slider.value_changed.connect(func(value: float) -> void:
		number.text = "%d%%" % value
		Settings.set_level(channel, value / 100.0))
	slider.drag_ended.connect(func(_changed: bool) -> void: _try_out(channel))
	_sliders[channel] = slider


func _try_out(channel: String) -> void:
	if TRY_OUT.has(channel):
		UiSound.play(TRY_OUT[channel], &"SFX" if channel == "SFX" else &"Voice" if channel == "Voice" else &"UI")


func _reset() -> void:
	Settings.reset()
	for channel: String in _sliders:
		_sliders[channel].value = Settings.level(channel) * 100.0
