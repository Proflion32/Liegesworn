extends PanelContainer

const Settings = preload("res://scripts/sound_settings.gd")
const Ui = preload("res://scripts/ui_theme.gd")

const TRY_OUT := {"Master": "ui_confirm", "SFX": "blade_armour", "Voice": "cry_bastion", "UI": "ui_confirm"}

signal closed

var _sliders := {}


func _ready() -> void:
	var style := Ui.panel(Ui.GOLD)
	style.bg_color.a = 1.0
	add_theme_stylebox_override("panel", style)
	set_anchors_preset(Control.PRESET_CENTER)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	custom_minimum_size = Vector2(520, 0)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	add_child(column)
	var title := Label.new()
	title.text = "Sound"
	title.add_theme_font_override("font", Ui.title_font(700))
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", Ui.GOLD)
	column.add_child(title)
	for channel: String in Settings.CHANNELS:
		column.add_child(_row(channel))
	var buttons := HBoxContainer.new()
	column.add_child(buttons)
	var reset := Button.new()
	reset.text = "Reset to defaults"
	reset.pressed.connect(_reset)
	buttons.add_child(reset)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(gap)
	var done := Button.new()
	done.text = "Done"
	done.custom_minimum_size = Vector2(120, 0)
	done.pressed.connect(func() -> void:
		closed.emit()
		queue_free())
	buttons.add_child(done)


func _row(channel: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	var caption := Label.new()
	caption.text = Settings.CHANNELS[channel]
	caption.custom_minimum_size.x = 130
	row.add_child(caption)
	var slider := HSlider.new()
	slider.max_value = 100
	slider.step = 5
	slider.value = Settings.level(channel) * 100.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var number := Label.new()
	number.text = "%d%%" % slider.value
	number.custom_minimum_size.x = 56
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(number)
	slider.value_changed.connect(func(value: float) -> void:
		number.text = "%d%%" % value
		Settings.set_level(channel, value / 100.0))
	slider.drag_ended.connect(func(_changed: bool) -> void: _try_out(channel))
	_sliders[channel] = slider
	return row


func _try_out(channel: String) -> void:
	if TRY_OUT.has(channel):
		UiSound.play(TRY_OUT[channel], &"SFX" if channel == "SFX" else &"Voice" if channel == "Voice" else &"UI")


func _reset() -> void:
	Settings.reset()
	for channel: String in _sliders:
		_sliders[channel].value = Settings.level(channel) * 100.0
