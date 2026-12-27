extends CanvasLayer

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Keybinds = preload("res://scripts/keybinds.gd")
const CommandCard = preload("res://scripts/command_card.gd")
const Ui = preload("res://scripts/ui_theme.gd")
const WaitingScreen = preload("res://scripts/waiting_screen.gd")
const ControlsMenu = preload("res://scripts/controls_menu.gd")

signal ability_pressed
signal minimap_clicked(tile: Vector2, right: bool)
signal leave_pressed

var game
var commander
var card: CommandCard
var hero_panel: PanelContainer
var bars: Control
var minimap: Control
var lbl_clock: Label
var lbl_wave: Label
var lbl_kills: Array = []
var lbl_name: Label
var lbl_stats: Label
var hp_bar: ProgressBar
var mana_bar: ProgressBar
var xp_bar: ProgressBar
var btn_q: Button
var lbl_center: Label
var end_panel: PanelContainer
var pause_panel: PanelContainer
var paused := false
var _alert: Label
var _waiting: WaitingScreen
var _alert_t := 0.0
var lbl_end: Label


class Bars extends Control:
	var hud

	func _draw() -> void:
		var game = hud.game
		if game == null or game.world == null:
			return
		var cam: Camera3D = game.rig.cam
		var font := ThemeDB.fallback_font
		for v in game.world.visuals.values():
			if not v["alive"]:
				continue
			var node: Node3D = v["node"]
			var top: Vector3 = node.position + Vector3(0, v["height"], 0)
			if cam.is_position_behind(top):
				continue
			var sp := cam.unproject_position(top)
			if sp.x < -50 or sp.y < -50 or sp.x > size.x + 50 or sp.y > size.y + 50:
				continue
			var kind: int = v["kind"]
			if kind == Sim.Kind.MINE:
				continue
			var w := 34.0
			var h := 4.0
			if kind == Sim.Kind.HERO:
				w = 64.0
				h = 7.0
			elif kind in [Sim.Kind.TOWER, Sim.Kind.KEEP, Sim.Kind.STRUCT]:
				w = 90.0 if kind != Sim.Kind.STRUCT else 70.0
				h = 7.0
			var frac := clampf(float(v["hp"]) / maxf(1.0, float(v["max_hp"])), 0.0, 1.0)
			if kind in [Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.STRUCT, Sim.Kind.CREEP] and frac >= 0.999 and (kind != Sim.Kind.STRUCT or v["progress"] >= 1.0) and not game.world.selected.has(v["id"]):
				continue
			var mine: bool = v["team"] == game.my_team
			var col := Color("#4ade80") if mine else (Color("#f59e0b") if kind == Sim.Kind.CREEP else Color("#f87171"))
			if v["id"] == game.my_hero_id:
				col = Color("#facc15")
			var r := Rect2(sp - Vector2(w / 2, 0), Vector2(w, h))
			draw_rect(r.grow(1), Color(0, 0, 0, 0.75))
			draw_rect(Rect2(r.position, Vector2(w * frac, h)), col)
			if kind == Sim.Kind.HERO:
				var info: Array = game.hero_info.get(v["id"], [])
				if info.size() > 5:
					var txt := "%s  %d" % [info[3], info[5]]
					draw_string(font, sp + Vector2(-w / 2, -4), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.92))
			if kind == Sim.Kind.STRUCT and v["progress"] < 1.0:
				var pr := Rect2(r.position + Vector2(0, h + 3), Vector2(w, 4))
				draw_rect(pr.grow(1), Color(0, 0, 0, 0.75))
				draw_rect(Rect2(pr.position, Vector2(w * v["progress"], 4)), Color("#facc15"))
		if hud.commander != null and hud.commander.drag_rect.size.length() > 6.0:
			var dr: Rect2 = hud.commander.drag_rect.abs()
			draw_rect(dr, Color(0.53, 0.94, 0.67, 0.12))
			draw_rect(dr, Color(0.53, 0.94, 0.67, 0.9), false, 1.5)


