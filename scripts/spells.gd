extends Node3D

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Shapes = preload("res://scripts/shapes.gd")
const Effects = preload("res://scripts/effects.gd")
const GROUND := preload("res://shaders/spell_ground.gdshader")
const PILLAR := preload("res://shaders/spell_pillar.gdshader")
const SLASH := preload("res://shaders/slash.gdshader")
const BUBBLE := preload("res://shaders/bubble.gdshader")

# What abilities look like. Every ability names two colours and a shape in its `look`; the simulation says where and when.
# The great ones also play an Effekseer effect, named in `show`: `on` is the moment for it, "cast", "warn" (as an area is
# announced), "land", "strike" (only areas that land at once) or "burst"; `scale` is for each metre of the area's size, and `secs` cuts it short.

const FORMS := {"circle": 0.0, "line": 1.0, "cone": 2.0}
const STYLES := {"ring": 0.0, "quake": 1.0, "axe": 1.0, "roots": 2.0, "star": 3.0, "wave": 4.0, "lantern": 5.0, "banner": 0.0, "pillar": 0.0, "smoke": 0.0,
	"slash": 4.0, "line": 4.0, "cone": 4.0, "beam": 4.0, "bolt": 0.0, "orb": 0.0}
const WARNING := 6.0
const LASTING := 7.0
const DANGER := Color("#ff5a3c")
const HEAL := Color("#9df0a0")
const PLAIN := {"color": "#e8dfc8", "shape": "ring"}
const LIFT := 0.09
# How strongly the spells of others on the player's side show, so that a big fight stays readable.
const QUIET := 0.45
const SHOWS := "res://assets/effects/%s.efkefc"

signal shook(at: Vector3, strength: float)

var my_team := 0
var my_hero_id := -1
var _effects: Effects
var _ground: ShaderMaterial
var _pillar: ShaderMaterial
var _slash: ShaderMaterial
var _bubble: ShaderMaterial
var _aging := []
var _zones := {}
var _shows := {}


func _init(effects: Effects) -> void:
	_effects = effects
	for faction in Cfg.FACTION_KEYS:
		for cls in Cfg.CLASS_KEYS:
			for ab: Dictionary in Cfg.hero(faction, cls)["abilities"]:
				if ab["look"].has("show"):
					var fx: String = ab["look"]["show"]["fx"]
					_shows[fx] = load(SHOWS % fx)
	_ground = Shapes.shader_material(GROUND)
	_pillar = Shapes.shader_material(PILLAR)
	_slash = Shapes.shader_material(SLASH)
	_bubble = Shapes.shader_material(BUBBLE)


static func look_of(code: int) -> Dictionary:
	return Cfg.ability(code).get("look", PLAIN)


static func tints(look: Dictionary, strength := 1.0) -> Array:
	return [Color(look["color"], strength), Color(look.get("color2", look["color"]))]


func _strength(by: Dictionary) -> float:
	return QUIET if not by.is_empty() and by["team"] == my_team and by["id"] != my_hero_id else 1.0


# Shows one event of a snapshot, if it is about an ability.
func show_event(ev: Array, visuals: Dictionary) -> void:
	match ev[0]:
		"cast":
			_cast(visuals.get(ev[1], {}), look_of(ev[2]), ev[5])
		"area":
			var by: Dictionary = visuals.get(ev[1], {})
			_area(by, look_of(ev[2]), ev[3], Vector3(ev[4], 0, ev[5]), ev[6], ev[7], ev[8], ev[9])
		"burst":
			_burst(Vector3(ev[3], 0, ev[4]), look_of(ev[2]))
		"dash":
			_dash(visuals.get(ev[1], {}), look_of(ev[2]), Vector3(ev[3], 0, ev[4]), ev[5], ev[6])
		"blink":
			for at in [Vector3(ev[3], 0, ev[4]), Vector3(ev[5], 0, ev[6])]:
				_vanish(at, look_of(ev[2]))
		"healed":
			if visuals.has(ev[1]):
				_effects.motes(_middle(visuals[ev[1]]) - Vector3(0, 0.4, 0), HEAL, 12, 0.45)
		"summon":
			if visuals.has(ev[1]):
				var tint := tints(look_of(ev[2]))
				_stand_pillar(visuals[ev[1]]["target"], tint, 1.1, 3.2, 0.9)
		"proc":
			if visuals.has(ev[1]):
				var tint := tints(look_of(ev[2]))
				_effects.sparks(_middle(visuals[ev[1]]), tint[0], 7, 3.0, 0.3)


