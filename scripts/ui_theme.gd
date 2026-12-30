extends RefCounted

const Graphics = preload("res://scripts/graphics.gd")
const Cfg = preload("res://scripts/config.gd")
const Items = preload("res://scripts/items.gd")

const STAT_NAMES := {"hp": "health", "dmg": "damage", "armor": "armour", "resist": "spell guard", "power": "spell power", "haste": "attack speed",
	"speed": "speed", "lifesteal": "life steal", "cdr": "shorter waits", "mana": "mana", "mana_regen": "mana a second", "hp_regen": "health a second"}
const GOLD := Color("#e8b84a")
const GOLD_DIM := Color("#8a6a2c")
const PARCHMENT := Color("#f3e6c8")
const INK := Color(0.07, 0.06, 0.05, 0.94)
const BODY := preload("res://ui/fonts/AlegreyaSans-Regular.ttf")
const BOLD := preload("res://ui/fonts/AlegreyaSans-Bold.ttf")
const TITLE := preload("res://ui/fonts/Cinzel.ttf")

const BUTTONS := {"normal": "button", "hover": "button_hover", "pressed": "button_pressed", "disabled": "button_disabled"}
# How much of a frame's rim keeps its size when it is stretched.
const FRAME_EDGE := {"panel": 24, "trough": 8}

static var _icons := {}
static var _status_from := {}
static var _frames := {}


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


# The picture of whatever puts status `id` on a unit, or nothing for one that needs no telling.
static func status_icon(id: String) -> Texture2D:
	if _status_from.is_empty():
		for faction in Cfg.FACTION_KEYS:
			for cls in Cfg.CLASS_KEYS:
				var kit := Cfg.hero(faction, cls)
				_note_statuses(kit["passive"], "%s/%s/passive" % [faction, cls])
				for k in 4:
					_note_statuses(kit["abilities"][k], "%s/%s/%d" % [faction, cls, k])
		for key in Items.ALL:
			_note_statuses(Items.ALL[key], "item/" + key)
	return icon(_status_from[id]) if _status_from.has(id) else null


static func _note_statuses(part: Variant, picture: String) -> void:
	if part is Array:
		for inner in part:
			_note_statuses(inner, picture)
	elif part is Dictionary:
		if part.get("do", "") == "status" and not _status_from.has(part["id"]):
			_status_from[part["id"]] = picture
		for inner in part.values():
			_note_statuses(inner, picture)


static func label(parent: Node, text: String, pixels := 18, tint := PARCHMENT, font: Font = null) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", pixels)
	l.add_theme_color_override("font_color", tint)
	if font != null:
		l.add_theme_font_override("font", font)
	parent.add_child(l)
	return l


static func heading(parent: Node, text: String, pixels := 15, weight := 600) -> Label:
	return label(parent, text, pixels, GOLD, title_font(weight))


static func button(parent: Node, text: String, on_press: Callable, height := 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size.y = height
	if on_press.is_valid():
		b.pressed.connect(on_press)
	parent.add_child(b)
	return b


static func row(parent: Node, gap := 4) -> HBoxContainer:
	return _box(HBoxContainer.new(), parent, gap)


static func column(parent: Node, gap := 4) -> VBoxContainer:
	return _box(VBoxContainer.new(), parent, gap)


static func _box(box: BoxContainer, parent: Node, gap: int) -> BoxContainer:
	box.add_theme_constant_override("separation", gap)
	parent.add_child(box)
	return box


static func grid(parent: Node, columns: int, gap: Vector2i) -> GridContainer:
	var g := GridContainer.new()
	g.columns = columns
	g.add_theme_constant_override("h_separation", gap.x)
	g.add_theme_constant_override("v_separation", gap.y)
	parent.add_child(g)
	return g


# Pushes whatever comes after it to the far end of a row or column.
static func gap(parent: Node) -> void:
	var filler := Control.new()
	filler.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filler.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(filler)


static func picture(parent: Node, key: String, side := 0.0) -> TextureRect:
	var pic := TextureRect.new()
	pic.texture = icon(key)
	pic.custom_minimum_size = Vector2(side, side)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(pic)
	return pic


# Makes a button the one to press.
static func gild(button: Button) -> void:
	button.add_theme_font_override("font", title_font(700))
	button.add_theme_font_size_override("font_size", 20)
	for state in ["normal", "pressed"]:
		button.add_theme_stylebox_override(state, frame("gold", 8))
	button.add_theme_stylebox_override("hover", frame("gold_hover", 8))
	for state in ["font_color", "font_hover_color", "font_pressed_color"]:
		button.add_theme_color_override(state, Color("#1c1206"))


# A painted, stretchable frame from ui/frames (tools/art/ui_frames.py).
static func frame(kind: String, margin := 10) -> StyleBoxTexture:
	var key := "%s %d" % [kind, margin]
	if _frames.has(key):
		return _frames[key]
	var sb := StyleBoxTexture.new()
	_frames[key] = sb
	sb.texture = load("res://ui/frames/%s.png" % kind)
	sb.set_texture_margin_all(FRAME_EDGE.get(kind, 14))
	sb.set_content_margin_all(margin)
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

	for cls in ["Button", "OptionButton"]:
		for state: String in BUTTONS:
			t.set_stylebox(state, cls, frame(BUTTONS[state], 9))
		t.set_stylebox("focus", cls, StyleBoxEmpty.new())
		t.set_font("font", cls, BOLD)
		t.set_color("font_color", cls, PARCHMENT)
		t.set_color("font_hover_color", cls, Color.WHITE)
		t.set_color("font_pressed_color", cls, GOLD)
		t.set_color("font_disabled_color", cls, Color(1, 1, 1, 0.35))

	var field := panel(GOLD_DIM, Color(0.05, 0.045, 0.04, 0.92), 4, 8)
	field.shadow_size = 0
	t.set_stylebox("normal", "LineEdit", field)
	var field_focus := field.duplicate()
	field_focus.border_color = GOLD
	t.set_stylebox("focus", "LineEdit", field_focus)
	t.set_color("font_color", "LineEdit", PARCHMENT)
	t.set_color("caret_color", "LineEdit", GOLD)

	t.set_stylebox("panel", "PanelContainer", frame("panel", 16))
	t.set_stylebox("panel", "PopupMenu", panel(GOLD_DIM, Color(0.09, 0.08, 0.07, 0.98), 4, 6))
	t.set_color("font_color", "PopupMenu", PARCHMENT)
	t.set_color("font_hover_color", "PopupMenu", GOLD)
	var hl := StyleBoxFlat.new()
	hl.bg_color = Color(0.91, 0.72, 0.29, 0.18)
	t.set_stylebox("hover", "PopupMenu", hl)

	t.set_stylebox("panel", "TooltipPanel", frame("plain", 12))
	t.set_color("font_color", "TooltipLabel", PARCHMENT)
	t.set_font("font", "TooltipLabel", BODY)
	t.set_font_size("font_size", "TooltipLabel", 16)

	t.set_stylebox("background", "ProgressBar", frame("trough", 3))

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
