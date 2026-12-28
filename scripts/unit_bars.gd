extends Control

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Ui = preload("res://scripts/ui_theme.gd")

# What floats over the units: health, names and the numbers of the blows. Bars and names make room for each other, and
# blows that land together add up to one number.

const OWN := Color("#58c46a")
const FOE := Color("#e0503f")
const WILD := Color("#e39a3b")
const ME := Color("#f2c53d")
const INK := Color(0.05, 0.04, 0.035, 0.86)
const LOST := Color("#f7e7c0")
const SHIELD := Color("#e9eef5")
const HERO_BAR := Vector2(72, 8)
const SMALL_BAR := Vector2(30, 4)
const BADGE := 16.0
const STRUCTURE_BAR := Vector2(92, 7)
const HEALTH_PER_TICK := 200.0
# How far a bar may be pushed up to clear the ones in front of it.
const LIFTS := [0.0, 8.0, 16.0, 24.0, 32.0, 42.0, 52.0]
const SETTLE := 12.0
const LAG := 2.5
const NUMBER_LIFE := 0.95
const NUMBER_JOIN := 0.45
const NUMBER_GAP := 20.0

var game
var commander
# By unit id: how far its bar sits above its head, and the health it shows as just lost.
var _lift := {}
var _ghost := {}
var _numbers := []


func _init(of_game, of_commander) -> void:
	game = of_game
	commander = of_commander
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


# Shows a blow on unit `id`, adding to the number already there if it is fresh.
func struck(id: int, amount: int, color: Color) -> void:
	if amount <= 0:
		return
	for n in _numbers:
		if n["id"] == id and n["color"] == color and n["t"] < NUMBER_JOIN:
			n["amount"] += amount
			n["t"] = minf(n["t"], 0.08)
			return
	var slot := 0
	while _numbers.any(func(n: Dictionary) -> bool: return n["id"] == id and n["slot"] == slot):
		slot += 1
	_numbers.append({"id": id, "amount": amount, "color": color, "t": 0.0, "slot": slot, "at": Vector2.INF})


func _process(delta: float) -> void:
	for n in _numbers:
		n["t"] += delta / NUMBER_LIFE
	_numbers = _numbers.filter(func(n: Dictionary) -> bool: return n["t"] < 1.0)
	queue_redraw()


func _draw() -> void:
	if game == null or game.world == null:
		return
	var shown := _shown()
	_make_room(shown)
	for i in range(shown.size() - 1, -1, -1):
		_draw_bar(shown[i])
	for n in _numbers:
		_draw_number(n)
	if commander != null and commander.drag_rect.size.length() > 6.0:
		var dragged: Rect2 = commander.drag_rect.abs()
		draw_rect(dragged, Color(Ui.GOLD, 0.1))
		draw_rect(dragged, Color(Ui.GOLD, 0.9), false, 1.5)


# The bars on screen, most important first.
func _shown() -> Array:
	var cam: Camera3D = game.rig.cam
	var out := []
	for v in game.world.visuals.values():
		var kind: int = v["kind"]
		if not v["alive"] or kind == Sim.Kind.MINE or v.get("hidden", false):
			continue
		var top: Vector3 = v["node"].position + Vector3(0, v["height"], 0)
		if cam.is_position_behind(top):
			continue
		var at := cam.unproject_position(top)
		if not Rect2(Vector2.ZERO, size).grow(50).has_point(at):
			continue
		var frac := clampf(float(v["hp"]) / maxf(1.0, float(v["max_hp"])), 0.0, 1.0)
		var hero := kind == Sim.Kind.HERO
		var structure := kind in [Sim.Kind.TOWER, Sim.Kind.KEEP, Sim.Kind.STRUCT]
		var rising: bool = kind == Sim.Kind.STRUCT and v["progress"] < 1.0
		if frac >= 0.999 and not hero and not rising and not game.world.selected.has(v["id"]):
			continue
		var bar := HERO_BAR if hero else STRUCTURE_BAR if structure else SMALL_BAR
		var rank := 0 if v["id"] == game.my_hero_id else 1 if hero else 2 if structure else 3
		out.append({"v": v, "at": at, "bar": bar, "frac": frac, "rank": rank, "hero": hero, "rising": rising})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["rank"] < b["rank"] if a["rank"] != b["rank"] else int(a["v"]["id"]) < int(b["v"]["id"]))
	return out


func _make_room(shown: Array) -> void:
	var taken: Array[Rect2] = []
	var k := 1.0 - exp(-SETTLE * get_process_delta_time())
	for s in shown:
		var id: int = s["v"]["id"]
		var space := _space(s)
		var want := 0.0
		for lift: float in LIFTS:
			want = lift
			var moved := Rect2(space.position - Vector2(0, lift), space.size)
			if not taken.any(func(r: Rect2) -> bool: return r.intersects(moved)):
				break
		taken.append(Rect2(space.position - Vector2(0, want), space.size))
		_lift[id] = lerpf(_lift.get(id, want), want, k)