static func _middle(v: Dictionary) -> Vector3:
	return v["node"].position + Vector3(0, float(v["height"]) * 0.55, 0)


func _cast(v: Dictionary, look: Dictionary, wind_up: float) -> void:
	if v.is_empty():
		return
	var strength := _strength(v)
	var tint := tints(look, strength)
	_effects.motes(_middle(v), tint[0], int(14 * strength), 0.5, maxf(0.5, wind_up + 0.3))
	_effects.light(_middle(v), tint[0], 2.8, 4.5, maxf(0.35, wind_up))
	_show(look, "cast", v["target"], 1.0, strength)
	if look["shape"] in ["ring", "banner"]:
		_stand_pillar(v["target"], tint, 0.75, 2.6, 0.7)


func _area(by: Dictionary, look: Dictionary, shape: String, at: Vector3, dir: float, size: float, width: float, delay: float) -> void:
	var strength := _strength(by)
	if delay > 0.0:
		var foe: bool = not by.is_empty() and by["team"] != my_team
		var warning := _draw_on_ground([DANGER, Color(look["color"])] if foe else tints(look, strength), shape, at, dir, size, width, WARNING)
		_show(look, "warn", at, size, strength)
		_age(warning, delay, func(): _land(look, shape, at, dir, size, width, strength))
	else:
		_show(look, "strike", at, size, strength)
		_land(look, shape, at, dir, size, width, strength)


# The moment an area takes effect.
func _land(look: Dictionary, shape: String, at: Vector3, dir: float, size: float, width: float, strength: float) -> void:
	var tint := tints(look, strength)
	var kind: String = look["shape"]
	var middle := at + (Vector3(cos(dir), 0, sin(dir)) * size * 0.5 if shape != "circle" else Vector3.ZERO)
	_age(_draw_on_ground(tint, shape, at, dir, size, width, STYLES.get(kind, 0.0)), 1.2 if kind in ["quake", "axe", "roots"] else 0.7)
	_show(look, "land", middle, size, strength)
	_effects.light(middle + Vector3(0, 1.0, 0), tint[0], 4.5 * strength, size * 2.4, 0.4)
	match kind:
		"slash":
			_sweep(tint, at, dir, size, deg_to_rad(width) / 2.0 if shape == "cone" else PI * 0.9)
		"quake", "axe":
			_effects.dust(middle + Vector3(0, 0.15, 0), Color("#b8a27c"), 18, size * 1.9, 0.5, 1.1, true)
			_effects.shards(middle, Color("#7d7264"), 14, size * 1.6)
			shook.emit(at, 0.55)
		"roots":
			_effects.shards(middle, tint[0].darkened(0.2), 16, size * 0.9)
			_effects.dust(middle + Vector3(0, 0.1, 0), Color("#8a7a60"), 12, size, 0.4, 0.9, true)
		"pillar", "banner":
			_stand_pillar(middle, tint, size * (0.8 if shape == "circle" else 0.35), 4.6, 1.0)
			_effects.motes(middle + Vector3(0, 0.3, 0), tint[1], int(22 * strength), size * 0.6, 1.3)
		"smoke":
			_effects.dust(middle + Vector3(0, 0.4, 0), tint[0].darkened(0.35), 16, size * 0.9, 0.7, 1.4)
		"wave", "line", "cone", "beam":
			_effects.dust(middle + Vector3(0, 0.15, 0), tint[0].lerp(Color("#b8a27c"), 0.6), 12, size * 0.8, 0.45, 0.8, true)
			_effects.sparks(middle + Vector3(0, 0.4, 0), tint[1], 14, size * 1.4, 0.45)
		"star", "lantern", "orb":
			_effects.motes(middle + Vector3(0, 0.3, 0), tint[1], int(26 * strength), size * 0.65, 1.2)
		_:
			_effects.sparks(middle + Vector3(0, 0.5, 0), tint[0], 12, size * 1.6, 0.4)


