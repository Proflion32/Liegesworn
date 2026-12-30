extends Control

const Cfg = preload("res://scripts/config.gd")
const Ui = preload("res://scripts/ui_theme.gd")
const Models = preload("res://scripts/models.gd")
const MapData = preload("res://scripts/map_data.gd")
const WorldView = preload("res://scripts/world_view.gd")
const SoundMenu = preload("res://scripts/sound_menu.gd")
const ControlsMenu = preload("res://scripts/controls_menu.gd")

const BACKDROP_SEED := 4242
const ORBIT_SPEED := 0.035

var name_edit: LineEdit
var ip_edit: LineEdit
var status_lbl: Label
var lobby_panel: PanelContainer
var lobby_list: ItemList
var start_btn: Button
var invite_btn: Button
var steam_panel: PanelContainer
var steam_list: ItemList
var _steam_lobbies: Array = []
var _role := "hero"
var _cls := "melee"
var _role_cards := {}
var _class_cards := {}
var _class_box: Control
var _class_desc: Label
var _cam: Camera3D
var _orbit := 0.6
var _start_btn: Button
var _rank_lbl: Label
var _custom_box: Control
var _misc_row: Control
var _faction_cards := {}
var _classes: Control
var _world: WorldView
var _stage: Node3D


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_backdrop()
	_build_shade()
	_build_left()
	_build_lobby()
	Net.lobby_changed.connect(_refresh)
	Net.status.connect(func(m: String): status_lbl.text = m)
	Net.steam_lobbies.connect(_show_steam_lobbies)
	_select_role("hero")
	_select_faction(Net.profile["faction"])
	_refresh()


func _build_backdrop() -> void:
	var box := SubViewportContainer.new()
	box.stretch = true
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	var vp := SubViewport.new()
	vp.msaa_3d = Viewport.MSAA_2X
	box.add_child(vp)
	_world = WorldView.new()
	vp.add_child(_world)
	_world.build(MapData.new(BACKDROP_SEED))
	_cam = Camera3D.new()
	_cam.fov = 42.0
	vp.add_child(_cam)


# Raises the chosen faction's base behind the menu.
func _raise_base(faction: String) -> void:
	if _stage != null:
		_stage.queue_free()
	_stage = Node3D.new()
	_world.add_child(_stage)
	_world.factions = [faction, faction]
	_world.dress_base(0)
	var base: Vector2 = Cfg.BASE_POS[0]
	var keep := _world.make_keep(0)
	keep.position = Vector3(base.x, 0, base.y)
	_stage.add_child(keep)
	var away := (base - Vector2(Cfg.MAP_W / 2.0, Cfg.MAP_H / 2.0)).normalized()
	var spots := [["barracks", -55.0, 8.5], ["workshop", 30.0, 8.0], ["supply", 75.0, 8.0], ["shrine", -95.0, 8.0], ["tower", 5.0, 12.5]]
	for s in spots:
		var node := _world.make_struct(0, s[0])
		var scaffold := node.get_node_or_null("Scaffold")
		if scaffold != null:
			scaffold.queue_free()
		var at: Vector2 = base + away.rotated(deg_to_rad(s[1])) * float(s[2])
		node.position = Vector3(at.x, 0, at.y)
		_stage.add_child(node)
	var i := 0
	for role in ["melee", "ranged", "tank", "support", "melee", "ranged"]:
		var unit := _world.make_unit(0, role)
		var at: Vector2 = base - away * (11.0 + (i % 3) * 1.4) + away.orthogonal() * (i / 3 * 1.6 - 0.8)
		unit.position = Vector3(at.x, 0, at.y)
		unit.rotation.y = atan2(away.x, away.y)
		_stage.add_child(unit)
		i += 1


func _process(delta: float) -> void:
	if Net.searching():
		var waited := int(Net.matchmaker.waited)
		_start_btn.text = "SEARCHING  %d:%02d   (cancel)" % [waited / 60, waited % 60]
	else:
		_start_btn.text = "START GAME"
	if _cam == null:
		return
	_orbit += delta * ORBIT_SPEED
	var base: Vector2 = Cfg.BASE_POS[0]
	var focus := Vector3(base.x + 6.0, 0, base.y - 6.0)
	_cam.position = focus + Vector3(cos(_orbit) * 26.0, 15.0, sin(_orbit) * 26.0)
	_cam.look_at(focus + Vector3(0, 2.0, 0))
	_cam.rotate_object_local(Vector3.UP, deg_to_rad(16.0))


func _build_shade() -> void:
	var grad := Gradient.new()
	grad.set_color(0, Color(0.03, 0.025, 0.02, 0.93))
	grad.set_color(1, Color(0.03, 0.025, 0.02, 0.0))
	grad.add_point(0.55, Color(0.03, 0.025, 0.02, 0.8))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.width = 256
	tex.height = 4
	var shade := TextureRect.new()
	shade.texture = tex
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	shade.offset_right = 900
	add_child(shade)


