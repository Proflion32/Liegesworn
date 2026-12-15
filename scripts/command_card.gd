extends Control

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Keybinds = preload("res://scripts/keybinds.gd")
const Ui = preload("res://scripts/ui_theme.gd")

const MULTI_MAX := 21
const CONSOLE_W := 1000.0
const CONSOLE_H := 228.0

var game
var cmd
var minimap: Control
var _gold_lbl: Label
var _supply_lbl: Label
var _idle_btn: Button
var _portrait: Tile
var _name_lbl: Label
var _info_lbl: Label
var _hp: ProgressBar
var _work: ProgressBar
var _queue_tiles: Array = []
var _single: Control
var _empty: Label
var _multi: GridContainer
var _multi_tiles: Array = []
var _grid_buttons: Array = []
var _slots: Array = []
var _tip: PanelContainer
var _tip_lbl: RichTextLabel
var _group_tiles: Array = []
var _hover := -1


class Tile extends Control:
	var tex: Texture2D
	var text := ""
	var frac := -1.0
	var hp := -1.0
	var hotkey := ""
	var badge := ""
	var dim := false
	var lit := false

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.12, 0.1, 0.08))
		draw_rect(Rect2(0, 0, size.x, size.y * 0.5), Color(1, 1, 1, 0.03))
		if tex != null:
			draw_texture_rect(tex, r.grow(-2), false, Color(1, 1, 1, 0.3) if dim else Color.WHITE)
		elif text != "":
			var fs := int(size.y * 0.3)
			draw_string(Ui.BOLD, Vector2(0, size.y * 0.5 + fs * 0.35), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs,
				Color(1, 1, 1, 0.4 if dim else 0.9))
		if frac >= 0.0:
			draw_rect(Rect2(0, size.y * (1.0 - frac), size.x, size.y * frac), Color(0.98, 0.8, 0.08, 0.28))
		if hp >= 0.0:
			var h := maxf(3.0, size.y * 0.07)
			draw_rect(Rect2(2, size.y - h - 2, size.x - 4, h), Color(0, 0, 0, 0.7))
			var col := Color("#4ade80") if hp > 0.5 else (Color("#facc15") if hp > 0.25 else Color("#f87171"))
			draw_rect(Rect2(2, size.y - h - 2, (size.x - 4) * hp, h), col)
		var f := Ui.BOLD
		if hotkey != "":
			var hw := maxf(18.0, f.get_string_size(hotkey, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 6)
			draw_rect(Rect2(2, 2, hw, 17), Color(0, 0, 0, 0.75))
			draw_string(f, Vector2(2, 15), hotkey, HORIZONTAL_ALIGNMENT_CENTER, hw, 13, Ui.GOLD)
		if badge != "":
			var bw := f.get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
			draw_rect(Rect2(size.x - bw - 8, size.y - 20, bw + 6, 18), Color(0, 0, 0, 0.75))
			draw_string(f, Vector2(0, size.y - 6), badge, HORIZONTAL_ALIGNMENT_RIGHT, size.x - 5, 14,
				Color("#fca5a5") if dim else Ui.PARCHMENT)
		draw_rect(r, Ui.GOLD if lit else Color(0.42, 0.34, 0.2), false, 2.0 if lit else 1.0)


class Ornament extends Control:
	func _draw() -> void:
		draw_line(Vector2(12, 0), Vector2(size.x - 12, 0), Ui.GOLD, 2.0)
		for c in [Vector2(0, 0), Vector2(size.x, 0)]:
			var pts := PackedVector2Array([c + Vector2(0, -9), c + Vector2(9, 0), c + Vector2(0, 9), c + Vector2(-9, 0)])
			draw_colored_polygon(pts, Ui.GOLD)
			draw_polyline(pts + PackedVector2Array([pts[0]]), Color(0.2, 0.13, 0.04), 1.5)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_resources()
	_build_console()
	_build_groups()
	cmd.selection_changed.connect(refresh)
	cmd.groups_changed.connect(_refresh_groups)


func _place(c: Control, preset: int, at: Vector2, grow_left := false) -> void:
	c.set_anchors_preset(preset)
	c.offset_left = at.x
	c.offset_top = at.y
	c.offset_right = at.x + c.custom_minimum_size.x
	c.offset_bottom = at.y + c.custom_minimum_size.y
	if grow_left:
		c.grow_horizontal = Control.GROW_DIRECTION_BEGIN


func _label(parent: Control, size := 18, col := Ui.PARCHMENT, bold := false) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	if bold:
		l.add_theme_font_override("font", Ui.BOLD)
	parent.add_child(l)
	return l


func _icon_rect(parent: Control, key: String, px: float) -> TextureRect:
	var t := TextureRect.new()
	t.texture = Ui.icon(key)
	t.custom_minimum_size = Vector2(px, px)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(t)
	return t


func _build_resources() -> void:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Ui.panel(Ui.GOLD_DIM, Ui.INK, 6, 6))
	_place(p, Control.PRESET_TOP_RIGHT, Vector2(-12, 6), true)
	add_child(p)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	p.add_child(hb)
	var gold_box := HBoxContainer.new()
	gold_box.tooltip_text = "Gold: mined by workers, plus a trickle from the keep."
	hb.add_child(gold_box)
	_icon_rect(gold_box, "env/gold-sack", 34)
	_gold_lbl = _label(gold_box, 22, Ui.GOLD, true)
	_gold_lbl.custom_minimum_size = Vector2(56, 0)
	hb.add_child(VSeparator.new())
	var supply_box := HBoxContainer.new()
	supply_box.tooltip_text = "Supply used / available. Supply Posts raise it (max %d)." % Cfg.MAX_SUPPLY
	hb.add_child(supply_box)
	_icon_rect(supply_box, Cfg.TEAM_FACTIONS[game.my_team] + "/supply", 34)
	_supply_lbl = _label(supply_box, 22, Ui.PARCHMENT, true)
	_supply_lbl.custom_minimum_size = Vector2(64, 0)
	hb.add_child(VSeparator.new())
	_idle_btn = Button.new()
	_idle_btn.focus_mode = Control.FOCUS_NONE
	_idle_btn.icon = Ui.icon(Cfg.TEAM_FACTIONS[game.my_team] + "/worker")
	_idle_btn.expand_icon = true
	_idle_btn.custom_minimum_size = Vector2(84, 36)
	_idle_btn.pressed.connect(func(): cmd.select_idle_worker())
	hb.add_child(_idle_btn)


