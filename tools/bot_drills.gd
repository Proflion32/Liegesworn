extends RefCounted

# Short pieces of a match for bots to be measured on, the same for both sides: a fight in the open, and a few minutes of
# the middle of a match. They say in seconds what a whole match says in a minute.

const Sim = preload("res://scripts/sim.gd")
const Cfg = preload("res://scripts/config.gd")
const Shop = preload("res://scripts/bot_shop.gd")

const PAIRS := [["bastion", "horde"], ["bastion", "covenant"], ["horde", "covenant"]]
const FIGHT_SECS := 30.0
const PUSH_SECS := 210.0
const GOLD_PER_LEVEL := 280.0


# `sides` holds the numbers each team plays by. Two teams of the same level face each other in the middle, with nothing else about but a few levies.
static func fight(number: int, sides: Array) -> Sim:
	var rng := _rng(number)
	var sim := _match(number, sides)
	for id in sim.ents.keys():
		if not sim.ents[id].kind in [Sim.Kind.HERO, Sim.Kind.KEEP, Sim.Kind.MINE]:
			sim.ents.erase(id)
	sim._ai = [null, null]
	sim.camp_respawn = []
	sim.next_wave = INF
	sim.time = 60.0
	_raise(sim, rng.randi_range(2, 14))
	var middle := Vector2(sim.map.w, sim.map.h) * 0.5
	var out := Vector2(-1.0, 1.0).normalized()
	var places := range(Cfg.HEROES_PER_TEAM)
	for i in range(places.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var held: int = places[i]
		places[i] = places[j]
		places[j] = held
	for team in 2:
		var side := out * (1.0 if team == 0 else -1.0)
		for h in sim.heroes(team):
			h.lane = "mid"
			h.pos = middle + side * 6.0 + side.orthogonal() * (places[h.slot / 2] - 2.0) * 1.6
		# The last one stays at home: where it is headed is where the bots take the front to be.
		for i in 5:
			var levy := sim._add(Sim.Kind.LEVY, team, middle + side * 3.0 + side.orthogonal() * (i - 1.5) if i < 4 else Cfg.BASE_POS[team])
			sim._give_stats(levy, Cfg.LEVY)
			levy.lane = "mid"
			levy.wp = sim.map.lane_waypoints_for("mid", team)
			levy.wp_i = levy.wp.size() / 2
			if i == 4:
				levy.speed = 0.0
	return sim


# A match picked up somewhere between its second and sixteenth minute, with both sides level.
static func push(number: int, sides: Array) -> Sim:
	var rng := _rng(number)
	var sim := _match(number, sides)
	sim.time = rng.randf_range(120.0, 960.0)
	sim.next_wave = sim.time + 1.0
	_raise(sim, 1 + int(sim.time / 90.0))
	var fallen := rng.randi_range(0, 2) if sim.time > 480.0 else 0
	for lane in Cfg.LANES.slice(0, fallen):
		for team in 2:
			var towers := sim.rivals(1 - team).filter(func(e: Sim.Ent) -> bool:
				return e.kind == Sim.Kind.TOWER and e.lane == (lane if team == 0 else Cfg.MIRRORED_LANE[lane]))
			towers.sort_custom(func(a: Sim.Ent, b: Sim.Ent) -> bool: return a.pos.distance_to(Cfg.BASE_POS[team]) > b.pos.distance_to(Cfg.BASE_POS[team]))
			sim.ents.erase(towers[0].id)
	for team in 2:
		sim.gold[team] = 300.0
		for i in mini(9, int(sim.time / 60.0)):
			sim._spawn_worker(team, Sim.hero_spawn(team))
		for key in ["supply", "barracks"] + (["supply", "supply", "workshop"] if sim.time > 480.0 else []):
			var post := sim.place_struct(team, key, sim._ai[team]._find_spot(key))
			post.progress = 1.0
			post.hp = post.max_hp
		for role in ["tank", "melee", "ranged", "melee"]:
			sim._spawn_soldier(team, role, Sim.hero_spawn(team))
	return sim


static func play(sim: Sim, secs: float) -> void:
	for i in int(secs * Cfg.TICK_RATE):
		sim.step()
		sim.events.clear()
		if sim.winner >= 0 or (i % Cfg.TICK_RATE == 0 and sim._ai[0] == null and range(2).any(func(team: int) -> bool: return _standing(sim, team) == 0)):
			return


# How far a team is ahead, about 1 for a clear win.
static func lead(sim: Sim, team: int) -> float:
	if sim.winner >= 0:
		return 2.0 if sim.winner == team else -2.0
	return _worth(sim, team) - _worth(sim, 1 - team)


static func _worth(sim: Sim, team: int) -> float:
	var sum := 0.0
	for h in sim.heroes(team):
		sum += h.earned / 6000.0
		if h.alive:
			sum += 0.1 + 0.1 * h.hp / h.max_hp
	for e: Sim.Ent in sim.rivals(1 - team):
		if e.kind == Sim.Kind.TOWER or e.kind == Sim.Kind.KEEP:
			sum += (0.35 if e.kind == Sim.Kind.TOWER else 1.0) * e.hp / e.max_hp
	return sum


static func _standing(sim: Sim, team: int) -> int:
	return sim.heroes(team).filter(func(h: Sim.Ent) -> bool: return h.alive).size()


static func _match(number: int, sides: Array) -> Sim:
	var teams: Array = PAIRS[number % PAIRS.size()].duplicate()
	if number / PAIRS.size() % 2 == 1:
		teams.reverse()
	var sim := Sim.new(1 + number % 40, [], teams)
	sim.bots = sides
	return sim


static func _rng(number: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = number * 31 + 5
	return rng


# Gives every hero a level and lets it spend what a hero of that level would have earned.
static func _raise(sim: Sim, level: int) -> void:
	for h in sim.heroes(0) + sim.heroes(1):
		h.level = level
		h.points = level
		sim._apply_hero_stats(h, true)
		Sim.HeroAI._learn(sim, h)
	for h in sim.heroes(0) + sim.heroes(1):
		h.gold = GOLD_PER_LEVEL * level
		Shop.visit(sim, h)
		h.hp = h.max_hp
		h.mana = h.max_mana
