extends Control

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Keybinds = preload("res://scripts/keybinds.gd")

const GOLD := Color("#facc15")
const PARCHMENT := Color("#f5e9cf")
const MULTI_MAX := 24

static var _icons := {}

var game
var cmd
var _gold_lbl: Label
var _supply_lbl: Label
var _upg_lbl: Label
var _idle_btn: Button
var _portrait: Tile
var _name_lbl: Label
var _info_lbl: Label
var _hp: ProgressBar
var _work: ProgressBar
var _queue_row: HBoxContainer
var _queue_tiles: Array = []
var _single: Control
var _empty: Label
var _multi: GridContainer
var _multi_tiles: Array = []
var _grid_buttons: Array = []
var _slots: Array = []
var _tip: PanelContainer
var _tip_lbl: RichTextLabel
var _groups_row: HBoxContainer
var _group_tiles: Array = []
var _hover := -1


static func icon(key: String) -> Texture2D:
	if not _icons.has(key):
		var path := "res://ui/icons/%s.png" % key.replace("/", "_")
		_icons[key] = load(path) if ResourceLoader.exists(path) else null
	return _icons[key]


static func panel_style(border := GOLD.darkened(0.35)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.08, 0.07, 0.92)
	sb.border_color = border
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(8)
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 6
	return sb


class Tile extends Control:
	var tex: Texture2D
	var text := ""
	var frac := -1.0
	var hp := -1.0
	var hotkey := ""
	var cost := ""
	var dim := false
	var lit := false

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.16, 0.14, 0.12))
		if tex != null:
			draw_texture_rect(tex, r.grow(-2), false, Color(1, 1, 1, 0.35) if dim else Color.WHITE)
		elif text != "":
			var f := ThemeDB.fallback_font
			var fs := int(size.y * 0.3)
			draw_string(f, Vector2(0, size.y * 0.5 + fs * 0.35), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs,
				Color(1, 1, 1, 0.4 if dim else 0.9))
		if frac >= 0.0:
			draw_rect(Rect2(0, size.y * (1.0 - frac), size.x, size.y * frac), Color(0.98, 0.8, 0.08, 0.28))
		if hp >= 0.0:
			var h := maxf(3.0, size.y * 0.07)
			draw_rect(Rect2(2, size.y - h - 2, size.x - 4, h), Color(0, 0, 0, 0.7))
			var col := Color("#4ade80") if hp > 0.5 else (Color("#facc15") if hp > 0.25 else Color("#f87171"))
			draw_rect(Rect2(2, size.y - h - 2, (size.x - 4) * hp, h), col)
		var f := ThemeDB.fallback_font
		if hotkey != "":
			draw_rect(Rect2(2, 2, 20, 18), Color(0, 0, 0, 0.7))
			draw_string(f, Vector2(2, 16), hotkey, HORIZONTAL_ALIGNMENT_CENTER, 20, 13, GOLD)
		if cost != "":
			var cw := f.get_string_size(cost, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
			draw_rect(Rect2(size.x - cw - 8, size.y - 20, cw + 6, 17), Color(0, 0, 0, 0.72))
			draw_string(f, Vector2(0, size.y - 6), cost, HORIZONTAL_ALIGNMENT_RIGHT, size.x - 5, 14,
				Color("#fca5a5") if dim else PARCHMENT)
		draw_rect(r, GOLD if lit else Color(0.45, 0.38, 0.25), false, 2.0 if lit else 1.0)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_resources()
	_build_bottom()
	_build_groups()
	cmd.selection_changed.connect(refresh)
	cmd.groups_changed.connect(_refresh_groups)


func _place(c: Control, preset: int, at: Vector2) -> void:
	c.set_anchors_preset(preset)
	c.offset_left = at.x
	c.offset_top = at.y
	c.offset_right = at.x + c.custom_minimum_size.x
	c.offset_bottom = at.y + c.custom_minimum_size.y


func _label(parent: Control, size := 18, col := PARCHMENT) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 3)
	parent.add_child(l)
	return l


