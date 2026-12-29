extends PanelContainer

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Items = preload("res://scripts/items.gd")
const Abilities = preload("res://scripts/abilities.gd")
const Keybinds = preload("res://scripts/keybinds.gd")
const Models = preload("res://scripts/models.gd")
const Ui = preload("res://scripts/ui_theme.gd")
const IconSlot = preload("res://scripts/icon_slot.gd")
const StatBar = preload("res://scripts/stat_bar.gd")

# Your hero at the foot of the screen: portrait, health and mana, abilities, items, gold, and what is working on you.

const WIDTH := 880.0
const HEIGHT := 156.0
const ABILITY_KEYS := ["ability_q", "ability_w", "ability_e", "ability_r"]
const HEALTH := Color("#4fae5b")
const MANA := Color("#4a86d8")
const EXPERIENCE := Color("#a06bd6")
const TITLE_TINT := "#e9bf5c"
const NOTE_TINT := "#a99c86"

signal shop_pressed

var game
var _portrait: IconSlot
var _level: Label
var _name: Label
var _health: StatBar
var _mana: StatBar
var _xp: StatBar
var _passive: IconSlot
var _abilities := []
var _items := []
var _gold: Button
var _numbers: Label
var _effects: HBoxContainer
var _cooldowns := {}


func _init(of_game) -> void:
	game = of_game
	add_theme_stylebox_override("panel", Ui.frame("panel", 13))
	custom_minimum_size = Vector2(WIDTH, HEIGHT)
	set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	offset_left = -WIDTH / 2.0
	offset_right = WIDTH / 2.0
	offset_top = -HEIGHT - 8
	offset_bottom = -8
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	add_child(row)
	_build_portrait(row)
	_build_middle(row)
	_build_items(row)


func _ready() -> void:
	_effects = HBoxContainer.new()
	_effects.add_theme_constant_override("separation", 5)
	_effects.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_effects.offset_left = -WIDTH / 2.0 + 148
	_effects.offset_top = -HEIGHT - 52
	_effects.offset_bottom = -HEIGHT - 14
	get_parent().add_child(_effects)


func _build_portrait(row: Control) -> void:
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(128, 128)
	row.add_child(holder)
	_portrait = IconSlot.new()
	_portrait.size = Vector2(128, 128)
	holder.add_child(_portrait)
	_level = Label.new()
	_level.add_theme_stylebox_override("normal", Ui.frame("plain", 3))
	_level.add_theme_font_override("font", Ui.BOLD)
	_level.add_theme_color_override("font_color", Ui.GOLD)
	_level.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_level.position = Vector2(-5, 100)
	_level.custom_minimum_size = Vector2(34, 30)
	holder.add_child(_level)


func _build_middle(row: Control) -> void:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 3)
	row.add_child(column)
	_health = StatBar.new(HEALTH, 22)
	_mana = StatBar.new(MANA, 18)
	_xp = StatBar.new(EXPERIENCE, 6)
	for bar in [_health, _mana, _xp]:
		column.add_child(bar)
	var slots := HBoxContainer.new()
	slots.add_theme_constant_override("separation", 7)
	column.add_child(slots)
	_passive = _slot(slots, 46)
	_passive.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	for k in 4:
		var slot := _slot(slots, 66)
		slot.ranks = Cfg.BASIC_RANKS if k < 3 else Cfg.ULTIMATE_LEVELS.size()
		slot.picked.connect(func(_button: int): game.cast_at_cursor(k))
		slot.learned.connect(func(): Net.send_command({"t": "learn", "k": k}))
		_abilities.append(slot)
	_numbers = Label.new()
	_numbers.add_theme_font_size_override("font_size", 16)
	_numbers.add_theme_color_override("font_color", Color(Ui.PARCHMENT, 0.8))
	_numbers.add_theme_constant_override("line_spacing", -2)
	_numbers.mouse_filter = Control.MOUSE_FILTER_PASS
	slots.add_child(_numbers)


