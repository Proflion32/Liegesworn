extends VBoxContainer

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Ui = preload("res://scripts/ui_theme.gd")
const IconSlot = preload("res://scripts/icon_slot.gd")

# Who brought down whom, newest at the bottom.

const STAYS := 6.0
const MOST := 5

var game
var _tally := {}


func _init(of_game) -> void:
	game = of_game
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 5)
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	offset_right = -12
	offset_top = 12


# Reads new deaths off the heroes' own counts: whoever gained a kill on the other side did it.
func refresh() -> void:
	var fallen := []
	var takers := [[], []]
	for row: Array in game.hero_info.values():
		var id: int = row[Sim.Hero.ID]
		var before: Array = _tally.get(id, [row[Sim.Hero.KILLS], row[Sim.Hero.DEATHS]])
		_tally[id] = [row[Sim.Hero.KILLS], row[Sim.Hero.DEATHS]]
		if row[Sim.Hero.DEATHS] > before[1]:
			fallen.append(row)
		for i in row[Sim.Hero.KILLS] - before[0]:
			takers[row[Sim.Hero.TEAM]].append(row)
	for row: Array in fallen:
		var by = takers[1 - row[Sim.Hero.TEAM]].pop_front()
		_tell(by, row)


func fell(team: int, what: String) -> void:
	_name(_add_line(), "%s of the %s has fallen" % [what, Cfg.FACTIONS[game.factions[team]]["name"]], team)


func _tell(by, row: Array) -> void:
	var line := _add_line()
	if by != null:
		_name(line, by[Sim.Hero.NAME], by[Sim.Hero.TEAM])
		_face(line, by)
		_verb(line, "slew")
	_face(line, row)
	_name(line, row[Sim.Hero.NAME], row[Sim.Hero.TEAM])
	if by == null:
		_verb(line, "has fallen")


func _add_line() -> Control:
	var line := PanelContainer.new()
	line.add_theme_stylebox_override("panel", Ui.frame("plain", 6))
	line.size_flags_horizontal = Control.SIZE_SHRINK_END
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(line)
	if get_child_count() > MOST:
		get_child(0).queue_free()
	var fade := line.create_tween()
	fade.tween_interval(STAYS)
	fade.tween_property(line, "modulate:a", 0.0, 0.6)
	fade.tween_callback(line.queue_free)
	return Ui.row(line)


func _face(line: Control, row: Array) -> void:
	IconSlot.add(line, 34).show_hero(row, game.factions)


func _name(line: Control, text: String, team: int) -> void:
	Ui.label(line, text, 16, Cfg.TEAM_COLORS[team].lightened(0.35), Ui.BOLD)


func _verb(line: Control, text: String) -> void:
	Ui.label(line, text, 18, Color(Ui.PARCHMENT, 0.6))
