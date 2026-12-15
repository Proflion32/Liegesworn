extends Node

const DIR := "res://audio/sfx/"
const LEVEL := {"ui_click": -10.0, "order": -12.0, "order_attack": -10.0, "error": -9.0, "alert": -6.0}
const GAP := 0.06
const VOICES := 4

var volume_db := 0.0
var _voices: Array[AudioStreamPlayer] = []
var _next := 0
var _streams := {}
var _last := {}


func _ready() -> void:
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_voices.append(p)
	get_tree().node_added.connect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		(node as BaseButton).pressed.connect(play.bind("ui_click"))


func play(sound: String) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_last.get(sound, -1.0)) < GAP:
		return
	_last[sound] = now
	var variants := _variants(sound)
	if variants.is_empty():
		return
	var p := _voices[_next]
	_next = (_next + 1) % VOICES
	p.stream = variants.pick_random()
	p.volume_db = LEVEL.get(sound, -10.0) + volume_db
	p.pitch_scale = randf_range(0.96, 1.04)
	p.play()


func _variants(sound: String) -> Array:
	if not _streams.has(sound):
		var found := []
		var i := 1
		while ResourceLoader.exists("%s%s_%d.ogg" % [DIR, sound, i]):
			found.append(load("%s%s_%d.ogg" % [DIR, sound, i]))
			i += 1
		_streams[sound] = found
	return _streams[sound]
