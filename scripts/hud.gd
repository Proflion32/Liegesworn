extends CanvasLayer

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Keybinds = preload("res://scripts/keybinds.gd")
const CommandCard = preload("res://scripts/command_card.gd")
const Ui = preload("res://scripts/ui_theme.gd")
const WaitingScreen = preload("res://scripts/waiting_screen.gd")
const HeroConsole = preload("res://scripts/hero_console.gd")
const Shop = preload("res://scripts/shop.gd")
const Scoreboard = preload("res://scripts/scoreboard.gd")
const KillFeed = preload("res://scripts/kill_feed.gd")
const UnitBars = preload("res://scripts/unit_bars.gd")
const SoundMenu = preload("res://scripts/sound_menu.gd")
const ControlsMenu = preload("res://scripts/controls_menu.gd")

signal minimap_clicked(tile: Vector2, right: bool)
signal leave_pressed

var game
var commander
var card: CommandCard
var console: HeroConsole
var shop: Shop
var board: Scoreboard
var feed: KillFeed
var bars: UnitBars
var minimap: Control
var lbl_clock: Label
var lbl_wave: Label
var lbl_kills: Array = []
var lbl_center: Label
var end_panel: PanelContainer
var pause_panel: PanelContainer
var paused := false
var _alert: Label
var _waiting: WaitingScreen
var _alert_t := 0.0
var lbl_end: Label


class Minimap extends Control:
	const PING_TIME := 3.0
	const BUILDING_DOTS := {Sim.Kind.TOWER: 2.5, Sim.Kind.KEEP: 5.0}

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
		if tex == null and game.world.nature.terrain_image != null:
			tex = ImageTexture.create_from_image(game.world.nature.terrain_image)
		draw_style_box(Ui.frame("plain", 0), Rect2(Vector2.ZERO, size).grow(6))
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
				Sim.Kind.STRUCT, Sim.Kind.MINE, Sim.Kind.TOWER, Sim.Kind.KEEP:
					var spot := Rect2(pt, Vector2.ZERO).grow(BUILDING_DOTS.get(int(v["kind"]), 2.0))
					draw_rect(spot.grow(1.0), Color.BLACK)
					draw_rect(spot, col)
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
	bars = UnitBars.new(game, commander)
	add_child(bars)

	game.world.struck.connect(bars.struck)
	_build_match_bar()

	if commander == null:
		console = HeroConsole.new(game)
		console.shop_pressed.connect(func(): shop.toggle())
		add_child(console)
	feed = KillFeed.new(game)
	add_child(feed)

	minimap = Minimap.new()
	minimap.hud = self
	minimap.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	minimap.custom_minimum_size = Vector2(230, 230)
	minimap.size = Vector2(230, 230)
	minimap.position = Vector2(-242, -242)
	add_child(minimap)

	lbl_center = Ui.label(self, "", 28)
	lbl_center.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	lbl_center.offset_left = -300
	lbl_center.offset_right = 300
	lbl_center.offset_top = -120
	lbl_center.offset_bottom = -80
	lbl_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_center.add_theme_color_override("font_outline_color", Color.BLACK)
	lbl_center.add_theme_constant_override("outline_size", 6)
	lbl_center.mouse_filter = Control.MOUSE_FILTER_IGNORE

	end_panel = PanelContainer.new()
	end_panel.set_anchors_preset(Control.PRESET_CENTER)
	end_panel.position = Vector2(-210, -90)
	end_panel.custom_minimum_size = Vector2(420, 180)
	end_panel.visible = false
	add_child(end_panel)
	var ending := Ui.column(end_panel)
	ending.alignment = BoxContainer.ALIGNMENT_CENTER
	lbl_end = Ui.heading(ending, "", 40, 800)
	lbl_end.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	Ui.button(ending, "Back to menu", leave_pressed.emit)
	board = Scoreboard.new(game)
	add_child(board)
	if commander == null:
		shop = Shop.new(game)
		add_child(shop)
	else:
		card = CommandCard.new()
		card.game = game
		card.cmd = commander
		card.minimap = minimap
		add_child(card)
		move_child(card, end_panel.get_index())
	_build_pause()
	_alert = Ui.label(self, "", 22, Color("#fca5a5"), Ui.BOLD)
	_alert.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_alert.offset_left = -400
	_alert.offset_right = 400
	_alert.offset_top = -330 if commander != null else -240
	_alert.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_alert.add_theme_constant_override("outline_size", 6)
	_alert.mouse_filter = Control.MOUSE_FILTER_IGNORE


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
	pause_panel.add_theme_stylebox_override("panel", Ui.frame("panel", 26))
	pause_panel.set_anchors_preset(Control.PRESET_CENTER)
	pause_panel.offset_left = -170
	pause_panel.offset_right = 170
	pause_panel.offset_top = -180
	pause_panel.offset_bottom = 180
	pause_panel.visible = false
	add_child(pause_panel)
	var column := Ui.column(pause_panel, 12)
	Ui.heading(column, "Game menu" if Net.online else "Paused", 30, 700).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	Ui.button(column, "Resume", toggle_pause, 46)
	Ui.button(column, "Controls", func(): add_child(ControlsMenu.new()), 46)
	Ui.button(column, "Sound", func(): add_child(SoundMenu.new()), 46)
	Ui.graphics_button(Ui.button(column, "", Callable(), 46))
	Ui.button(column, _leave_text(), leave_pressed.emit, 46)


