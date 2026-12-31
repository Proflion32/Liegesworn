extends RefCounted

# What a bot hero makes of the units around it: what an ability would do, what is about to hit a spot, and which side
# of a fight is the stronger.

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Abilities = preload("res://scripts/abilities.gd")

const HOLDS := ["stun", "root", "taunt", "silence", "knock", "pull"]
const TOWER_HP := 900.0
const STEPS_ASIDE := [1.0, 2.0, 3.2]
const WAYS := 12
const MARGIN := 0.35

static var _hits := {}


# --- what abilities do ---

# Every hit an ability deals, at a rank: when it lands, where ("self", "point", "ahead" or "target"), its size and effects.
static func hits_of(ab: Dictionary, code: int, rank: int) -> Array:
	var key := code * 10 + rank
	if not _hits.has(key):
		var found := []
		_gather(ab["steps"], rank, Abilities.val(ab.get("cast", 0.25), rank), "self", found)
		_hits[key] = found
	return _hits[key]


static func _gather(steps: Array, rank: int, wait: float, where: String, out: Array) -> void:
	for step in steps:
		var when := wait + Abilities.val(step.get("after", 0.0), rank)
		match step["do"]:
			"target":
				_add(out, step, rank, when, "target", 0.0, 1.0)
			"area":
				var ahead: bool = step.get("shape", "circle") != "circle"
				_add(out, step, rank, when, "ahead" if ahead else _place(step, where), 0.0, 1.0)
			"zone":
				var beats := Abilities.val(step["time"], rank) / float(step.get("every", 0.5))
				_add(out, step, rank, when, _place(step, where), 0.0, beats * 0.5)
			"shot":
				_add(out, step, rank, when, "target" if step.get("homing", false) else "ahead", step.get("speed", 16.0), 1.0)
				_gather(step.get("end", []), rank, when, "struck", out)
			"dash", "blink":
				var to: String = step.get("to", "point")
				if step.has("hit"):
					_add(out, step, rank, when, "ahead", step.get("speed", 14.0), 1.0)
				if to == "point":
					where = "point"
				elif to in ["target", "behind"]:
					where = "target"
				_gather(step.get("end", []), rank, when + 0.2, where, out)


static func _place(step: Dictionary, where: String) -> String:
	if where == "struck":
		return "struck"
	return where if step.get("at", "self") == "self" else step["at"]


static func _add(out: Array, step: Dictionary, rank: int, when: float, where: String, speed: float, share: float) -> void:
	if not step.has("hit") or step.get("who", "enemy") != "enemy":
		return
	var hit := {"when": when, "where": where, "speed": speed, "share": share, "effects": step["hit"], "rank": rank, "shape": "circle",
		"size": Vector2.ZERO, "stops": speed > 0.0 and not step.get("pierce", false) and step["do"] == "shot"}
	if step["do"] in ["shot", "dash"]:
		hit["shape"] = "line"
		hit["size"] = Vector2(Abilities.val(step.get("range", step.get("dist", 6.0)), rank), Abilities.val(step.get("width", 0.5), rank))
	elif step["do"] in ["area", "zone"]:
		hit["shape"] = step.get("shape", "circle")
		hit["size"] = Abilities.size_of(step, rank)
	out.append(hit)


# The share of a target's health a hit takes, after its armour, and for how long it holds the target.
static func toll(src: Sim.Ent, t: Sim.Ent, hit: Dictionary) -> Vector2:
	var hurt := 0.0
	var held := 0.0
	for eff in hit["effects"]:
		if (eff.has("if") and Abilities.stacks(t, eff["if"]) == 0) or (eff.has("self_if") and Abilities.stacks(src, eff["self_if"]) == 0):
			continue
		if eff["do"] == "damage":
			hurt += Abilities.amount(eff, src, t, hit["rank"]) * _let_through(t, eff.get("kind", "magic"))
		elif eff["do"] in HOLDS and not t.flags & (Sim.Flag.IMMUNE | Sim.Flag.STEADY):
			held = maxf(held, Abilities.val(eff.get("time", 0.4), hit["rank"]))
	return Vector2(hurt * hit["share"], held)