func _build_left() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	margin.offset_right = 600
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 56 if side == "left" else 24)
	add_child(margin)
	var column := Ui.column(margin, 8)
	Ui.heading(column, "LIEGESWORN", 56, 800).add_theme_constant_override("outline_size", 8)
	Ui.label(column, "WAR FOR THE SUNDERED VALE", 18, Color(Ui.PARCHMENT, 0.75), Ui.title_font(500))

	name_edit = LineEdit.new()
	name_edit.text = Net.steam.persona if Net.steam.persona != "" else "Commander"
	name_edit.text_changed.connect(func(t: String): Net.profile["name"] = t)
	Net.profile["name"] = name_edit.text
	name_edit.custom_minimum_size = Vector2(0, 40)
	name_edit.placeholder_text = "Your name"
	column.add_child(name_edit)

	Ui.heading(column, "Choose your role")
	var roles := Ui.row(column, 12)
	_role_cards["hero"] = _choice_card(roles, "bastion/captain", "Hero", "Lead a champion in the lanes.", _select_role.bind("hero"))
	_role_cards["commander"] = _choice_card(roles, "bastion/keep", "Commander", "Build, train and command.", _select_role.bind("commander"))

	Ui.heading(column, "Choose your banner")
	var banners := Ui.row(column, 8)
	for key in Cfg.FACTION_KEYS:
		_faction_cards[key] = _portrait(banners, key + "/keep", Cfg.FACTIONS[key]["name"], _select_faction.bind(key), Vector2(159, 92))

	_class_box = Ui.column(column, 8)
	Ui.heading(_class_box, "Hero class")
	_classes = Ui.row(_class_box, 8)
	_class_desc = _note(_class_box)
	_class_desc.custom_minimum_size = Vector2(0, 46)

	_start_btn = Ui.button(column, "", _toggle_search, 58)
	Ui.gild(_start_btn)
	_start_btn.add_theme_font_size_override("font_size", 24)
	_start_btn.disabled = not Net.steam.ok
	_start_btn.tooltip_text = "Matches you with players of your rank."
	status_lbl = _note(column)
	_rank_lbl = _note(column, 14)

	var other := Ui.row(column, 8)
	_btn(other, "Practice vs bots", func(): Net.start_solo(_name(), _cls, _role))
	var custom := _btn(other, "Custom game")
	custom.toggle_mode = true
	custom.toggled.connect(func(open: bool):
		_custom_box.visible = open
		_misc_row.visible = not open)
	_build_custom(column)

	_misc_row = Ui.row(column, 8)
	_btn(_misc_row, "Controls", func(): add_child(ControlsMenu.new()))
	_btn(_misc_row, "Sound", func(): add_child(SoundMenu.new()))
	Ui.graphics_button(_btn(_misc_row, ""))
	_btn(_misc_row, "Quit", func(): get_tree().quit())


func _build_custom(parent: Control) -> void:
	_custom_box = Ui.column(parent, 8)
	_custom_box.visible = false
	var steam_row := Ui.row(_custom_box, 8)
	_btn(steam_row, "Create on Steam", func(): Net.steam_host(_name(), _cls, _role)).disabled = not Net.steam.ok
	_btn(steam_row, "Find Steam games", func():
		steam_panel.visible = true
		Net.steam_find()).disabled = not Net.steam.ok
	var net_row := Ui.row(_custom_box, 8)
	_btn(net_row, "Create (IP)", func(): Net.host(_name(), _cls, _role))
	ip_edit = LineEdit.new()
	ip_edit.text = "127.0.0.1"
	ip_edit.placeholder_text = "IP address"
	ip_edit.custom_minimum_size = Vector2(150, 42)
	ip_edit.tooltip_text = "IP address of the game to join (port %d)." % Net.PORT
	net_row.add_child(ip_edit)
	_btn(net_row, "Join", func(): Net.join(ip_edit.text.strip_edges(), _name(), _cls, _role))


# A new pick means a different place in the pool.
func _stop_search() -> void:
	if Net.searching():
		Net.cancel_search()


func _toggle_search() -> void:
	if Net.searching():
		Net.cancel_search()
	else:
		Net.find_match(_name(), _cls, _role)


func _build_lobby() -> void:
	lobby_panel = _side_panel(Control.PRESET_TOP_RIGHT)
	lobby_panel.offset_top = 40
	var lobby := Ui.column(lobby_panel, 10)
	Ui.heading(lobby, "War council", 22)
	lobby_list = _list(lobby, 260)
	start_btn = _btn(lobby, "Start match (empty slots become bots)", func(): Net.host_start())
	invite_btn = _btn(lobby, "Invite Steam friends", func(): Net.steam.invite_friends())

	steam_panel = _side_panel(Control.PRESET_BOTTOM_RIGHT)
	steam_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	steam_panel.offset_top = -380
	steam_panel.offset_bottom = -40
	steam_panel.visible = false
	var games := Ui.column(steam_panel, 10)
	Ui.heading(games, "Steam games", 22)
	steam_list = _list(games, 200)
	steam_list.item_activated.connect(_join_steam)
	var choices := Ui.row(games, 8)
	_btn(choices, "Refresh", func(): Net.steam_find())
	_btn(choices, "Join", func():
		var chosen := steam_list.get_selected_items()
		if not chosen.is_empty():
			_join_steam(chosen[0]))
	_btn(choices, "Close", func(): steam_panel.visible = false)