class Minimap extends Control:
	const PING_TIME := 3.0

	var hud
	var tex: Texture2D
	var _pings := []

	func ping(tile: Vector2) -> void:
		_pings.append([tile, Time.get_ticks_msec() / 1000.0])

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT:
				var tile := mb.position / size * Vector2(Cfg.MAP_W, Cfg.MAP_H)
				hud.minimap_clicked.emit(tile, mb.button_index == MOUSE_BUTTON_RIGHT)
				accept_event()

	func _draw() -> void:
		var game = hud.game
		if game == null or game.world == null:
			return
		if tex == null and game.world.terrain_image != null:
			tex = ImageTexture.create_from_image(game.world.terrain_image)
		draw_rect(Rect2(Vector2.ZERO, size).grow(2), Color(0, 0, 0, 0.8))
		if tex:
			draw_texture_rect(tex, Rect2(Vector2.ZERO, size), false)
		var s := size / Vector2(Cfg.MAP_W, Cfg.MAP_H)
		for v in game.world.visuals.values():
			if not v["alive"]:
				continue
			var p: Vector3 = v["target"]
			var pt := Vector2(p.x, p.z) * s
			var col: Color = Cfg.TEAM_COLORS[v["team"]] if v["team"] in [0, 1] else Color("#facc15")
			match int(v["kind"]):
				Sim.Kind.HERO:
					var c2 := Color("#facc15") if v["id"] == game.my_hero_id else col.lightened(0.3)
					draw_circle(pt, 4.0, Color.BLACK)
					draw_circle(pt, 3.0, c2)
				Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER:
					draw_rect(Rect2(pt - Vector2(1.5, 1.5), Vector2(3, 3)), Color.WHITE if game.world.selected.has(v["id"]) else col)
				Sim.Kind.CREEP:
					draw_circle(pt, 2.5, Color.BLACK)
					draw_circle(pt, 1.8, Color("#f59e0b"))
				Sim.Kind.STRUCT, Sim.Kind.MINE:
					draw_rect(Rect2(pt - Vector2(3, 3), Vector2(6, 6)), Color.BLACK)
					draw_rect(Rect2(pt - Vector2(2, 2), Vector2(4, 4)), col)
				Sim.Kind.TOWER:
					draw_rect(Rect2(pt - Vector2(3.5, 3.5), Vector2(7, 7)), Color.BLACK)
					draw_rect(Rect2(pt - Vector2(2.5, 2.5), Vector2(5, 5)), col)
				Sim.Kind.KEEP:
					draw_rect(Rect2(pt - Vector2(6, 6), Vector2(12, 12)), Color.BLACK)
					draw_rect(Rect2(pt - Vector2(5, 5), Vector2(10, 10)), col)
		var now := Time.get_ticks_msec() / 1000.0
		_pings = _pings.filter(func(p: Array) -> bool: return now - float(p[1]) < PING_TIME)
		for p in _pings:
			var age := fmod(now - float(p[1]), 1.0)
			draw_arc(p[0] * s, 4.0 + age * 18.0, 0.0, TAU, 24, Color(1.0, 0.3, 0.25, 1.0 - age), 2.0)
		var f: Vector3 = game.rig.focus
		var half := Vector2(game.rig.zoom * 0.75, game.rig.zoom * 0.45)
		draw_rect(Rect2((Vector2(f.x, f.z) - half) * s, half * 2.0 * s), Color(1, 1, 1, 0.8), false, 1.0)