static func _let_through(t: Sim.Ent, kind: String) -> float:
	match kind:
		"magic":
			return 1.0 - Cfg.armor_reduction(t.resist + t.mods.get("resist", 0.0))
		"physical":
			return 1.0 - Cfg.armor_reduction(t.armor + t.mods.get("armor", 0.0))
	return 1.0


# Where a unit will be in a while if it keeps walking as it is.
static func soon(t: Sim.Ent, after: float) -> Vector2:
	if t.path.is_empty() or t.swing > 0.0 or not t.casting.is_empty() or _held(t) > 0.0 or t.order == "idle":
		return t.pos
	return t.pos + Vector2.from_angle(t.facing) * t.speed * t.pace * after


# Whether a unit is walking away from another at least as fast as that one can follow.
static func leaving(e: Sim.Ent, t: Sim.Ent) -> bool:
	return soon(t, 1.0).distance_to(e.pos) > t.pos.distance_to(e.pos) + e.speed * e.pace * 0.8


static func _held(t: Sim.Ent) -> float:
	var out := t.stun
	for s in t.status:
		if s["id"] == "root":
			out = maxf(out, s["left"])
	return out


static func covers(hit: Dictionary, from: Vector2, at: Vector2, target: Sim.Ent, spot: Vector2, radius: float) -> bool:
	match hit["where"]:
		"self":
			return from.distance_to(spot) < hit["size"].x + radius
		"ahead":
			return _in_shape(hit["shape"], hit["size"], from, at - from, spot, radius)
		"target", "struck":
			return target != null and target.pos.distance_to(spot) <= hit["size"].x + radius
	return at.distance_to(spot) < hit["size"].x + radius


static func _in_shape(shape: String, size: Vector2, from: Vector2, dir: Vector2, spot: Vector2, radius: float) -> bool:
	var d := spot - from
	if shape == "circle":
		return d.length() < size.x + radius
	dir = dir.normalized()
	if shape == "line":
		var along := d.dot(dir)
		return along > -radius and along < size.x + radius and absf(d.cross(dir)) < size.y * 0.5 + radius
	return d.length() < size.x + radius and absf(dir.angle_to(d)) < deg_to_rad(size.y) * 0.5 + radius / maxf(d.length(), 0.5)


# --- which side is stronger ---

# How the units of a hero's side around it compare with the other side's: 1 is even, 2 twice as strong.
static func balance(sim: Sim, e: Sim.Ent, within: float) -> float:
	var hp := [1.0, 1.0]
	var hits := [1.0, 1.0]
	var sides := [sim.rivals(1 - e.team), sim.rivals(e.team)]
	for side in 2:
		for o: Sim.Ent in sides[side]:
			if not o.alive or o.pos.distance_to(e.pos) > within or o.kind in [Sim.Kind.WORKER, Sim.Kind.KEEP]:
				continue
			if o.kind == Sim.Kind.TOWER or o.kind == Sim.Kind.STRUCT:
				if side == 1 and o.atk_range > 2.0 and o.pos.distance_to(e.pos) < o.atk_range + 1.0:
					hits[side] += o.dmg / o.atk_cd
					hp[side] += TOWER_HP
				continue
			hp[side] += (o.hp + o.shield) * (1.0 + 0.04 * o.armor)
			hits[side] += (o.dmg + o.mods.get("dmg", 0.0)) / o.atk_cd
			if o.kind == Sim.Kind.HERO:
				hits[side] += 12.0 * o.level + (25.0 * o.level if o.ranks[3] > 0 and o.cds[3] <= 0.0 else 0.0)
	return sqrt(hp[0] * hits[0] / (hp[1] * hits[1]))


# --- what is about to land ---

