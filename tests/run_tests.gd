extends SceneTree

const Sim = preload("res://scripts/sim.gd")
const Cfg = preload("res://scripts/config.gd")
const Abilities = preload("res://scripts/abilities.gd")
const Items = preload("res://scripts/items.gd")
const Rules = preload("res://scripts/match_rules.gd")
const MapData = preload("res://scripts/map_data.gd")

const EFFECTS := ["damage", "heal", "shield", "mana", "cooldown", "stun", "root", "silence", "taunt", "slow", "knock", "pull", "status", "eat", "cleanse"]
const AIMS := ["none", "point", "dir", "enemy", "ally"]
const BOT_TAGS := ["damage", "engage", "escape", "heal", "buff", "ult", "sip", "panic"]
# The most seconds a bot hero may stand still, and the most when holding its ground against an enemy hero.
const LONGEST_STAY := 45
const LONGEST_STANDOFF := 90
const TRIGGERS := ["attack", "hurt", "cast", "kill", "spell", "tick"]

var failures := 0


func check(cond: bool, what: String) -> void:
	if cond:
		print("  PASS  ", what)
	else:
		failures += 1
		print("  FAIL  ", what)


func _init() -> void:
	print("== map")
	var sim := Sim.new(1234, [{"slot": 0, "team": 0, "cls": "melee", "name": "Tester", "peer": 1}])
	var walk := 0
	for t in sim.map.tiles:
		if t != 2 and t != 3:
			walk += 1
	check(walk > 3000, "map has walkable ground (%d tiles)" % walk)
	var turned := sim.map.tiles.duplicate()
	turned.reverse()
	check(turned == sim.map.tiles, "the map looks the same from both bases")
	check(sim.map.towers.size() == 12, "12 lane towers (%d)" % sim.map.towers.size())
	var p := sim.map.find_path(Cfg.BASE_POS[0], Cfg.BASE_POS[1])
	check(p.size() > 0, "base-to-base path exists (%d waypoints)" % p.size())
	var closed := 0
	for map_seed in range(1, 41):
		var other := MapData.new(map_seed)
		closed += Cfg.CREEP_CAMPS.filter(func(camp: Array) -> bool: return other.find_path(Cfg.BASE_POS[0], camp[0]).is_empty()).size()
	var shut := range(1, 41).filter(func(number: int) -> bool:
		var map := Sim.new(number).map
		return range(2).any(func(team: int) -> bool: return map.find_path(Cfg.BASE_POS[team], Cfg.mine_pos(team)).is_empty()))
	check(shut.is_empty(), "both mines can be walked to on 40 maps %s" % [shut])
	check(closed == 0, "every jungle camp can be walked to on 40 maps (%d closed off)" % closed)
	var heroes := 0
	for e in sim.ents.values():
		if e.kind == Sim.Kind.HERO:
			heroes += 1
	check(heroes == 10, "10 heroes spawned (%d)" % heroes)

	print("== orders")
	var me: Sim.Ent = sim.hero_for_peer(1)
	check(me != null, "human hero found")
	var start := me.pos
	var goal := start + Vector2(6, -6)
	sim.apply_command(1, {"t": "move", "x": goal.x, "y": goal.y})
	for i in 60:
		sim.step()
	check(me.pos.distance_to(goal) < start.distance_to(goal) - 3.0, "move order: hero walked toward the goal (%.1f -> %.1f)" % [start.distance_to(goal), me.pos.distance_to(goal)])

	_elbow_room()
	_kits()
	_effects()
	_hero_growth()
	_items()
	_factions()
	_saves()
	_mines()
	_bots()

	print("== full bot match (8 simulated minutes)")
	var t0 := Time.get_ticks_msec()
	var max_levies := 0
	var tower_hits := false
	var deaths := 0
	var casts := 0
	var stayed := {}
	var lost := {}
	for i in Cfg.TICK_RATE * 480:
		sim.step()
		if i % 20 == 0:
			var snap := sim.snapshot()
			for ev in snap["events"]:
				if ev[0] == "die":
					deaths += 1
				elif ev[0] == "cast":
					casts += 1
			var lv := 0
			for e in sim.ents.values():
				if e.kind == Sim.Kind.LEVY and e.alive:
					lv += 1
				if e.kind == Sim.Kind.TOWER and e.hp < e.max_hp:
					tower_hits = true
			max_levies = maxi(max_levies, lv)
		if i % Cfg.TICK_RATE == 0:
			for e in sim.ents.values():
				if e.kind == Sim.Kind.HERO and e.peer == 0:
					var at: Array = stayed.get(e.id, [e.pos, 0, false])
					if not e.alive or e.atk_timer > 0.0 or e.pos.distance_to(at[0]) >= 1.0:
						at = [e.pos, 0, false]
					var facing := sim.nearest(e.pos, 7.0, [Sim.Kind.HERO], 1 - e.team) != null
					stayed[e.id] = [at[0], at[1] + 1, at[2] or facing]
					if at[1] > (LONGEST_STANDOFF if at[2] else LONGEST_STAY):
						lost["%s %s at %s" % [e.faction, e.cls, at[0]]] = at[1]
		if sim.winner >= 0:
			break
	var ms := Time.get_ticks_msec() - t0
	var ticks := sim.tick
	print("  simulated %d ticks in %d ms (%.0f ticks/s, need >= 20)" % [ticks, ms, ticks * 1000.0 / maxf(ms, 1)])
	check(ticks * 1000.0 / maxf(ms, 1) > 60.0, "simulation runs at least 3x faster than real time")
	check(max_levies >= 20, "creep waves spawned (peak %d alive)" % max_levies)
	check(deaths > 30, "units died in combat (%d deaths)" % deaths)
	check(tower_hits, "towers took damage")
	check(casts > 0, "bots used abilities (%d casts)" % casts)
	var max_lvl := 1
	var total_gold := 0.0
	for e in sim.ents.values():
		if e.kind == Sim.Kind.HERO:
			max_lvl = maxi(max_lvl, e.level)
			total_gold += e.earned
	check(max_lvl >= 3, "heroes levelled up (max level %d)" % max_lvl)
	check(total_gold > 10000.0, "heroes earned gold (%.0f total)" % total_gold)
	check(lost.is_empty(), "no bot hero stands about for long %s" % lost)
	var keeps := []
	for e in sim.ents.values():
		if e.kind == Sim.Kind.KEEP:
			keeps.append("%s keep %.0f/%.0f" % [Cfg.TEAM_NAMES[e.team], e.hp, e.max_hp])
	print("  state at end: t=%.0fs winner=%d kills=%s %s" % [sim.time, sim.winner, str(sim.team_kills), ", ".join(keeps)])
	var towers_alive := [0, 0]
	for e in sim.ents.values():
		if e.kind == Sim.Kind.TOWER and e.alive:
			towers_alive[e.team] += 1
	print("  towers standing: blue %d, red %d" % [towers_alive[0], towers_alive[1]])

	print("== snapshot")
	var snap2 := sim.snapshot()
	var bytes := var_to_bytes(snap2).size()
	check(bytes < 60000, "snapshot size reasonable (%d bytes)" % bytes)

	print("== commander")
	var cs := Sim.new(77, [{"slot": Cfg.COMMANDER_SLOTS[0], "team": 0, "cls": "melee", "name": "Cmdr", "peer": 1}])
	check(cs.commander_peer[0] == 1 and cs.commander_peer[1] == 0, "blue commander is human, red is AI")
	var workers := []
	for e in cs.ents.values():
		if e.kind == Sim.Kind.WORKER and e.team == 0:
			workers.append(e.id)
	check(workers.size() == Cfg.START_WORKERS, "commander starts with %d workers" % workers.size())
	var keep := cs._keep(0)
	cs.apply_command(1, {"t": "train", "b": keep.id, "u": "pikeman"})
	check(keep.queue.is_empty(), "keep refuses to train soldiers")
	cs.apply_command(2, {"t": "train", "b": keep.id, "u": "worker"})
	check(keep.queue.is_empty(), "other peers cannot command the base")
	cs.apply_command(1, {"t": "train", "b": keep.id, "u": "worker"})
	check(keep.queue == ["worker"] and is_equal_approx(cs.gold[0], Cfg.START_GOLD - Cfg.WORKER["cost"]), "keep trains a worker and charges gold")
	cs.apply_command(1, {"t": "cancel", "b": keep.id})
	check(keep.queue.is_empty() and is_equal_approx(cs.gold[0], Cfg.START_GOLD), "cancel refunds")
	var spot := Vector2.INF
	for r in [8.0, 10.0, 12.0, 14.0]:
		for a in range(0, 360, 20):
			var p2: Vector2 = Cfg.BASE_POS[0] + Vector2.RIGHT.rotated(deg_to_rad(a)) * r
			if spot == Vector2.INF and Sim.can_place(cs.map, 0, "barracks", p2, cs.obstacles()):
				spot = p2
	check(spot != Vector2.INF, "found a legal barracks spot")
	check(not Sim.can_place(cs.map, 0, "barracks", Cfg.BASE_POS[1], cs.obstacles()), "cannot build in the enemy base")
	check(not Sim.can_place(cs.map, 0, "supply", Cfg.BASE_POS[0].lerp(Cfg.mine_pos(0), 0.6), cs.obstacles()), "cannot build across the way to the mine")
	cs.apply_command(1, {"t": "build", "s": "barracks", "x": spot.x, "y": spot.y, "ids": [workers[0]]})
	var site: Array = cs.structs(0, "barracks")
	check(site.size() == 1 and site[0].progress < 1.0, "barracks site placed")
	for i in int(60 * Cfg.TICK_RATE):
		cs.step()
	check(cs.structs(0, "barracks", true).size() == 1, "worker finishes the barracks")
	check(cs.gold_mined[0] > 0.0, "workers mine gold (%d)" % cs.gold_mined[0])
	var b: Sim.Ent = cs.structs(0, "barracks", true)[0]
	cs.gold[0] = 2000.0
	for i in 6:
		cs.apply_command(1, {"t": "train", "b": b.id, "u": "melee"})
	var room: int = cs.supply_cap(0) - cs.supply_used(0)
	check(b.queue.size() == mini(Cfg.QUEUE_MAX, room / int(Cfg.SOLDIERS["melee"]["supply"])), "supply limit refuses extra orders (%d queued, %d room)" % [b.queue.size(), room])
	for i in 2:
		var post := cs.place_struct(0, "supply", Cfg.BASE_POS[0] + Vector2(0, 30 + i * 4))
		post.progress = 1.0
	for i in 6:
		cs.apply_command(1, {"t": "train", "b": b.id, "u": "melee"})
	check(b.queue.size() == Cfg.QUEUE_MAX, "queue caps at %d" % Cfg.QUEUE_MAX)
	for i in int(120 * Cfg.TICK_RATE):
		cs.step()
	check(cs.supply_used(0) <= cs.supply_cap(0), "supply cap respected (%d/%d)" % [cs.supply_used(0), cs.supply_cap(0)])
	var red_built := 0
	for e in cs.ents.values():
		if e.kind == Sim.Kind.STRUCT and e.team == 1 and e.progress >= 1.0:
			red_built += 1
	check(red_built >= 2, "AI commander builds up its base (%d buildings)" % red_built)
	var lane_start := Vector2.INF
	for r in range(10, 30):
		for a in range(0, 360, 15):
			var p0: Vector2 = Cfg.BASE_POS[0] + Vector2.RIGHT.rotated(deg_to_rad(a)) * r
			if lane_start == Vector2.INF and cs.map.line_clear(p0 + Vector2(0, -2), p0 + Vector2(8, -2)) \
					and cs.map.line_clear(p0 + Vector2(0, 2), p0 + Vector2(8, 2)) and cs.map.line_clear(p0, p0 + Vector2(8, 0)):
				lane_start = p0
	var walker: Sim.Ent = cs._spawn_soldier(0, "melee", lane_start)
	var wall := cs.place_struct(0, "barracks", lane_start + Vector2(4, 0))
	wall.progress = 1.0
	var walk_to := lane_start + Vector2(8, 0)
	cs.apply_command(1, {"t": "order", "ids": [walker.id], "o": "move", "x": walk_to.x, "y": walk_to.y, "target": -1})
	var closest := 99.0
	for i in int(8 * Cfg.TICK_RATE):
		cs.step()
		closest = minf(closest, walker.pos.distance_to(wall.pos))
	check(walker.pos.distance_to(walk_to) < 1.0, "soldier walks around a building (%.1f from goal)" % walker.pos.distance_to(walk_to))
	check(closest > Sim.path_block(Sim.Kind.STRUCT, "barracks") - 0.2, "soldier never walked through the building (closest %.2f)" % closest)
	var fresh := Sim.new(91, [{"slot": Cfg.COMMANDER_SLOTS[0], "team": 0, "cls": "melee", "name": "C", "peer": 1}])
	var creeps := 0
	for e in fresh.ents.values():
		if e.kind == Sim.Kind.CREEP:
			creeps += 1
			check(fresh.map.is_walkable(e.pos), "creep %s stands on open ground" % e.sub)
	var expected := 0
	for c in Cfg.CREEP_CAMPS:
		expected += Cfg.CAMP_TYPES[c[1]].size()
	check(creeps == expected, "creep camps spawned (%d of %d creeps)" % [creeps, expected])
	var camp0: Vector2 = Cfg.CREEP_CAMPS[0][0]
	var hunter: Sim.Ent = fresh._spawn_soldier(0, "tank", camp0 + Vector2(2.5, 0))
	hunter.max_hp = 5000.0
	hunter.hp = 5000.0
	var prey: Sim.Ent = fresh.nearest(camp0, 4.0, [Sim.Kind.CREEP], Cfg.CREEP_TEAM)
	fresh.gold[0] = 0.0
	fresh._order_units(0, [hunter], "attack", prey.pos, prey.id)
	for i in int(40 * Cfg.TICK_RATE):
		fresh.step()
	check(not prey.alive, "a soldier can kill a creep")
	check(fresh.gold[0] >= prey.bounty, "creep bounty goes to the commander (%d)" % fresh.gold[0])
	var quiet: Sim = _duel(20.0)[0]
	var runner: Sim.Ent = quiet._spawn_soldier(0, "melee", Vector2(49, 55))
	var first := Vector2(53, 55)
	var second := Vector2(53, 51)
	quiet._order_units(0, [runner], "move", first, -1)
	quiet._order_units(0, [runner], "move", second, -1, true)
	var touched_first := false
	for i in int(10 * Cfg.TICK_RATE):
		quiet.step()
		touched_first = touched_first or runner.pos.distance_to(first) < 0.8
	check(touched_first and runner.pos.distance_to(second) < 0.8, "shift-queued orders run in turn (ended %.1f away, order %s)" % [
		runner.pos.distance_to(second), runner.order])
	var csnap := cs.snapshot()
	check(csnap["ents"].size() % Sim.ENT_STRIDE == 0 and csnap["cmd"].size() == 2, "commander snapshot layout")

	print("")
	if failures == 0:
		print("ALL TESTS PASSED")
		quit(0)
	else:
		print("%d TEST(S) FAILED" % failures)
		quit(1)


