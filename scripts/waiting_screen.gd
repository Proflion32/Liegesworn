extends ColorRect

# Covers the match while its players connect to a new host: who disconnected, and a Continue button that lights up once it
# works for everyone else.

const Cfg = preload("res://scripts/config.gd")
const Succession = preload("res://scripts/succession.gd")
const Ui = preload("res://scripts/ui_theme.gd")

const STATUS := {
	Succession.Status.CONNECTING: ["Connecting...", Color(1, 1, 1, 0.5)],
	Succession.Status.LEFT: ["Disconnected", Color("#f87171")],
}

signal continue_pressed
signal leave_pressed

var _players: GridContainer
var _continue: Button
var _hint: Label
var _pressed := false


func _init(leave_text: String) -> void:
	color = Color(0, 0, 0, 0.6)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(centre)
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", Ui.frame("panel", 30))
	centre.add_child(box)
	var rows := Ui.column(box, 14)
	rows.custom_minimum_size = Vector2(480, 0)
	Ui.heading(rows, "Waiting for players to connect", 26, 700).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_players = Ui.grid(rows, 2, Vector2i(24, 8))
	_continue = Ui.button(rows, "Continue game", _continue_now, 56)
	_continue.add_theme_font_size_override("font_size", 22)
	_continue.disabled = true
	_hint = Ui.label(rows, "", 16, Color(1, 1, 1, 0.6))
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	Ui.button(rows, leave_text, leave_pressed.emit).flat = true


func _continue_now() -> void:
	_pressed = true
	_continue.disabled = true
	continue_pressed.emit()


func show_roll(roll: Dictionary) -> void:
	for child in _players.get_children():
		child.free()
	for row in roll["missing"]:
		Ui.label(_players, row[0], 20, Cfg.TEAM_COLORS[row[1]].lightened(0.35), Ui.BOLD).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		Ui.label(_players, STATUS[row[2]][0], 20, STATUS[row[2]][1]).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_pressed = _pressed and roll["open"]
	_continue.disabled = _pressed or not roll["open"]
	_hint.text = "%d of %d ready. Continues by itself in %d s" % [roll["ready"], roll["of"], ceili(roll["left"])] if roll["open"] else ""
