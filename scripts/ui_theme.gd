extends RefCounted

const Graphics = preload("res://scripts/graphics.gd")

const GOLD := Color("#e8b84a")
const GOLD_DIM := Color("#8a6a2c")
const PARCHMENT := Color("#f3e6c8")
const INK := Color(0.07, 0.06, 0.05, 0.94)
const BODY := preload("res://ui/fonts/AlegreyaSans-Regular.ttf")
const BOLD := preload("res://ui/fonts/AlegreyaSans-Bold.ttf")
const TITLE := preload("res://ui/fonts/Cinzel.ttf")


static var _icons := {}


static func icon(key: String) -> Texture2D:
	if not _icons.has(key):
		var path := "res://ui/icons/%s.png" % key.replace("/", "_")
		_icons[key] = load(path) if ResourceLoader.exists(path) else null
	return _icons[key]


static func panel(border := GOLD_DIM, bg := INK, radius := 6, margin := 10) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 8
	return sb


static func title_font(weight := 700) -> FontVariation:
	var f := FontVariation.new()
	f.base_font = TITLE
	f.variation_opentype = {"wght": weight}
	return f


static func install() -> void:
	var t := ThemeDB.get_default_theme()
	t.merge_with(build())
	t.default_font = BODY
	t.default_font_size = 18
	ThemeDB.fallback_font = BODY


static func build() -> Theme:
	var t := Theme.new()
	t.default_font = BODY
	t.default_font_size = 18
	t.set_color("font_color", "Label", PARCHMENT)
	t.set_color("font_outline_color", "Label", Color(0, 0, 0, 0.85))

	var normal := panel(GOLD_DIM, Color(0.13, 0.11, 0.09, 0.95), 4, 8)
	normal.shadow_size = 0
	var hover := normal.duplicate()
	hover.border_color = GOLD
	hover.bg_color = Color(0.2, 0.16, 0.11, 0.97)
	var pressed := hover.duplicate()
	pressed.bg_color = Color(0.3, 0.22, 0.12)
	var disabled := normal.duplicate()
	disabled.border_color = Color(0.3, 0.27, 0.22)
	disabled.bg_color = Color(0.1, 0.09, 0.08, 0.8)
	for cls in ["Button", "OptionButton"]:
		t.set_stylebox("normal", cls, normal)
		t.set_stylebox("hover", cls, hover)
		t.set_stylebox("pressed", cls, pressed)
		t.set_stylebox("disabled", cls, disabled)
		t.set_stylebox("focus", cls, StyleBoxEmpty.new())
		t.set_font("font", cls, BOLD)
		t.set_color("font_color", cls, PARCHMENT)
		t.set_color("font_hover_color", cls, Color.WHITE)
		t.set_color("font_pressed_color", cls, GOLD)
		t.set_color("font_disabled_color", cls, Color(1, 1, 1, 0.35))

	var field := normal.duplicate()
	field.bg_color = Color(0.05, 0.045, 0.04, 0.9)
	t.set_stylebox("normal", "LineEdit", field)
	var field_focus := field.duplicate()
	field_focus.border_color = GOLD
	t.set_stylebox("focus", "LineEdit", field_focus)
	t.set_color("font_color", "LineEdit", PARCHMENT)
	t.set_color("caret_color", "LineEdit", GOLD)

	t.set_stylebox("panel", "PanelContainer", panel())
	t.set_stylebox("panel", "PopupMenu", panel(GOLD_DIM, Color(0.09, 0.08, 0.07, 0.98), 4, 6))
	t.set_color("font_color", "PopupMenu", PARCHMENT)
	t.set_color("font_hover_color", "PopupMenu", GOLD)
	var hl := StyleBoxFlat.new()
	hl.bg_color = Color(0.91, 0.72, 0.29, 0.18)
	t.set_stylebox("hover", "PopupMenu", hl)

	var tip := panel(GOLD, Color(0.07, 0.06, 0.05, 0.97), 4, 8)
	tip.shadow_size = 4
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", PARCHMENT)
	t.set_font("font", "TooltipLabel", BODY)
	t.set_font_size("font_size", "TooltipLabel", 16)

	var bar_bg := StyleBoxFlat.new()
	bar_bg.bg_color = Color(0, 0, 0, 0.6)
	bar_bg.set_corner_radius_all(3)
	t.set_stylebox("background", "ProgressBar", bar_bg)

	t.set_stylebox("panel", "ItemList", field)
	t.set_color("font_color", "ItemList", PARCHMENT)
	t.set_stylebox("separator", "VSeparator", _line(true))
	t.set_stylebox("separator", "HSeparator", _line(false))
	t.set_font("normal_font", "RichTextLabel", BODY)
	t.set_font("bold_font", "RichTextLabel", BOLD)
	t.set_color("default_color", "RichTextLabel", PARCHMENT)
	return t


static func _line(vertical: bool) -> StyleBoxLine:
	var l := StyleBoxLine.new()
	l.color = Color(GOLD_DIM, 0.6)
	l.thickness = 2
	l.vertical = vertical
	return l


# Makes `button` show the picture quality and step through it.
static func graphics_button(button: Button) -> void:
	var show := func(): button.text = "Graphics: %s" % Graphics.NAMES[Graphics.level()]
	button.pressed.connect(func():
		Graphics.cycle(button.get_tree())
		show.call())
	show.call()