func _kits() -> void:
	print("== kits")
	var problems := []
	for faction in Cfg.FACTION_KEYS:
		for cls in Cfg.CLASS_KEYS:
			var kit := Cfg.hero(faction, cls)
			var where := "%s/%s" % [faction, cls]
			if kit["abilities"].size() != 4:
				problems.append(where + " needs four abilities")
			_check_passive(kit["passive"], where + " passive", problems)
			for k in 4:
				var ab: Dictionary = kit["abilities"][k]
				_check_ability(ab, "%s %s" % [where, ab["name"]], problems)
				if Cfg.ability(Cfg.ability_code(faction, cls, k)) != ab:
					problems.append("%s has the wrong code for slot %d" % [where, k])
			for key in kit.get("build", []):
				if not Items.ALL.has(key):
					problems.append("%s builds the unknown item %s" % [where, key])
		for role in Cfg.KITS[faction].SOLDIERS:
			if Cfg.soldier(faction, role).has("passive"):
				_check_passive(Cfg.soldier(faction, role)["passive"], faction + " " + role, problems)
	for key in Items.ALL:
		var item: Dictionary = Items.ALL[key]
		if item.has("active"):
			_check_ability(item["active"].merged({"desc": item["desc"]}), key, problems)
		if item.has("passive"):
			_check_passive(item["passive"], key, problems)
		if Items.price(key, item.get("from", []))[0] < 100.0 and item.has("from"):
			problems.append(key + " costs less than its parts are worth")
	for text in problems:
		print("        ", text)
	check(problems.is_empty(), "every kit and item is well formed")


