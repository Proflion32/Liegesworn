extends Control

const Ui = preload("res://scripts/ui_theme.gd")

# A framed bar with its numbers written on it; what was just lost lingers a moment.

const LAG := 1.8

var color: Color
var value := 0.0
var most := 1.0
var shield := 0.0
var words := ""
var _shown := 0.0


func _init(tint: Color, height: float) -> void:
	color = tint
	custom_minimum_size = Vector2(0, height)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func fill(now: float, out_of: float, label := "", extra := 0.0) -> void:
	value = now
	most = maxf(out_of, 1.0)
	words = label
	shield = extra


func _process(delta: float) -> void:
	_shown = maxf(value / most, _shown - delta / LAG)
	queue_redraw()


func _draw() -> void:
	draw_style_box(Ui.frame("trough", 0), Rect2(Vector2.ZERO, size))
	var inner := Rect2(Vector2.ZERO, size).grow(-2.0)
	var full := minf(inner.size.x, inner.size.x * value / most)
	draw_rect(Rect2(inner.position, Vector2(inner.size.x * minf(_shown, 1.0), inner.size.y)), Color("#f7e7c0", 0.6))
	draw_rect(Rect2(inner.position, Vector2(full, inner.size.y)), color.darkened(0.25))
	draw_rect(Rect2(inner.position, Vector2(full, inner.size.y * 0.62)), color)
	draw_rect(Rect2(inner.position, Vector2(full, inner.size.y * 0.22)), color.lightened(0.35))
	if shield > 0.0:
		var wide := minf(inner.size.x * shield / most, inner.size.x)
		var from := minf(full, inner.size.x - wide)
		draw_rect(Rect2(inner.position + Vector2(from, 0), Vector2(wide, inner.size.y)), Color("#e9eef5", 0.8))
	if words != "":
		var pixels := int(size.y * 0.78)
		var at := Vector2(0, size.y * 0.5 + pixels * 0.34)
		draw_string_outline(Ui.BOLD, at, words, HORIZONTAL_ALIGNMENT_CENTER, size.x, pixels, 4, Color(0, 0, 0, 0.8))
		draw_string(Ui.BOLD, at, words, HORIZONTAL_ALIGNMENT_CENTER, size.x, pixels, Color.WHITE)
