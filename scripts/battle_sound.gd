extends Node

# Decides what the battle sounds like: turns what happens in a match into sounds, by weapon, by what it strikes, by
# faction and by who is listening. world_view.gd passes it every snapshot before anything in the world changes.

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Bank = preload("res://scripts/sound_bank.gd")
const Models = preload("res://scripts/models.gd")
const MapData = preload("res://scripts/map_data.gd")
const Sfx = preload("res://scripts/sfx.gd")

const STRIKE := {"sword": "blade", "dagger": "blade", "scythe": "blade", "axe": "axe", "spear": "pierce", "pike": "pierce", "lance": "pierce",
	"javelin": "pierce", "crossbow": "pierce", "boulder": "boulder_land", "bomb": "blast"}
const SWING := {"sword": "swing_light", "dagger": "swing_light", "spear": "swing_light", "pike": "swing_light", "lance": "swing_light"}
const RELEASE := {"crossbow": "crossbow_shoot", "sling": "sling"}
const PLATED := {"bastion": ["tank", "melee", "bruiser", "elite"], "horde": ["tank"], "covenant": ["tank", "bruiser"]}
const CLOTHED := ["mage", "support", "siege", "worker"]
const BUILDINGS := [Sim.Kind.TOWER, Sim.Kind.KEEP, Sim.Kind.STRUCT]
const WOODEN := {"bastion": ["supply"], "horde": ["supply", "barracks", "workshop", "tower", "shrine"], "covenant": ["supply", "workshop"]}
const HEAVY := ["tank", "bruiser", "elite"]
const FACTION_VOICE := {"bastion": "cast_bell", "horde": "cast_drum", "covenant": "cast_chime"}
const AFFLICTIONS := {Sim.Flag.STUN: "spell_stun", Sim.Flag.ROOT: "spell_root", Sim.Flag.SILENCE: "spell_silence", Sim.Flag.SLOW: "spell_slow"}
const BEASTS := {"bramblefox": "fox", "mosshound": "wolf", "briar-wolf": "wolf", "grimfang": "alpha", "moonhind": "deer", "elderwood": "stag",
	"stonehide": "bull", "thunderhorn": "bull", "kelpie": "horse"}
# How a beast fights, gives voice, dies and treads.
const BEAST_SOUNDS := {
	"fox": {"blow": "bite", "voice": "fox_bark", "death": "fox_cry", "step": "step_paw"},
	"wolf": {"blow": "bite", "voice": "wolf_growl", "death": "wolf_cry", "step": "step_paw"},
	"alpha": {"blow": "bite", "voice": "wolf_alpha", "death": "wolf_cry", "step": "step_paw"},
	"deer": {"blow": "kick", "voice": "deer_call", "death": "deer_cry", "step": "step_hoof"},
	"stag": {"blow": "gore", "voice": "stag_bellow", "death": "stag_cry", "step": "step_hoof"},
	"bull": {"blow": "gore", "voice": "bull_snort", "death": "bull_bellow", "step": "step_hoof"},
	"horse": {"blow": "kick", "voice": "horse_snort", "death": "horse_whinny", "step": "step_hoof"},
}
const BEAST_SPEAKS := 0.4
# Seconds between calls from the beasts in view that nobody is fighting.
const IDLE_CALL := [6.0, 14.0]
const SHIELD_CATCHES := 0.45
const TELEGRAPHED := 0.35
const HEAL_HEARD := 15
const COINS_HEARD := 10.0
const STREAK := 3
const STREAK_LASTS := 20.0
const REDRAW := 0.45
const HAMMER_EVERY := 0.55
const PICK_EVERY := 0.8

var sfx: Sfx
var world
var _shields := {}
var _last_striker := {}
var _flags := {}
var _zones := {}
var _feet := {}
var _work := {}
var _my_gold := -1.0
var _streak := 0
var _streak_at := -100.0
var _started := false
var _call_in := 3.0


func _init(view: Node, player: Sfx) -> void:
	world = view
	sfx = player