func _build_resources() -> void:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", panel_style())
	_place(p, Control.PRESET_TOP_RIGHT, Vector2(-12, 8))
	p.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	add_child(p)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	p.add_child(hb)
	_gold_lbl = _label(hb, 20, GOLD)
	_gold_lbl.tooltip_text = "Gold: mined by workers, plus a trickle from the keep."
	_gold_lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	_supply_lbl = _label(hb, 20)
	_supply_lbl.tooltip_text = "Supply used / available. Build Supply Posts for more (max %d)." % Cfg.MAX_SUPPLY
	_supply_lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	_upg_lbl = _label(hb, 16, Color("#cbd5e1"))
	_upg_lbl.tooltip_text = "Weapons and armour upgrade levels."
	_upg_lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	_idle_btn = Button.new()
	_idle_btn.focus_mode = Control.FOCUS_NONE
	_idle_btn.tooltip_text = "Select the next idle worker."
	_idle_btn.pressed.connect(func(): cmd.select_idle_worker())
	hb.add_child(_idle_btn)


func _build_bottom() -> void:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", panel_style())
	p.custom_minimum_size = Vector2(800, 220)
	_place(p, Control.PRESET_CENTER_BOTTOM, Vector2(-560, -232))
	add_child(p)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	p.add_child(hb)

	var info := Control.new()
	info.custom_minimum_size = Vector2(470, 200)
	hb.add_child(info)
	_single = HBoxContainer.new()
	_single.add_theme_constant_override("separation", 12)
	_single.set_anchors_preset(Control.PRESET_FULL_RECT)
	info.add_child(_single)
	_portrait = Tile.new()
	_portrait.custom_minimum_size = Vector2(128, 128)
	_portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_single.add_child(_portrait)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_single.add_child(vb)
	_name_lbl = _label(vb, 22, GOLD)
	_hp = _bar(vb, Color("#22c55e"))
	_info_lbl = _label(vb, 15, Color(1, 1, 1, 0.8))
	_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_work = _bar(vb, GOLD)
	_queue_row = HBoxContainer.new()
	vb.add_child(_queue_row)
	for i in Cfg.QUEUE_MAX:
		var t := Tile.new()
		t.custom_minimum_size = Vector2(52, 52)
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		t.tooltip_text = "Click to cancel the last queued item."
		t.gui_input.connect(_on_queue_click)
		_queue_row.add_child(t)
		_queue_tiles.append(t)

	_empty = _label(info, 16, Color(1, 1, 1, 0.55))
	_empty.text = "Nothing selected.\nClick or drag over your units and buildings.\n%s selects an idle worker, %s the army, %s the keep." % [
		Keybinds.label("select_idle_worker"), Keybinds.label("select_army"), Keybinds.label("select_keep")]
	_multi = GridContainer.new()
	_multi.columns = 8
	_multi.set_anchors_preset(Control.PRESET_FULL_RECT)
	_multi.add_theme_constant_override("h_separation", 6)
	_multi.add_theme_constant_override("v_separation", 6)
	info.add_child(_multi)
	for i in MULTI_MAX:
		var t := Tile.new()
		t.custom_minimum_size = Vector2(52, 60)
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		t.gui_input.connect(_on_multi_click.bind(i))
		_multi.add_child(t)
		_multi_tiles.append(t)

	var sep := VSeparator.new()
	hb.add_child(sep)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	hb.add_child(grid)
	for i in 12:
		var t := Tile.new()
		t.custom_minimum_size = Vector2(64, 64)
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		t.gui_input.connect(_on_card_click.bind(i))
		t.mouse_entered.connect(hover.bind(i))
		t.mouse_exited.connect(func():
			if _hover == i:
				hover(-1))
		grid.add_child(t)
		_grid_buttons.append(t)

	_tip = PanelContainer.new()
	_tip.add_theme_stylebox_override("panel", panel_style(GOLD))
	_tip.custom_minimum_size = Vector2(300, 0)
	_place(_tip, Control.PRESET_CENTER_BOTTOM, Vector2(-60, -300))
	_tip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.visible = false
	add_child(_tip)
	_tip_lbl = RichTextLabel.new()
	_tip_lbl.bbcode_enabled = true
	_tip_lbl.fit_content = true
	_tip_lbl.custom_minimum_size = Vector2(300, 0)
	_tip_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.add_child(_tip_lbl)


func _build_groups() -> void:
	_groups_row = HBoxContainer.new()
	_groups_row.custom_minimum_size = Vector2(600, 54)
	_place(_groups_row, Control.PRESET_CENTER_BOTTOM, Vector2(-560, -292))
	_groups_row.add_theme_constant_override("separation", 6)
	add_child(_groups_row)
	for i in 10:
		var t := Tile.new()
		t.custom_minimum_size = Vector2(54, 54)
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		t.gui_input.connect(_on_group_click.bind(i))
		_groups_row.add_child(t)
		_group_tiles.append(t)
	_refresh_groups()


