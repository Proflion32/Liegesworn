extends Node3D

const Cfg = preload("res://scripts/config.gd")
const Models = preload("res://scripts/models.gd")
const Nature = preload("res://scripts/nature.gd")
const Effects = preload("res://scripts/effects.gd")

# The gates, walls, stores and totems that make a base its faction's own. Pieces stand round the keep:
# model, distance from it, angles from the line to the middle of the map, scale, what it faces, flame height or 0.

enum Face { OUT, CENTRE, KEEP, SIDE }

const LANES := [0, 45, -45]
const MINE_ROOM := 3.0
const FIRE := {"bastion": [Effects.EMBER, 0.62], "horde": [Effects.EMBER, 0.8], "covenant": [Effects.LANTERN, 0.3]}
const FLAME_AT := {"bonfire": 0.3, "brazier": 0.9, "gatepost": 3.7, "lantern-post": 2.0}
# The lantern hangs to one side of its post.
const LAMP_OFF := 0.36
const PIECES := {
	"bastion": [
		["standard", 5.4, [28, -28, 70, -70], 1.0, Face.CENTRE], ["brazier", 4.4, [15, -15, 150, -150], 1.0, Face.OUT],
		["well", 7.4, [100], 1.0, Face.KEEP], ["stall", 7.6, [-100, -118], 1.0, Face.KEEP], ["stores", 5.4, [120, -120], 1.0, Face.OUT], ["stores", 8.2, [-109], 1.0, Face.OUT],
		["rack", 6.4, [125], 1.0, Face.KEEP], ["dummy", 7.8, [132, 142, 152], 1.0, Face.KEEP], ["fence", 9.0, [132, 142, 152], 1.0, Face.KEEP], ["hay", 8.8, [-140], 1.0, Face.OUT]],
	"horde": [
		["tusk-gate", 10.4, LANES, 1.5, Face.OUT], ["totem", 5.2, [70, -70], 1.0, Face.CENTRE], ["war-drum", 4.6, [135, -135], 1.0, Face.KEEP], ["bonfire", 7.6, [100, -100], 1.0, Face.OUT],
		["brazier", 4.4, [25, -25], 1.0, Face.OUT], ["hide-rack", 8.6, [120, -120, 160, -160], 1.0, Face.OUT], ["weapon-rack", 6.6, [115, -115], 1.0, Face.KEEP],
		["skull-pole", 9.6, [8, -8, 37, -37, 53, -53], 1.0, Face.OUT], ["bone-pile", 5.6, [95, -95, 178], 1.0, Face.OUT]],
	"covenant": [
		["moon-gate", 10.4, LANES, 1.0, Face.OUT], ["lantern-post", 7.2, [14, -14, 32, -32, 60, -60, 85, -85], 1.0, Face.OUT], ["lantern-post", 9.8, [100, -100, 140, -140], 1.0, Face.OUT],
		["standing-stone", 11.0, [68, -68, 84, -84, 104, -104, 124, -124, 150, -150], 1.0, Face.KEEP], ["candle-altar", 5.4, [75, -75], 1.0, Face.CENTRE],
		["candle-altar", 8.4, [180], 1.0, Face.KEEP], ["cloth-line", 8.6, [115, -115, 160, -160], 1.0, Face.SIDE]],
}

var fires := []
var _at: Vector2
var _in: Vector2
var _mine: Vector2
var _faction: String
var _nature: Nature
var _effects: Effects


func _init(team: int, faction: String, nature: Nature, effects: Effects) -> void:
	_faction = faction
	_nature = nature
	_effects = effects
	_at = Cfg.BASE_POS[team]
	_in = (Vector2(Cfg.MAP_W, Cfg.MAP_H) / 2.0 - _at).normalized()
	_mine = Cfg.mine_pos(team)
	for piece in PIECES[faction]:
		for angle in piece[2]:
			_stand(piece[0], _in.rotated(deg_to_rad(angle)) * float(piece[1]), piece[3], piece[4])
	match faction:
		"bastion":
			for lane in LANES:
				var way := _in.rotated(deg_to_rad(lane))
				for side in [-3.4, 3.4]:
					_stand("gatepost", way * 10.4 + way.orthogonal() * side, 1.3, Face.OUT, way)
			_wall("wall", 10.6, 13.6, 4)
		"horde":
			_wall("palisade", 10.6, 11.0, 0)
		"covenant":
			var mist := _effects.haze(Color("#b9a4ff"), 8.0)
			mist.position = Vector3(_at.x, 0.5, _at.y)
			add_child(mist)


# A wall round the back of the base, with every `gap`th piece left out.
func _wall(model: String, distance: float, step: float, gap: int) -> void:
	var i := 0
	var angle := 65.0
	while angle <= 180.0:
		i += 1
		if gap == 0 or i % gap != 0:
			for side in [1.0, -1.0]:
				if angle < 179.0 or side > 0.0:
					_stand(model, _in.rotated(deg_to_rad(angle * side)) * distance, 1.0, Face.OUT)
		angle += step


func _stand(model: String, off: Vector2, size: float, face: Face, outward := Vector2.ZERO) -> void:
	var at := _at + off
	if at.distance_to(_mine) < MINE_ROOM:
		return
	var piece := Models.instance("%s/dress/%s.glb" % [_faction, model])
	if piece == null:
		return
	_nature.paint(piece)
	var way := outward if outward != Vector2.ZERO else off.normalized()
	match face:
		Face.CENTRE:
			way = _in
		Face.KEEP:
			way = -way
		Face.SIDE:
			way = way.orthogonal()
	var place := Node3D.new()
	place.position = Vector3(at.x, 0, at.y)
	place.rotation.y = atan2(way.x, way.y)
	place.scale = Vector3.ONE * size
	place.add_child(piece)
	add_child(place)
	var room := Models.bounds(piece).size * size
	_nature.veil.add_standing(place, "building", minf(room.x, room.z) / 2.0, room.y)
	if FLAME_AT.has(model):
		var flame := _effects.fire(FIRE[_faction][1] * (1.7 if model == "bonfire" else 1.0), FIRE[_faction][0])
		flame.position = Vector3(LAMP_OFF if model == "lantern-post" else 0.0, float(FLAME_AT[model]) / size, 0)
		place.add_child(flame)
		if _faction != "covenant":
			fires.append(place.position)


# Clears away whatever a new building covers.
func make_way(at: Vector3, radius: float) -> void:
	for place: Node3D in get_children():
		if place.position.distance_to(at) < radius + 0.6:
			place.queue_free()