func _build_items(row: Control) -> void:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 5)
	row.add_child(column)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	column.add_child(grid)
	for i in Items.SLOTS:
		var slot := _slot(grid, 43)
		slot.picked.connect(_item_picked.bind(i))
		_items.append(slot)
	_gold = Button.new()
	_gold.icon = Ui.icon("env/gold-sack")
	_gold.expand_icon = true
	_gold.focus_mode = Control.FOCUS_NONE
	_gold.custom_minimum_size = Vector2(137, 32)
	_gold.add_theme_color_override("font_color", Ui.GOLD)
	for state in ["normal", "hover", "pressed"]:
		_gold.add_theme_stylebox_override(state, Ui.frame(Ui.BUTTONS[state], 3))
	_gold.pressed.connect(func(): shop_pressed.emit())
	column.add_child(_gold)


func _slot(parent: Control, side: float) -> IconSlot:
	var slot := IconSlot.new()
	slot.custom_minimum_size = Vector2(side, side)
	slot.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	parent.add_child(slot)
	return slot


func _item_picked(button: int, i: int) -> void:
	if button == MOUSE_BUTTON_RIGHT:
		Net.send_command({"t": "sell", "i": i})
	else:
		game.use_item_at_cursor(i)


func refresh(me: Array, v: Dictionary) -> void:
	var cls: String = me[Sim.Hero.CLS]
	var faction: String = game.factions[me[Sim.Hero.TEAM]]
	var kit := Cfg.hero(faction, cls)
	var alive: bool = v.get("alive", true)
	var hp: float = v.get("hp", 0.0)
	var max_hp: float = v.get("max_hp", 1.0)
	_portrait.tex = Ui.icon(Models.hero_key(faction, cls))
	_portrait.face_on = Cfg.TEAM_DARK[me[Sim.Hero.TEAM]].darkened(0.3)
	_portrait.dim = not alive
	_portrait.waits = 0.0 if alive else float(me[Sim.Hero.RESPAWN])
	_portrait.cooldown = maxf(_portrait.cooldown, _portrait.waits) if not alive else 0.0
	_portrait.explain("[b][color=%s]%s[/color][/b]  %s\n%s\n[color=%s]%s[/color]" % [TITLE_TINT, kit["name"], kit.get("title", ""), kit.get("blurb", ""),
		NOTE_TINT, kit.get("tip", "")])
	_portrait.queue_redraw()
	_level.text = str(me[Sim.Hero.LEVEL])
	var shield: float = v.get("shield", 0.0)
	_health.fill(hp, max_hp, "%d / %d" % [hp, max_hp] + ("  +%d" % shield if shield > 0.5 else ""), shield)
	_mana.fill(me[Sim.Hero.MANA], me[Sim.Hero.MAX_MANA], "%d / %d" % [me[Sim.Hero.MANA], me[Sim.Hero.MAX_MANA]])
	_xp.fill(me[Sim.Hero.XP], me[Sim.Hero.XP_NEXT])
	_gold.text = str(int(me[Sim.Hero.GOLD]))
	_gold.tooltip_text = "Shop  [%s]\n%s" % [Keybinds.label("shop"), "Open for you here." if me[Sim.Hero.CAN_SHOP] else "You can look now, and buy at your base."]
	_numbers.text = "Damage  %d\nPower  %d\nArmour  %d" % [me[Sim.Hero.DMG], me[Sim.Hero.POWER], me[Sim.Hero.ARMOR]]
	_refresh_abilities(me, kit, faction, cls)
	_refresh_items(me)
	_refresh_effects(me[Sim.Hero.STATUS])


func _refresh_abilities(me: Array, kit: Dictionary, faction: String, cls: String) -> void:
	_passive.tex = Ui.icon("%s/%s/passive" % [faction, cls])
	_passive.text = String(kit["passive"]["name"]).left(1)
	_passive.explain("[b][color=%s]%s[/color][/b]  [color=%s]always on[/color]\n%s" % [TITLE_TINT, kit["passive"]["name"], NOTE_TINT, kit["passive"]["desc"]])
	_passive.queue_redraw()
	for k in 4:
		var slot: IconSlot = _abilities[k]
		var ability: Dictionary = kit["abilities"][k]
		var rank: int = me[Sim.Hero.RANKS][k]
		var mana := Abilities.val(ability.get("mana", 0.0), maxi(rank, 1))
		slot.tex = Ui.icon("%s/%s/%d" % [faction, cls, k])
		slot.hotkey = Keybinds.label(ABILITY_KEYS[k])
		slot.rank = rank
		slot.dim = rank == 0
		slot.lacks_mana = rank > 0 and float(me[Sim.Hero.MANA]) < mana
		slot.can_learn = me[Sim.Hero.POINTS] > 0 and rank < Cfg.rank_cap(k, me[Sim.Hero.LEVEL])
		_wait(slot, "a%d" % k, me[Sim.Hero.CDS][k])
		slot.explain(describe(ability, maxi(rank, 1), slot.hotkey) + ("\n[color=%s]Learn it with Ctrl+%s or the plus.[/color]" % [TITLE_TINT, slot.hotkey] if slot.can_learn else ""))
		slot.queue_redraw()


