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
	check(moved >= stuck_check.size() - 1, "bot heroes keep moving after minute 2 (%d/%d)" % [moved, stuck_check.size()])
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

	print("")
	if failures == 0:
		print("ALL TESTS PASSED")
		quit(0)
	else:
		print("%d TEST(S) FAILED" % failures)
		quit(1)