func _check_ability(ab: Dictionary, where: String, problems: Array) -> void:
	for key in ["name", "desc", "aim", "cd", "steps", "look"]:
		if not ab.has(key):
			problems.append("%s has no %s" % [where, key])
	if not ab["aim"] in AIMS or not ab.get("bot", "damage") in BOT_TAGS:
		problems.append(where + " has an unknown aim or bot tag")
	_check_steps(ab["steps"], where, problems)


func _check_passive(p: Dictionary, where: String, problems: Array) -> void:
	if p.has("on") and not p["on"] in TRIGGERS:
		problems.append("%s starts on the unknown %s" % [where, p["on"]])
	_check_effects(p.get("hit", []) + p.get("self", []), where, problems)
	_check_steps(p.get("steps", []), where, problems)


func _check_steps(steps: Array, where: String, problems: Array) -> void:
	for step in steps:
		if not step["do"] in ["self", "target", "area", "shot", "dash", "blink", "zone", "summon"]:
			problems.append("%s has the unknown step %s" % [where, step["do"]])
		if step["do"] == "summon" and Cfg.summon(step["unit"]).is_empty():
			problems.append("%s summons the unknown %s" % [where, step["unit"]])
		_check_effects(step.get("hit", []) + step.get("ally", []), where, problems)
		_check_steps(step.get("end", []), where, problems)


