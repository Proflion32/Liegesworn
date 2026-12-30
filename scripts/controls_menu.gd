extends "res://scripts/settings_window.gd"

const Keybinds = preload("res://scripts/keybinds.gd")

var _waiting := []
var _buttons := {}


func _ready() -> void:
	var body := _open("Controls", Vector2(640, 620), 8, _reset)
	for note in ["Click a key to change it, then press the new key. Esc cancels, Backspace clears.",
			"Right-click: move or attack   ·   Shift + order: queue it   ·   Shift + click: add to selection   ·   Double-click: select all of that type   ·   Ctrl + number: save a group"]:
		Ui.label(body, note, 18, Color(1, 1, 1, 0.65)).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(scroll)
	var grid := Ui.grid(scroll, 3, Vector2i(12, 4))
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var section := ""
	for a in Keybinds.ACTIONS:
		if a[1] != section:
			section = a[1]
			for i in 3:
				Ui.label(grid, section if i == 0 else "", 18, Ui.GOLD)
		Ui.label(grid, a[2]).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for i in 2:
			var b := Ui.button(grid, "", _start_capture.bind(a[0], i), 30)
			b.custom_minimum_size.x = 120
			b.focus_mode = Control.FOCUS_NONE
			_buttons[[a[0], i]] = b
	_refresh()


func _reset() -> void:
	Keybinds.reset_all()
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