func _space(s: Dictionary) -> Rect2:
	var bar: Vector2 = s["bar"]
	var room := Vector2(BADGE, 15.0) if s["hero"] else Vector2.ZERO
	return Rect2(s["at"] - Vector2(bar.x / 2.0, 0) - room, bar + room).grow(2.0)


func _color(v: Dictionary) -> Color:
	if v["id"] == game.my_hero_id:
		return ME
	if v["team"] == game.my_team:
		return OWN
	return FOE if v["team"] in [0, 1] else WILD


func _draw_bar(s: Dictionary) -> void:
	var v: Dictionary = s["v"]
	var id: int = v["id"]
	var bar: Vector2 = s["bar"]
	var r := Rect2(s["at"] - Vector2(bar.x / 2.0, float(_lift[id])), bar).abs()
	r.position = r.position.round()
	var frac: float = s["frac"]
	_ghost[id] = maxf(frac, float(_ghost.get(id, frac)) - get_process_delta_time() / LAG)
	draw_rect(r.grow(1.5), INK)
	draw_rect(Rect2(r.position, Vector2(bar.x * float(_ghost[id]), bar.y)), Color(LOST, 0.75))
	var filled := Rect2(r.position, Vector2(bar.x * frac, bar.y))
	var color := _color(v)
	draw_rect(filled, color)
	draw_rect(Rect2(filled.position, Vector2(filled.size.x, bar.y * 0.4)), Color(color.lightened(0.35), 0.8))
	var shield := float(v.get("shield", 0.0)) / maxf(1.0, float(v["max_hp"]))
	if shield > 0.0:
		var from := minf(frac, 1.0 - minf(shield, 1.0))
		draw_rect(Rect2(r.position + Vector2(bar.x * from, 0), Vector2(bar.x * minf(shield, 1.0 - from), bar.y)), Color(SHIELD, 0.9))
	if s["hero"]:
		var ticks := float(v["max_hp"]) / HEALTH_PER_TICK
		for i in range(1, int(ceil(ticks))):
			var x := r.position.x + bar.x * i / ticks
			draw_line(Vector2(x, r.position.y), Vector2(x, r.position.y + bar.y * (1.0 if i % 5 == 0 else 0.5)), Color(0, 0, 0, 0.5), 1.0)
		_draw_name(v, r, color)
	if s["rising"]:
		var done := Rect2(r.position + Vector2(0, bar.y + 3), Vector2(bar.x, 3))
		draw_rect(done.grow(1), INK)
		draw_rect(Rect2(done.position, Vector2(done.size.x * float(v["progress"]), done.size.y)), Ui.GOLD)


func _draw_name(v: Dictionary, r: Rect2, color: Color) -> void:
	var info: Array = game.hero_info.get(v["id"], [])
	if info.size() < 6:
		return
	var badge := Rect2(r.position + Vector2(1 - BADGE, -4), Vector2.ONE * BADGE)
	draw_rect(badge.grow(1), color.darkened(0.25))
	draw_rect(badge, INK)
	draw_string(Ui.BOLD, badge.position + Vector2(0, 12.5), str(info[5]), HORIZONTAL_ALIGNMENT_CENTER, badge.size.x, 13, Ui.PARCHMENT)
	_label(Ui.BODY, r.position + Vector2(3, -4), str(info[3]), 13, Ui.PARCHMENT)


func _label(font: Font, at: Vector2, text: String, pixels: int, color: Color) -> void:
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels, 4, Color(0, 0, 0, 0.75 * color.a))
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels, color)


# Numbers climb beside the unit, each in a lane of its own.
func _draw_number(n: Dictionary) -> void:
	var v: Dictionary = game.world.visuals.get(n["id"], {})
	var cam: Camera3D = game.rig.cam
	if not v.is_empty():
		var chest: Vector3 = v["node"].position + Vector3(0, float(v["height"]) * 0.7, 0)
		if cam.is_position_behind(chest):
			return
		n["at"] = cam.unproject_position(chest) + Vector2(HERO_BAR.x * 0.5 + 4.0, 0)
	if n["at"] == Vector2.INF:
		return
	var t: float = n["t"]
	var pop := 1.0 + 0.3 * maxf(0.0, 1.0 - t * 9.0)
	var pixels := int(clampf(14.0 + sqrt(float(n["amount"])) * 0.4, 14.0, 20.0) * pop)
	var at: Vector2 = n["at"] + Vector2(0, float(n["slot"]) * NUMBER_GAP - 34.0 * ease(t, 0.4))
	_label(Ui.BOLD, at, str(n["amount"]), pixels, Color(n["color"], 1.0 - smoothstep(0.6, 1.0, t)))