func _check_effects(effects: Array, where: String, problems: Array) -> void:
	for eff in effects:
		if not eff["do"] in EFFECTS:
			problems.append("%s has the unknown effect %s" % [where, eff["do"]])


# Two heroes facing each other on open ground, with nothing else about.
func _duel(gap: float) -> Array:
	var sim := Sim.new(5)
	for id in sim.ents.keys():
		if not sim.ents[id].kind in [Sim.Kind.HERO, Sim.Kind.KEEP]:
			sim.ents.erase(id)
	sim._ai = [null, null]
	sim.next_wave = INF
	var a: Sim.Ent = null
	var b: Sim.Ent = null
	for e: Sim.Ent in sim.ents.values():
		if e.kind != Sim.Kind.HERO:
			continue
		if e.slot == 0:
			a = e
		elif e.slot == 1:
			b = e
		else:
			e.alive = false
			e.respawn = INF
	a.peer = 1
	b.peer = 2
	a.pos = Vector2(51, 53)
	b.pos = a.pos + Vector2(gap, 0)
	a.facing = 0.0
	for e: Sim.Ent in [a, b]:
		e.max_hp = 5000.0
		e.hp = 5000.0
	return [sim, a, b]


func _run_steps(sim: Sim, a: Sim.Ent, b: Sim.Ent, steps: Array) -> void:
	Abilities.run(sim, steps, {"src": a.id, "team": a.team, "code": 0, "rank": 1, "from": a.pos, "at": b.pos,
		"dir": (b.pos - a.pos).normalized(), "target": b.id})