func _build_console() -> void:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Ui.panel(Ui.GOLD_DIM, Ui.INK, 8, 10))
	p.custom_minimum_size = Vector2(CONSOLE_W, CONSOLE_H)
	_place(p, Control.PRESET_CENTER_BOTTOM, Vector2(-CONSOLE_W / 2.0, -CONSOLE_H - 6))
	add_child(p)
	var orn := Ornament.new()
	orn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	orn.custom_minimum_size = Vector2(CONSOLE_W - 24, 0)
	_place(orn, Control.PRESET_CENTER_BOTTOM, Vector2(-CONSOLE_W / 2.0 + 12, -CONSOLE_H - 6))
	add_child(orn)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	p.add_child(hb)

	minimap.get_parent().remove_child(minimap)
	minimap.set_anchors_preset(Control.PRESET_TOP_LEFT)
	minimap.custom_minimum_size = Vector2(204, 204)
	minimap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	minimap.clip_contents = true
	hb.add_child(minimap)
	hb.add_child(VSeparator.new())

	var info := Control.new()
	info.custom_minimum_size = Vector2(430, 204)
	hb.add_child(info)
	_single = HBoxContainer.new()
	_single.add_theme_constant_override("separation", 12)
	_single.set_anchors_preset(Control.PRESET_FULL_RECT)
	info.add_child(_single)
	_portrait = Tile.new()
	_portrait.custom_minimum_size = Vector2(120, 120)
	_portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_single.add_child(_portrait)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_single.add_child(vb)
	_name_lbl = _label(vb, 22, Ui.GOLD)
	_name_lbl.add_theme_font_override("font", Ui.title_font(700))
	_hp = _bar(vb, Color("#22c55e"))
	_info_lbl = _label(vb, 16, Color(Ui.PARCHMENT, 0.8))
	_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_work = _bar(vb, Ui.GOLD)
	var queue_row := HBoxContainer.new()
	vb.add_child(queue_row)
	for i in Cfg.QUEUE_MAX:
		var t := Tile.new()
		t.custom_minimum_size = Vector2(50, 50)
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		t.tooltip_text = "Click to cancel the last queued item."
		t.gui_input.connect(_on_queue_click)
		queue_row.add_child(t)
		_queue_tiles.append(t)
	_empty = _label(info, 16, Color(Ui.PARCHMENT, 0.55))
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD
	_empty.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_multi = GridContainer.new()
	_multi.columns = 7
	_multi.set_anchors_preset(Control.PRESET_FULL_RECT)
	_multi.add_theme_constant_override("h_separation", 6)
	_multi.add_theme_constant_override("v_separation", 6)
	info.add_child(_multi)
	for i in MULTI_MAX:
		var t := Tile.new()
		t.custom_minimum_size = Vector2(56, 62)
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		t.gui_input.connect(_on_multi_click.bind(i))
		_multi.add_child(t)
		_multi_tiles.append(t)

	hb.add_child(VSeparator.new())
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 5)
	grid.add_theme_constant_override("v_separation", 5)
	grid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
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
	_tip.add_theme_stylebox_override("panel", Ui.panel(Ui.GOLD, Color(0.07, 0.06, 0.05, 0.97), 6, 10))
	_tip.custom_minimum_size = Vector2(300, 0)
	_place(_tip, Control.PRESET_CENTER_BOTTOM, Vector2(CONSOLE_W / 2.0 - 300, -CONSOLE_H - 16))
	_tip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.visible = false
	add_child(_tip)
	_tip_lbl = RichTextLabel.new()
	_tip_lbl.bbcode_enabled = true
	_tip_lbl.fit_content = true
	_tip_lbl.custom_minimum_size = Vector2(280, 0)
	_tip_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.add_child(_tip_lbl)


