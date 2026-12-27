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

	_saves()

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
	var prey: Sim.Ent = fresh.nearest_creep(camp0, 4.0)
	fresh.gold[0] = 0.0
	fresh._order_units(0, [hunter], "attack", prey.pos, prey.id)
	for i in int(40 * Cfg.TICK_RATE):
		fresh.step()
	check(not prey.alive, "a soldier can kill a creep")
	check(fresh.gold[0] >= prey.bounty, "creep bounty goes to the commander (%d)" % fresh.gold[0])
	var runner: Sim.Ent = fresh._spawn_soldier(0, "melee", Cfg.BASE_POS[0])
	var first: Vector2 = Cfg.BASE_POS[0] + Vector2(4, 0)
	var second: Vector2 = Cfg.BASE_POS[0] + Vector2(4, -4)
	fresh._order_units(0, [runner], "move", first, -1)
	fresh._order_units(0, [runner], "move", second, -1, true)
	var touched_first := false
	for i in int(10 * Cfg.TICK_RATE):
		fresh.step()
		touched_first = touched_first or runner.pos.distance_to(first) < 0.8
	check(touched_first and runner.pos.distance_to(second) < 0.8, "shift-queued orders run in turn")
	var csnap := cs.snapshot()
	check(csnap["ents"].size() % Sim.ENT_STRIDE == 0 and csnap["cmd"].size() == 2, "commander snapshot layout")

	print("")
	if failures == 0:
		print("ALL TESTS PASSED")
		quit(0)
	else:
		print("%d TEST(S) FAILED" % failures)
		quit(1)


func _saves() -> void:
	print("== saves")
	var sim := Sim.new(77, [{"slot": 0, "team": 0, "cls": "mage", "name": "Tester", "peer": 1}])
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