func _wait(sim: Sim, seconds: float) -> void:
	for i in roundi(seconds * Cfg.TICK_RATE):
		sim.step()


func _effects() -> void:
	print("== effects")
	var d := _duel(4.0)
	var hit := [{"do": "damage", "amt": 100.0, "kind": "true"}]
	_run_steps(d[0], d[1], d[2], [{"do": "area", "shape": "cone", "length": 5.0, "angle": 40.0, "hit": hit}])
	check(is_equal_approx(d[2].hp, 4900.0), "a cone hits what stands in front")
	_run_steps(d[0], d[1], d[2], [{"do": "area", "shape": "circle", "radius": 2.0, "hit": hit}])
	check(is_equal_approx(d[2].hp, 4900.0), "a small circle misses what stands outside")
	_run_steps(d[0], d[1], d[2], [{"do": "area", "shape": "line", "length": 6.0, "width": 1.0, "after": 0.5, "hit": hit}])
	_wait(d[0], 0.4)
	var before: float = d[2].hp
	_wait(d[0], 0.2)
	check(before >= 4900.0 and d[2].hp <= 4801.0, "a delayed line lands on time")

	d = _duel(5.0)
	d[1].order = "idle"
	_run_steps(d[0], d[1], d[2], [{"do": "shot", "speed": 20.0, "range": 8.0, "hit": [{"do": "stun", "time": 1.0}] + hit}])
	_wait(d[0], 0.4)
	check(d[2].stun > 0.0 and d[2].hp <= 4901.0, "a shot flies, hits and stuns")
	d = _duel(5.0)
	_run_steps(d[0], d[1], d[2], [{"do": "target", "hit": [{"do": "root", "time": 1.0}]}])
	d[0].apply_command(2, {"t": "move", "x": d[2].pos.x + 5.0, "y": d[2].pos.y})
	var held: Vector2 = d[2].pos
	_wait(d[0], 0.8)
	check(d[2].pos.distance_to(held) < 0.05, "a rooted hero cannot walk")
	_wait(d[0], 1.0)
	check(d[2].pos.distance_to(held) > 1.0, "and can once it wears off")

	d = _duel(3.0)
	_run_steps(d[0], d[1], d[2], [{"do": "target", "hit": [{"do": "shield", "amt": 60.0, "time": 2.0}] + hit}])
	check(is_equal_approx(d[2].hp, 4960.0) and d[2].shield == 0.0, "a shield takes the damage first")
	_run_steps(d[0], d[1], d[2], [{"do": "target", "hit": [{"do": "status", "id": "mark", "time": 5.0, "max": 3}]}])
	_run_steps(d[0], d[1], d[2], [{"do": "target", "hit": [{"do": "status", "id": "mark", "time": 5.0, "max": 3},
		{"do": "damage", "kind": "true", "per": ["mark", 50.0]}, {"do": "eat", "id": "mark"}]}])
	check(is_equal_approx(d[2].hp, 4860.0) and Abilities.stacks(d[2], "mark") == 0, "marks build up and go off")
	_run_steps(d[0], d[1], d[2], [{"do": "target", "hit": [{"do": "slow", "pct": 0.4, "time": 2.0}]}])
	check(is_equal_approx(d[2].pace, 0.6), "a slow slows")
	_run_steps(d[0], d[2], d[1], [{"do": "self", "hit": [{"do": "cleanse"}]}])
	check(is_equal_approx(d[2].pace, 1.0), "a cleanse takes it off")
	_run_steps(d[0], d[1], d[2], [{"do": "self", "hit": [{"do": "status", "id": "veil", "time": 5.0, "hidden": true}]}])
	check(d[0].sees(d[2], d[1]) == false, "a hidden hero cannot be seen from three metres")
	d[1].pos = d[2].pos - Vector2(1.5, 0)
	check(d[0].sees(d[2], d[1]), "but can from close by")

	d = _duel(4.0)
	var from: Vector2 = d[1].pos
	_run_steps(d[0], d[1], d[2], [{"do": "dash", "dist": 3.0, "speed": 15.0}, {"do": "blink", "to": "origin", "after": 1.0}])
	_wait(d[0], 0.3)
	check(d[1].pos.distance_to(from) > 2.7, "a dash covers its distance (%.1f)" % d[1].pos.distance_to(from))
	d[1].order = "idle"
	d[2].pos += Vector2(9, 0)
	_wait(d[0], 0.8)
	check(d[1].pos.distance_to(from) < 1.0, "and a delayed blink brings the hero back")

	d = _duel(1.5)
	d[0].damage(d[2], 100000.0, d[1].id, "true", Sim.Hit.SPELL)
	check(not d[2].alive and d[1].kills == 1 and d[1].gold > 0.0, "a kill is credited and paid")

	d = _duel(5.0)
	_run_steps(d[0], d[1], d[2], [{"do": "zone", "at": "point", "radius": 2.0, "time": 2.0, "every": 0.5, "hit": hit}])
	d[1].stun = 5.0
	d[2].stun = 5.0
	_wait(d[0], 2.5)
	check(absf(5000.0 - d[2].hp - 400.0) < 15.0 and d[0].zones.is_empty(), "a zone ticks four times and goes (%.0f)" % (5000.0 - d[2].hp))


