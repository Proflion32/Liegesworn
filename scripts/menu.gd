extends Control

const Cfg = preload("res://scripts/config.gd")
const ControlsMenu = preload("res://scripts/controls_menu.gd")

var name_edit: LineEdit
var class_opt: OptionButton
var role_opt: OptionButton
var ip_edit: LineEdit
var status_lbl: Label
var lobby_list: ItemList
var start_btn: Button
var solo_btn: Button
var host_btn: Button
var join_btn: Button


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color("#10151f")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	center.add_child(panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	panel.add_child(vb)

	var title := Label.new()
	title.text = "LIEGESWORN"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 40)
	title.add_theme_color_override("font_color", Color("#facc15"))
	vb.add_child(title)
	var sub := Label.new()
	sub.text = "War for the Sundered Vale  -  3D prototype"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	vb.add_child(sub)

	var grid := GridContainer.new()
	grid.columns = 2
	vb.add_child(grid)
	grid.add_child(_lbl("Name"))
	name_edit = LineEdit.new()
	name_edit.text = "Commander"
	name_edit.custom_minimum_size = Vector2(300, 0)
	grid.add_child(name_edit)
	grid.add_child(_lbl("Role"))
	role_opt = OptionButton.new()
	role_opt.add_item("Hero  (fight in the lanes)")
	role_opt.add_item("Commander  (build, train and lead the army)")
	role_opt.item_selected.connect(func(i: int): class_opt.disabled = i == 1)
	grid.add_child(role_opt)
	grid.add_child(_lbl("Hero class"))
	class_opt = OptionButton.new()
	for k in Cfg.CLASS_KEYS:
		class_opt.add_item("%s  (%s)" % [Cfg.HERO_CLASSES[k]["name"], Cfg.ABILITIES[Cfg.ability_for_class(k)]["name"]])
	class_opt.selected = 1
	grid.add_child(class_opt)
	grid.add_child(_lbl("Host IP"))
	ip_edit = LineEdit.new()
	ip_edit.text = "127.0.0.1"
	grid.add_child(ip_edit)

	solo_btn = _btn(vb, "Play vs Bots")
	solo_btn.pressed.connect(func(): Net.start_solo(_name(), _cls(), _role()))
	var hb := HBoxContainer.new()
	vb.add_child(hb)
	host_btn = _btn(hb, "Host LAN / Online")
	host_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_btn.pressed.connect(func(): Net.host(_name(), _cls(), _role()))
	join_btn = _btn(hb, "Join")
	join_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_btn.pressed.connect(func(): Net.join(ip_edit.text.strip_edges(), _name(), _cls(), _role()))

	lobby_list = ItemList.new()
	lobby_list.custom_minimum_size = Vector2(0, 140)
	vb.add_child(lobby_list)
	start_btn = _btn(vb, "Start match (empty slots become bots)")
	start_btn.pressed.connect(func(): Net.host_start())
	status_lbl = Label.new()
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	status_lbl.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	vb.add_child(status_lbl)
	var controls_btn := _btn(vb, "Controls")
	controls_btn.pressed.connect(func(): add_child(ControlsMenu.new()))
	var quit_btn := _btn(vb, "Quit")
	quit_btn.pressed.connect(func(): get_tree().quit())

	Net.lobby_changed.connect(_refresh)
	Net.status.connect(func(m: String): status_lbl.text = m)
	_refresh()


func _lbl(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _btn(parent: Control, t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size = Vector2(0, 38)
	parent.add_child(b)
	return b


func _name() -> String:
	var n := name_edit.text.strip_edges()
	return n if n != "" else "Player"


func _cls() -> String:
	return Cfg.CLASS_KEYS[class_opt.selected]


func _role() -> String:
	return "commander" if role_opt.selected == 1 else "hero"


func _refresh() -> void:
	lobby_list.clear()
	for id in Net.players:
		var p: Dictionary = Net.players[id]
		var what: String = "Commander" if p.get("role", "hero") == "commander" else Cfg.HERO_CLASSES[p["cls"]]["name"]
		lobby_list.add_item("%s team - %s - %s%s" % [Cfg.TEAM_NAMES[p["team"]], p["name"], what, "  [host]" if int(id) == 1 else ""])
	var in_lobby := Net.online
	start_btn.visible = in_lobby and multiplayer.is_server()
	lobby_list.visible = in_lobby
