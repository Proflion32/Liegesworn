extends RefCounted

const Cfg = preload("res://scripts/config.gd")

const ROLE_MIX := {"melee": 0.3, "ranged": 0.25, "tank": 0.15, "support": 0.1, "elite": 0.1, "siege": 0.1}
const ATTACK_ARMY := 8
const DEFEND_RADIUS := 26.0

var sim
var team := 0
var attack_lane := 1


func _init(owner, t: int) -> void:
	sim = owner
	team = t


func think() -> void:
	var keep = sim._keep(team)
	if keep == null or not keep.alive:
		return
	var workers := _units(sim.Kind.WORKER)
	var soldiers := _units(sim.Kind.SOLDIER)
	var minutes: float = sim.time / 60.0

	for w in workers:
		if w.task == "" and w.order == "idle":
			sim._set_task(w, "mine", sim.mine_of(team).id)

	if workers.size() < 8 and keep.queue.size() < 1:
		_train(keep, "worker")

	var cap: int = sim.supply_cap(team)
	var building_supply: bool = sim.structs(team, "supply").size() > sim.structs(team, "supply", true).size()
	if sim.supply_reserved(team) + 4 >= cap and cap < Cfg.MAX_SUPPLY and not building_supply:
		_build("supply", workers)
	elif sim.structs(team, "barracks").size() < (2 if minutes > 5.0 else 1):
		_build("barracks", workers)
	elif sim.structs(team, "barracks", true).size() > 0 and sim.structs(team, "workshop").is_empty():
		_build("workshop", workers)
	elif minutes > 4.0 and sim.structs(team, "tower").size() < 2:
		_build("tower", workers)
	elif minutes > 6.0 and sim.structs(team, "shrine").is_empty():
		_build("shrine", workers)

	for b in sim.structs(team, "barracks", true):
		if b.queue.size() < 2:
			_train(b, _next_role(soldiers))
	for b in sim.structs(team, "workshop", true):
		if b.research == "" and sim.gold[team] > 220.0:
			var key := "weapons" if sim.upgrades[team]["weapons"] <= sim.upgrades[team]["armor"] else "armor"
			sim._commander_command(team, {"t": "research", "b": b.id, "k": key})

	_command_army(soldiers, keep)


func _units(kind: int) -> Array:
	var out := []
	for e in sim.ents.values():
		if e.alive and e.team == team and e.kind == kind:
			out.append(e)
	return out


func _train(b, key: String) -> void:
	sim._commander_command(team, {"t": "train", "b": b.id, "u": key})


func _next_role(soldiers: Array) -> String:
	var counts := {}
	for s in soldiers:
		counts[s.sub] = counts.get(s.sub, 0) + 1
	var total := maxf(1.0, float(soldiers.size()))
	var best := "melee"
	var best_gap := -INF
	for role in ROLE_MIX:
		var gap: float = ROLE_MIX[role] - counts.get(role, 0) / total
		if gap > best_gap:
			best_gap = gap
			best = role
	return best


func _build(key: String, workers: Array) -> void:
	if workers.is_empty() or sim.gold[team] < Cfg.STRUCTURES[key]["cost"]:
		return
	var spot := _find_spot(key)
	if spot == Vector2.INF:
		return
	var builder = workers[0]
	for w in workers:
		if w.task != "build":
			builder = w
			break
	sim._commander_command(team, {"t": "build", "s": key, "x": spot.x, "y": spot.y, "ids": [builder.id]})


func _find_spot(key: String) -> Vector2:
	var base: Vector2 = Cfg.BASE_POS[team]
	var toward := (Vector2(sim.map.w / 2.0, sim.map.h / 2.0) - base).normalized()
	var blockers: Array = sim.obstacles()
	var start := 6.0 if key != "tower" else 11.0
	for ring in range(0, 12):
		var r := start + ring * 1.5
		for step in 16:
			var a := (step * 0.5 + 0.25) * (1.0 if step % 2 == 0 else -1.0) * PI / 8.0
			var p := base + toward.rotated(a) * r
			if sim.can_place(sim.map, team, key, p, blockers):
				return p
	return Vector2.INF


func _command_army(soldiers: Array, keep) -> void:
	var threat = null
	var threat_d := DEFEND_RADIUS
	for e in sim.ents.values():
		if e.alive and e.team == 1 - team and e.kind in [sim.Kind.HERO, sim.Kind.LEVY, sim.Kind.SOLDIER]:
			var d: float = e.pos.distance_to(keep.pos)
			if d < threat_d:
				threat_d = d
				threat = e
	var idle := soldiers.filter(func(s): return s.order == "idle")
	if threat != null:
		sim._order_units(team, soldiers, "amove", threat.pos, -1)
		return
	if idle.size() >= 3 and idle.size() < ATTACK_ARMY:
		var creep = sim.nearest_creep(keep.pos, 45.0)
		if creep != null and creep.pos.distance_to(keep.pos) < creep.pos.distance_to(sim._keep(1 - team).pos):
			sim._order_units(team, idle, "attack", creep.pos, creep.id)
			return
	if idle.size() >= ATTACK_ARMY:
		var lane: String = Cfg.LANES[attack_lane]
		attack_lane = (attack_lane + 1) % Cfg.LANES.size()
		if sim.time > sim.HeroAI.GROUP_AT:
			lane = sim.HeroAI.group_lane(sim)
		var wps: PackedVector2Array = sim.map.lane_waypoints_for(lane, team)
		sim._order_units(team, idle, "amove", wps[wps.size() - 1], -1)
