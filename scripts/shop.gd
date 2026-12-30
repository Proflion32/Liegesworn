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
	var column := Ui.column(self, 8)
	var head := Ui.row(column)
	Ui.heading(head, "The Quartermaster", 24)
	Ui.gap(head)
	Ui.button(head, "Close", toggle)
	var body := Ui.row(column, 18)
	_build_shelves(body)
	body.add_child(VSeparator.new())
	_build_counter(body)


func _build_shelves(body: Control) -> void:
	var shelves := Ui.column(body)
	for shelf in SHELVES:
		Ui.heading(shelves, shelf[0], 14)
		var row := Ui.row(shelves, 6)
		for key in Items.ALL:
			if Items.ALL[key]["tag"] in shelf[1]:
				_tiles[key] = _add_tile(row, 60, key)


func _add_tile(row: Control, side: float, key: String) -> IconSlot:
	var tile: IconSlot = IconSlot.add(row, side, Ui.icon("item/" + key))
	tile.picked.connect(_picked.bind(key))
	return tile


func _build_counter(body: Control) -> void:
	var counter := Ui.column(body, 10)
	counter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_words = RichTextLabel.new()
	_words.bbcode_enabled = true
	_words.custom_minimum_size = Vector2(220, 170)
	counter.add_child(_words)
	_parts = _add_row(counter, "Made from")
	_makes = _add_row(counter, "Builds into")
	Ui.gap(counter)
	_note = Ui.label(counter, "", 18, Color(Ui.PARCHMENT, 0.65))
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD
	_buy = Ui.button(counter, "", _buy_chosen, 46)
	Ui.gild(_buy)


func _add_row(counter: Control, title: String) -> HBoxContainer:
	var block := Ui.column(counter)
	Ui.heading(block, title, 14)
	return Ui.row(block)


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
		_add_tile(row, 40, key).tooltip_text = Items.ALL[key]["name"]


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
