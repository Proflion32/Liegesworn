extends PanelContainer

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Items = preload("res://scripts/items.gd")
const Ui = preload("res://scripts/ui_theme.gd")
const IconSlot = preload("res://scripts/icon_slot.gd")

# Both teams at a glance, for as long as the key is held.

const COLUMNS := ["", "", "Level", "Kills", "Deaths", "Assists", "Damage", "Items"]

var game
var _grids := []


func _init(of_game) -> void:
	game = of_game
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_CENTER_TOP)
	offset_left = -430
	offset_right = 430
	offset_top = 84
	var column := Ui.column(self, 10)
	for team in 2:
		Ui.label(column, Cfg.FACTIONS[game.factions[team]]["name"], 20, Cfg.TEAM_COLORS[team].lightened(0.3), Ui.title_font(600))
		_grids.append(Ui.grid(column, COLUMNS.size(), Vector2i(16, 3)))


func refresh() -> void:
	if not visible:
		return
	for team in 2:
		var grid: GridContainer = _grids[team]
		for old in grid.get_children():
			grid.remove_child(old)
			old.queue_free()
		for name in COLUMNS:
			Ui.label(grid, name, 14, Color(Ui.PARCHMENT, 0.55))
		for row in game.hero_info.values():
			if row[Sim.Hero.TEAM] == team:
				_hero(grid, row)


func _hero(grid: GridContainer, row: Array) -> void:
	var tint: Color = Ui.GOLD if row[Sim.Hero.ID] == game.my_hero_id else Ui.PARCHMENT
	var face: IconSlot = IconSlot.add(grid, 38)
	face.show_hero(row, game.factions)
	face.waits = row[Sim.Hero.RESPAWN]
	Ui.label(grid, row[Sim.Hero.NAME], 18, tint).custom_minimum_size = Vector2(170, 0)
	for value in [row[Sim.Hero.LEVEL], row[Sim.Hero.KILLS], row[Sim.Hero.DEATHS], row[Sim.Hero.ASSISTS], int(row[Sim.Hero.DAMAGE_DONE])]:
		Ui.label(grid, str(value), 18, tint)
	var bag := Ui.row(grid, 3)
	for i in Items.SLOTS:
		var key: String = row[Sim.Hero.ITEMS][i] if i < row[Sim.Hero.ITEMS].size() else ""
		IconSlot.add(bag, 32, Ui.icon("item/" + key) if key != "" else null)
