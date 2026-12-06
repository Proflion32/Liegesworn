extends Node

const Game = preload("res://scripts/game.gd")
const Menu = preload("res://scripts/menu.gd")

var menu_layer: CanvasLayer
var menu: Control
var game: Game


func _ready() -> void:
	_setup_input()
	menu_layer = CanvasLayer.new()
	add_child(menu_layer)
	_show_menu()
	Net.match_started.connect(_start_match)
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


func _setup_input() -> void:
	var binds := {
		"pan_up": [KEY_W, KEY_UP], "pan_down": [KEY_S, KEY_DOWN], "pan_left": [KEY_A, KEY_LEFT],
		"pan_right": [KEY_D, KEY_RIGHT], "cam_follow": [KEY_C], "cam_center": [KEY_SPACE],
		"ability_q": [KEY_Q], "order_stop": [KEY_H], "order_attack_move": [KEY_F],
	}
	for action in binds:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for k in binds[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)


func _screenshot_tour(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	await _frames(20)
	_save(dir + "/01_menu.png")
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
	print("FPS during tour: ", Engine.get_frames_per_second())
	get_tree().quit(0)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _save(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("screenshot ", path, " -> ", error_string(err))