func _leave_text() -> String:
	return "Leave match" if Net.plan.is_empty() else "Leave (counts as a loss)"


func show_waiting(roll: Dictionary) -> void:
	if _waiting == null:
		UiSound.play("order_ping")
		_waiting = WaitingScreen.new(_leave_text())
		_waiting.continue_pressed.connect(Net.succession.ready_up)
		_waiting.leave_pressed.connect(leave_pressed.emit)
		add_child(_waiting)
	_waiting.show_roll(roll)


func hide_waiting() -> void:
	if _waiting != null:
		_waiting.queue_free()
		_waiting = null


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action("scoreboard"):
		board.visible = event.is_pressed()
		board.refresh()
	elif event.is_action_pressed("shop") and shop != null:
		shop.toggle()
	else:
		return
	get_viewport().set_input_as_handled()


func toggle_pause() -> void:
	paused = not paused
	pause_panel.visible = paused


func _build_match_bar() -> void:
	var bar := PanelContainer.new()
	bar.add_theme_stylebox_override("panel", Ui.frame("panel", 10))
	bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	bar.offset_left = -190
	bar.offset_right = 190
	bar.offset_top = 6
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bar)
	var sides := Ui.row(bar, 14)
	sides.alignment = BoxContainer.ALIGNMENT_CENTER
	_build_tally(sides, 0)
	var middle := Ui.column(sides, -4)
	lbl_clock = Ui.heading(middle, "", 24, 700)
	lbl_wave = Ui.label(middle, "", 13, Color(Ui.PARCHMENT, 0.7))
	for l in [lbl_clock, lbl_wave]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_build_tally(sides, 1)


func _build_tally(sides: Control, team: int) -> void:
	var tint: Color = Cfg.TEAM_COLORS[team]
	var side := Ui.column(sides, -4)
	side.custom_minimum_size = Vector2(110, 0)
	var faction := Ui.label(side, Cfg.FACTIONS[game.factions[team]]["name"], 13, tint.lightened(0.3))
	var kills := Ui.label(side, "", 26, tint.lightened(0.15), Ui.title_font(800))
	kills.tooltip_text = "Hero kills"
	for l in [faction, kills]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if team == 0 else HORIZONTAL_ALIGNMENT_LEFT
	lbl_kills.append(kills)


func refresh(snap: Dictionary) -> void:
	var t := int(snap["time"])
	var kills: Array = snap["kills"]
	var to_wave := maxi(0, int(ceil(float(snap["next_wave"]) - float(snap["time"]))))
	lbl_clock.text = "%02d:%02d" % [t / 60, t % 60]
	lbl_wave.text = "next wave %ds" % to_wave
	for team in 2:
		lbl_kills[team].text = str(kills[team])
	var me: Array = game.hero_info.get(game.my_hero_id, [])
	if not me.is_empty() and commander == null:
		var v: Dictionary = game.world.visuals.get(game.my_hero_id, {})
		console.refresh(me, v)
		shop.refresh()
		lbl_center.text = "" if v.get("alive", true) else "You have fallen. Back in %d" % ceili(me[Sim.Hero.RESPAWN])
	board.refresh()
	feed.refresh()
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
	if _alert_t > 0.0:
		_alert_t -= delta
		_alert.modulate.a = clampf(_alert_t / 0.6, 0.0, 1.0)