func hear(snap: Dictionary, heroes: Dictionary) -> void:
	if not _started:
		_started = true
		if float(snap["time"]) < 1.0:
			UiSound.play("sting_start")
	for ev: Array in snap["events"]:
		match ev[0]:
			"atk":
				_attack(_unit(ev[1]), _unit(ev[2]))
			"hit":
				_hit(_unit(ev[1]), int(ev[2]), int(ev[3]), int(ev[5]))
			"die":
				_die(_unit(ev[1]))
			"splash":
				sfx.play("burst_covenant" if ev[4] else "blast", Vector3(ev[1], 0, ev[2]))
			"cast":
				_cast(_unit(ev[1]), Cfg.ability(ev[2]))
			"area":
				_area(_unit(ev[1]), Cfg.ability(ev[2]), Vector3(ev[4], 0, ev[5]), float(ev[9]))
			"burst":
				sfx.play("burst_" + _faction(_unit(ev[1])), Vector3(ev[3], 0, ev[4]), 0.0, _mine(ev[1]))
			"dash":
				_at(ev[1], "cast_leap" if ev[6] else "spell_dash")
			"blink":
				sfx.play("spell_blink_out", Vector3(ev[3], 0, ev[4]), 0.0, _mine(ev[1]))
				sfx.play("spell_blink_in", Vector3(ev[5], 0, ev[6]), 0.0, _mine(ev[1]))
			"shield":
				_at(ev[1], "spell_shield")
			"healed":
				if int(ev[2]) >= HEAL_HEARD:
					_at(ev[1], "spell_heal")
			"heal":
				_at(ev[1], "spell_heal", -4.0)
			"summon":
				_at(ev[1], "spell_summon")
			"recall":
				_at(ev[1], "recall")
			"respawn":
				if _mine(ev[1]):
					UiSound.play("respawn")
			"lvl":
				if _mine(ev[1]):
					UiSound.play("level_up")
			"learn":
				if _mine(ev[1]):
					UiSound.play("learn")
			"buy":
				if _mine(ev[1]):
					UiSound.play("buy")
			"built":
				if _ours(ev[1]):
					_at(ev[1], "built_" + _faction(_unit(ev[1])))
			"trained":
				if _ours(ev[1]) and world.commanding:
					UiSound.play("train")
			"upgrade":
				if _ours(ev[1]) and world.commanding:
					UiSound.play("research")
	_hear_afflictions(snap["ents"])
	_hear_zones(snap["zones"])
	_hear_purse(heroes.get(world.my_hero_id, []))


func landed(at: Vector3, missile: Dictionary) -> void:
	var shooter: Dictionary = missile["shooter"]
	var target: Dictionary = missile["target"]
	if missile["magic"]:
		sfx.play("burst_" + _faction(shooter), at, -2.0, _involves_me(shooter, target))
	else:
		_strike(shooter, target, at)


func _process(delta: float) -> void:
	_call_in -= delta
	if _call_in <= 0.0:
		_call_in = randf_range(IDLE_CALL[0], IDLE_CALL[1])
		_idle_call()
	for v: Dictionary in world.visuals.values():
		if not v["alive"] or sfx.distance(v["target"]) > 1.0:
			continue
		if v.has("ran"):
			_walk(v)
		if v["kind"] == Sim.Kind.STRUCT and v["progress"] < 1.0:
			_hammer(v, delta)
		elif v["kind"] == Sim.Kind.WORKER:
			_dig(v, delta)


func _attack(v: Dictionary, target: Dictionary) -> void:
	if v.is_empty():
		return
	var own := _involves_me(v, target)
	if v["kind"] in [Sim.Kind.TOWER, Sim.Kind.STRUCT]:
		sfx.play("tower_" + _faction(v), v["target"], 0.0, own)
		return
	var beast := _beast(v)
	if beast != "":
		if randf() < BEAST_SPEAKS:
			sfx.play(BEAST_SOUNDS[beast]["voice"], v["target"], 0.0, own)
		if _shoots(v):
			_later(Cfg.ATTACK_POINT, func() -> void: sfx.play("bolt_covenant", v["target"], 0.0, own))
		return
	if v["kind"] == Sim.Kind.HERO and randf() < 0.3:
		sfx.play("effort_" + _faction(v), v["target"], 0.0, own)
	if not _shoots(v):
		sfx.play(SWING.get(_weapon(v), "swing_heavy"), v["target"], 0.0, own)
		return
	var weapon := _weapon(v)
	var sound: String = "bolt_" + _faction(v) if _magic(v) else RELEASE.get(weapon, "throw")
	_later(Cfg.ATTACK_POINT, func() -> void: sfx.play(sound, v["target"], 0.0, own))
	if weapon == "crossbow" and (own or v["kind"] == Sim.Kind.HERO):
		_later(Cfg.ATTACK_POINT + REDRAW, func() -> void: sfx.play("crossbow_draw", v["target"], 0.0, own))