# Everything of the enemy's in the air, on the ground or being cast that could reach a hero, once it has had time to see it.
static func dangers(sim: Sim, e: Sim.Ent, reaction: float) -> Array:
	var out := []
	for o in sim.heroes(1 - e.team):
		if o.casting.is_empty() or o.pos.distance_to(e.pos) > 15.0 or o.casting["of"] - o.casting["left"] < reaction or not sim.sees(e, o):
			continue
		var c := o.casting
		for hit in hits_of(Cfg.ability(c["code"]), c["code"], c["rank"]):
			if hit["where"] in ["self", "ahead", "point"]:
				var wait: float = maxf(0.0, hit["when"] - c["of"] + c["left"])
				_warn(out, e, o, hit, c["at"] if hit["where"] == "point" else o.pos, c["at"] - o.pos, wait)
	for p in sim.pending:
		var step: Dictionary = p["step"]
		if p["ctx"]["team"] != e.team and step["do"] == "area" and step.has("hit") and Abilities.val(step["after"], p["ctx"]["rank"]) - p["left"] >= reaction:
			_warn_step(sim, out, e, p["ctx"], step, p["ctx"].get("spot", p["ctx"]["at"]), p["left"])
	for z in sim.zones:
		if z["ctx"]["team"] != e.team and z["step"].has("hit"):
			_warn_step(sim, out, e, z["ctx"], z["step"], z["at"], 0.0)
	for p in sim.projectiles:
		if p["team"] != e.team and p.has("step") and p["target"] < 0 and p["pos"].distance_to(e.pos) < 12.0:
			var src: Sim.Ent = sim.ents.get(p["src"])
			var flown: float = Abilities.val(p["step"].get("range", 8.0), p["ctx"]["rank"]) - p["left"]
			if src != null and p["step"].has("hit") and flown / p["speed"] >= reaction:
				var found := []
				_add(found, p["step"], p["ctx"]["rank"], 0.0, "ahead", p["speed"], 1.0)
				found[0]["size"].x = maxf(0.5, p["left"])
				_warn(out, e, src, found[0], p["pos"], p["dir"], 0.0)
	return out


static func _warn_step(sim: Sim, out: Array, e: Sim.Ent, ctx: Dictionary, step: Dictionary, at: Vector2, wait: float) -> void:
	var src: Sim.Ent = sim.ents.get(ctx["src"])
	if src == null:
		return
	if step.get("follow", false):
		at = src.pos
	var found := []
	_gather([step], ctx["rank"], 0.0, "self", found)
	_warn(out, e, src, found[0], at, ctx["dir"], wait)


static func _warn(out: Array, e: Sim.Ent, src: Sim.Ent, hit: Dictionary, at: Vector2, dir: Vector2, wait: float) -> void:
	var t := toll(src, e, hit)
	var cost: float = t.x / maxf(e.hp, 1.0) + t.y * 0.15
	if cost > 0.0:
		out.append({"at": at, "dir": dir, "shape": hit["shape"], "size": hit["size"], "speed": hit["speed"], "wait": wait, "cost": cost})


# What standing at a spot from now on would cost, as a share of the hero's health.
static func cost_at(dangers: Array, spot: Vector2, radius: float) -> float:
	var sum := 0.0
	for d in dangers:
		if _in_shape(d["shape"], d["size"], d["at"], d["dir"], spot, radius):
			sum += d["cost"]
	return sum


# The nearest place to step to that costs less than staying, leaning towards `wish`; INF if there is none worth it.
static func way_out(sim: Sim, e: Sim.Ent, dangers: Array, wish: Vector2, least: float) -> Vector2:
	var radius := e.radius + MARGIN
	var staying := cost_at(dangers, e.pos, radius)
	if staying <= least:
		return Vector2.INF
	var best := Vector2.INF
	var best_cost := staying - least * 0.5
	for far in STEPS_ASIDE:
		for i in WAYS:
			var spot: Vector2 = e.pos + Vector2.from_angle(TAU * i / WAYS) * far
			if not sim.map.is_walkable(spot) or not sim.map.is_walkable(e.pos.lerp(spot, 0.5)):
				continue
			var cost: float = cost_at(dangers, spot, radius) + 0.02 * far + 0.004 * spot.distance_to(wish)
			if cost < best_cost:
				best_cost = cost
				best = spot
	return best
