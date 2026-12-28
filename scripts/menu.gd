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
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	margin.add_child(vb)

	var title := Label.new()
	title.text = "LIEGESWORN"
	title.add_theme_font_override("font", Ui.title_font(800))
	title.add_theme_font_size_override("font_size", 56)
	title.add_theme_color_override("font_color", Ui.GOLD)
	title.add_theme_constant_override("outline_size", 8)
	vb.add_child(title)
	var sub := Label.new()
	sub.text = "WAR FOR THE SUNDERED VALE"
	sub.add_theme_font_override("font", Ui.title_font(500))
	sub.add_theme_font_size_override("font_size", 18)
	sub.add_theme_color_override("font_color", Color(Ui.PARCHMENT, 0.75))
	vb.add_child(sub)

	name_edit = LineEdit.new()
	name_edit.text = Net.steam.persona if Net.steam.persona != "" else "Commander"
	name_edit.text_changed.connect(func(t: String): Net.profile["name"] = t)
	Net.profile["name"] = name_edit.text
	name_edit.custom_minimum_size = Vector2(0, 40)
	name_edit.placeholder_text = "Your name"
	vb.add_child(name_edit)

	vb.add_child(Ui.heading("Choose your role"))
	var roles := HBoxContainer.new()
	roles.add_theme_constant_override("separation", 12)
	vb.add_child(roles)
	_role_cards["hero"] = _choice_card(roles, "bastion/captain", "Hero", "Lead a champion in the lanes.",
		_select_role.bind("hero"), Vector2(236, 78))
	_role_cards["commander"] = _choice_card(roles, "bastion/keep", "Commander", "Build, train and command.",
		_select_role.bind("commander"), Vector2(236, 78))

	vb.add_child(Ui.heading("Choose your banner"))
	var banners := HBoxContainer.new()
	banners.add_theme_constant_override("separation", 8)
	vb.add_child(banners)
	for key in Cfg.FACTION_KEYS:
		_faction_cards[key] = _portrait(banners, key + "/keep", Cfg.FACTIONS[key]["name"], _select_faction.bind(key), Vector2(159, 92))

	_class_box = VBoxContainer.new()
	_class_box.add_theme_constant_override("separation", 8)
	vb.add_child(_class_box)
	_class_box.add_child(Ui.heading("Hero class"))
	_classes = HBoxContainer.new()
	_classes.add_theme_constant_override("separation", 8)
	_class_box.add_child(_classes)
	_class_desc = Label.new()
	_class_desc.autowrap_mode = TextServer.AUTOWRAP_WORD
	_class_desc.custom_minimum_size = Vector2(0, 46)
	_class_desc.add_theme_color_override("font_color", Color(Ui.PARCHMENT, 0.7))
	_class_box.add_child(_class_desc)

	_start_btn = Button.new()
	_start_btn.custom_minimum_size = Vector2(0, 58)
	Ui.gild(_start_btn)
	_start_btn.add_theme_font_size_override("font_size", 24)
	_start_btn.disabled = not Net.steam.ok
	_start_btn.tooltip_text = "Matches you with players of your rank."
	_start_btn.pressed.connect(_toggle_search)
	vb.add_child(_start_btn)
	status_lbl = Label.new()
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	status_lbl.add_theme_color_override("font_color", Color(Ui.PARCHMENT, 0.7))
	vb.add_child(status_lbl)
	_rank_lbl = Label.new()
	_rank_lbl.add_theme_font_size_override("font_size", 14)
	_rank_lbl.add_theme_color_override("font_color", Color(Ui.PARCHMENT, 0.7))
	vb.add_child(_rank_lbl)

	var other := HBoxContainer.new()
	other.add_theme_constant_override("separation", 8)
	vb.add_child(other)
	var practice := _btn(other, "Practice vs bots")
	practice.pressed.connect(func(): Net.start_solo(_name(), _cls, _role))
	var custom := _btn(other, "Custom game")
	custom.toggle_mode = true
	custom.toggled.connect(func(open: bool):
		_custom_box.visible = open
		_misc_row.visible = not open)
	_build_custom(vb)

	_misc_row = HBoxContainer.new()
	_misc_row.add_theme_constant_override("separation", 8)
	vb.add_child(_misc_row)
	var controls := _btn(_misc_row, "Controls")
	controls.pressed.connect(func(): add_child(ControlsMenu.new()))
	var sound := _btn(_misc_row, "Sound")
	sound.pressed.connect(func(): add_child(SoundMenu.new()))
	var graphics := _btn(_misc_row, "")
	Ui.graphics_button(graphics)
	var quit := _btn(_misc_row, "Quit")
	quit.pressed.connect(func(): get_tree().quit())