func _hit(target: Dictionary, amount: int, by: int, how: int) -> void:
	var striker := _unit(by)
	if target.is_empty():
		return
	if by >= 0:
		_last_striker[target["id"]] = by
	if how == Sim.Hit.ATTACK and not striker.is_empty() and not _shoots(striker):
		_strike(striker, target, target["target"])
	if target["id"] == world.my_hero_id and amount > 0.08 * float(target["max_hp"]):
		sfx.play("effort_" + _faction(target), target["target"], 2.0, true)


func _strike(striker: Dictionary, target: Dictionary, at: Vector3) -> void:
	if target.is_empty():
		return
	var own := _involves_me(striker, target)
	var beast := _beast(striker)
	var strike: String = BEAST_SOUNDS[beast]["blow"] if beast != "" else STRIKE.get(_weapon(striker), "blunt")
	if beast != "" or strike in ["boulder_land", "blast"]:
		sfx.play(strike, at, 0.0, own)
		return
	var surface := _surface(target)
	if strike == "axe" and surface in ["wood", "stone"]:
		strike = "blade"
	if surface in ["armour", "flesh"] and _has_shield(target) and randf() < SHIELD_CATCHES:
		sfx.play("shield_block", at, 0.0, own)
		return
	sfx.play("%s_%s" % [strike, surface], at, 1.5 if _role(striker) in HEAVY else 0.0, own)


func _die(v: Dictionary) -> void:
	if v.is_empty():
		return
	var at: Vector3 = v["target"]
	if v["kind"] in BUILDINGS:
		sfx.play("collapse_wood" if _surface(v) == "wood" else "collapse", at)
		if v["kind"] == Sim.Kind.TOWER:
			UiSound.play("sting_tower_lost" if v["team"] == world.my_team else "sting_tower_won")
		return
	var beast := _beast(v)
	var hero: bool = v["kind"] == Sim.Kind.HERO
	if beast != "":
		sfx.play(BEAST_SOUNDS[beast]["death"], at)
	elif hero or randf() < 0.4:
		sfx.play("cry_" + _faction(v), at, 4.0 if hero else -3.0, v["id"] == world.my_hero_id)
	_later(0.55, func() -> void: sfx.play("fall_plate" if _surface(v) == "armour" else "fall_soft", at, 2.0 if hero else 0.0))
	if hero:
		_call_kill(v["id"])


func _call_kill(victim: int) -> void:
	if victim == world.my_hero_id:
		_streak = 0
		UiSound.play("sting_fallen")
	elif _last_striker.get(victim, -1) == world.my_hero_id and world.my_hero_id >= 0:
		var now := Time.get_ticks_msec() / 1000.0
		_streak = _streak + 1 if now - _streak_at < STREAK_LASTS else 1
		_streak_at = now
		UiSound.play("sting_streak" if _streak >= STREAK else "sting_kill")


func _cast(v: Dictionary, ability: Dictionary) -> void:
	if v.is_empty():
		return
	var voice: String = ability.get("look", {}).get("sound", "")
	if Bank.stream(voice) == null:
		voice = FACTION_VOICE[_faction(v)]
	sfx.play(voice, v["target"], 0.0 if v["kind"] == Sim.Kind.HERO else -5.0, _mine(v["id"]))


