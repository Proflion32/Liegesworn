extends SceneTree

const Sim = preload("res://scripts/sim.gd")
const Cfg = preload("res://scripts/config.gd")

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
	check(sim.map.towers.size() == 12, "12 lane towers (%d)" % sim.map.towers.size())
	var p := sim.map.find_path(Cfg.BASE_POS[0], Cfg.BASE_POS[1])
	check(p.size() > 0, "base-to-base path exists (%d waypoints)" % p.size())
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

	print("== full bot match (8 simulated minutes)")
	var t0 := Time.get_ticks_msec()
	var max_levies := 0
	var tower_hits := false
	var deaths := 0
	var casts := 0
	var stuck_check := {}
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
		if i == Cfg.TICK_RATE * 120:
			for e in sim.ents.values():
				if e.kind == Sim.Kind.HERO and e.peer == 0:
					stuck_check[e.id] = e.pos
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
			total_gold += e.gold
	check(max_lvl >= 3, "heroes levelled up (max level %d)" % max_lvl)
	check(total_gold > 2000.0, "heroes earned gold (%.0f total)" % total_gold)
	var moved := 0
	for id in stuck_check:
		var e: Sim.Ent = sim.ents[id]
		if e.pos.distance_to(stuck_check[id]) > 2.0 or not e.alive:
			moved += 1
	check(moved >= stuck_check.size() - 2, "bot heroes keep moving after minute 2 (%d/%d)" % [moved, stuck_check.size()])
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
	check(b.queue.size() == Cfg.QUEUE_MAX, "queue caps at %d" % Cfg.QUEUE_MAX)
	for i in int(120 * Cfg.TICK_RATE):
		cs.step()
	check(cs.supply_used(0) <= cs.supply_cap(0), "supply cap respected (%d/%d)" % [cs.supply_used(0), cs.supply_cap(0)])
	var red_built := 0
	for e in cs.ents.values():
		if e.kind == Sim.Kind.STRUCT and e.team == 1 and e.progress >= 1.0:
			red_built += 1
	check(red_built >= 2, "AI commander builds up its base (%d buildings)" % red_built)
	var csnap := cs.snapshot()
	check(csnap["ents"].size() % Sim.ENT_STRIDE == 0 and csnap["cmd"].size() == 2, "commander snapshot layout")

	print("")
	if failures == 0:
		print("ALL TESTS PASSED")
		quit(0)
	else:
		print("%d TEST(S) FAILED" % failures)
		quit(1)