func _elbow_room() -> void:
	print("== heroes keep apart")
	var sim := Sim.new(7)
	var two: Array = sim.ents.values().filter(func(e: Sim.Ent) -> bool: return e.kind == Sim.Kind.HERO and e.team == 0).slice(0, 2)
	two[0].pos = Cfg.BASE_POS[0] + Vector2(5, -5)
	two[1].pos = two[0].pos + Vector2(0.1, 0)
	for i in 20:
		sim._separate()
	check(two[0].pos.distance_to(two[1].pos) > Sim.HERO_ROOM * 0.9, "two heroes on one spot step apart (%.2f m)" % two[0].pos.distance_to(two[1].pos))
	check(Sim.HERO_ROOM < Cfg.HERO_CLASSES["melee"]["range"] + Cfg.HERO_CLASSES["melee"]["radius"] * 2.0, "a sword still reaches across the gap")


func _hero_growth() -> void:
	print("== learning and casting")
	var d := _duel(2.0)
	var sim: Sim = d[0]
	var a: Sim.Ent = d[1]
	sim.apply_command(1, {"t": "cast", "k": 0, "x": 53.0, "y": 53.0, "target": d[2].id})
	check(a.casting.is_empty() and a.cds[0] == 0.0, "an ability must be learned first")
	sim.apply_command(1, {"t": "learn", "k": 3})
	check(a.ranks[3] == 0, "the ultimate waits for level six")
	sim.apply_command(1, {"t": "learn", "k": 0})
	check(a.ranks == [1, 0, 0, 0] and a.points == 0, "a skill point buys a rank")
	var mana := a.mana
	sim.apply_command(1, {"t": "cast", "k": 0, "x": 53.0, "y": 53.0, "target": d[2].id})
	check(a.cds[0] > 0.0 and a.mana < mana, "casting costs mana and starts the cooldown")
	sim._give_xp(a, 100000.0)
	for i in 20:
		for k in 4:
			sim.learn(a, k)
	check(a.level == Cfg.MAX_LEVEL and a.ranks == [5, 5, 5, 3] and a.points == 0, "a full hero knows everything (%s)" % str(a.ranks))
	var used := 0
	for faction in Cfg.FACTION_KEYS:
		for cls in Cfg.CLASS_KEYS:
			for k in 4:
				used += int(_try_ability(faction, cls, k))
	check(used == 60, "all sixty hero abilities can be cast and do something (%d)" % used)


