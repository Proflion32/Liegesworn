extends RefCounted

# Every sound effect and how it sits in the mix. Files are named <sound>_1.ogg, <sound>_2.ogg...; one is drawn at random,
# never the same twice running. tools/audio builds them all equally loud, so `db` alone sets the balance.

const DIR := "res://audio/sfx/"
# By the start of a sound's name, longest match first: loudness, how much it matters when voices run out, how many may
# sound together, seconds between two of them.
const FAMILIES := {
	"swing_": [-19.0, 20, 4, 0.05], "blade_": [-12.0, 40, 5, 0.04], "axe_": [-11.0, 42, 4, 0.05], "blunt_": [-11.0, 42, 5, 0.04],
	"pierce_": [-13.0, 38, 5, 0.04], "shield_": [-11.0, 42, 4, 0.05], "fist": [-14.0, 30, 4, 0.05], "bite": [-12.0, 40, 3, 0.08], "kick": [-12.0, 40, 3, 0.08], "gore": [-10.0, 48, 3, 0.08],
	"crossbow_draw": [-20.0, 15, 3, 0.08], "crossbow_shoot": [-13.0, 36, 5, 0.04], "throw": [-17.0, 28, 4, 0.05], "sling": [-16.0, 28, 4, 0.05],
	"boulder_land": [-9.0, 55, 3, 0.1], "blast": [-6.0, 65, 3, 0.1],
	"bolt_": [-14.0, 38, 4, 0.05], "burst_": [-12.0, 45, 4, 0.06], "tower_": [-10.0, 50, 4, 0.08],
	"step_": [-23.0, 10, 6, 0.05], "wear_": [-27.0, 6, 4, 0.08], "fall_": [-15.0, 34, 4, 0.06],
	"cry_": [-13.0, 52, 3, 0.25], "effort_": [-14.0, 24, 2, 0.5],
	"wolf_": [-13.0, 45, 2, 0.3], "fox_": [-14.0, 45, 2, 0.3], "bull_": [-11.0, 45, 1, 1.5], "stag_": [-11.0, 45, 1, 1.5], "deer_": [-14.0, 45, 2, 0.5], "horse_": [-12.0, 45, 2, 0.6],
	"mine_": [-20.0, 14, 3, 0.12], "build_": [-18.0, 16, 3, 0.1], "build_place": [-13.0, 40, 2, 0.1], "built_": [-10.0, 60, 2, 0.3],
	"collapse": [-4.0, 90, 2, 0.2], "collapse_wood": [-8.0, 75, 2, 0.2],
	"coins": [-15.0, 58, 2, 0.12], "coins_big": [-12.0, 64, 1, 0.3], "level_up": [-9.0, 85, 2, 0.2], "respawn": [-9.0, 85, 1, 0.5],
	"learn": [-13.0, 60, 1, 0.1], "recall": [-14.0, 55, 2, 0.3],
	"cast_": [-10.0, 60, 4, 0.06], "spell_": [-11.0, 56, 4, 0.06], "spell_zone": [-14.0, 50, 2, 0.4], "warning": [-13.0, 58, 3, 0.1],
	"bird": [-24.0, 3, 2, 1.0], "crow": [-26.0, 3, 1, 4.0],
	"sting_": [-8.0, 100, 2, 0.3], "alarm_": [-10.0, 100, 1, 9.0],
	"ui_": [-10.0, 100, 2, 0.05], "order_": [-9.0, 100, 2, 0.06], "buy": [-10.0, 100, 1, 0.08], "sell": [-10.0, 100, 1, 0.08],
	"train": [-10.0, 100, 1, 0.08], "research": [-12.0, 100, 1, 0.3],
}
const THROATS := ["cry_", "effort_", "wolf_", "fox_", "bull_", "stag_", "deer_", "horse_"]
# These carry across the map.
const FAR := ["collapse", "blast"]
const PITCH_SPREAD := 1.06
const LEVEL_SPREAD := 1.2

static var _streams := {}
static var _mix := {}


class Mix:
	var db := 0.0
	var worth := 0
	var most := 1
	var gap := 0.0
	var bus := &"SFX"
	var far := false


static func mix(sound: String) -> Mix:
	if not _mix.has(sound):
		var best := ""
		for family: String in FAMILIES:
			if sound.begins_with(family) and family.length() > best.length():
				best = family
		var m := Mix.new()
		if best != "":
			var row: Array = FAMILIES[best]
			m.db = row[0]
			m.worth = row[1]
			m.most = row[2]
			m.gap = row[3]
		if THROATS.any(func(throat: String) -> bool: return sound.begins_with(throat)):
			m.bus = &"Voice"
		m.far = sound in FAR
		_mix[sound] = m
	return _mix[sound]


static func stream(sound: String) -> AudioStream:
	if not _streams.has(sound):
		var made := AudioStreamRandomizer.new()
		made.playback_mode = AudioStreamRandomizer.PLAYBACK_RANDOM_NO_REPEATS
		made.random_pitch = PITCH_SPREAD
		made.random_volume_offset_db = LEVEL_SPREAD
		while ResourceLoader.exists("%s%s_%d.ogg" % [DIR, sound, made.streams_count + 1]):
			made.add_stream(-1, load("%s%s_%d.ogg" % [DIR, sound, made.streams_count + 1]))
		_streams[sound] = made if made.streams_count > 0 else null
	return _streams[sound]
