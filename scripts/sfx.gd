extends Node3D

const DIR := "res://audio/sfx/"
const VOICES := 24
const MAX_SAME := 3
const SAME_WINDOW := 0.12
const LEVEL := {"swing": -10.0, "hit_melee": -6.0, "hit_heavy": -4.0, "bow_shot": -9.0, "arrow_hit": -10.0,
	"magic_cast": -6.0, "magic_hit": -6.0, "slam": -2.0, "tower_shot": -5.0, "level_up": -4.0, "gold": -8.0,
	"poof": -10.0, "hero_death": -3.0, "crumble": 0.0, "respawn": -5.0}

var volume_db := 0.0
var _streams := {}
var _voices: Array[AudioStreamPlayer3D] = []
var _next := 0
var _recent := {}


func _ready() -> void:
	for i in VOICES:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 22.0
		p.max_distance = 90.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(p)
		_voices.append(p)


func play(sound: String, at: Vector3, gain_db := 0.0) -> void:
	var variants := _variants(sound)
	if variants.is_empty() or not _allow(sound):
		return
	var p := _voices[_next]
	_next = (_next + 1) % VOICES
	p.stream = variants.pick_random()
	p.position = at + Vector3(0, 1.0, 0)
	p.volume_db = LEVEL.get(sound, -6.0) + gain_db + volume_db
	p.pitch_scale = randf_range(0.92, 1.08)
	p.play()


func _allow(sound: String) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	var times: Array = _recent.get(sound, []).filter(func(x: float) -> bool: return now - x < SAME_WINDOW)
	if times.size() >= MAX_SAME:
		_recent[sound] = times
		return false
	times.append(now)
	_recent[sound] = times
	return true


func _variants(sound: String) -> Array:
	if not _streams.has(sound):
		var found := []
		var i := 1
		while ResourceLoader.exists("%s%s_%d.ogg" % [DIR, sound, i]):
			found.append(load("%s%s_%d.ogg" % [DIR, sound, i]))
			i += 1
		_streams[sound] = found
	return _streams[sound]
