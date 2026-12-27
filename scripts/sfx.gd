extends Node3D

# Plays the sounds of the battlefield through a fixed number of voices. The ear sits over the middle of the view: what is
# on screen is clear and panned, what is just off it is faint and muffled, what is further off is not played. When every
# voice is busy, the least important sound makes way.

const Bank = preload("res://scripts/sound_bank.gd")

const VOICES := 40
# Lifts the battle over the music.
const LIFT_DB := 12.0
# Half the width of the view, for each metre of camera distance.
const VIEW := 0.72
const EDGE_DB := 5.0
const OFF_SCREEN_DB := 15.0
const REACH := 1.9
const FAR_REACH := 6.0
const NORMAL_ZOOM := 22.0
const ZOOM_DB := 4.5
const PILE_UP_DB := 1.5
# How much more the player's own hero, and what strikes it, matters than the same thing done by others.
const OWN_WORTH := 30
const OWN_DB := 3.0

# "played", or why not: "far", "limit" or "crowded".
signal decided(sound: String, outcome: String)


class Voice:
	var player := AudioStreamPlayer3D.new()
	var sound := ""
	var worth := 0.0


var _voices: Array[Voice] = []
var _last := {}
var _ear := AudioListener3D.new()
var _focus := Vector3.ZERO
var _zoom := NORMAL_ZOOM


func _ready() -> void:
	for i in VOICES:
		var voice := Voice.new()
		voice.player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		voice.player.attenuation_filter_cutoff_hz = 20500.0
		voice.player.panning_strength = 0.8
		add_child(voice.player)
		_voices.append(voice)
	add_child(_ear)
	_ear.make_current()


func listen(focus: Vector3, zoom: float) -> void:
	_focus = focus
	_zoom = zoom
	_ear.position = focus + Vector3(0, zoom * 0.5, 0)


func focus() -> Vector3:
	return _focus


# How far off a point is: 0 in the middle of the view, 1 at its edge.
func distance(at: Vector3) -> float:
	return Vector2(at.x - _focus.x, at.z - _focus.z).length() / (_zoom * VIEW)


func play(sound: String, at: Vector3, gain_db := 0.0, own := false) -> void:
	var stream := Bank.stream(sound)
	if stream == null:
		return
	var mix := Bank.mix(sound)
	var off := distance(at)
	if off > (FAR_REACH if mix.far else REACH):
		decided.emit(sound, "far")
		return
	var now := Time.get_ticks_msec() / 1000.0
	var same := _voices.filter(func(v: Voice) -> bool: return v.sound == sound and v.player.playing)
	if now - float(_last.get(sound, -1.0)) < mix.gap or same.size() >= mix.most + (2 if own else 0):
		decided.emit(sound, "limit")
		return
	var db := gain_db + (OWN_DB if own else 0.0) - EDGE_DB * minf(off, 1.0)
	if off > 1.0:
		db -= OFF_SCREEN_DB * (off - 1.0) / ((FAR_REACH if mix.far else REACH) - 1.0) + 3.0
	db -= clampf(log(_zoom / NORMAL_ZOOM) / log(2.0) * ZOOM_DB, -3.0, 6.0)
	db -= PILE_UP_DB * same.size()
	var voice := _free_voice(mix.worth + db + (OWN_WORTH if own else 0))
	if voice == null:
		decided.emit(sound, "crowded")
		return
	_last[sound] = now
	voice.sound = sound
	voice.worth = mix.worth + db + (OWN_WORTH if own else 0)
	voice.player.stream = stream
	voice.player.position = at + Vector3(0, 1.0, 0)
	voice.player.volume_db = mix.db + db + LIFT_DB
	voice.player.bus = &"Distant" if off > 1.0 else mix.bus
	voice.player.play()
	decided.emit(sound, "played")


func busy() -> int:
	return _voices.filter(func(v: Voice) -> bool: return v.player.playing).size()


func _free_voice(worth: float) -> Voice:
	var least: Voice = null
	for voice in _voices:
		if not voice.player.playing:
			return voice
		if least == null or voice.worth < least.worth:
			least = voice
	return least if least.worth < worth else null