func _side_panel(corner: Control.LayoutPreset) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(corner)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.offset_left = -440
	panel.offset_right = -40
	add_child(panel)
	return panel


func _list(parent: Control, height: float) -> ItemList:
	var list := ItemList.new()
	list.custom_minimum_size = Vector2(360, height)
	parent.add_child(list)
	return list


func _btn(parent: Control, text: String, on_press := Callable()) -> Button:
	var b := Ui.button(parent, text, on_press, 42)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b


func _note(parent: Control, pixels := 18) -> Label:
	var note := Ui.label(parent, "", pixels, Color(Ui.PARCHMENT, 0.7))
	note.autowrap_mode = TextServer.AUTOWRAP_WORD
	return note


# A button that stays down while it is the one chosen.
func _choice(parent: Control, on_pick: Callable, size_least: Vector2) -> Button:
	var b := Ui.button(parent, "", on_pick)
	b.custom_minimum_size = size_least
	b.toggle_mode = true
	return b


func _choice_card(parent: Control, icon_key: String, title: String, desc: String, on_pick: Callable) -> Button:
	var b := _choice(parent, on_pick, Vector2(236, 78))
	var sides := Ui.row(b, 10)
	sides.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sides.offset_left = 8
	sides.offset_right = -8
	sides.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Ui.picture(sides, icon_key, 62).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var words := Ui.column(sides)
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Ui.label(words, title, 20, Ui.PARCHMENT, Ui.title_font(700))
	_note(words, 15).text = desc
	return b


func _portrait(parent: Control, icon_key: String, title: String, on_pick: Callable, size_least := Vector2(90, 104)) -> Button:
	var b := _choice(parent, on_pick, size_least)
	b.tooltip_text = title
	var pic := Ui.picture(b, icon_key)
	pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pic.offset_left = 4
	pic.offset_top = 4
	pic.offset_right = -4
	pic.offset_bottom = -24
	var caption := Ui.label(b, title, 14)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	caption.offset_top = -24
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return b


func _show_steam_lobbies(list: Array) -> void:
	_steam_lobbies = list
	steam_list.clear()
	for l in list:
		steam_list.add_item("%s   %d/%d" % [l["name"] if l["name"] != "" else "Liegesworn game", l["players"], l["max"]])
	status_lbl.text = "Found %d Steam game%s." % [list.size(), "" if list.size() == 1 else "s"]


func _join_steam(index: int) -> void:
	if index < _steam_lobbies.size():
		Net.steam_join(int(_steam_lobbies[index]["id"]), _name(), _cls, _role)
		steam_panel.visible = false


func _mark(cards: Dictionary, chosen: String) -> void:
	for key in cards:
		cards[key].button_pressed = key == chosen


func _select_role(role: String) -> void:
	_stop_search()
	_role = role
	Net.profile["role"] = role
	_mark(_role_cards, role)
	_rank_lbl.text = ("Rank as %s: %s" % [role, Net.rank.title(role)]) if Net.steam.ok else Net.steam.reason
	_class_box.modulate.a = 1.0 if role == "hero" else 0.35
	for k in _class_cards:
		_class_cards[k].disabled = role != "hero"


func _select_faction(key: String) -> void:
	_stop_search()
	Net.profile["faction"] = key
	Net.set_faction(0, key)
	_mark(_faction_cards, key)
	for card in _classes.get_children():
		card.queue_free()
	for k in Cfg.CLASS_KEYS:
		_class_cards[k] = _portrait(_classes, Models.hero_key(key, k), Cfg.HERO_CLASSES[k]["name"], _select_class.bind(k))
	_raise_base(key)
	_select_class(_cls)


func _select_class(cls: String) -> void:
	_stop_search()
	_cls = cls
	Net.profile["cls"] = cls
	_mark(_class_cards, cls)
	var kit := Cfg.hero(Net.profile["faction"], cls)
	_class_desc.text = "%s, %s. %s" % [kit["name"], kit.get("title", Cfg.HERO_CLASSES[cls]["name"]), kit.get("blurb", "")]


func _name() -> String:
	var n := name_edit.text.strip_edges()
	return n if n != "" else "Player"


func _refresh() -> void:
	lobby_list.clear()
	var players: Array = Net.players.values()
	players.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["slot"] < b["slot"])
	for p: Dictionary in players:
		var what: String = "Commander" if p.get("role", "hero") == "commander" else Cfg.HERO_CLASSES[p["cls"]]["name"]
		lobby_list.add_item("%s team - %s - %s" % [Cfg.TEAM_NAMES[p["team"]], p["name"], what])
	lobby_panel.visible = Net.online and Net.plan.is_empty()
	start_btn.visible = Net.online and multiplayer.is_server()
	invite_btn.visible = Net.on_steam
