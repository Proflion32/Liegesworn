extends Control

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Models = preload("res://scripts/models.gd")
const Ui = preload("res://scripts/ui_theme.gd")

# A framed square with a picture in it: a unit, a building, an ability or an item.

const PIP := Vector2(7, 5)
const SPOKES := 40

# Emitted for clicks with either button.
signal picked(button: int)
signal learned

var tex: Texture2D
var text := ""
# How much of a job is done, or -1.
var frac := -1.0
var hp := -1.0
var hotkey := ""
var badge := ""
var dim := false
var lit := false
# Seconds until it can be used again, out of `cooldown`.
var waits := 0.0
var cooldown := 0.0
var lacks_mana := false
var rank := -1
var ranks := 0
# A point can be spent on it now.
var can_learn := false
var tip := ""
# Heroes' portraits are edged in their team's colour.
var team_edge := Color(0, 0, 0, 0)


static func add(parent: Node, side: float, picture: Texture2D = null):
	var slot := new()
	slot.tex = picture
	slot.custom_minimum_size = Vector2(side, side)
	slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	parent.add_child(slot)
	return slot


# Shows a hero's face, given their row in a snapshot and what each team plays.
func show_hero(row: Array, factions: Array) -> void:
	var team: int = row[Sim.Hero.TEAM]
	tex = Ui.icon(Models.hero_key(factions[team], row[Sim.Hero.CLS]))
	team_edge = Cfg.TEAM_DARK[team]


func _make_custom_tooltip(_text: String) -> Object:
	if tip == "":
		return null
	var words := RichTextLabel.new()
	words.bbcode_enabled = true
	words.fit_content = true
	words.custom_minimum_size = Vector2(320, 0)
	words.text = tip
	return words


# `bbcode` shows in a rich tooltip while the pointer rests here.
func explain(bbcode: String) -> void:
	tip = bbcode
	tooltip_text = " " if bbcode != "" else ""


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		if can_learn and event.position.y < size.y * 0.3:
			learned.emit()
		else:
			picked.emit(event.button_index)
		if not picked.get_connections().is_empty():
			accept_event()


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_style_box(Ui.frame("slot_lit" if lit or can_learn else "slot"), r)
	var inner := r.grow(-3)
	if tex != null:
		var shade := Color(0.42, 0.4, 0.42, 0.75) if dim else Color(0.5, 0.6, 1.0) if lacks_mana else Color.WHITE
		draw_texture_rect(tex, inner, false, shade)
		if team_edge.a > 0.0:
			draw_rect(inner.grow(-1), team_edge, false, 2.0)
	elif text != "":
		var pixels := int(size.y * 0.3)
		draw_string(Ui.BOLD, Vector2(0, size.y * 0.5 + pixels * 0.35), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, pixels, Color(Ui.PARCHMENT, 0.4 if dim else 0.9))
	if frac >= 0.0:
		draw_rect(Rect2(inner.position + Vector2(0, inner.size.y * (1.0 - frac)), Vector2(inner.size.x, inner.size.y * frac)), Color(Ui.GOLD, 0.3))
	if waits > 0.0:
		_draw_wait(inner)
	if hp >= 0.0:
		var bar := Rect2(4, size.y - 8, size.x - 8, 4)
		draw_rect(bar.grow(1), Color(0, 0, 0, 0.8))
		draw_rect(Rect2(bar.position, Vector2(bar.size.x * hp, bar.size.y)), Color("#58c46a") if hp > 0.5 else Color("#e9bf5c") if hp > 0.25 else Color("#e0503f"))
	if hotkey != "":
		var wide := maxf(17.0, Ui.BOLD.get_string_size(hotkey, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 7)
		draw_rect(Rect2(3, 3, wide, 16), Color(0.05, 0.04, 0.035, 0.85))
		draw_string(Ui.BOLD, Vector2(3, 15.5), hotkey, HORIZONTAL_ALIGNMENT_CENTER, wide, 13, Ui.GOLD)
	if badge != "":
		var wide := Ui.BOLD.get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 7
		draw_rect(Rect2(size.x - wide - 3, size.y - 19, wide, 16), Color(0.05, 0.04, 0.035, 0.85))
		draw_string(Ui.BOLD, Vector2(size.x - wide - 3, size.y - 6.5), badge, HORIZONTAL_ALIGNMENT_CENTER, wide, 13, Color("#f0a090") if dim else Ui.PARCHMENT)
	if rank >= 0:
		_draw_ranks()
	if can_learn:
		var side := 20.0 if hotkey != "" else 0.0
		var plus := Rect2(inner.position + Vector2(side, 0), Vector2(inner.size.x - side, size.y * 0.25))
		draw_rect(plus, Color(0.75, 0.5, 0.12, 0.92))
		draw_string(Ui.BOLD, plus.position + Vector2(0, plus.size.y * 0.86), "+", HORIZONTAL_ALIGNMENT_CENTER, plus.size.x, int(plus.size.y * 1.15), Color("#fff4d0"))


# A shadow that turns away like a clock hand while the slot recovers.
func _draw_wait(inner: Rect2) -> void:
	var middle := inner.get_center()
	var left := clampf(waits / maxf(cooldown, waits), 0.0, 1.0)
	var points := PackedVector2Array([middle])
	var spokes := maxi(2, int(SPOKES * left))
	for i in spokes + 1:
		var way := Vector2.UP.rotated(-TAU * left * (1.0 - float(i) / spokes))
		points.append(middle + way * inner.size.x * 0.5 / maxf(absf(way.x), absf(way.y)))
	draw_colored_polygon(points, Color(0.02, 0.02, 0.05, 0.74))
	draw_line(middle, points[1], Color(Ui.GOLD, 0.8), 1.5, true)
	var pixels := int(size.y * 0.4)
	var label := str(ceili(waits)) if waits >= 1.0 else "%.1f" % waits
	draw_string_outline(Ui.BOLD, Vector2(0, size.y * 0.5 + pixels * 0.35), label, HORIZONTAL_ALIGNMENT_CENTER, size.x, pixels, 6, Color(0, 0, 0, 0.8))
	draw_string(Ui.BOLD, Vector2(0, size.y * 0.5 + pixels * 0.35), label, HORIZONTAL_ALIGNMENT_CENTER, size.x, pixels, Color.WHITE)


func _draw_ranks() -> void:
	var gap := PIP.x + 3
	var from := size.x / 2.0 - gap * ranks / 2.0 + 1.5
	for i in ranks:
		var pip := Rect2(Vector2(from + gap * i, size.y + 3), PIP)
		draw_rect(pip.grow(1), Color(0, 0, 0, 0.8))
		draw_rect(pip, Ui.GOLD if i < rank else Color(0.24, 0.2, 0.16))