func _build_groups() -> void:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(600, 52)
	_place(row, Control.PRESET_CENTER_BOTTOM, Vector2(-CONSOLE_W / 2.0 + 230, -CONSOLE_H - 66))
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	for i in 10:
		var t := Tile.new()
		t.custom_minimum_size = Vector2(52, 52)
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		t.gui_input.connect(_on_group_click.bind(i))
		row.add_child(t)
		_group_tiles.append(t)
	_refresh_groups()


func _bar(parent: Control, col: Color) -> ProgressBar:
	var b := ProgressBar.new()
	b.custom_minimum_size = Vector2(0, 14)
	b.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = col
	fill.set_corner_radius_all(3)
	b.add_theme_stylebox_override("fill", fill)
	parent.add_child(b)
	return b


func refresh() -> void:
	var st: Array = cmd.stats()
	_gold_lbl.text = str(int(st[0]))
	var blocked := int(st[1]) >= int(st[2])
	_supply_lbl.text = "%d/%d" % [st[1], st[2]]
	_supply_lbl.add_theme_color_override("font_color", Color("#f87171") if blocked else Ui.PARCHMENT)
	var idle: Array = cmd.idle_workers()
	_idle_btn.text = str(idle.size())
	_idle_btn.disabled = idle.is_empty()
	_idle_btn.tooltip_text = "%d idle workers. Click or press %s to select the next one." % [idle.size(), Keybinds.label("select_idle_worker")]
	_refresh_selection()
	_refresh_card()


func _refresh_selection() -> void:
	var sel: Array = cmd.selected.filter(func(id: int) -> bool: return not cmd.vis(id).is_empty())
	_single.visible = sel.size() == 1
	_multi.visible = sel.size() > 1
	_empty.visible = sel.is_empty()
	if sel.is_empty():
		_empty.text = ("Left-click or drag to select. Right-click to move, attack, gather or help build.\n\n"
			+ "%s idle worker    %s army    %s keep\nShift queues orders. Ctrl+number sets a control group, number selects it.") % [
			Keybinds.label("select_idle_worker"), Keybinds.label("select_army"), Keybinds.label("select_keep")]
		return
	if sel.size() > 1:
		for i in MULTI_MAX:
			var t: Tile = _multi_tiles[i]
			t.visible = i < sel.size()
			if t.visible:
				var v: Dictionary = cmd.vis(sel[i])
				t.tex = Ui.icon(cmd.icon_key(v))
				t.text = cmd.display_name(v).left(2)
				t.hp = clampf(v["hp"] / maxf(1.0, v["max_hp"]), 0.0, 1.0)
				t.tooltip_text = cmd.display_name(v)
				t.queue_redraw()
		return
	var v: Dictionary = cmd.vis(sel[0])
	_portrait.tex = Ui.icon(cmd.icon_key(v))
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
			t.tex = Ui.icon("%s/%s" % [cmd.faction(), Cfg.FACTION_UNITS[cmd.faction()][role]])
			t.text = cmd.unit_name(role).left(2)
			t.frac = float(q[1]) if i == 0 else -1.0
			t.queue_redraw()