func _show(look: Dictionary, moment: String, at: Vector3, size: float, strength: float) -> void:
	var show: Dictionary = look.get("show", {})
	if show.get("on", "") != moment:
		return
	var emitter := EffekseerEmitter3D.new()
	emitter.effect = _shows[show["fx"]]
	emitter.autofree = true
	emitter.color = Color(show.get("tint", "#ffffff"), strength)
	emitter.position = at + Vector3(0, show.get("high", 0.1), 0)
	emitter.scale = Vector3.ONE * size * float(show["scale"])
	add_child(emitter)
	emitter.play()
	if show.has("secs"):
		emitter.create_tween().tween_callback(emitter.stop_root).set_delay(show["secs"])


func _burst(at: Vector3, look: Dictionary) -> void:
	_show(look, "burst", at, 1.0, 1.0)
	var tint := tints(look)
	_age(_draw_on_ground(tint, "circle", at, 0.0, 1.5, 0.0, 0.0), 0.45)
	_effects.sparks(at + Vector3(0, 0.9, 0), tint[0], 18, 6.0, 0.4)
	_effects.motes(at + Vector3(0, 0.7, 0), tint[1], 10, 0.4, 0.6)
	_effects.light(at + Vector3(0, 1.0, 0), tint[0], 4.0, 5.0, 0.3)


func _dash(v: Dictionary, look: Dictionary, to: Vector3, secs: float, leap: bool) -> void:
	if v.is_empty():
		return
	var from: Vector3 = v["node"].position
	var tint := tints(look)
	v["leap"] = {"t": 0.0, "secs": maxf(secs, 0.05), "high": minf(2.2, from.distance_to(to) * 0.32) if leap else 0.0}
	_effects.dust(from + Vector3(0, 0.2, 0), Color("#b8a27c"), 9, 2.4, 0.45, 0.8, true)
	if look["shape"] == "smoke":
		_effects.dust(from + Vector3(0, 0.8, 0), tint[0].darkened(0.3), 12, 1.6, 0.6, 1.0)
	_follow(v, tint[0], secs)


# Sparks shed along the way of a dash.
func _follow(v: Dictionary, tint: Color, secs: float) -> void:
	var trail := _effects.wake(tint)
	trail.amount = 30
	trail.lifetime = 0.5
	trail.position = Vector3(0, float(v["height"]) * 0.45, 0)
	v["node"].add_child(trail)
	var ending := trail.create_tween()
	ending.tween_interval(secs)
	ending.tween_callback(func(): trail.emitting = false)
	ending.tween_interval(trail.lifetime)
	ending.tween_callback(trail.queue_free)


func _vanish(at: Vector3, look: Dictionary) -> void:
	var tint := tints(look)
	_effects.dust(at + Vector3(0, 0.8, 0), tint[0].darkened(0.4), 14, 1.5, 0.7, 0.9)
	_stand_pillar(at, tint, 0.6, 3.0, 0.55)
	_effects.motes(at + Vector3(0, 0.8, 0), tint[1], 14, 0.4, 0.8)


func _draw_on_ground(tint: Array, shape: String, at: Vector3, dir: float, size: float, width: float, style: float) -> MeshInstance3D:
	var quad := Shapes.flat(Vector2(size, width) if shape == "line" else Vector2.ONE * size * 2.0)
	var mi := _mesh(quad, _ground, tint, {"form": FORMS.get(shape, 0.0), "spread": deg_to_rad(width) / 2.0, "style": style, "reach": size})
	mi.position = at + Vector3(0, LIFT, 0)
	mi.rotation.y = -dir
	if shape == "line":
		mi.position += Vector3(cos(dir), 0, sin(dir)) * size / 2.0
	return mi


func _stand_pillar(at: Vector3, tint: Array, radius: float, height: float, life: float) -> void:
	var mi := _mesh(Shapes.tube(radius * 1.12, radius, height), _pillar, tint)
	mi.position = at + Vector3(0, height / 2.0, 0)
	_age(mi, life)


func _sweep(tint: Array, at: Vector3, dir: float, size: float, spread: float) -> void:
	var mi := _mesh(Shapes.flat(Vector2.ONE * size * 2.0), _slash, tint, {"spread": spread})
	mi.position = at + Vector3(0, 0.95, 0)
	mi.rotation = Vector3(0, -dir, 0)
	mi.rotate_object_local(Vector3.RIGHT, 0.12)
	_age(mi, 0.42)


