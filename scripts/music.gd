extends Node

# Plays the music, one track at a time, fading each into the next at even loudness. A track that comes back soon goes on
# from where it was.

const TRACK := "res://audio/music/%s.ogg"
const ONCE := ["victory", "defeat"]
# Brings each track to its place in the mix: -23 LUFS for the calm ones, -21 for fights, -17 for the endings.
const GAIN := {"menu": -7.6, "theme_oakhollow": -9.5, "theme_emberhoof": -9.5, "theme_lanternwake": -8.3, "jungle": -7.5, "commander": -10.3,
	"battle": -7.7, "commander_war": -8.4, "battle_intense": -6.7, "victory": -2.1, "defeat": -1.9}
# Tracks that end rather than loop: where they begin, and how long before their end they start over.
const TURN := {"commander": [0.0, 7.5], "commander_war": [0.0, 7.5], "theme_oakhollow": [0.0, 2.5], "theme_emberhoof": [0.0, 2.5],
	"theme_lanternwake": [2.0, 2.5]}
const DECKS := 3
const FADE := 2.5
const FORGET := 120.0
const DUCK_RATE := 30.0
const UNDUCK_RATE := 7.0


class Deck:
	var player := AudioStreamPlayer.new()
	var track := ""
	var level := 0.0
	var goal := 0.0
	var rate := 1.0


var current := ""
var _decks: Array[Deck] = []
var _left := {}
var _duck := 0.0
var _duck_goal := 0.0
var _duck_for := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in DECKS:
		var deck := Deck.new()
		deck.player.bus = &"Music"
		add_child(deck.player)
		_decks.append(deck)


func play(track: String, fade := FADE) -> void:
	if track == current:
		return
	stop(fade)
	if not ResourceLoader.exists(TRACK % track):
		return
	current = track
	var deck := _deck_for(track)
	if deck.track == track and deck.player.playing:
		deck.goal = 1.0
		deck.rate = 1.0 / fade
	else:
		_start(deck, track, fade, _resume_at(track))


func stop(fade := FADE) -> void:
	current = ""
	for deck in _decks:
		deck.goal = 0.0
		deck.rate = 1.0 / fade


func _start(deck: Deck, track: String, fade: float, from: float) -> void:
	_eject(deck)
	var stream := load(TRACK % track) as AudioStreamOggVorbis
	stream.loop = not (track in ONCE or TURN.has(track))
	deck.track = track
	deck.goal = 1.0
	deck.rate = 1.0 / fade
	deck.player.stream = stream
	deck.player.volume_db = -80.0
	deck.player.play(from)


# Steps back by some decibels for a while, so that something more important is heard.
func duck(db: float, seconds: float) -> void:
	_duck_goal = maxf(_duck_goal, db)
	_duck_for = maxf(_duck_for, seconds)


func _process(delta: float) -> void:
	_duck_for -= delta
	if _duck_for <= 0.0:
		_duck_goal = 0.0
	_duck = move_toward(_duck, _duck_goal, delta * (DUCK_RATE if _duck_goal > _duck else UNDUCK_RATE))
	for deck in _decks:
		if not deck.player.playing:
			continue
		deck.level = move_toward(deck.level, deck.goal, delta * deck.rate)
		deck.player.volume_db = linear_to_db(maxf(sin(deck.level * PI / 2.0), 0.0001)) + GAIN[deck.track] - _duck
		if deck.level <= 0.0 and deck.goal <= 0.0:
			_eject(deck)
		elif deck.goal > 0.0 and TURN.has(deck.track) and deck.player.get_playback_position() > deck.player.stream.get_length() - TURN[deck.track][1]:
			_turn_over(deck)


func _turn_over(ending: Deck) -> void:
	ending.goal = 0.0
	ending.rate = 1.0 / FADE
	for deck in _decks:
		if not deck.player.playing:
			_start(deck, ending.track, FADE * 0.5, TURN[ending.track][0])
			return


func _deck_for(track: String) -> Deck:
	var quietest := _decks[0]
	for deck in _decks:
		if deck.track == track and deck.player.playing:
			return deck
		if deck.level < quietest.level:
			quietest = deck
	return quietest


func _eject(deck: Deck) -> void:
	if deck.player.playing:
		_left[deck.track] = [deck.player.get_playback_position(), Time.get_ticks_msec()]
		deck.player.stop()
	deck.level = 0.0


func _resume_at(track: String) -> float:
	var left: Array = _left.get(track, [])
	if left.is_empty() or track in ONCE or Time.get_ticks_msec() - left[1] > FORGET * 1000.0:
		return TURN[track][0] if TURN.has(track) else 0.0
	return left[0]
