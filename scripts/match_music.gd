extends RefCounted

# Chooses the music of a match from how things stand around the player: quiet, laning, a fight, a siege, the end.

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const MapData = preload("res://scripts/map_data.gd")

enum Mood { CALM, LANE, FIGHT, SIEGE }

const COMMANDED := [Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.STRUCT, Sim.Kind.KEEP]
const STRONGHOLDS := [Sim.Kind.TOWER, Sim.Kind.KEEP]
const THREAT := {Sim.Kind.HERO: 3.0, Sim.Kind.SOLDIER: 1.5, Sim.Kind.LEVY: 0.5, Sim.Kind.SUMMON: 1.0}
const NEAR := 13.0
const LANING := 0.5
const FIGHTING := 4.0
const SIEGE_REACH := 11.0
# A siege is on while a tower or keep near the player keeps losing health.
const SIEGE_LASTS := 6.0
const LATE := 900.0
const FADE := {Mood.CALM: 5.0, Mood.LANE: 3.5, Mood.FIGHT: 1.5, Mood.SIEGE: 1.8}
# Seconds a mood must last before the music follows it up, and down.
const RISE := 1.2
const FALL := 9.0
# Calm music plays this long, then leaves the Vale to itself for a while.
const CALM_PLAYS := 80.0
const CALM_RESTS := 45.0

var mood := Mood.CALM
var _team := 0
var _theme := ""
var _commanding := false
var _next := Mood.CALM
var _next_since := 0.0
var _calm_since := 0.0
var _rounds := 0
var _calm_track := ""
var _over := false
var _walls := {}
var _walls_hit := -100.0


func _init(team: int, faction: String, commanding: bool) -> void:
	_team = team
	_theme = Cfg.FACTIONS[faction]["theme"]
	_commanding = commanding


func follow(snap: Dictionary, my_hero: int, map: MapData) -> void:
	if int(snap["winner"]) >= 0:
		if not _over:
			_over = true
			Music.play("victory" if int(snap["winner"]) == _team else "defeat", 1.0)
		return
	var now := float(snap["time"])
	_settle(_read(snap["ents"], my_hero, now), now)
	var track := _track(snap["ents"], my_hero, map, now)
	if track == "":
		Music.stop(6.0)
	else:
		Music.play(track, FADE[mood])


func _settle(read: Mood, now: float) -> void:
	if read != _next:
		_next = read
		_next_since = now
	if _next == mood or now - _next_since < (RISE if _next > mood else FALL):
		return
	if _next == Mood.CALM:
		_calm_since = now
		_calm_track = ""
	mood = _next


func _read(ents: PackedFloat32Array, my_hero: int, now: float) -> Mood:
	var mine := PackedVector2Array()
	for i in range(0, ents.size(), Sim.ENT_STRIDE):
		if ents[i + 8] > 0.5 and int(ents[i + 2]) == _team and (int(ents[i]) == my_hero or (_commanding and int(ents[i + 1]) in COMMANDED)):
			mine.append(Vector2(ents[i + 3], ents[i + 4]))
	var threat := 0.0
	for i in range(0, ents.size(), Sim.ENT_STRIDE):
		if ents[i + 8] < 0.5 or not int(ents[i + 2]) in [0, 1]:
			continue
		var kind := int(ents[i + 1])
		var enemy := int(ents[i + 2]) != _team
		if enemy and THREAT.has(kind) and _near(mine, Vector2(ents[i + 3], ents[i + 4]), NEAR):
			threat += THREAT[kind]
		elif kind in STRONGHOLDS:
			if ents[i + 6] < _walls.get(ents[i], 0.0) and _near(mine, Vector2(ents[i + 3], ents[i + 4]), SIEGE_REACH):
				_walls_hit = now
			_walls[ents[i]] = ents[i + 6]
	if now - _walls_hit < SIEGE_LASTS and threat >= LANING:
		return Mood.SIEGE
	return Mood.FIGHT if threat >= FIGHTING else Mood.LANE if threat >= LANING else Mood.CALM


func _near(points: PackedVector2Array, at: Vector2, within: float) -> bool:
	for p in points:
		if p.distance_squared_to(at) < within * within:
			return true
	return false


func _track(ents: PackedFloat32Array, my_hero: int, map: MapData, now: float) -> String:
	match mood:
		Mood.LANE:
			return "commander" if _commanding else "battle"
		Mood.FIGHT:
			return "battle_intense" if now > LATE or not _commanding else "commander_war"
		Mood.SIEGE:
			return "battle_intense"
	if fmod(now - _calm_since, CALM_PLAYS + CALM_RESTS) > CALM_PLAYS:
		_calm_track = ""
	elif _calm_track == "":
		_rounds += 1
		if _rounds % 2 == 1 and not _in_the_wild(ents, my_hero, map):
			_calm_track = _theme
		else:
			_calm_track = "commander" if _commanding else "jungle"
	return _calm_track


func _in_the_wild(ents: PackedFloat32Array, my_hero: int, map: MapData) -> bool:
	for i in range(0, ents.size(), Sim.ENT_STRIDE):
		if int(ents[i]) == my_hero:
			return not map.tile_at(int(ents[i + 3]), int(ents[i + 4])) in [MapData.T_PATH, MapData.T_PLAZA]
	return false
