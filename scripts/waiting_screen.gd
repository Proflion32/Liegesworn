extends ColorRect

# Covers the match while its players connect to a new host: who is back, and a Continue button that lights up when ready.

const Cfg = preload("res://scripts/config.gd")
const Succession = preload("res://scripts/succession.gd")
const Ui = preload("res://scripts/ui_theme.gd")

const STATUS := {
	Succession.Status.CONNECTING: ["Connecting...", Color(1, 1, 1, 0.5)],
	Succession.Status.CONNECTED: ["Connected", Color("#86efac")],
	Succession.Status.READY: ["Ready", Ui.GOLD],
	Succession.Status.LEFT: ["Left, a bot takes over", Color("#f87171")],
}

signal continue_pressed
signal leave_pressed

var _title := Label.new()
var _players := GridContainer.new()
var _continue := Button.new()
var _hint := Label.new()
var _pressed := false


func _init(leave_text: String) -> void:
	color = Color(0, 0, 0, 0.6)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(centre)
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", Ui.panel(Ui.GOLD, Color(0.07, 0.06, 0.05, 0.97), 8, 28))
	centre.add_child(box)
	var rows := VBoxContainer.new()
	rows.custom_minimum_size = Vector2(480, 0)
	rows.add_theme_constant_override("separation", 14)
	box.add_child(rows)
	var heading := _line(rows, Label.new(), 26, Ui.GOLD)
	heading.text = "Waiting for players to connect"
	heading.add_theme_font_override("font", Ui.title_font(700))
	_line(rows, _title, 18, Color(1, 1, 1, 0.7))
	_players.columns = 2
	_players.add_theme_constant_override("h_separation", 24)
	_players.add_theme_constant_override("v_separation", 8)
	rows.add_child(_players)
	_continue.text = "Continue game"
	_continue.custom_minimum_size = Vector2(0, 56)
	_continue.add_theme_font_size_override("font_size", 22)
	_continue.disabled = true
	_continue.pressed.connect(func():
		_pressed = true
		_continue.disabled = true
		continue_pressed.emit())
	rows.add_child(_continue)
	_line(rows, _hint, 16, Color(1, 1, 1, 0.6))
	var leave := Button.new()
	leave.text = leave_text
	leave.flat = true
	leave.pressed.connect(func(): leave_pressed.emit())
	rows.add_child(leave)


func _line(parent: Control, label: Label, size_px: int, tint: Color) -> Label:
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", tint)
	parent.add_child(label)
	return label


func show_roll(roll: Dictionary) -> void:
	_title.text = roll["title"]
	for child in _players.get_children():
		child.free()
	for row in roll["rows"]:
		var who := _cell(row[0], Cfg.TEAM_COLORS[row[1]].lightened(0.35))
		who.add_theme_font_override("font", Ui.BOLD)
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_cell(STATUS[row[2]][0], STATUS[row[2]][1]).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_pressed = _pressed and roll["open"]
	_continue.disabled = _pressed or not roll["open"]
	if not roll["open"]:
		_hint.text = "Moving the match to its new host..."
	elif _pressed:
		_hint.text = "Waiting for the others. Continues by itself in %d s" % ceili(roll["left"])
	else:
		_hint.text = "Continues by itself in %d s" % ceili(roll["left"])


func _cell(text: String, tint: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_color", tint)
	_players.add_child(label)
	return label
