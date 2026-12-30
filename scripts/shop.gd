extends PanelContainer

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Items = preload("res://scripts/items.gd")
const Ui = preload("res://scripts/ui_theme.gd")
const IconSlot = preload("res://scripts/icon_slot.gd")
const HeroConsole = preload("res://scripts/hero_console.gd")

# The quartermaster's wares, by what they are good for. A click shows an item, its parts and what it goes into; a second click, a
# right-click or the button buys it.

const SHELVES := [["Attack", ["attack"]], ["Magic", ["magic"]], ["Guard", ["guard"]], ["Travel & team", ["potion", "speed", "team"]]]

var game
var _tiles := {}
var _chosen := "boots"
var _words: RichTextLabel
var _parts: HBoxContainer
var _makes: HBoxContainer
var _buy: Button
var _note: Label


func _init(of_game) -> void:
	game = of_game
	visible = false
	set_anchors_preset(Control.PRESET_CENTER)
	offset_left = -330
	offset_right = 330
	offset_top = -290
	offset_bottom = 180
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	add_child(column)
	var head := HBoxContainer.new()
	column.add_child(head)
	var title := Ui.heading("The Quartermaster", 24)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close := Button.new()
	close.text = "Close"
	close.pressed.connect(toggle)
	head.add_child(close)
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 18)
	column.add_child(body)
	_build_shelves(body)
	body.add_child(VSeparator.new())
	_build_counter(body)


func _build_shelves(body: Control) -> void:
	var shelves := VBoxContainer.new()
	shelves.add_theme_constant_override("separation", 4)
	body.add_child(shelves)
	for shelf in SHELVES:
		shelves.add_child(Ui.heading(shelf[0], 14))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		shelves.add_child(row)
		for key in Items.ALL:
			if Items.ALL[key]["tag"] in shelf[1]:
				var tile := IconSlot.new()
				tile.custom_minimum_size = Vector2(60, 60)
				tile.tex = Ui.icon("item/" + key)
				tile.picked.connect(_picked.bind(key))
				row.add_child(tile)
				_tiles[key] = tile


func _build_counter(body: Control) -> void:
	var counter := VBoxContainer.new()
	counter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	counter.add_theme_constant_override("separation", 10)
	body.add_child(counter)
	_words = RichTextLabel.new()
	_words.bbcode_enabled = true
	_words.custom_minimum_size = Vector2(220, 170)
	counter.add_child(_words)
	_parts = _add_row(counter, "Made from")
	_makes = _add_row(counter, "Builds into")
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	counter.add_child(gap)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD
	_note.add_theme_color_override("font_color", Color(Ui.PARCHMENT, 0.65))
	counter.add_child(_note)
	_buy = Button.new()
	_buy.custom_minimum_size = Vector2(0, 46)
	Ui.gild(_buy)
	_buy.pressed.connect(_buy_chosen)
	counter.add_child(_buy)


func _add_row(counter: Control, title: String) -> HBoxContainer:
	var block := VBoxContainer.new()
	block.add_child(Ui.heading(title, 14))
	var row := HBoxContainer.new()
	block.add_child(row)
	counter.add_child(block)
	return row


func toggle() -> void:
	visible = not visible
	UiSound.play("ui_open" if visible else "ui_close")
	if visible:
		_choose(_chosen)


func _picked(button: int, key: String) -> void:
	var again := key == _chosen
	_choose(key)
	if again or button == MOUSE_BUTTON_RIGHT:
		_buy_chosen()


func _buy_chosen() -> void:
	if not _buy.disabled:
		Net.send_command({"t": "buy", "item": _chosen})


func _choose(key: String) -> void:
	_chosen = key
	_words.text = HeroConsole.describe_item(key)
	_fill(_parts, Items.ALL[key].get("from", []))
	_fill(_makes, Items.ALL.keys().filter(func(other: String) -> bool: return key in Items.ALL[other].get("from", [])))
	refresh()


func _fill(row: HBoxContainer, keys: Array) -> void:
	row.get_parent().visible = not keys.is_empty()
	for old in row.get_children():
		old.queue_free()
	for key in keys:
		var tile := IconSlot.new()
		tile.custom_minimum_size = Vector2(40, 40)
		tile.tex = Ui.icon("item/" + key)
		tile.tooltip_text = Items.ALL[key]["name"]
		tile.picked.connect(_picked.bind(key))
		row.add_child(tile)


func refresh() -> void:
	var me: Array = game.hero_info.get(game.my_hero_id, [])
	if not visible or me.is_empty():
		return
	var owned: Array = me[Sim.Hero.ITEMS]
	var gold: float = me[Sim.Hero.GOLD]
	for key in _tiles:
		var tile: IconSlot = _tiles[key]
		var cost: float = Items.price(key, owned)[0]
		tile.badge = str(int(cost))
		tile.dim = gold < cost
		tile.lit = key == _chosen
		tile.queue_redraw()
	var deal := Items.price(_chosen, owned)
	var full: bool = deal[1].is_empty() and owned.find("") < 0 and owned.size() >= Items.SLOTS
	var reason := ""
	if not me[Sim.Hero.CAN_SHOP]:
		reason = "Return to your base to buy."
	elif gold < deal[0]:
		reason = "You need %d more gold." % ceili(deal[0] - gold)
	elif full:
		reason = "Your bag is full. Right-click an item to sell it."
	_note.text = reason
	_buy.disabled = reason != ""
	_buy.text = "Buy for %d" % deal[0]
