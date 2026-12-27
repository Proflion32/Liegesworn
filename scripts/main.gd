extends Node

const Game = preload("res://scripts/game.gd")
const Menu = preload("res://scripts/menu.gd")
const Keybinds = preload("res://scripts/keybinds.gd")
const Cfg = preload("res://scripts/config.gd")
const Graphics = preload("res://scripts/graphics.gd")
const Ui = preload("res://scripts/ui_theme.gd")

var menu_layer: CanvasLayer
var menu: Control
var game: Game


func _ready() -> void:
	Keybinds.load_and_apply()
	Ui.install()
	Graphics.apply(get_tree())
	menu_layer = CanvasLayer.new()
	add_child(menu_layer)
	_show_menu()
	Net.match_started.connect(_start_match)
	Net.match_lost.connect(func(msg: String):
		_back_to_menu()
		menu.status_lbl.text = msg)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshot-dir="):
			_screenshot_tour(arg.get_slice("=", 1))


func _show_menu() -> void:
	menu = Menu.new()
	menu_layer.add_child(menu)
	Music.play("menu")


func _start_match(params: Dictionary) -> void:
	if game != null:
		game.queue_free()
	if menu != null:
		menu.queue_free()
		menu = null
	game = Game.new()
	add_child(game)
	game.setup(params)
	game.exit_to_menu.connect(_back_to_menu)


func _back_to_menu() -> void:
	Net.leave()
	if game != null:
		game.queue_free()
		game = null
	_show_menu()


func _screenshot_tour(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	await _frames(20)
	_save(dir + "/01_menu.png")
	var controls: Control = menu.ControlsMenu.new()
	menu.add_child(controls)
	await _frames(10)
	_save(dir + "/01b_controls.png")
	controls.queue_free()
	if "--commander-only" in OS.get_cmdline_user_args():
		await _commander_tour(dir)
		get_tree().quit(0)
		return
	Net.start_solo("Screenshot", "ranged")
	await _frames(10)
	game.fast_forward(70.0)
	await _frames(40)
	var sum := Vector3.ZERO
	var n := 0
	for v in game.world.visuals.values():
		if v["alive"] and v["kind"] == 1:
			var p: Vector3 = v["target"]
			if absf(p.x + p.z - 104.0) < 14.0:
				sum += p
				n += 1
	game.rig.follow = false
	game.rig.zoom = 20.0
	game.rig.center_on(sum / n if n > 0 else Vector3(52, 0, 52))
	await _frames(30)
	_save(dir + "/02_mid_lane_fight.png")
	game.rig.zoom = 9.0
	await _frames(20)
	_save(dir + "/02b_units_closeup.png")
	game.rig.follow = true
	game.rig.zoom = 16.0
	await _frames(40)
	_save(dir + "/03_my_hero.png")
	game.rig.follow = false
	game.rig.zoom = 34.0
	game.rig.center_on(Vector3(24, 0, 80))
	await _frames(30)
	_save(dir + "/04_blue_base.png")
	game.rig.zoom = 60.0
	game.rig.pitch_deg = 70.0
	game.rig.center_on(Vector3(52, 0, 56))
	await _frames(30)
	_save(dir + "/05_overview.png")
	game.rig.pitch_deg = 56.0
	await _commander_tour(dir)
	print("FPS during tour: ", Engine.get_frames_per_second())
	get_tree().quit(0)


func _commander_tour(dir: String) -> void:
	Net.start_solo("Screenshot", "ranged", "commander")
	await _frames(10)
	var sim = game.sim
	sim._ai[0] = sim.CommanderAI.new(sim, 0)
	game.fast_forward(420.0)
	sim._ai[0] = null
	await _frames(30)
	var cmd = game.commander
	var base: Vector2 = Cfg.BASE_POS[0]
	game.rig.zoom = 30.0
	game.rig.center_on(Vector3(base.x, 0, base.y))
	await _frames(30)
	_save(dir + "/06_commander_base.png")
	var soldiers := []
	var barracks := []
	for v in game.world.visuals.values():
		if v["alive"] and v["team"] == 0 and v["kind"] == game.Sim.Kind.SOLDIER:
			soldiers.append(v["id"])
		elif v["alive"] and v["team"] == 0 and v["kind"] == game.Sim.Kind.STRUCT and v["sub"] == "barracks":
			barracks.append(v["id"])
	cmd.select(soldiers.slice(0, 6))
	cmd.use_group(0, true, false)
	cmd.select(soldiers.slice(6))
	cmd.use_group(1, true, false)
	cmd.select(soldiers)
	cmd.centre_on(soldiers)
	await _frames(30)
	_save(dir + "/07_army_selected.png")
	var mid: Vector3 = game.rig.ground_point(get_viewport().get_visible_rect().size * 0.5)
	game.ping(mid + Vector3(-3, 0, 0), Color("#4ade80"))
	game.ping(mid + Vector3(3, 0, 0), Color("#f87171"))
	game.flash(soldiers[0], Color("#f87171"))
	await _frames(3)
	_save(dir + "/07b_orders.png")
	cmd.select(barracks.slice(0, 1))
	cmd.use_group(4, true, false)
	game.rig.center_on(Vector3(base.x, 0, base.y))
	await _frames(20)
	game.hud.card.hover(1)
	await _frames(10)
	_save(dir + "/08_barracks_card.png")
	cmd.select(cmd.idle_workers().slice(0, 1) if not cmd.idle_workers().is_empty() else [])
	for v in game.world.visuals.values():
		if cmd.selected.is_empty() and v["alive"] and v["team"] == 0 and v["kind"] == game.Sim.Kind.WORKER:
			cmd.select([v["id"]])
	Input.warp_mouse(get_viewport().get_visible_rect().size * Vector2(0.42, 0.4))
	game.hud.card.hover(-1)
	cmd.start_placing("tower")
	await _frames(20)
	_save(dir + "/09_build_placement.png")
	cmd.cancel_placing()
	await _battle_shot(dir + "/10_battle.png")


func _battle_shot(path: String) -> void:
	for attempt in 40:
		game.fast_forward(1.0)
		await _frames(2)
		var spot := _fight_spot()
		if spot != Vector3.INF:
			game.rig.zoom = 11.0
			game.rig.center_on(spot)
			for i in 3:
				await _frames(3)
				_save(path.replace(".png", "_%d.png" % i))
			return


func _fight_spot() -> Vector3:
	var units := []
	for v in game.world.visuals.values():
		if v["alive"] and v["kind"] in [game.Sim.Kind.SOLDIER, game.Sim.Kind.HERO, game.Sim.Kind.LEVY] and v["rig"] != null:
			units.append(v)
	for a in units:
		var n := 0
		for b in units:
			if a["team"] != b["team"] and a["node"].position.distance_to(b["node"].position) < 3.0:
				n += 1
		if n >= 2:
			return a["node"].position
	return Vector3.INF


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _save(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("screenshot ", path, " -> ", error_string(err))