func _area(v: Dictionary, ability: Dictionary, at: Vector3, delay: float) -> void:
	var own: bool = not v.is_empty() and _mine(v["id"])
	var sound := "spell_ground" if ability.get("look", {}).get("shape", "") in ["quake", "roots", "wave"] else "burst_" + _faction(v)
	if delay <= 0.0:
		sfx.play(sound, at, 0.0, own)
		return
	if delay > TELEGRAPHED:
		sfx.play("warning", at, 0.0, own)
	_later(delay, func() -> void: sfx.play(sound, at, 0.0, own))


func _hear_afflictions(ents: PackedFloat32Array) -> void:
	var now := {}
	for i in range(0, ents.size(), Sim.ENT_STRIDE):
		var flags := int(ents[i + 13])
		if flags == 0:
			continue
		var id := int(ents[i])
		now[id] = flags
		for bit: int in AFFLICTIONS:
			if flags & bit and not _flags.get(id, 0) & bit and int(ents[i + 1]) == Sim.Kind.HERO:
				sfx.play(AFFLICTIONS[bit], Vector3(ents[i + 3], 0, ents[i + 4]), 0.0, _mine(id))
	_flags = now


func _hear_zones(zones: Array) -> void:
	var now := {}
	for zone: Array in zones:
		now[zone[0]] = true
		if not _zones.has(zone[0]):
			sfx.play("spell_zone", Vector3(zone[4], 0, zone[5]))
	_zones = now


func _hear_purse(me: Array) -> void:
	if me.is_empty():
		return
	var gold := float(me[Sim.Hero.GOLD])
	var gained := gold - _my_gold
	if _my_gold >= 0.0 and gained >= COINS_HEARD:
		UiSound.play("coins_big" if gained >= COINS_HEARD * 8.0 else "coins")
	_my_gold = gold


# Two feet land in every cycle of a walk or run, or four.
func _walk(v: Dictionary) -> void:
	var rig = v["rig"]
	var clip: String = rig.player.current_animation
	if not rig.strides.has(clip):
		return
	var beast := _beast(v)
	var step := int(v["ran"] / float(rig.strides[clip]) * (4.0 if beast != "" else 2.0))
	if step == _feet.get(v["id"], step):
		_feet[v["id"]] = step
		return
	_feet[v["id"]] = step
	if v["team"] != world.my_team and _flags.get(v["id"], 0) & Sim.Flag.HIDDEN:
		return
	var own: bool = v["id"] == world.my_hero_id
	var hero: bool = v["kind"] == Sim.Kind.HERO
	var at: Vector3 = v["node"].position
	var gain := 0.0 if hero else -5.0
	if beast != "":
		sfx.play(BEAST_SOUNDS[beast]["step"], at, gain)
		return
	sfx.play(_ground(at), at, gain + (2.5 if _role(v) in HEAVY else 0.0), own)
	if hero or _role(v) in HEAVY:
		sfx.play("wear_plate" if _surface(v) == "armour" else "wear_cloth" if _role(v) in CLOTHED else "wear_leather", at, gain, own)


func _idle_call() -> void:
	var resting: Array = world.visuals.values().filter(func(v: Dictionary) -> bool:
		return v["alive"] and v["kind"] == Sim.Kind.CREEP and _beast(v) != "" and v["hp"] >= v["max_hp"] and sfx.distance(v["target"]) < 1.3)
	if not resting.is_empty():
		var v: Dictionary = resting.pick_random()
		sfx.play(BEAST_SOUNDS[_beast(v)]["voice"], v["target"], -8.0)


func _ground(at: Vector3) -> String:
	match world.map.tile_at(int(at.x), int(at.z)):
		MapData.T_PATH:
			return "step_dirt"
		MapData.T_PLAZA:
			return "step_stone"
	return "step_grass"


func _hammer(v: Dictionary, delta: float) -> void:
	var was: Array = _work.get(v["id"], [])
	if was.is_empty():
		sfx.play("build_place", v["target"])
		_work[v["id"]] = [v["progress"], HAMMER_EVERY]
		return
	was[1] -= delta
	if was[1] <= 0.0:
		if v["progress"] > was[0]:
			sfx.play("build_hammer", v["target"])
		_work[v["id"]] = [v["progress"], HAMMER_EVERY * randf_range(0.6, 1.4)]


