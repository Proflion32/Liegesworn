extends RefCounted

const Cfg = preload("res://scripts/config.gd")
const Sense = preload("res://scripts/bot_sense.gd")

const DEFEND_RADIUS := 26.0
const MOST_BARRACKS := 4
const SHRINE_AT := 6.0
const BATTLE := 10.0
const CAMP_REACH := 45.0
# How much further than the straight way the detour past a building has to be for it to be out of the workers' way.
const MINE_ROOM := 6.0

var sim
var team := 0


func _init(owner, t: int) -> void:
	sim = owner
	team = t


func think() -> void:
	var keep = sim._keep(team)
	if keep == null or not keep.alive:
		return
	var n: Dictionary = sim.bots[team]
	var workers := _units(sim.Kind.WORKER)
	var soldiers := _units(sim.Kind.SOLDIER)
	for w in workers:
		if w.task == "" and w.order == "idle":
			sim._set_task(w, "mine", sim.mine_of(team).id)
	if workers.size() + keep.queue.size() < roundi(n["workers"]) and keep.queue.size() < 2:
		_train(keep, "worker")
	var barracks: Array = sim.structs(team, "barracks", true)
	_raise_base(workers, barracks, sim.time / 60.0, n)
	for b in barracks:
		if b.queue.size() < 2:
			_train(b, _next_role(soldiers, n))
	for b in sim.structs(team, "workshop", true):
		if b.research == "":
			var weapons_first: bool = sim.upgrades[team]["weapons"] <= sim.upgrades[team]["armor"]
			sim._commander_command(team, {"t": "research", "b": b.id, "k": "weapons" if weapons_first else "armor"})
	if not soldiers.is_empty():
		_command_army(soldiers, keep, n)


# Puts up what is missing: room for the troops on order first, then more barracks whenever those there are cannot spend the gold.
func _raise_base(workers: Array, barracks: Array, minutes: float, n: Dictionary) -> void:
	var cap: int = sim.supply_cap(team)
	var posts: Array = sim.structs(team, "supply")
	if sim.supply_reserved(team) + 4 + 3 * barracks.size() >= cap and cap < Cfg.MAX_SUPPLY and posts.all(func(p) -> bool: return p.progress >= 1.0):
		_build("supply", workers)
	elif sim.structs(team, "barracks").is_empty():
		_build("barracks", workers)
	elif not barracks.is_empty() and minutes > n["study_at"] and sim.structs(team, "workshop").is_empty():
		_build("workshop", workers)
	elif sim.structs(team, "barracks").size() == barracks.size() and barracks.size() < MOST_BARRACKS and barracks.all(func(b) -> bool: return b.queue.size() >= 2):
		_build("barracks", workers)
	elif minutes > SHRINE_AT and sim.structs(team, "tower").size() < roundi(n["walls"]):
		_build("tower", workers)
	elif minutes > SHRINE_AT and sim.structs(team, "shrine").is_empty():
		_build("shrine", workers)


func _units(kind: int) -> Array:
	var out := []
	for e in sim.ents.values():
		if e.alive and e.team == team and e.kind == kind:
			out.append(e)
	return out


func _train(b, key: String) -> void:
	sim._commander_command(team, {"t": "train", "b": b.id, "u": key})


func _next_role(soldiers: Array, n: Dictionary) -> String:
	var counts := {}
	for s in soldiers:
		counts[s.sub] = counts.get(s.sub, 0) + 1
	var total := maxf(1.0, float(soldiers.size()))
	var mix := 0.01
	for role in Cfg.ROLE_KEYS:
		mix += n["mix_" + role]
	var best := "melee"
	var best_gap := -INF
	for role in Cfg.ROLE_KEYS:
		var gap: float = n["mix_" + role] / mix - counts.get(role, 0) / total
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
	var mine := Cfg.mine_pos(team)
	var toward := (Vector2(sim.map.w / 2.0, sim.map.h / 2.0) - base).normalized()
	var blockers: Array = sim.obstacles()
	var start := 6.0 if key != "tower" else 11.0
	for ring in range(0, 12):
		var r := start + ring * 1.5
		for step in 16:
			var a := (step * 0.5 + 0.25) * (1.0 if step % 2 == 0 else -1.0) * PI / 8.0
			var p := base + toward.rotated(a) * r
			if p.distance_to(base) + p.distance_to(mine) > Cfg.MINE_OFFSET + MINE_ROOM and sim.can_place(sim.map, team, key, p, blockers):
				return p
	return Vector2.INF


# Keeps the soldiers together: home while the keep is threatened or a battle goes badly, out with the team once there are
# enough of them, and after creatures until then.
func _command_army(soldiers: Array, keep, n: Dictionary) -> void:
	var threat = sim.nearest(keep.pos, DEFEND_RADIUS, [sim.Kind.HERO, sim.Kind.LEVY, sim.Kind.SOLDIER], 1 - team)
	if threat != null:
		_send(soldiers, "amove", threat.pos)
		return
	var middle: Vector2 = soldiers.reduce(func(sum: Vector2, s) -> Vector2: return sum + s.pos, Vector2.ZERO) / soldiers.size()
	var heart = soldiers.reduce(func(best, s): return s if s.pos.distance_to(middle) < best.pos.distance_to(middle) else best)
	var fighting: bool = sim.nearest_enemy(heart, BATTLE, true) != null
	if fighting and Sense.balance(sim, heart, BATTLE) < n["stand"]:
		_send(soldiers, "move", keep.pos.lerp(heart.pos, 0.2))
		return
	var out: bool = heart.pos.distance_to(keep.pos) > DEFEND_RADIUS
	if soldiers.size() >= n["march"] * (0.5 if out else 1.0):
		_send(soldiers, "amove", sim.HeroAI.gathered_front(sim, team))
		return
	var creep = sim.nearest(keep.pos, CAMP_REACH, [sim.Kind.CREEP], Cfg.CREEP_TEAM)
	if soldiers.size() >= 3 and creep != null and creep.pos.distance_to(keep.pos) < creep.pos.distance_to(sim._keep(1 - team).pos):
		sim._order_units(team, soldiers.filter(func(s) -> bool: return s.order == "idle"), "attack", creep.pos, creep.id)
	elif out:
		_send(soldiers, "move", keep.pos.lerp(heart.pos, 0.2))


# Only those not already on their way are told, so that nobody stops in the middle of a blow.
func _send(soldiers: Array, order: String, to: Vector2) -> void:
	var idle := soldiers.filter(func(s) -> bool: return s.pos.distance_to(to) > 5.0 and (s.order != order or s.order_pos.distance_to(to) > 6.0))
	if not idle.is_empty():
		sim._order_units(team, idle, order, to, -1)
