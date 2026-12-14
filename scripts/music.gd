extends Node

const DIR := "res://audio/music/"
const LOOPING := ["menu", "battle", "battle_intense", "jungle", "theme_oakhollow", "theme_emberhoof", "theme_lanternwake", "commander", "commander_war"]
const FADE := 2.5
const SILENT := -60.0

var volume_db := -6.0
var _players: Array[AudioStreamPlayer] = []
var _active := 0
var _current := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in 2:
		var p := AudioStreamPlayer.new()
		p.volume_db = SILENT
		add_child(p)
		_players.append(p)


func play(track: String) -> void:
	if track == _current:
		return
	_current = track
	var stream := _load(track)
	var old := _players[_active]
	_fade(old, SILENT, true)
	if stream == null:
		return
	_active = 1 - _active
	var p := _players[_active]
	p.stream = stream
	p.volume_db = SILENT
	p.play()
	_fade(p, volume_db, false)


func stop() -> void:
	_current = ""
	_fade(_players[_active], SILENT, true)


func _fade(p: AudioStreamPlayer, to_db: float, stop_after: bool) -> void:
	if not p.playing:
		return
	var tw := create_tween()
	tw.tween_property(p, "volume_db", to_db, FADE)
	if stop_after:
		tw.tween_callback(p.stop)


func _load(track: String) -> AudioStream:
	for ext: String in [".ogg", ".mp3", ".wav"]:
		var path := DIR + track + ext
		if ResourceLoader.exists(path):
			var stream: AudioStream = load(path)
			stream.set("loop", track in LOOPING)
			return stream
	return null