func _ready() -> void:
	layer = 10
	bars = Bars.new()
	bars.hud = self
	bars.set_anchors_preset(Control.PRESET_FULL_RECT)
	bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bars)

	_build_match_bar()

	hero_panel = PanelContainer.new()
	hero_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hero_panel.position = Vector2(12, -150)
	hero_panel.custom_minimum_size = Vector2(330, 138)
	hero_panel.tooltip_text = ("Right-click: move or attack\n%s + click: attack-move    %s: stop    %s: ability\n"
		+ "%s: follow hero    %s: centre    Wheel: zoom    %s: menu\nKeys can be changed under Controls in the main menu.") % [
		Keybinds.label("order_attack_move"), Keybinds.label("order_stop"), Keybinds.label("ability_q"),
		Keybinds.label("cam_follow"), Keybinds.label("cam_center"), Keybinds.label("game_menu")]
	add_child(hero_panel)
	var vb := VBoxContainer.new()
	hero_panel.add_child(vb)
	lbl_name = Label.new()
	lbl_name.add_theme_font_size_override("font_size", 18)
	vb.add_child(lbl_name)
	hp_bar = _bar(vb, Color("#22c55e"))
	mana_bar = _bar(vb, Color("#3b82f6"))
	xp_bar = _bar(vb, Color("#a855f7"))
	xp_bar.custom_minimum_size.y = 8
	lbl_stats = Label.new()
	vb.add_child(lbl_stats)

	btn_q = Button.new()
	btn_q.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	btn_q.position = Vector2(-80, -98)
	btn_q.custom_minimum_size = Vector2(160, 84)
	btn_q.focus_mode = Control.FOCUS_NONE
	btn_q.pressed.connect(func(): ability_pressed.emit())
	add_child(btn_q)

	minimap = Minimap.new()
	minimap.hud = self
	minimap.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	minimap.custom_minimum_size = Vector2(230, 230)
	minimap.size = Vector2(230, 230)
	minimap.position = Vector2(-242, -242)
	add_child(minimap)

	lbl_center = Label.new()
	lbl_center.set_anchors_preset(Control.PRESET_CENTER)
	lbl_center.position = Vector2(-300, -120)
	lbl_center.custom_minimum_size = Vector2(600, 40)
	lbl_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_center.add_theme_font_size_override("font_size", 28)
	lbl_center.add_theme_color_override("font_outline_color", Color.BLACK)
	lbl_center.add_theme_constant_override("outline_size", 6)
	lbl_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(lbl_center)


	end_panel = PanelContainer.new()
	end_panel.set_anchors_preset(Control.PRESET_CENTER)
	end_panel.position = Vector2(-210, -90)
	end_panel.custom_minimum_size = Vector2(420, 180)
	end_panel.visible = false
	add_child(end_panel)
	var evb := VBoxContainer.new()
	evb.alignment = BoxContainer.ALIGNMENT_CENTER
	end_panel.add_child(evb)
	lbl_end = Label.new()
	lbl_end.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_end.add_theme_font_override("font", Ui.title_font(800))
	lbl_end.add_theme_font_size_override("font_size", 40)
	evb.add_child(lbl_end)
	if commander != null:
		hero_panel.visible = false
		btn_q.visible = false
		card = CommandCard.new()
		card.game = game
		card.cmd = commander
		card.minimap = minimap
		add_child(card)
		move_child(card, end_panel.get_index())
	var back := Button.new()
	back.text = "Back to menu"
	back.pressed.connect(func(): leave_pressed.emit())
	evb.add_child(back)
	_build_pause()
	_alert = Label.new()
	_alert.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_alert.offset_left = -400
	_alert.offset_right = 400
	_alert.offset_top = -330 if commander != null else -200
	_alert.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_alert.add_theme_font_override("font", Ui.BOLD)
	_alert.add_theme_font_size_override("font_size", 22)
	_alert.add_theme_color_override("font_color", Color("#fca5a5"))
	_alert.add_theme_constant_override("outline_size", 6)
	_alert.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_alert)


func alert(text: String) -> void:
	UiSound.play("ui_deny")
	_show_alert(text)


func notice(text: String, sound := "alarm_army") -> void:
	UiSound.play(sound)
	_show_alert(text)


func _show_alert(text: String) -> void:
	_alert.text = text
	_alert.modulate.a = 1.0
	_alert_t = 2.0


func _build_pause() -> void:
	pause_panel = PanelContainer.new()
	pause_panel.add_theme_stylebox_override("panel", Ui.panel(Ui.GOLD, Color(0.07, 0.06, 0.05, 0.97), 8, 24))
	pause_panel.set_anchors_preset(Control.PRESET_CENTER)
	pause_panel.offset_left = -170
	pause_panel.offset_right = 170
	pause_panel.offset_top = -180
	pause_panel.offset_bottom = 180
	pause_panel.visible = false
	add_child(pause_panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	pause_panel.add_child(vb)
	var title := Label.new()
	title.text = "Game menu" if Net.online else "Paused"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", Ui.title_font(700))
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Ui.GOLD)
	vb.add_child(title)
	for item in [["Resume", toggle_pause], ["Controls", func(): add_child(ControlsMenu.new())], ["Graphics", Callable()],
			[_leave_text(), func(): leave_pressed.emit()]]:
		var b := Button.new()
		b.text = item[0]
		b.custom_minimum_size = Vector2(0, 46)
		if item[0] == "Graphics":
			Ui.graphics_button(b)
		else:
			b.pressed.connect(item[1])
		vb.add_child(b)


func _leave_text() -> String:
	return "Leave match" if Net.plan.is_empty() else "Leave (counts as a loss)"


func show_waiting(roll: Dictionary) -> void:
	if _waiting == null:
		UiSound.play("order_ping")
		_waiting = WaitingScreen.new(_leave_text())
		_waiting.continue_pressed.connect(Net.succession.ready_up)
		_waiting.leave_pressed.connect(func(): leave_pressed.emit())
		add_child(_waiting)
	_waiting.show_roll(roll)


func hide_waiting() -> void:
	if _waiting != null:
		_waiting.queue_free()
		_waiting = null


func toggle_pause() -> void:
	paused = not paused
	pause_panel.visible = paused