func _bar(parent: Control, col: Color) -> ProgressBar:
	var b := ProgressBar.new()
	b.custom_minimum_size = Vector2(0, 16)
	b.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = col
	fill.set_corner_radius_all(3)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.6)
	bg.set_corner_radius_all(3)
	b.add_theme_stylebox_override("fill", fill)
	b.add_theme_stylebox_override("background", bg)
	parent.add_child(b)
	return b


func refresh() -> void:
	var st: Array = cmd.stats()
	_gold_lbl.text = "Gold %d" % int(st[0])
	var blocked := int(st[1]) >= int(st[2])
	_supply_lbl.text = "Supply %d / %d" % [st[1], st[2]]
	_supply_lbl.add_theme_color_override("font_color", Color("#f87171") if blocked else PARCHMENT)
	_upg_lbl.text = "Weapons %d   Armour %d" % [st[3], st[4]]
	var idle: Array = cmd.idle_workers()
	_idle_btn.text = "Idle %d  [%s]" % [idle.size(), Keybinds.label("select_idle_worker")]
	_idle_btn.disabled = idle.is_empty()
	_refresh_selection()
	_refresh_card()


func _refresh_selection() -> void:
	var sel: Array = cmd.selected.filter(func(id: int) -> bool: return not cmd.vis(id).is_empty())
	_single.visible = sel.size() == 1
	_empty.visible = sel.is_empty()
	_multi.visible = sel.size() > 1
	if sel.size() > 1:
		for i in MULTI_MAX:
			var t: Tile = _multi_tiles[i]
			t.visible = i < sel.size()
			if t.visible:
				var v: Dictionary = cmd.vis(sel[i])
				t.tex = icon(cmd.icon_key(v))
				t.text = cmd.display_name(v).left(2)
				t.hp = clampf(v["hp"] / maxf(1.0, v["max_hp"]), 0.0, 1.0)
				t.tooltip_text = cmd.display_name(v)
				t.queue_redraw()
		return
	if sel.is_empty():
		return
	var v: Dictionary = cmd.vis(sel[0])
	_portrait.tex = icon(cmd.icon_key(v))
	_portrait.text = cmd.display_name(v).left(2)
	_portrait.queue_redraw()
	_name_lbl.text = cmd.display_name(v)
	_hp.visible = int(v["kind"]) != Sim.Kind.MINE
	_hp.max_value = maxf(1.0, v["max_hp"])
	_hp.value = v["hp"]
	_hp.tooltip_text = "%d / %d" % [v["hp"], v["max_hp"]]
	_info_lbl.text = _describe(v)
	_work.visible = false
	for t in _queue_tiles:
		t.visible = false
	if v["team"] != cmd.team():
		return
	var q: Array = cmd.queue_of(v["id"])
	if int(v["kind"]) == Sim.Kind.STRUCT and v["progress"] < 1.0:
		_work.visible = true
		_work.value = v["progress"] * 100.0
		_info_lbl.text = "Under construction: %d%%" % int(v["progress"] * 100.0)
	elif q[2] != "":
		_work.visible = true
		_work.value = float(q[3]) * 100.0
		_info_lbl.text = "Researching %s" % Cfg.UPGRADES[q[2]]["name"]
	elif not q[0].is_empty():
		_work.visible = true
		_work.value = float(q[1]) * 100.0
		_info_lbl.text = "Training %s" % cmd.unit_name(q[0][0])
		for i in q[0].size():
			var t: Tile = _queue_tiles[i]
			var role: String = q[0][i]
			t.visible = true
			t.tex = icon("%s/%s" % [cmd.faction(), Cfg.FACTION_UNITS[cmd.faction()][role]])
			t.text = cmd.unit_name(role).left(2)
			t.frac = float(q[1]) if i == 0 else -1.0
			t.queue_redraw()


