extends Node3D

# The Vale around the battle: beds of sound that change with the ground under the view, birds in the trees when it is
# quiet, and fires that crackle where they burn.

const Cfg = preload("res://scripts/config.gd")
const MapData = preload("res://scripts/map_data.gd")
const Sfx = preload("res://scripts/sfx.gd")

const DIR := "res://audio/ambience/%s.ogg"
const BEDS := ["day", "wind", "forest", "river"]
const SILENT := -70.0
# How loud a bed is at its fullest, from 0 to 1.
const FULL := 0.5
const DRIFT := 0.6
const LOOK_EVERY := 0.4
const LOOK_AROUND := 9
const WATER_CAMP := "pond"
const WATER_REACH := 16.0
const FIRE_REACH := 26.0
const BIRD_EVERY := [3.5, 11.0]
# With more voices than this playing there is a fight on, and the birds keep quiet.
const BIRDS_FLEE := 9

var _sfx: Sfx
var _map: MapData
var _beds := {}
var _share := {}
var _look_in := 0.0
var _bird_in := 5.0


func _init(sfx: Sfx, map: MapData) -> void:
	_sfx = sfx
	_map = map
	for bed: String in BEDS:
		var player := AudioStreamPlayer.new()
		player.stream = _looped(bed)
		player.bus = &"Ambience"
		player.volume_db = SILENT
		player.autoplay = true
		add_child(player)
		_beds[bed] = player
		_share[bed] = 0.0


func add_fire(at: Vector3) -> void:
	var player := AudioStreamPlayer3D.new()
	player.stream = _looped("fire")
	player.bus = &"Ambience"
	player.position = at
	player.unit_size = 9.0
	player.max_distance = FIRE_REACH
	player.autoplay = true
	add_child(player)


func _process(delta: float) -> void:
	_look_in -= delta
	if _look_in <= 0.0:
		_look_in = LOOK_EVERY
		_look()
	for bed: String in BEDS:
		var player: AudioStreamPlayer = _beds[bed]
		var now := db_to_linear(player.volume_db)
		player.volume_db = maxf(linear_to_db(lerpf(now, _share[bed] * FULL, 1.0 - exp(-delta * DRIFT)) + 0.0001), SILENT)
	_bird_in -= delta
	if _bird_in <= 0.0:
		_bird_in = randf_range(BIRD_EVERY[0], BIRD_EVERY[1])
		_sing()


func _look() -> void:
	var at := _sfx.focus()
	var trees := 0
	var seen := 0
	for y in range(-LOOK_AROUND, LOOK_AROUND + 1, 3):
		for x in range(-LOOK_AROUND, LOOK_AROUND + 1, 3):
			seen += 1
			if _map.tile_at(int(at.x) + x, int(at.z) + y) in [MapData.T_TREE, MapData.T_BUSH]:
				trees += 1
	var wood := clampf(trees / float(seen) * 1.6, 0.0, 1.0)
	var water := 0.0
	for camp: Array in Cfg.CREEP_CAMPS:
		if camp[1] == WATER_CAMP:
			water = maxf(water, 1.0 - Vector2(at.x, at.z).distance_to(camp[0]) / WATER_REACH)
	_share["forest"] = sqrt(wood)
	_share["day"] = sqrt(1.0 - 0.8 * wood)
	_share["river"] = maxf(water, 0.0)
	_share["wind"] = 0.8 - 0.4 * wood


func _sing() -> void:
	if _sfx.busy() > BIRDS_FLEE:
		return
	var around := _sfx.focus() + Vector3(randf_range(-14, 14), 0, randf_range(-14, 14))
	if _map.tile_at(int(around.x), int(around.z)) == MapData.T_TREE:
		_sfx.play("bird" if randf() < 0.88 else "crow", around)


func _looped(bed: String) -> AudioStream:
	var stream := load(DIR % bed) as AudioStreamOggVorbis
	stream.loop = true
	return stream
