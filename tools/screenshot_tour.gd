extends Node

# Plays the game by itself and saves pictures of it: godot --path . -- --screenshot-dir=/tmp/shots [--commander-only]

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")

var _main: Node
var _dir: String


func _init(main: Node, dir: String) -> void:
	_main = main
	_dir = dir


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(_dir)
	await _frames(20)
	_save("01_menu.png")
	var controls: Control = _main.menu.ControlsMenu.new()
	_main.menu.add_child(controls)
	await _frames(10)
	_save("01b_controls.png")
	controls.queue_free()
	if "--commander-only" in OS.get_cmdline_user_args():
		await _commander_tour()
		get_tree().quit(0)
		return
	Net.start_solo("Screenshot", "ranged")
	await _frames(10)
	_main.game.fast_forward(70.0)
	await _frames(40)
	var sum := Vector3.ZERO
	var n := 0
	for v in _main.game.world.visuals.values():
		if v["alive"] and v["kind"] == Sim.Kind.LEVY:
			var p: Vector3 = v["target"]
			if absf(p.x + p.z - 104.0) < 14.0:
				sum += p
				n += 1
	_main.game.rig.follow = false
	_main.game.rig.zoom = 20.0
	_main.game.rig.center_on(sum / n if n > 0 else Vector3(52, 0, 52))
	await _frames(30)
	_save("02_mid_lane_fight.png")
	_main.game.rig.zoom = 9.0
	await _frames(20)
	_save("02b_units_closeup.png")
	_main.game.rig.follow = true
	_main.game.rig.zoom = 16.0
	await _frames(40)
	_save("03_my_hero.png")
	_main.game.rig.follow = false
	_main.game.rig.zoom = 34.0
	_main.game.rig.center_on(Vector3(24, 0, 80))
	await _frames(30)
	_save("04_blue_base.png")
	_main.game.rig.zoom = 60.0
	_main.game.rig.pitch_deg = 70.0
	_main.game.rig.center_on(Vector3(52, 0, 56))
	await _frames(30)
	_save("05_overview.png")
	_main.game.rig.pitch_deg = 56.0
	await _commander_tour()
	print("FPS during tour: ", Engine.get_frames_per_second())
	get_tree().quit(0)


func _commander_tour() -> void:
	Net.start_solo("Screenshot", "ranged", "commander")
	await _frames(10)
	var sim = _main.game.sim
	sim._ai[0] = sim.CommanderAI.new(sim, 0)
	_main.game.fast_forward(420.0)
	sim._ai[0] = null
	await _frames(30)
	var cmd = _main.game.commander
	var base: Vector2 = Cfg.BASE_POS[0]
	_main.game.rig.zoom = 30.0
	_main.game.rig.center_on(Vector3(base.x, 0, base.y))
	await _frames(30)
	_save("06_commander_base.png")
	var soldiers := []
	var barracks := []
	for v in _main.game.world.visuals.values():
		if v["alive"] and v["team"] == 0 and v["kind"] == Sim.Kind.SOLDIER:
			soldiers.append(v["id"])
		elif v["alive"] and v["team"] == 0 and v["kind"] == Sim.Kind.STRUCT and v["sub"] == "barracks":
			barracks.append(v["id"])
	cmd.select(soldiers.slice(0, 6))
	cmd.use_group(0, true, false)
	cmd.select(soldiers.slice(6))
	cmd.use_group(1, true, false)
	cmd.select(soldiers)
	cmd.centre_on(soldiers)
	await _frames(30)
	_save("07_army_selected.png")
	var mid: Vector3 = _main.game.rig.ground_point(get_viewport().get_visible_rect().size * 0.5)
	_main.game.ping(mid + Vector3(-3, 0, 0), Color("#4ade80"))
	_main.game.ping(mid + Vector3(3, 0, 0), Color("#f87171"))
	_main.game.flash(soldiers[0], Color("#f87171"))
	await _frames(3)
	_save("07b_orders.png")
	cmd.select(barracks.slice(0, 1))
	cmd.use_group(4, true, false)
	_main.game.rig.center_on(Vector3(base.x, 0, base.y))
	await _frames(20)
	_main.game.hud.card.hover(1)
	await _frames(10)
	_save("08_barracks_card.png")
	cmd.select(cmd.idle_workers().slice(0, 1) if not cmd.idle_workers().is_empty() else [])
	for v in _main.game.world.visuals.values():
		if cmd.selected.is_empty() and v["alive"] and v["team"] == 0 and v["kind"] == Sim.Kind.WORKER:
			cmd.select([v["id"]])
	Input.warp_mouse(get_viewport().get_visible_rect().size * Vector2(0.42, 0.4))
	_main.game.hud.card.hover(-1)
	cmd.start_placing("tower")
	await _frames(20)
	_save("09_build_placement.png")
	cmd.cancel_placing()
	await _battle_shot("10_battle_%d.png")


func _battle_shot(name_of: String) -> void:
	for attempt in 40:
		_main.game.fast_forward(1.0)
		await _frames(2)
		var spot := _fight_spot()
		if spot != Vector3.INF:
			_main.game.rig.zoom = 11.0
			_main.game.rig.center_on(spot)
			for i in 3:
				await _frames(3)
				_save(name_of % i)
			return


func _fight_spot() -> Vector3:
	var units := []
	for v in _main.game.world.visuals.values():
		if v["alive"] and v["kind"] in [Sim.Kind.SOLDIER, Sim.Kind.HERO, Sim.Kind.LEVY] and v["rig"] != null:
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


func _save(file: String) -> void:
	var err := get_viewport().get_texture().get_image().save_png(_dir.path_join(file))
	print("screenshot ", file, " -> ", error_string(err))
