extends Control

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Keybinds = preload("res://scripts/keybinds.gd")
const Ui = preload("res://scripts/ui_theme.gd")
const Tile = preload("res://scripts/icon_slot.gd")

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


static func _left_click(event: InputEvent) -> bool:
	return event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT


func _tile(parent: Control, side: float, on_input: Callable) -> Tile:
	var tile: Tile = Tile.add(parent, side)
	tile.gui_input.connect(on_input)
	return tile


func _build_resources() -> void:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Ui.frame("plain", 8))
	_place(p, Control.PRESET_TOP_RIGHT, Vector2(-12, 6), true)
	add_child(p)
	var row := Ui.row(p, 8)
	_gold_lbl = _resource(row, "env/gold-sack", Ui.GOLD, "Gold: mined by workers, plus a trickle from the keep.")
	_supply_lbl = _resource(row, cmd.faction() + "/supply", Ui.PARCHMENT, "Supply used / available. Supply Posts raise it (max %d)." % Cfg.MAX_SUPPLY)
	_idle_btn = Ui.button(row, "", cmd.select_idle_worker)
	_idle_btn.focus_mode = Control.FOCUS_NONE
	_idle_btn.icon = Ui.icon(cmd.faction() + "/worker")
	_idle_btn.expand_icon = true
	_idle_btn.custom_minimum_size = Vector2(84, 36)


func _resource(row: Control, icon: String, tint: Color, tip: String) -> Label:
	var box := Ui.row(row)
	box.tooltip_text = tip
	Ui.picture(box, icon, 34)
	var amount := Ui.label(box, "", 22, tint, Ui.BOLD)
	amount.custom_minimum_size = Vector2(60, 0)
	row.add_child(VSeparator.new())
	return amount


func _build_console() -> void:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Ui.frame("panel", 12))
	p.custom_minimum_size = Vector2(CONSOLE_W, CONSOLE_H)
	_place(p, Control.PRESET_CENTER_BOTTOM, Vector2(-CONSOLE_W / 2.0, -CONSOLE_H - 6))
	add_child(p)
	var row := Ui.row(p, 12)

	minimap.get_parent().remove_child(minimap)
	minimap.set_anchors_preset(Control.PRESET_TOP_LEFT)
	minimap.custom_minimum_size = Vector2(204, 204)
	minimap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	minimap.clip_contents = true
	row.add_child(minimap)
	row.add_child(VSeparator.new())

	var info := Control.new()
	info.custom_minimum_size = Vector2(430, 204)
	row.add_child(info)
	_single = Ui.row(info, 12)
	_single.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_portrait = Tile.add(_single, 120)
	_portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var words := Ui.column(_single)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_lbl = Ui.heading(words, "", 22, 700)
	_hp = _bar(words, Color("#22c55e"))
	_info_lbl = Ui.label(words, "", 16, Color(Ui.PARCHMENT, 0.8))
	_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	_work = _bar(words, Ui.GOLD)
	var queue := Ui.row(words)
	for i in Cfg.QUEUE_MAX:
		_queue_tiles.append(_tile(queue, 50, _on_queue_click))
		_queue_tiles[i].tooltip_text = "Click to cancel the last queued item."
	_empty = Ui.label(info, "", 16, Color(Ui.PARCHMENT, 0.55))
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD
	_empty.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_multi = Ui.grid(info, 7, Vector2i(6, 6))
	_multi.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for i in MULTI_MAX:
		_multi_tiles.append(_tile(_multi, 56, _on_multi_click.bind(i)))

	row.add_child(VSeparator.new())
	var grid := Ui.grid(row, 4, Vector2i(5, 5))
	grid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for i in 12:
		var t := _tile(grid, 64, _on_card_click.bind(i))
		t.mouse_entered.connect(hover.bind(i))
		t.mouse_exited.connect(func():
			if _hover == i:
				hover(-1))
		_grid_buttons.append(t)

	_tip = PanelContainer.new()
	_tip.add_theme_stylebox_override("panel", Ui.frame("plain", 12))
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
	var row := Ui.row(self, 6)
	row.custom_minimum_size = Vector2(600, 52)
	_place(row, Control.PRESET_CENTER_BOTTOM, Vector2(-CONSOLE_W / 2.0 + 230, -CONSOLE_H - 66))
	for i in 10:
		_group_tiles.append(_tile(row, 52, _on_group_click.bind(i)))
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
				_show_face(t, v)
				t.hp = clampf(v["hp"] / maxf(1.0, v["max_hp"]), 0.0, 1.0)
				t.tooltip_text = cmd.display_name(v)
		return
	var v: Dictionary = cmd.vis(sel[0])
	_show_face(_portrait, v)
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
		_show_work("Under construction: %d%%" % int(v["progress"] * 100.0), v["progress"])
	elif q[2] != "":
		_show_work("Researching %s" % Cfg.UPGRADES[q[2]]["name"], q[3])
	elif not q[0].is_empty():
		_show_work("Training %s" % cmd.unit_name(q[0][0]), q[1])
		for i in q[0].size():
			var t: Tile = _queue_tiles[i]
			var role: String = q[0][i]
			t.visible = true
			t.tex = Ui.icon(cmd.unit_icon(role))
			t.text = cmd.unit_name(role).left(2)
			t.frac = float(q[1]) if i == 0 else -1.0
			t.queue_redraw()


func _show_face(tile: Tile, v: Dictionary) -> void:
	tile.tex = Ui.icon(cmd.icon_key(v))
	tile.text = cmd.display_name(v).left(2)
	tile.queue_redraw()


func _show_work(what: String, done: float) -> void:
	_work.visible = true
	_work.value = done * 100.0
	_info_lbl.text = what


func _describe(v: Dictionary) -> String:
	var st: Array = cmd.stats()
	match int(v["kind"]):
		Sim.Kind.WORKER:
			var task := "Idle" if v["progress"] < -0.5 else ("Carrying gold" if v["progress"] > 0.5 else "Working")
			return "%s\n%s" % [task, Cfg.WORKER["desc"]]
		Sim.Kind.SOLDIER:
			var s: Dictionary = Cfg.SOLDIERS[v["sub"]]
			var fac: String = game.factions[v["team"]]
			var ups := "  (upgrades %d/%d)" % [st[3], st[4]] if v["team"] == cmd.team() else ""
			return "Damage %d   Armour %d   Range %.1f%s\n%s" % [s["dmg"], s["armor"], s["range"], ups, Cfg.soldier_desc(fac, v["sub"])]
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
	if _left_click(event):
		var a: Dictionary = _slots[i] if i < _slots.size() else {}
		if not a.is_empty() and a["enabled"]:
			UiSound.play("ui_click")
			a["run"].call()
		elif not a.is_empty():
			game.hud.alert(a["reason"])
		accept_event()


func _on_queue_click(event: InputEvent) -> void:
	if _left_click(event):
		cmd.cancel_last(cmd.selected_of(cmd.TRAINERS))
		accept_event()


func _on_multi_click(event: InputEvent, i: int) -> void:
	if _left_click(event):
		var id: int = cmd.selected[i]
		if event.shift_pressed:
			var next: Array = cmd.selected.duplicate()
			next.erase(id)
			cmd.select(next)
		else:
			cmd.select([id])
		accept_event()


func _on_group_click(event: InputEvent, i: int) -> void:
	if _left_click(event):
		cmd.use_group(i, false, event.shift_pressed)
		if event.double_click:
			cmd.centre_on(cmd.groups[i])
		accept_event()
