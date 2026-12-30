extends PanelContainer

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Items = preload("res://scripts/items.gd")
const Models = preload("res://scripts/models.gd")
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
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	add_child(column)
	for team in 2:
		var title := Ui.heading(Cfg.FACTIONS[game.factions[team]]["name"], 20)
		title.add_theme_color_override("font_color", Cfg.TEAM_COLORS[team].lightened(0.3))
		column.add_child(title)
		var grid := GridContainer.new()
		grid.columns = COLUMNS.size()
		grid.add_theme_constant_override("h_separation", 16)
		grid.add_theme_constant_override("v_separation", 3)
		column.add_child(grid)
		_grids.append(grid)


func refresh() -> void:
	if not visible:
		return
	for team in 2:
		var grid: GridContainer = _grids[team]
		for old in grid.get_children():
			grid.remove_child(old)
			old.queue_free()
		for name in COLUMNS:
			_cell(grid, name, Color(Ui.PARCHMENT, 0.55), 14)
		for row in game.hero_info.values():
			if row[Sim.Hero.TEAM] == team:
				_hero(grid, row)


func _hero(grid: GridContainer, row: Array) -> void:
	var tint: Color = Ui.GOLD if row[Sim.Hero.ID] == game.my_hero_id else Ui.PARCHMENT
	var face := _tile(grid, Ui.icon(Models.hero_key(game.factions[row[Sim.Hero.TEAM]], row[Sim.Hero.CLS])), 38)
	face.waits = row[Sim.Hero.RESPAWN]
	face.team_edge = Cfg.TEAM_DARK[row[Sim.Hero.TEAM]]
	var who := _cell(grid, row[Sim.Hero.NAME], tint, 18)
	who.custom_minimum_size = Vector2(170, 0)
	for value in [row[Sim.Hero.LEVEL], row[Sim.Hero.KILLS], row[Sim.Hero.DEATHS], row[Sim.Hero.ASSISTS], int(row[Sim.Hero.DAMAGE_DONE])]:
		_cell(grid, str(value), tint, 18)
	var bag := HBoxContainer.new()
	bag.add_theme_constant_override("separation", 3)
	grid.add_child(bag)
	for i in Items.SLOTS:
		var key: String = row[Sim.Hero.ITEMS][i] if i < row[Sim.Hero.ITEMS].size() else ""
		_tile(bag, Ui.icon("item/" + key) if key != "" else null, 32)


func _tile(parent: Control, picture: Texture2D, side: float) -> IconSlot:
	var tile := IconSlot.new()
	tile.tex = picture
	tile.custom_minimum_size = Vector2(side, side)
	tile.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	parent.add_child(tile)
	return tile


func _cell(parent: Control, text: String, tint: Color, pixels: int) -> Label:
	var cell := Label.new()
	cell.text = text
	cell.add_theme_font_size_override("font_size", pixels)
	cell.add_theme_color_override("font_color", tint)
	parent.add_child(cell)
	return cell
