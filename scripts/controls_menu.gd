extends PanelContainer

const Keybinds = preload("res://scripts/keybinds.gd")
const Ui = preload("res://scripts/ui_theme.gd")

signal closed

var _waiting := []
var _buttons := {}
var _hint: Label


func _ready() -> void:
	var style := Ui.panel(Ui.GOLD)
	style.bg_color.a = 1.0
	add_theme_stylebox_override("panel", style)
	custom_minimum_size = Vector2(640, 620)
	set_anchors_preset(Control.PRESET_CENTER)
	offset_left = -320
	offset_top = -310
	offset_right = 320
	offset_bottom = 310
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	add_child(vb)
	var title := Label.new()
	title.text = "Controls"
	title.add_theme_font_override("font", Ui.title_font(700))
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", Ui.GOLD)
	vb.add_child(title)
	_hint = Label.new()
	_hint.text = "Click a key to change it, then press the new key. Esc cancels, Backspace clears."
	_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.65))
	vb.add_child(_hint)
	var mouse := Label.new()
	mouse.text = "Right-click: move or attack   ·   Shift + order: queue it   ·   Shift + click: add to selection   ·   Double-click: select all of that type   ·   Ctrl + number: save a group"
	mouse.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mouse.add_theme_color_override("font_color", Color(1, 1, 1, 0.65))
	vb.add_child(mouse)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 12)
	scroll.add_child(grid)
	var section := ""
	for a in Keybinds.ACTIONS:
		if a[1] != section:
			section = a[1]
			for i in 3:
				var head := Label.new()
				head.text = section if i == 0 else ""
				head.add_theme_color_override("font_color", Ui.GOLD)
				grid.add_child(head)
		var name_lbl := Label.new()
		name_lbl.text = a[2]
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(name_lbl)
		for i in 2:
			var b := Button.new()
			b.custom_minimum_size = Vector2(120, 30)
			b.focus_mode = Control.FOCUS_NONE
			b.pressed.connect(_start_capture.bind(a[0], i))
			grid.add_child(b)
			_buttons[[a[0], i]] = b
	var hb := HBoxContainer.new()
	vb.add_child(hb)
	var reset := Button.new()
	reset.text = "Reset to defaults"
	reset.pressed.connect(func():
		Keybinds.reset_all()
		_refresh())
	hb.add_child(reset)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(spacer)
	var done := Button.new()
	done.text = "Done"
	done.custom_minimum_size = Vector2(120, 0)
	done.pressed.connect(func():
		closed.emit()
		queue_free())
	hb.add_child(done)
	_refresh()


func _refresh() -> void:
	for k in _buttons:
		var codes := Keybinds.keys(k[0])
		_buttons[k].text = Keybinds.key_name(codes[k[1]]) if codes.size() > k[1] else "-"
		_buttons[k].modulate = Color.WHITE
	for a in Keybinds.ACTIONS:
		for code in Keybinds.keys(a[0]):
			for b in Keybinds.ACTIONS:
				if b[0] != a[0] and b[1] == a[1] and code in Keybinds.keys(b[0]):
					for i in 2:
						if Keybinds.keys(a[0]).size() > i and Keybinds.keys(a[0])[i] == code:
							_buttons[[a[0], i]].modulate = Color("#fca5a5")


func _start_capture(action: String, index: int) -> void:
	_waiting = [action, index]
	_buttons[[action, index]].text = "press a key..."


func _input(event: InputEvent) -> void:
	if _waiting.is_empty() or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := (event as InputEventKey).physical_keycode
	get_viewport().set_input_as_handled()
	if key == KEY_BACKSPACE:
		Keybinds.set_key(_waiting[0], _waiting[1], KEY_NONE)
	elif key != KEY_ESCAPE:
		Keybinds.set_key(_waiting[0], _waiting[1], key)
	_waiting = []
	_refresh()