func _dig(v: Dictionary, delta: float) -> void:
	if v["progress"] != 0.0 or v.get("speed", 0.0) > 0.35:
		return
	var left: float = _work.get(v["id"], PICK_EVERY * randf()) - delta
	if left <= 0.0:
		left = PICK_EVERY * randf_range(0.85, 1.15)
		if _near_mine(v["target"]):
			sfx.play("mine_pick", v["target"])
	_work[v["id"]] = left


func _near_mine(at: Vector3) -> bool:
	for team in 2:
		if Cfg.mine_pos(team).distance_to(Vector2(at.x, at.z)) < Cfg.MINE_RADIUS + 1.5:
			return true
	return false


func _later(seconds: float, what: Callable) -> void:
	get_tree().create_timer(seconds).timeout.connect(what)


func _at(id: int, sound: String, gain_db := 0.0) -> void:
	var v := _unit(id)
	if not v.is_empty():
		sfx.play(sound, v["target"], gain_db, _mine(id))


func _unit(id: int) -> Dictionary:
	return world.visuals.get(id, {})


func _mine(id: int) -> bool:
	return id == world.my_hero_id or world.selected.has(id)


func _ours(id: int) -> bool:
	return _unit(id).get("team", -1) == world.my_team


func _involves_me(a: Dictionary, b: Dictionary) -> bool:
	return a.get("id", -2) == world.my_hero_id or b.get("id", -2) == world.my_hero_id


func _faction(v: Dictionary) -> String:
	var team: int = v.get("team", -1)
	return world.factions[team] if team in [0, 1] else "covenant"


func _role(v: Dictionary) -> String:
	return v.get("cls", "") if v.get("kind", -1) == Sim.Kind.HERO else v.get("sub", "")


func _shoots(v: Dictionary) -> bool:
	match v["kind"]:
		Sim.Kind.HERO:
			return Cfg.HERO_CLASSES[v["cls"]]["ranged"]
		Sim.Kind.SOLDIER:
			return Cfg.SOLDIERS[v["sub"]].get("ranged", false)
		Sim.Kind.CREEP:
			return Cfg.CREEPS[v["sub"]].get("ranged", false)
		Sim.Kind.TOWER, Sim.Kind.STRUCT:
			return true
	return false


func _magic(v: Dictionary) -> bool:
	return _role(v) in ["mage", "support"] or _weapon(v) in ["staff", "lantern"]


func _weapon(v: Dictionary) -> String:
	var rig = v.get("rig")
	return Models.kind_of(rig.weapon) if rig != null and rig.weapon != "" else ""


func _beast(v: Dictionary) -> String:
	match v.get("kind", -1):
		Sim.Kind.CREEP:
			return BEASTS.get(v["sub"], "")
		Sim.Kind.SUMMON:
			return BEASTS.get(String(Cfg.summon(v["sub"]).get("model", "")).get_file().get_basename(), "")
	return ""


func _surface(v: Dictionary) -> String:
	if v["kind"] in BUILDINGS:
		return "wood" if v["sub"] in WOODEN[_faction(v)] else "stone"
	return "armour" if v["team"] in [0, 1] and _role(v) in PLATED[_faction(v)] else "flesh"


func _has_shield(v: Dictionary) -> bool:
	if v["rig"] == null or v["kind"] in BUILDINGS:
		return false
	if not _shields.has(v["id"]):
		_shields[v["id"]] = Models.weapons_of(_model_key(v)).any(func(rel: String) -> bool: return Models.kind_of(rel) == "shield")
	return _shields[v["id"]]


func _model_key(v: Dictionary) -> String:
	match v["kind"]:
		Sim.Kind.HERO:
			return Models.hero_key(_faction(v), v["cls"])
		Sim.Kind.SOLDIER, Sim.Kind.WORKER:
			return "%s/%s" % [_faction(v), Cfg.FACTION_UNITS[_faction(v)][v["sub"]]]
		Sim.Kind.LEVY:
			return _faction(v) + "/levy"
	return Models.CREATURES + String(v["sub"])