func _describe(v: Dictionary) -> String:
	var st: Array = cmd.stats()
	match int(v["kind"]):
		Sim.Kind.WORKER:
			var task := "Idle" if v["progress"] < -0.5 else ("Carrying gold" if v["progress"] > 0.5 else "Working")
			return "%s\n%s" % [task, Cfg.WORKER["desc"]]
		Sim.Kind.SOLDIER:
			var s: Dictionary = Cfg.SOLDIERS[v["sub"]]
			var fac: String = Cfg.TEAM_FACTIONS[v["team"]]
			var role_desc: String = Cfg.SUPPORT_ROLE[fac]["desc"] if v["sub"] == "support" else Cfg.ROLE_DESC[v["sub"]]
			var ups := "  (upgrades %d/%d)" % [st[3], st[4]] if v["team"] == cmd.team() else ""
			return "Damage %d   Armour %d   Range %.1f%s\n%s" % [s["dmg"], s["armor"], s["range"], ups, role_desc]
		Sim.Kind.STRUCT:
			if v["sub"] == "workshop" and v["team"] == cmd.team():
				return "%s\nWeapons level %d, armour level %d." % [Cfg.STRUCTURES["workshop"]["desc"], st[3], st[4]]
			return Cfg.STRUCTURES[v["sub"]]["desc"]
		Sim.Kind.KEEP:
			return "Trains workers. Lose it and the war is lost."
		Sim.Kind.MINE:
			return "Workers carry %d gold per trip." % int(Cfg.MINE_LOAD)
		Sim.Kind.CREEP:
			return "Neutral monster. Worth %d gold. Respawns %ds after its camp is cleared." % [Cfg.CREEPS[v["sub"]]["bounty"], Cfg.CREEP_RESPAWN]
		Sim.Kind.TOWER:
			return "Lane defence."
	return ""


func _refresh_card() -> void:
	_slots = cmd.card()
	for i in 12:
		var t: Tile = _grid_buttons[i]
		var a: Dictionary = _slots[i]
		t.hotkey = Keybinds.label("card_%d" % (i + 1)) if not a.is_empty() else ""
		t.tex = Ui.icon(a["icon"]) if not a.is_empty() else null
		t.text = String(a.get("name", "")).left(2)
		t.badge = str(int(a["cost"])) if not a.is_empty() and a["cost"] > 0.0 else ""
		t.dim = not a.is_empty() and not a["enabled"]
		t.lit = not a.is_empty() and a["enabled"] and a["reason"] == ""
		t.modulate.a = 1.0 if not a.is_empty() else 0.3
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
	var lines := ["[b][color=#e8b84a]%s[/color][/b]  [color=#94a3b8][%s][/color]" % [a["name"], Keybinds.label("card_%d" % (_hover + 1))]]
	var bits := []
	if a["cost"] > 0.0:
		bits.append("[color=#e8b84a]%d gold[/color]" % int(a["cost"]))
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
		t.tex = Ui.icon(top)
		t.hotkey = Keybinds.label("group_%d" % ((i + 1) % 10))
		t.badge = str(g.size())
		t.tooltip_text = "Group %s: %d. Ctrl+key assigns, key selects, double-tap centres." % [t.hotkey, g.size()]
		t.queue_redraw()


func _on_card_click(event: InputEvent, i: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var a: Dictionary = _slots[i] if i < _slots.size() else {}
		if not a.is_empty() and a["enabled"]:
			UiSound.play("ui_click")
			a["run"].call()
		elif not a.is_empty():
			game.hud.alert(a["reason"])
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