# Casts one ability at an enemy hero close by and reports whether anything came of it.
func _try_ability(faction: String, cls: String, k: int) -> bool:
	var other: String = Cfg.FACTION_KEYS.filter(func(f: String) -> bool: return f != faction)[0]
	var sim := Sim.new(5, [{"slot": 0, "cls": cls, "peer": 1}, {"slot": 1, "cls": "tank", "peer": 2}], [faction, other])
	var a := sim.hero_for_peer(1)
	var b := sim.hero_for_peer(2)
	a.pos = Vector2(51, 53)
	b.pos = Vector2(53, 53)
	a.ranks = [3, 3, 3, 2]
	a.hp = a.max_hp * 0.5
	a.mana = 1000.0
	sim.events = []
	if not Abilities.cast(sim, a, k, b.pos, b.id):
		print("        %s %s %d would not cast" % [faction, cls, k])
		return false
	for i in 40:
		sim.step()
	for ev in sim.events:
		if ev[0] in ["area", "dash", "blink", "status", "shield", "healed", "summon", "burst"] or (ev[0] == "hit" and ev[3] == a.id):
			return true
	print("        %s %s %d did nothing" % [faction, cls, k])
	return false


func _items() -> void:
	print("== items")
	var d := _duel(20.0)
	var sim: Sim = d[0]
	var a: Sim.Ent = d[1]
	a.gold = 3000.0
	sim.apply_command(1, {"t": "buy", "item": "boots"})
	check(a.items.is_empty(), "the shop is only open at home")
	a.pos = a.spawn
	sim.apply_command(1, {"t": "buy", "item": "boots"})
	check(a.items == ["boots"] and a.gold == 2600.0 and a.pace > 1.1, "boots cost gold and speed the hero up")
	var dmg := a.dmg
	sim.apply_command(1, {"t": "buy", "item": "whetstone"})
	sim.apply_command(1, {"t": "buy", "item": "greatblade"})
	check(a.items == ["boots", "greatblade"] and is_equal_approx(a.gold, 2600.0 - 1500.0) and is_equal_approx(a.dmg, dmg + 42.0),
		"an item is built out of its parts (%s, %.0f gold left)" % [str(a.items), a.gold])
	sim.apply_command(1, {"t": "sell", "i": 1})
	check(a.items == ["boots", ""] and is_equal_approx(a.dmg, dmg), "a sold item takes its stats along")
	a.hp = 100.0
	a.max_hp = 700.0
	sim.apply_command(1, {"t": "buy", "item": "draught"})
	a.pos = Vector2(51, 53)
	sim.apply_command(1, {"t": "use", "i": 1})
	_wait(sim, 4.0)
	check(a.hp > 160.0 and a.items[1] == "", "a draught heals and is used up (%.0f)" % a.hp)
	sim.apply_command(1, {"t": "recall"})
	_wait(sim, Cfg.RECALL_TIME + 0.1)
	check(a.pos.distance_to(a.spawn) < 0.5, "recalling takes the hero home")