func _mesh(mesh: Mesh, mat: Material, tint: Array, values := {}) -> MeshInstance3D:
	var mi := Shapes.unlit(mesh, mat, values.merged({"tint": tint[0], "second": tint[1]}))
	add_child(mi)
	return mi


func _age(node: MeshInstance3D, life: float, after := Callable()) -> void:
	_aging.append({"node": node, "t": 0.0, "life": life, "after": after})


# Patches that last: drawn while the snapshots still hold them.
func show_zones(rows: Array) -> void:
	var seen := {}
	for z: Array in rows:
		seen[z[0]] = true
		var at := Vector3(z[4], LIFT, z[5])
		if not _zones.has(z[0]):
			var look := look_of(z[1])
			var tint := tints(look)
			var patch := _draw_on_ground([DANGER.lerp(tint[0], 0.45), tint[1]] if z[2] != my_team else tints(look, QUIET * 1.4), z[3], Vector3(at.x, 0, at.z), z[6], z[7], z[8], LASTING)
			var motes := _effects.rising(tint[1], float(z[7]) * 0.7)
			patch.add_child(motes)
			_zones[z[0]] = {"node": patch, "age": 0.0}
		elif z[3] == "circle":
			_zones[z[0]]["node"].position = at
	for id in _zones.keys():
		if not seen.has(id):
			_zones[id]["node"].queue_free()
			_zones.erase(id)


# Lights and marks a unit carries: a shield's shell, the stars of a stun, the light of a way home.
func dress(v: Dictionary) -> void:
	var flags: int = v.get("flags", 0)
	_keep(v, "Shell", float(v.get("shield", 0.0)) > 1.0 or flags & Sim.Flag.IMMUNE, _make_shell)
	_keep(v, "Stars", flags & Sim.Flag.STUN, _make_stars)
	_keep(v, "Roots", flags & Sim.Flag.ROOT, _make_roots)
	_keep(v, "Recall", flags & Sim.Flag.RECALL, _make_recall)


func _keep(v: Dictionary, name: String, wanted: bool, make: Callable) -> void:
	var node: Node3D = v["node"].get_node_or_null(name)
	if wanted and node == null:
		node = make.call(v)
		node.name = name
		v["node"].add_child(node)
	elif not wanted and node != null:
		node.name = "Gone"
		node.queue_free()


func _make_shell(v: Dictionary) -> Node3D:
	var ball := SphereMesh.new()
	ball.radius = float(v["height"]) * 0.5
	ball.height = float(v["height"]) * 1.05
	var shell := Shapes.unlit(ball, _bubble, {"tint": Color("#8fc4ff") if v["team"] == my_team else Color("#ffb089")})
	shell.position.y = float(v["height"]) * 0.48
	return shell


func _make_stars(v: Dictionary) -> Node3D:
	var turning := _effects.stars(0.32 + float(v["radius"]) * 0.4)
	turning.position.y = float(v["height"]) - 0.1
	return turning


func _make_roots(v: Dictionary) -> Node3D:
	var roots := Shapes.unlit(Shapes.flat(Vector2.ONE * (float(v["radius"]) + 0.5) * 2.0), _ground,
		{"tint": Color("#8fae5a"), "second": Color("#e8ddb0"), "style": STYLES["roots"], "age": 0.6})
	roots.position.y = LIFT
	return roots


func _make_recall(v: Dictionary) -> Node3D:
	var light := Shapes.unlit(Shapes.tube(0.9, 0.8, 4.0), _pillar, {"tint": Cfg.TEAM_COLORS[v["team"]].lightened(0.3), "second": Color.WHITE, "age": 0.4})
	light.position.y = 2.0
	return light


func _process(delta: float) -> void:
	var over := []
	_aging = _aging.filter(func(a: Dictionary) -> bool:
		a["t"] += delta / float(a["life"])
		if a["t"] >= 1.0:
			a["node"].queue_free()
			over.append(a["after"])
			return false
		a["node"].set_instance_shader_parameter("age", a["t"])
		return true)
	for after: Callable in over:
		if after.is_valid():
			after.call()
	for zone in _zones.values():
		zone["age"] = minf(1.0, zone["age"] + delta)
		zone["node"].set_instance_shader_parameter("age", zone["age"])
