extends Node

const Game = preload("res://scripts/game.gd")
const Menu = preload("res://scripts/menu.gd")
const Keybinds = preload("res://scripts/keybinds.gd")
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
			add_child(load("res://tools/screenshot_tour.gd").new(self, arg.get_slice("=", 1)))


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