func _build_custom(parent: Control) -> void:
	_custom_box = VBoxContainer.new()
	_custom_box.add_theme_constant_override("separation", 8)
	_custom_box.visible = false
	parent.add_child(_custom_box)
	var steam_row := HBoxContainer.new()
	steam_row.add_theme_constant_override("separation", 8)
	_custom_box.add_child(steam_row)
	var steam_host := _btn(steam_row, "Create on Steam")
	steam_host.pressed.connect(func(): Net.steam_host(_name(), _cls, _role))
	var steam_find := _btn(steam_row, "Find Steam games")
	steam_find.pressed.connect(func():
		steam_panel.visible = true
		Net.steam_find())
	for b in [steam_host, steam_find]:
		b.disabled = not Net.steam.ok
	var net_row := HBoxContainer.new()
	net_row.add_theme_constant_override("separation", 8)
	_custom_box.add_child(net_row)
	var host := _btn(net_row, "Create (IP)")
	host.pressed.connect(func(): Net.host(_name(), _cls, _role))
	ip_edit = LineEdit.new()
	ip_edit.text = "127.0.0.1"
	ip_edit.placeholder_text = "IP address"
	ip_edit.custom_minimum_size = Vector2(150, 42)
	ip_edit.tooltip_text = "IP address of the game to join (port %d)." % Net.PORT
	net_row.add_child(ip_edit)
	var join := _btn(net_row, "Join")
	join.pressed.connect(func(): Net.join(ip_edit.text.strip_edges(), _name(), _cls, _role))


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
	lobby_panel = PanelContainer.new()
	lobby_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	lobby_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	lobby_panel.offset_left = -440
	lobby_panel.offset_right = -40
	lobby_panel.offset_top = 40
	add_child(lobby_panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	lobby_panel.add_child(vb)
	var head := Ui.heading("War council")
	head.add_theme_font_size_override("font_size", 22)
	vb.add_child(head)
	lobby_list = ItemList.new()
	lobby_list.custom_minimum_size = Vector2(360, 260)
	vb.add_child(lobby_list)
	start_btn = _btn(vb, "Start match (empty slots become bots)")
	start_btn.pressed.connect(func(): Net.host_start())
	invite_btn = _btn(vb, "Invite Steam friends")
	invite_btn.pressed.connect(func(): Net.steam.invite_friends())

	steam_panel = PanelContainer.new()
	steam_panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	steam_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	steam_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	steam_panel.offset_left = -440
	steam_panel.offset_right = -40
	steam_panel.offset_top = -380
	steam_panel.offset_bottom = -40
	steam_panel.visible = false
	add_child(steam_panel)
	var svb := VBoxContainer.new()
	svb.add_theme_constant_override("separation", 10)
	steam_panel.add_child(svb)
	var shead := Ui.heading("Steam games")
	shead.add_theme_font_size_override("font_size", 22)
	svb.add_child(shead)
	steam_list = ItemList.new()
	steam_list.custom_minimum_size = Vector2(360, 200)
	steam_list.item_activated.connect(_join_steam)
	svb.add_child(steam_list)
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 8)
	svb.add_child(srow)
	var refresh := _btn(srow, "Refresh")
	refresh.pressed.connect(func(): Net.steam_find())
	var join_sel := _btn(srow, "Join")
	join_sel.pressed.connect(func():
		var sel := steam_list.get_selected_items()
		if not sel.is_empty():
			_join_steam(sel[0]))
	var close := _btn(srow, "Close")
	close.pressed.connect(func(): steam_panel.visible = false)


func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c


func _btn(parent: Control, t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size = Vector2(0, 42)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(b)
	return b


func _choice_card(parent: Control, icon_key: String, title: String, desc: String, on_pick: Callable, size: Vector2) -> Button:
	var b := Button.new()
	b.custom_minimum_size = size
	b.toggle_mode = true
	b.pressed.connect(on_pick)
	parent.add_child(b)
	var hb := HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	hb.offset_left = 8
	hb.offset_right = -8
	hb.add_theme_constant_override("separation", 10)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(hb)
	var pic := TextureRect.new()
	pic.texture = Ui.icon(icon_key)
	pic.custom_minimum_size = Vector2(62, 62)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(pic)
	var text := VBoxContainer.new()
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(text)
	var t := Label.new()
	t.text = title
	t.add_theme_font_override("font", Ui.title_font(700))
	t.add_theme_font_size_override("font_size", 20)
	text.add_child(t)
	var d := Label.new()
	d.text = desc
	d.autowrap_mode = TextServer.AUTOWRAP_WORD
	d.add_theme_font_size_override("font_size", 15)
	d.add_theme_color_override("font_color", Color(Ui.PARCHMENT, 0.7))
	text.add_child(d)
	return b


func _portrait(parent: Control, icon_key: String, title: String, on_pick: Callable, size := Vector2(90, 104)) -> Button:
	var b := Button.new()
	b.custom_minimum_size = size
	b.toggle_mode = true
	b.tooltip_text = title
	b.pressed.connect(on_pick)
	parent.add_child(b)
	var pic := TextureRect.new()
	pic.texture = Ui.icon(icon_key)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.set_anchors_preset(Control.PRESET_FULL_RECT)
	pic.offset_left = 4
	pic.offset_top = 4
	pic.offset_right = -4
	pic.offset_bottom = -24
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(pic)
	var l := Label.new()
	l.text = title
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 14)
	l.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	l.offset_top = -24
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(l)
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


func _select_role(role: String) -> void:
	_stop_search()
	_role = role
	Net.profile["role"] = role
	for k in _role_cards:
		_role_cards[k].button_pressed = k == role
	_rank_lbl.text = ("Rank as %s: %s" % [role, Net.rank.title(role)]) if Net.steam.ok else Net.steam.reason
	_class_box.modulate.a = 1.0 if role == "hero" else 0.35
	for k in _class_cards:
		_class_cards[k].disabled = role != "hero"


func _select_faction(key: String) -> void:
	_stop_search()
	Net.profile["faction"] = key
	Net.set_faction(0, key)
	for k in _faction_cards:
		_faction_cards[k].button_pressed = k == key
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
	for k in _class_cards:
		_class_cards[k].button_pressed = k == cls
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