func _factions() -> void:
	print("== factions")
	var sim := Sim.new(3, [], ["covenant", "bastion"])
	var heroes := sim.ents.values().filter(func(e: Sim.Ent) -> bool: return e.kind == Sim.Kind.HERO)
	check(heroes.all(func(e: Sim.Ent) -> bool: return e.faction == ["covenant", "bastion"][e.team]), "each team plays its own faction")
	var twin: Sim = Sim.restore(sim.save())
	check(twin.factions == ["covenant", "bastion"], "a save keeps the factions")
	check(Rules.factions_for([{"team": 0, "faction": "covenant"}, {"team": 1, "faction": "horde"}]) == ["covenant", "horde"], "matchmaking gives teams the factions they asked for")
	var clash := Rules.factions_for([{"team": 0, "faction": "horde"}, {"team": 1, "faction": "horde"}])
	check(clash[0] != clash[1] and "horde" in clash, "two teams never play the same faction")


func _saves() -> void:
	print("== saves")
	var sim := Sim.new(77, [{"slot": 0, "team": 0, "cls": "mage", "name": "Tester", "peer": 1}], ["horde", "covenant"])
	for i in Cfg.TICK_RATE * 300:
		sim.step()
	var t := Time.get_ticks_usec()
	var bytes := sim.save()
	var took := (Time.get_ticks_usec() - t) / 1000.0
	var twin: Sim = Sim.restore(bytes)
	check(took < 25.0, "a save takes %.1f ms, %d KB, %d KB packed" % [took, bytes.size() / 1024, bytes.compress(FileAccess.COMPRESSION_ZSTD).size() / 1024])
	sim.snapshot()
	for i in Cfg.TICK_RATE * 60:
		sim.step()
		twin.step()
	check(var_to_bytes(sim.snapshot()) == var_to_bytes(twin.snapshot()), "a match restored from its save plays out exactly the same")


func _bots() -> void:
	print("== bots")
	var numbers := Sim.BotNumbers.standard()
	check(Sim.BotNumbers.TRAINED.keys().all(func(key: String) -> bool: return Sim.BotNumbers.ALL.has(key)) and numbers.keys().all(func(key: String) -> bool:
		return numbers[key] >= Sim.BotNumbers.ALL[key][1] and numbers[key] <= Sim.BotNumbers.ALL[key][2]), "bots play by numbers within their bounds")
	var duel := _duel(9.0)
	var sim: Sim = duel[0]
	var a: Sim.Ent = duel[1]
	var b: Sim.Ent = duel[2]
	a.peer = 0
	Sim.Abilities.run(sim, [{"do": "area", "at": "point", "radius": 1.5, "after": 1.2, "hit": [{"do": "damage", "amt": 900.0}]}],
		{"src": b.id, "team": b.team, "code": 0, "rank": 1, "from": b.pos, "at": a.pos, "dir": Vector2.LEFT, "target": -1})
	_wait(sim, 1.4)
	check(a.hp == a.max_hp, "a bot walks out from under a blow it can see coming")
	var levy := sim._add(Sim.Kind.LEVY, b.team, a.pos.lerp(b.pos, 0.5))
	check(Sim.HeroAI._in_the_way(sim, a, b.pos, 0.6), "a bot sees that a soldier stands in the way of its shot")
	levy.pos += Vector2(0, 3)
	check(not Sim.HeroAI._in_the_way(sim, a, b.pos, 0.6), "a bot sees that the way is clear")


# With the same workers, both sides have to earn the same.
func _mines() -> void:
	var earned := [0.0, 0.0]
	for number in range(1, 5):
		var sim := Sim.new(number, [], ["bastion", "bastion"])
		for id in sim.ents.keys():
			if sim.ents[id].kind in [Sim.Kind.HERO, Sim.Kind.LEVY]:
				sim.ents.erase(id)
		sim._ai = [null, null]
		sim.next_wave = INF
		for e: Sim.Ent in sim.ents.values():
			if e.kind == Sim.Kind.WORKER:
				sim._set_task(e, "mine", sim.mine_of(e.team).id)
		_wait(sim, 120.0)
		for team in 2:
			earned[team] += sim.gold_mined[team]
	check(earned[1] > 0.0 and absf(earned[0] / earned[1] - 1.0) < 0.1, "both mines pay alike %s" % [earned])