func _describe(v: Dictionary) -> String:
	match int(v["kind"]):
		Sim.Kind.WORKER:
			var task := "Idle" if v["progress"] < -0.5 else ("Carrying gold" if v["progress"] > 0.5 else "Working")
			return "%s\n%s" % [task, Cfg.WORKER["desc"]]
		Sim.Kind.SOLDIER:
			var s: Dictionary = Cfg.SOLDIERS[v["sub"]]
			var fac: String = Cfg.TEAM_FACTIONS[v["team"]]
			var role_desc: String = Cfg.SUPPORT_ROLE[fac]["desc"] if v["sub"] == "support" else Cfg.ROLE_DESC[v["sub"]]
			return "Damage %d   Armour %d   Range %.1f\n%s" % [s["dmg"], s["armor"], s["range"], role_desc]
		Sim.Kind.STRUCT:
			return Cfg.STRUCTURES[v["sub"]]["desc"]
		Sim.Kind.KEEP:
			return "Trains workers. Lose it and the war is lost."
		Sim.Kind.MINE:
			return "Workers carry %d gold per trip." % int(Cfg.MINE_LOAD)
		Sim.Kind.TOWER:
			return "Lane defence."
	return ""


func _refresh_card() -> void:
	_slots = cmd.card()
	for i in 12:
		var t: Tile = _grid_buttons[i]
		var a: Dictionary = _slots[i]
		t.visible = true
		t.hotkey = Keybinds.label("card_%d" % (i + 1)) if not a.is_empty() else ""
		t.tex = icon(a["icon"]) if not a.is_empty() else null
		t.text = String(a.get("name", "")).left(2)
		t.cost = str(int(a["cost"])) if not a.is_empty() and a["cost"] > 0.0 else ""
		t.dim = not a.is_empty() and not a["enabled"]
		t.lit = not a.is_empty() and a["enabled"] and a["reason"] == ""
		t.modulate.a = 1.0 if not a.is_empty() else 0.35
		t.queue_redraw()
	if _hover >= 0:
		_show_tip()


func hover(i: int) -> void:
	_hover = i
	_show_tip()


func _show_tip() -> void:
	var a: Dictionary = _slots[_hover] if _hover >= 0 and _hover < _slots.size() else {}
	if a.is_empty():
		_tip.visible = false
		return
	var lines := ["[b][color=#facc15]%s[/color][/b]  [color=#94a3b8][%s][/color]" % [a["name"], Keybinds.label("card_%d" % (_hover + 1))]]
	var bits := []
	if a["cost"] > 0.0:
		bits.append("[color=#facc15]%d gold[/color]" % int(a["cost"]))
	if a["supply"] > 0:
		bits.append("%d supply" % a["supply"])
	if a["time"] > 0.0:
		bits.append("%ds" % int(a["time"]))
	if not bits.is_empty():
		lines.append("  ".join(bits))
	lines.append(a["desc"])
	if a["reason"] != "":
		lines.append("[color=#f87171]%s[/color]" % a["reason"])
	_tip_lbl.text = "\n".join(lines)
	_tip.visible = true


func _refresh_groups() -> void:
	for i in 10:
		var t: Tile = _group_tiles[i]
		var g: Array = cmd.groups[i]
		t.visible = not g.is_empty()
		if g.is_empty():
			continue
		var counts := {}
		for id in g:
			var k: String = cmd.icon_key(cmd.vis(id)) if not cmd.vis(id).is_empty() else ""
			counts[k] = counts.get(k, 0) + 1
		var top := ""
		for k in counts:
			if top == "" or counts[k] > counts[top]:
				top = k
		t.tex = icon(top)
		t.hotkey = Keybinds.label("group_%d" % ((i + 1) % 10))
		t.cost = "x%d" % g.size()
		t.tooltip_text = "Group %s: %d selected. Ctrl+key assigns, key selects, double-tap centres." % [t.hotkey, g.size()]
		t.queue_redraw()


func _on_card_click(event: InputEvent, i: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var a: Dictionary = _slots[i] if i < _slots.size() else {}
		if not a.is_empty() and a["enabled"]:
			a["run"].call()
		accept_event()


func _on_queue_click(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		cmd.cancel_last(cmd.selected_of(cmd.BUILDING_KINDS))
		accept_event()


func _on_multi_click(event: InputEvent, i: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var id: int = cmd.selected[i]
		if event.shift_pressed:
			var next: Array = cmd.selected.duplicate()
			next.erase(id)
			cmd.select(next)
		else:
			cmd.select([id])
		accept_event()


func _on_group_click(event: InputEvent, i: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		cmd.use_group(i, false, event.shift_pressed)
		if event.double_click:
			cmd.centre_on(cmd.groups[i])
		accept_event()