func _refresh_items(me: Array) -> void:
	for i in Items.SLOTS:
		var slot: IconSlot = _items[i]
		var key: String = me[Sim.Hero.ITEMS][i] if i < me[Sim.Hero.ITEMS].size() else ""
		slot.tex = Ui.icon("item/" + key) if key != "" else null
		slot.hotkey = Keybinds.label("item_%d" % (i + 1)) if key != "" and Items.ALL[key].has("active") else ""
		_wait(slot, "i%d" % i, me[Sim.Hero.ITEM_CDS][i] if key != "" and i < me[Sim.Hero.ITEM_CDS].size() else 0.0)
		slot.explain(describe_item(key) + "\n[color=%s]Right-click sells it for %d at your base.[/color]" % [NOTE_TINT, Items.ALL[key]["cost"] * Items.SELL_BACK] if key != "" else "")
		slot.queue_redraw()


# Snapshots carry only what is left of a wait, so the longest seen stands for the whole of it.
func _wait(slot: IconSlot, key: String, left: float) -> void:
	_cooldowns[key] = maxf(left, _cooldowns.get(key, 0.0)) if left > 0.0 else 0.0
	slot.waits = left
	slot.cooldown = _cooldowns[key]


func _refresh_effects(status: Array) -> void:
	var shown := status.filter(func(s: Array) -> bool: return Ui.status_icon(s[0]) != null)
	while _effects.get_child_count() < shown.size():
		_slot(_effects, 34)
	for i in _effects.get_child_count():
		var slot: IconSlot = _effects.get_child(i)
		slot.visible = i < shown.size()
		if slot.visible:
			slot.tex = Ui.status_icon(shown[i][0])
			slot.badge = str(shown[i][2]) if shown[i][2] > 1 else ""
			slot.tooltip_text = "%s, %.0f s" % [String(shown[i][0]).capitalize(), maxf(1.0, shown[i][1])]
			slot.queue_redraw()


static func describe(ability: Dictionary, rank: int, hotkey := "") -> String:
	var facts := []
	var mana := Abilities.val(ability.get("mana", 0.0), rank)
	if mana > 0.0:
		facts.append("[color=#8fb8f0]%d mana[/color]" % mana)
	facts.append("%.0f s" % Abilities.val(ability.get("cd", 0.0), rank))
	if ability.get("range", 0.0) is float and float(ability.get("range", 0.0)) > 0.0:
		facts.append("range %.1f" % ability["range"])
	return "[b][color=%s]%s[/color][/b]%s\n%s\n%s" % [TITLE_TINT, ability["name"], "  [color=%s][%s][/color]" % [NOTE_TINT, hotkey] if hotkey != "" else "", "   ".join(facts), ability["desc"]]


static func describe_item(key: String) -> String:
	var item: Dictionary = Items.ALL[key]
	var stats := []
	for stat: String in item["stats"]:
		var amount: float = item["stats"][stat]
		stats.append("[color=#a9d68f]+%s %s[/color]" % ["%d%%" % roundi(amount * 100) if absf(amount) < 1.0 else "%d" % amount if fmod(amount, 1.0) == 0.0 else "%.1f" % amount, Ui.STAT_NAMES.get(stat, stat)])
	return "[b][color=%s]%s[/color][/b]\n%s%s" % [TITLE_TINT, item["name"], "\n".join(stats) + "\n" if not stats.is_empty() else "", item["desc"]]