func _build_match_bar() -> void:
	var bar := PanelContainer.new()
	bar.add_theme_stylebox_override("panel", Ui.panel(Ui.GOLD_DIM, Ui.INK, 6, 6))
	bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	bar.offset_left = -190
	bar.offset_right = 190
	bar.offset_top = 6
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bar)
	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 14)
	bar.add_child(hb)
	for team in 2:
		var side := VBoxContainer.new()
		side.custom_minimum_size = Vector2(110, 0)
		side.add_theme_constant_override("separation", -4)
		var faction := Label.new()
		faction.text = Cfg.FACTIONS[game.factions[team]]["name"]
		faction.add_theme_font_size_override("font_size", 13)
		faction.add_theme_color_override("font_color", Cfg.TEAM_COLORS[team].lightened(0.3))
		var kills := Label.new()
		kills.add_theme_font_override("font", Ui.title_font(800))
		kills.add_theme_font_size_override("font_size", 26)
		kills.add_theme_color_override("font_color", Cfg.TEAM_COLORS[team].lightened(0.15))
		kills.tooltip_text = "Hero kills"
		for l in [faction, kills]:
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if team == 0 else HORIZONTAL_ALIGNMENT_LEFT
			side.add_child(l)
		lbl_kills.append(kills)
		if team == 1:
			var mid := VBoxContainer.new()
			mid.add_theme_constant_override("separation", -4)
			lbl_clock = Label.new()
			lbl_clock.add_theme_font_override("font", Ui.title_font(700))
			lbl_clock.add_theme_font_size_override("font_size", 24)
			lbl_clock.add_theme_color_override("font_color", Ui.GOLD)
			lbl_wave = Label.new()
			lbl_wave.add_theme_font_size_override("font_size", 13)
			lbl_wave.add_theme_color_override("font_color", Color(Ui.PARCHMENT, 0.7))
			for l in [lbl_clock, lbl_wave]:
				l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				mid.add_child(l)
			hb.add_child(mid)
		hb.add_child(side)


func _bar(parent: Control, col: Color) -> ProgressBar:
	var b := ProgressBar.new()
	b.custom_minimum_size = Vector2(300, 16)
	b.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = col
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.6)
	b.add_theme_stylebox_override("fill", fill)
	b.add_theme_stylebox_override("background", bg)
	parent.add_child(b)
	return b


func refresh(snap: Dictionary) -> void:
	var t := int(snap["time"])
	var kills: Array = snap["kills"]
	var to_wave := maxi(0, int(ceil(float(snap["next_wave"]) - float(snap["time"]))))
	lbl_clock.text = "%02d:%02d" % [t / 60, t % 60]
	lbl_wave.text = "next wave %ds" % to_wave
	for team in 2:
		lbl_kills[team].text = str(kills[team])
	var me: Array = game.hero_info.get(game.my_hero_id, [])
	if me.size() > 14:
		var cls: String = me[4]
		var ab: Dictionary = Cfg.hero(game.factions[game.my_team], cls)["abilities"][0]
		var v: Dictionary = game.world.visuals.get(game.my_hero_id, {})
		var hp: float = v.get("hp", 0.0)
		var max_hp: float = v.get("max_hp", 1.0)
		lbl_name.text = "%s  -  %s  -  Lv %d" % [me[3], Cfg.HERO_CLASSES[cls]["name"], me[5]]
		hp_bar.max_value = max_hp
		hp_bar.value = hp
		hp_bar.tooltip_text = "%d / %d HP" % [hp, max_hp]
		mana_bar.max_value = maxf(1.0, me[10])
		mana_bar.value = me[9]
		xp_bar.max_value = maxf(1.0, me[7])
		xp_bar.value = me[6]
		lbl_stats.text = "HP %d/%d   Mana %d/%d   Gold %d   K/D %d/%d" % [hp, max_hp, me[9], me[10], me[8], me[13], me[14]]
		var cd: float = me[11]
		var ready_now: bool = cd <= 0.0 and float(me[9]) >= 60.0
		btn_q.text = "[%s] %s\n%s" % [Keybinds.label("ability_q"), ab["name"], ("%.1fs" % cd) if cd > 0.0 else ("%d mana" % 60)]
		btn_q.disabled = not ready_now
		var respawn: float = me[12]
		if not v.get("alive", true):
			lbl_center.text = "You have fallen. Respawning in %ds" % int(ceil(respawn))
		else:
			lbl_center.text = ""
	var winner := int(snap["winner"])
	if winner >= 0 and not end_panel.visible:
		end_panel.visible = true
		lbl_end.text = "VICTORY" if winner == game.my_team else "DEFEAT"
		if not Net.plan.is_empty():
			lbl_end.text += "\nRank %+d" % roundi(game.rank_change)
		lbl_end.add_theme_color_override("font_color", Color("#facc15") if winner == game.my_team else Color("#f87171"))
	if card != null:
		card.refresh()
	minimap.queue_redraw()


func _process(delta: float) -> void:
	bars.queue_redraw()
	if _alert_t > 0.0:
		_alert_t -= delta
		_alert.modulate.a = clampf(_alert_t / 0.6, 0.0, 1.0)
