extends RefCounted

# Plays the abilities, passives and items described as data in scripts/kits and scripts/items.gd. An ability is a list
# of steps (areas, shots, dashes, zones, summons) and each step carries effects for the units it reaches. Everything
# that outlives the cast is kept in the simulation as plain data, so a save holds it.
#
# ctx is who cast what and where: src, team, code, rank, from, at, dir, target, and "proc" when a passive caused it.

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Items = preload("res://scripts/items.gd")

const STRUCTURE_SHARE := 0.4
const MAX_PERCENT_DAMAGE := 250.0
const SHOVE_SPEED := 14.0
const REVEAL_RANGE := 2.0
const MOVES := ["dash", "blink"]
const ENEMIES := [Sim.Kind.HERO, Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.SUMMON, Sim.Kind.CREEP, Sim.Kind.TOWER,
	Sim.Kind.STRUCT]
const FRIENDS := [Sim.Kind.HERO, Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.SUMMON]


# A number from the data at a rank: either fixed or [at rank 1, more for each rank after].
static func val(x: Variant, rank: int) -> float:
	return float(x[0]) + float(x[1]) * (rank - 1) if x is Array else float(x)


# --- casting ---

# The ability in a slot as [data, code, rank]: 0 to 3 are the hero's own, 10 and up the items carried.
static func slot_info(e: Sim.Ent, slot: int) -> Array:
	if slot >= 0 and slot < 4:
		return [Cfg.hero(e.faction, e.cls)["abilities"][slot], Cfg.ability_code(e.faction, e.cls, slot), e.ranks[slot]]
	var i := slot - 10
	if i >= 0 and i < e.items.size() and e.items[i] != "" and Items.ALL[e.items[i]].has("active"):
		return [Items.ALL[e.items[i]]["active"], Cfg.item_code(e.items[i]), 1]
	return []


static func ready(e: Sim.Ent, slot: int) -> bool:
	var info := slot_info(e, slot)
	if info.is_empty() or info[2] < 1 or not e.alive or e.stun > 0.0 or not e.casting.is_empty() or not e.motion.is_empty():
		return false
	var ab: Dictionary = info[0]
	if e.flags & (Sim.Flag.SILENCE | Sim.Flag.TAUNT) or e.mana < val(ab.get("mana", 0.0), info[2]):
		return false
	if e.flags & Sim.Flag.ROOT and ab["steps"].any(func(s: Dictionary) -> bool: return s["do"] in MOVES):
		return false
	return (e.cds[slot] if slot < 4 else e.item_cds[slot - 10]) <= 0.0


# Starts an ability if it can be used now. An aimed one whose target is out of range sends the hero walking there first.
static func cast(sim: Sim, e: Sim.Ent, slot: int, at: Vector2, target_id: int) -> bool:
	if not ready(e, slot):
		return false
	var info := slot_info(e, slot)
	var ab: Dictionary = info[0]
	var reach := val(ab.get("range", 0.0), info[2])
	var target: Sim.Ent = null
	match ab["aim"]:
		"enemy":
			target = sim.ents.get(target_id)
			if target == null or not target.alive or target.team == e.team or not target.kind in ENEMIES or not sim.sees(e, target):
				return false
			if e.pos.distance_to(target.pos) > reach + target.radius:
				e.order = "cast"
				e.wish = {"slot": slot, "target": target_id}
				return false
		"ally":
			target = sim.ents.get(target_id)
			if target == null or not target.alive or target.team != e.team or not target.kind in FRIENDS or e.pos.distance_to(target.pos) > reach:
				target = e
	if target != null:
		at = target.pos
	elif ab["aim"] == "none":
		at = e.pos + Vector2.from_angle(e.facing)
	var off := at - e.pos
	if ab["aim"] == "point" and off.length() > reach:
		at = e.pos + off.normalized() * reach
	if off.length() > 0.05:
		e.facing = off.angle()
	e.mana -= val(ab.get("mana", 0.0), info[2])
	var wait := val(ab["cd"], info[2]) * (1.0 - e.cdr)
	if slot < 4:
		e.cds[slot] = wait
	else:
		e.item_cds[slot - 10] = wait
	unhide(e)
	e.recall = 0.0
	e.swing = 0.0
	if e.order == "cast":
		e.order = "idle"
	var lead_in := val(ab.get("cast", 0.25), info[2])
	sim.events.append(["cast", e.id, info[1], at.x, at.y, lead_in])
	e.casting = {"code": info[1], "slot": slot, "left": lead_in, "of": lead_in, "rank": info[2], "at": at, "target": target.id if target != null else -1,
		"moving": ab.get("moving", false)}
	if lead_in <= 0.0:
		_finish_cast(sim, e)
	return true


# Winds up a cast. Returns true while the caster has to stand still for it.
static func wind_up(sim: Sim, e: Sim.Ent, dt: float) -> bool:
	e.casting["left"] -= dt
	if e.casting["left"] > 0.0001:
		return not e.casting["moving"]
	_finish_cast(sim, e)
	return true


static func _finish_cast(sim: Sim, e: Sim.Ent) -> void:
	var c := e.casting
	e.casting = {}
	var at: Vector2 = c["at"]
	var target: Sim.Ent = sim.ents.get(c["target"])
	if target != null and target.alive:
		at = target.pos
	var off := at - e.pos
	var dir := off.normalized() if off.length() > 0.05 else Vector2.from_angle(e.facing)
	var ab := Cfg.ability(c["code"])
	run(sim, ab["steps"], {"src": e.id, "team": e.team, "code": c["code"], "rank": c["rank"], "from": e.pos, "at": at, "dir": dir, "target": c["target"]})
	if c["slot"] >= 10 and Items.ALL[e.items[c["slot"] - 10]].has("uses"):
		e.items[c["slot"] - 10] = ""
	trigger(sim, e, "cast", target)


# --- steps ---

static func run(sim: Sim, steps: Array, ctx: Dictionary) -> void:
	for step in steps:
		var after := val(step.get("after", 0.0), ctx["rank"])
		if after <= 0.0:
			_step(sim, step, ctx)
			continue
		var later := ctx.duplicate()
		if step["do"] == "area" and not step.get("follow", false):
			later["spot"] = _spot(sim, step, ctx)
			_announce(sim, step, later, later["spot"], after)
		sim.pending.append({"left": after, "step": step, "ctx": later})


static func update(sim: Sim, dt: float) -> void:
	if not sim.pending.is_empty():
		var due := []
		var waiting := []
		for p in sim.pending:
			p["left"] -= dt
			(due if p["left"] <= 0.0001 else waiting).append(p)
		sim.pending = waiting
		for p in due:
			_step(sim, p["step"], p["ctx"])
	if not sim.zones.is_empty():
		for z in sim.zones:
			_zone(sim, z, dt)
		sim.zones = sim.zones.filter(func(z: Dictionary) -> bool: return z["left"] > 0.0001)


static func _spot(sim: Sim, step: Dictionary, ctx: Dictionary) -> Vector2:
	if ctx.has("spot"):
		return ctx["spot"]
	match step.get("at", "self"):
		"point":
			return ctx["at"]
		"target":
			var t: Sim.Ent = sim.ents.get(ctx["target"])
			return t.pos if t != null else ctx["at"]
	return sim.ents[ctx["src"]].pos if sim.ents.has(ctx["src"]) else ctx["from"]


static func _step(sim: Sim, step: Dictionary, ctx: Dictionary) -> void:
	var src: Sim.Ent = sim.ents.get(ctx["src"])
	if src == null:
		return
	var rank: int = ctx["rank"]
	match step["do"]:
		"self":
			if src.alive:
				_apply_all(sim, ctx, src, step["hit"])
		"target":
			var t: Sim.Ent = sim.ents.get(ctx["target"])
			if t != null and t.alive:
				_apply_all(sim, ctx, t, step["hit"])
		"area":
			var at := _spot(sim, step, ctx)
			_announce(sim, step, ctx, at, 0.0)
			for t in units_in(sim, step, at, ctx["dir"], ctx["team"], step.get("who", "enemy"), rank):
				_apply_all(sim, _around(ctx, at), t, step["hit"])
		"shot":
			var count := int(val(step.get("count", 1), rank))
			var spread := deg_to_rad(val(step.get("spread", 0.0), rank))
			var homing: bool = step.get("homing", false)
			for i in count:
				var dir: Vector2 = ctx["dir"].rotated(spread * (i / float(count - 1) - 0.5) if count > 1 else 0.0)
				sim.launch({"pos": src.pos, "dir": dir, "left": val(step.get("range", 8.0), rank), "speed": step.get("speed", 16.0),
					"target": ctx["target"] if homing else -1, "src": src.id, "team": ctx["team"], "kind": "ability", "code": ctx["code"],
					"step": step, "ctx": ctx, "done": []})
		"dash":
			if src.alive:
				_dash(sim, src, step, ctx)
		"blink":
			if src.alive:
				_blink(sim, src, step, ctx)
		"zone":
			sim.next_zone += 1
			sim.zones.append({"id": sim.next_zone, "step": step, "ctx": ctx, "at": _spot(sim, step, ctx), "left": val(step["time"], rank), "beat": Cfg.TICK_DT})
		"summon":
			var at := _spot(sim, step, ctx)
			var n := int(val(step.get("count", 1), rank))
			for i in n:
				var offset := Vector2.RIGHT.rotated(TAU * i / n) * (0.0 if n == 1 and step.get("at", "self") == "point" else 1.0)
				var made := sim.spawn_summon(src, step["unit"], landing(sim, src.pos, at + offset), val(step["time"], rank), rank)
				sim.events.append(["summon", made.id, ctx["code"]])


static func _around(ctx: Dictionary, at: Vector2) -> Dictionary:
	var out := ctx.duplicate()
	out["from"] = at
	return out


static func _announce(sim: Sim, step: Dictionary, ctx: Dictionary, at: Vector2, delay: float) -> void:
	var s := size_of(step, ctx["rank"])
	sim.events.append(["area", ctx["src"], ctx["code"], step.get("shape", "circle"), at.x, at.y, ctx["dir"].angle(), s.x, s.y, delay])


# Radius for a circle, length and width for a line, length and angle for a cone.
static func size_of(step: Dictionary, rank: int) -> Vector2:
	match step.get("shape", "circle"):
		"line":
			return Vector2(val(step["length"], rank), val(step.get("width", 1.4), rank))
		"cone":
			return Vector2(val(step["length"], rank), val(step.get("angle", 60.0), rank))
	return Vector2(val(step["radius"], rank), 0.0)


static func units_in(sim: Sim, step: Dictionary, at: Vector2, dir: Vector2, team: int, who: String, rank: int) -> Array:
	var shape: String = step.get("shape", "circle")
	var s := size_of(step, rank)
	var friends := who.begins_with("ally")
	var heroes := who.ends_with("hero")
	var kinds := FRIENDS if friends else ENEMIES
	var out := []
	for o: Sim.Ent in sim.ents.values():
		if not o.alive or (o.team == team) != friends or not o.kind in kinds or (heroes and o.kind != Sim.Kind.HERO):
			continue
		var d := o.pos - at
		var reach := s.x + o.radius
		if absf(d.x) > reach or absf(d.y) > reach:
			continue
		match shape:
			"line":
				var along := d.dot(dir)
				if along < -o.radius or along > reach or absf(d.cross(dir)) > s.y * 0.5 + o.radius:
					continue
			"cone":
				var dist := d.length()
				if dist > reach:
					continue
				if dist > o.radius and absf(dir.angle_to(d)) > deg_to_rad(s.y) * 0.5 + asin(minf(1.0, o.radius / dist)):
					continue
			_:
				if d.length() > reach:
					continue
		out.append(o)
	return out


static func _zone(sim: Sim, z: Dictionary, dt: float) -> void:
	var step: Dictionary = z["step"]
	var ctx: Dictionary = z["ctx"]
	z["left"] -= dt
	if step.get("follow", false):
		var src: Sim.Ent = sim.ents.get(ctx["src"])
		if src == null or not src.alive:
			z["left"] = 0.0
			return
		z["at"] = src.pos
	z["beat"] -= dt
	if z["beat"] > 0.0001:
		return
	z["beat"] += float(step.get("every", 0.5))
	for side in [["hit", "enemy"], ["ally", "ally"]]:
		if step.has(side[0]):
			for t in units_in(sim, step, z["at"], ctx["dir"], ctx["team"], side[1], ctx["rank"]):
				_apply_all(sim, _around(ctx, z["at"]), t, step[side[0]])


# --- shots ---

# Moves an ability's shot. Returns false once it is spent.
static func fly(sim: Sim, p: Dictionary, dt: float) -> bool:
	var step: Dictionary = p["step"]
	var ctx: Dictionary = p["ctx"]
	var stride: float = p["speed"] * dt
	if p["target"] >= 0:
		var t: Sim.Ent = sim.ents.get(p["target"])
		if t == null or not t.alive:
			return false
		var d: Vector2 = t.pos - p["pos"]
		if d.length() > stride + t.radius:
			p["pos"] += d.normalized() * stride
			return true
		p["pos"] = t.pos
		_apply_all(sim, _around(ctx, p["pos"] - d.normalized()), t, step["hit"])
		_burst(sim, p)
		return false
	if p.get("returning", false):
		var src: Sim.Ent = sim.ents.get(p["src"])
		if src == null or not src.alive or src.pos.distance_to(p["pos"]) <= stride + src.radius:
			return false
		p["dir"] = (src.pos - p["pos"]).normalized()
	var from: Vector2 = p["pos"]
	p["pos"] += p["dir"] * stride
	p["left"] -= stride
	var path := {"shape": "line", "length": stride, "width": val(step.get("width", 0.5), ctx["rank"])}
	for t: Sim.Ent in units_in(sim, path, from, p["dir"], p["team"], step.get("who", "enemy"), 1):
		if t.id in p["done"]:
			continue
		p["done"].append(t.id)
		_apply_all(sim, _around(ctx, from), t, step.get("hit", []))
		if not step.get("pierce", false):
			_burst(sim, p)
			return false
	if p["left"] > 0.0 or p.get("returning", false):
		return true
	if step.get("back", false):
		p["returning"] = true
		p["done"] = []
		return true
	_burst(sim, p)
	return false


static func _burst(sim: Sim, p: Dictionary) -> void:
	sim.events.append(["burst", p["src"], p["code"], p["pos"].x, p["pos"].y])
	_then(sim, p, p["pos"], p["dir"])


# Runs what a shot or a dash ends in, where it ended.
static func _then(sim: Sim, moved: Dictionary, at: Vector2, dir: Vector2) -> void:
	if moved["step"].has("end"):
		var ctx: Dictionary = moved["ctx"].duplicate()
		ctx["at"] = at
		ctx["dir"] = dir
		run(sim, moved["step"]["end"], ctx)


# --- movement ---

# The open spot nearest to `to` on the way back towards `from`.
static func landing(sim: Sim, from: Vector2, to: Vector2) -> Vector2:
	to = sim.clamp_map(to)
	for i in 11:
		var p := to.lerp(from, i / 10.0)
		if sim.map.is_walkable(p):
			return p
	return from


static func _goal(sim: Sim, e: Sim.Ent, step: Dictionary, ctx: Dictionary) -> Vector2:
	var t: Sim.Ent = sim.ents.get(ctx["target"])
	match step.get("to", "point"):
		"target":
			if t != null:
				return t.pos - (t.pos - e.pos).normalized() * (t.radius + e.radius + 0.1)
		"behind":
			if t != null:
				return t.pos + (t.pos - e.pos).normalized() * (t.radius + e.radius + 0.3)
		"origin":
			return ctx["from"]
		"away":
			return e.pos - ctx["dir"] * val(step["dist"], ctx["rank"])
	return ctx["at"]


static func _dash(sim: Sim, e: Sim.Ent, step: Dictionary, ctx: Dictionary) -> void:
	var goal := _goal(sim, e, step, ctx)
	var far := val(step.get("dist", 99.0), ctx["rank"])
	var off := goal - e.pos
	if off.length() < 0.1:
		off = ctx["dir"] * 0.1
	var length := far if step.get("to", "point") == "point" and not step.get("over", false) else minf(off.length(), far)
	var leap: bool = step.get("over", false)
	if leap:
		off = landing(sim, e.pos, e.pos + off.normalized() * length) - e.pos
		length = off.length()
	var speed := float(step.get("speed", 14.0))
	var secs := maxf(length / speed, Cfg.TICK_DT)
	e.motion = {"dir": off.normalized(), "speed": speed, "left": secs, "over": leap, "step": step, "ctx": ctx, "done": []}
	e.facing = off.angle() if step.get("to", "") != "away" else (-off).angle()
	sim.events.append(["dash", e.id, ctx["code"], e.pos.x + off.normalized().x * length, e.pos.y + off.normalized().y * length, secs, leap])


static func _shove(e: Sim.Ent, dir: Vector2, dist: float) -> void:
	if e.flags & Sim.Flag.IMMUNE or dist < 0.05:
		return
	e.casting = {}
	e.motion = {"dir": dir, "speed": SHOVE_SPEED, "left": dist / SHOVE_SPEED, "over": false}


# Carries out a dash or a shove for one tick.
static func move(sim: Sim, e: Sim.Ent, dt: float) -> void:
	var m := e.motion
	var stride: float = m["speed"] * minf(dt, m["left"])
	m["left"] -= dt
	var nxt: Vector2 = e.pos + m["dir"] * stride
	var blocked: bool = not m["over"] and not sim.map.is_walkable(nxt)
	var stopped := false
	if m.has("step") and m["step"].has("hit"):
		var path := {"shape": "line", "length": stride, "width": val(m["step"].get("width", 1.0), m["ctx"]["rank"])}
		for t: Sim.Ent in units_in(sim, path, e.pos, m["dir"], e.team, "enemy", 1):
			if t.id in m["done"] or t.kind in Sim.BUILDING_KINDS:
				continue
			m["done"].append(t.id)
			_apply_all(sim, _around(m["ctx"], e.pos), t, m["step"]["hit"])
			stopped = stopped or (m["step"].get("stop", false) and t.kind == Sim.Kind.HERO)
	if not blocked:
		e.pos = nxt
	if m["left"] > 0.0001 and not blocked and not stopped:
		return
	e.motion = {}
	e.path = PackedVector2Array()
	if m.has("step"):
		_then(sim, m, e.pos, m["ctx"]["dir"])


static func _blink(sim: Sim, e: Sim.Ent, step: Dictionary, ctx: Dictionary) -> void:
	var from := e.pos
	var t: Sim.Ent = sim.ents.get(ctx["target"])
	if step.get("to", "point") == "swap":
		if t == null or not t.alive or t.kind in Sim.BUILDING_KINDS:
			return
		e.pos = t.pos
		t.pos = from
		t.path = PackedVector2Array()
		sim.events.append(["blink", t.id, ctx["code"], e.pos.x, e.pos.y, from.x, from.y])
	else:
		e.pos = landing(sim, e.pos, _goal(sim, e, step, ctx))
	e.path = PackedVector2Array()
	sim.events.append(["blink", e.id, ctx["code"], from.x, from.y, e.pos.x, e.pos.y])


# --- effects ---

static func _apply_all(sim: Sim, ctx: Dictionary, t: Sim.Ent, effects: Array) -> void:
	var hurt := false
	for eff in effects:
		if not t.alive:
			break
		hurt = _apply(sim, ctx, t, eff) or hurt
	if hurt and not ctx.get("proc", false):
		var src: Sim.Ent = sim.ents.get(ctx["src"])
		if src != null and src.alive:
			trigger(sim, src, "spell", t)


# Returns true if the effect dealt damage.
static func _apply(sim: Sim, ctx: Dictionary, t: Sim.Ent, eff: Dictionary) -> bool:
	var src: Sim.Ent = sim.ents.get(ctx["src"])
	var rank: int = ctx["rank"]
	if (eff.has("if") and stacks(t, eff["if"]) == 0) or (eff.has("self_if") and stacks(src, eff["self_if"]) == 0):
		return false
	if eff.get("heroes", false) and t.kind != Sim.Kind.HERO:
		return false
	var kind: String = eff["do"]
	if t.kind in Sim.BUILDING_KINDS and kind != "damage":
		return false
	var hostile: bool = t.team != ctx["team"]
	var held: bool = hostile and (t.flags & (Sim.Flag.IMMUNE | Sim.Flag.STEADY)) != 0
	var time := val(eff.get("time", 0.0), rank)
	match kind:
		"damage":
			sim.damage(t, amount(eff, src, t, rank), src.id, eff.get("kind", "magic"), Sim.Hit.PROC if ctx.get("proc", false) else Sim.Hit.SPELL)
			return true
		"heal":
			sim.heal(t, _flat(eff, src, rank) + _share(eff, t, rank))
		"shield":
			add_status(t, {"id": "shield%d" % ctx["code"], "left": time, "n": 1, "src": src.id, "shield": _flat(eff, src, rank) + _share(eff, t, rank)})
			sim.events.append(["shield", t.id, time])
		"mana":
			t.mana = minf(t.max_mana, t.mana + val(eff["amt"], rank))
		"cooldown":
			t.cds[eff["k"]] = maxf(0.0, t.cds[eff["k"]] - val(eff["by"], rank))
		"stun":
			if not held:
				t.stun = maxf(t.stun, time)
				t.casting = {}
				if hostile:
					t.motion = {}
		"root", "silence", "slow", "taunt":
			if held:
				return false
			var s := {"id": kind, "left": time, "n": 1, "src": src.id, "flag": kind}
			if kind == "slow":
				s["stats"] = {"speed": -val(eff["pct"], rank)}
			elif kind == "root" and not t.motion.is_empty() and t.motion.has("step"):
				t.motion = {}
			elif kind == "taunt":
				t.casting = {}
				t.order = "attack"
				t.target_id = src.id
			add_status(t, s)
		"knock":
			if not held:
				_shove(t, (t.pos - ctx["from"]).normalized() if t.pos.distance_to(ctx["from"]) > 0.05 else ctx["dir"], val(eff["dist"], rank))
		"pull":
			if not held:
				var gap := t.pos.distance_to(ctx["from"]) - t.radius - 0.4
				_shove(t, (ctx["from"] - t.pos).normalized(), clampf(val(eff["dist"], rank), 0.0, maxf(0.0, gap)))
		"status":
			if held and (eff.has("dot") or eff.has("stats")):
				return false
			var s := {"id": eff["id"], "left": time, "n": 1, "max": int(eff.get("max", 1)), "src": src.id, "code": ctx["code"]}
			if eff.has("stats"):
				s["stats"] = {}
				for key in eff["stats"]:
					s["stats"][key] = val(eff["stats"][key], rank)
			if eff.has("dot"):
				s["dot"] = _flat(eff["dot"], src, rank)
				s["dot_kind"] = eff["dot"].get("kind", "magic")
			if eff.has("hot"):
				s["hot"] = _flat(eff["hot"], src, rank)
			for key in ["hidden", "immune", "steady"]:
				if eff.get(key, false):
					s["flag"] = key
			add_status(t, s)
			sim.events.append(["status", t.id, eff["id"], time])
		"eat":
			_keep_status(t, func(s: Dictionary) -> bool: return s["id"] != eff["id"])
		"cleanse":
			t.stun = 0.0
			_keep_status(t, func(s: Dictionary) -> bool: return s["src"] == t.id or not sim.ents.has(s["src"]) or sim.ents[s["src"]].team == t.team)
	return false


# The damage an effect deals to a target before armour.
static func amount(eff: Dictionary, src: Sim.Ent, t: Sim.Ent, rank: int) -> float:
	var out: float = _flat(eff, src, rank) + val(eff.get("ad", 0.0), rank) * (src.dmg + src.mods.get("dmg", 0.0))
	var share := _share(eff, t, rank)
	out += share if t.kind == Sim.Kind.HERO else minf(share, MAX_PERCENT_DAMAGE)
	if eff.has("per"):
		out += stacks(t, eff["per"][0]) * val(eff["per"][1], rank)
	if eff.has("self_per"):
		out += stacks(src, eff["self_per"][0]) * val(eff["self_per"][1], rank)
	return out * STRUCTURE_SHARE if t.kind in Sim.BUILDING_KINDS else out


# What an effect amounts to before anything about its target: a number of its own and a part of the caster's power.
static func _flat(eff: Dictionary, src: Sim.Ent, rank: int) -> float:
	return val(eff.get("amt", 0.0), rank) + val(eff.get("ap", 0.0), rank) * power(src)


# The part of an effect that goes by the target's health.
static func _share(eff: Dictionary, t: Sim.Ent, rank: int) -> float:
	return val(eff.get("max_hp", 0.0), rank) * t.max_hp + val(eff.get("missing", 0.0), rank) * (t.max_hp - t.hp)


static func power(e: Sim.Ent) -> float:
	return e.power + e.mods.get("power", 0.0)


# --- statuses ---

const FLAGS := {"root": Sim.Flag.ROOT, "silence": Sim.Flag.SILENCE, "slow": Sim.Flag.SLOW, "taunt": Sim.Flag.TAUNT, "hidden": Sim.Flag.HIDDEN,
	"immune": Sim.Flag.IMMUNE, "steady": Sim.Flag.STEADY}


static func stacks(e: Sim.Ent, id: String) -> int:
	for s in e.status:
		if s["id"] == id:
			return s["n"]
	return 0


# A status applied again starts its time over and gains a stack up to its limit. Of two slows the stronger holds.
static func add_status(e: Sim.Ent, s: Dictionary) -> void:
	for i in e.status.size():
		var old: Dictionary = e.status[i]
		if old["id"] != s["id"]:
			continue
		if s["id"] == "slow" and old["stats"]["speed"] < s["stats"]["speed"]:
			return
		s["n"] = mini(old["n"] + 1, s.get("max", 1))
		s["left"] = maxf(s["left"], old["left"])
		e.status[i] = s
		refresh(e)
		return
	e.status.append(s)
	refresh(e)


static func _keep_status(e: Sim.Ent, which: Callable) -> void:
	e.status = e.status.filter(which)
	refresh(e)


static func unhide(e: Sim.Ent) -> void:
	if e.flags & Sim.Flag.HIDDEN:
		_keep_status(e, func(s: Dictionary) -> bool: return s.get("flag", "") != "hidden")


# Works out what a unit's statuses add up to.
static func refresh(e: Sim.Ent) -> void:
	e.mods = e.base_mods.duplicate()
	e.flags = 0
	e.shield = 0.0
	for s in e.status:
		e.flags |= FLAGS.get(s.get("flag", ""), 0)
		e.shield += s.get("shield", 0.0)
		if s.has("stats"):
			for key in s["stats"]:
				e.mods[key] = e.mods.get(key, 0.0) + s["stats"][key] * s["n"]
	e.pace = maxf(0.25, 1.0 + e.mods.get("speed", 0.0))


static func tick_status(sim: Sim, e: Sim.Ent, dt: float) -> void:
	var ended := false
	var beat: bool = (sim.tick + e.id) % 10 == 0
	for s in e.status.duplicate():
		s["left"] -= dt
		ended = ended or s["left"] <= 0.0
		if beat and s.has("dot"):
			sim.damage(e, s["dot"] * s["n"] * 0.5, s["src"], s["dot_kind"], Sim.Hit.PROC)
			if not e.alive:
				return
		if beat and s.has("hot"):
			sim.heal(e, s["hot"] * s["n"] * 0.5)
	if ended:
		_keep_status(e, func(s: Dictionary) -> bool: return s["left"] > 0.0)


# Takes damage out of a unit's shields, soonest to run out first in line, and returns what gets through.
static func absorb(e: Sim.Ent, amount: float) -> float:
	for s in e.status:
		if s.get("shield", 0.0) > 0.0:
			var taken := minf(s["shield"], amount)
			s["shield"] -= taken
			amount -= taken
	_keep_status(e, func(s: Dictionary) -> bool: return s.get("shield", 1.0) > 0.0)
	return amount


# --- passives ---

# A unit's passives as [data, code].
static func passives(e: Sim.Ent) -> Array:
	if e.kind == Sim.Kind.SOLDIER:
		var info := Cfg.soldier(e.faction, e.sub)
		return [[info["passive"], Cfg.soldier_code(e.faction, e.sub)]] if info.has("passive") else []
	if e.kind != Sim.Kind.HERO:
		return []
	var out := [[Cfg.hero(e.faction, e.cls)["passive"], Cfg.ability_code(e.faction, e.cls, Cfg.PASSIVE_SLOT)]]
	for i in e.items.size():
		if e.items[i] != "" and Items.ALL[e.items[i]].has("passive") and e.items.find(e.items[i]) == i:
			out.append([Items.ALL[e.items[i]]["passive"], Cfg.item_code(e.items[i])])
	return out


static func trigger(sim: Sim, e: Sim.Ent, on: String, other: Sim.Ent) -> void:
	for entry in passives(e):
		var p: Dictionary = entry[0]
		if p.get("on", "") != on or (p.get("heroes", false) and (other == null or other.kind != Sim.Kind.HERO)):
			continue
		if p.has("below") and e.hp > e.max_hp * float(p["below"]):
			continue
		var code: int = entry[1]
		if p.has("cd"):
			if sim.time < e.memo.get(code, -1.0):
				continue
			e.memo[code] = sim.time + val(p["cd"], e.level)
		elif p.has("every"):
			var n: int = e.memo.get(code, 0) + 1
			e.memo[code] = n % int(p["every"])
			if n < int(p["every"]):
				continue
		var to := other if other != null else e
		var ctx := {"src": e.id, "team": e.team, "code": code, "rank": e.level, "from": e.pos, "at": to.pos,
			"dir": (to.pos - e.pos).normalized() if to != e else Vector2.from_angle(e.facing), "target": to.id, "proc": true}
		if p.has("look"):
			sim.events.append(["proc", e.id, code])
		if p.has("self"):
			_apply_all(sim, ctx, e, p["self"])
		if p.has("hit") and other != null and other.alive:
			_apply_all(sim, ctx, other, p["hit"])
		if p.has("steps"):
			run(sim, p["steps"], ctx)
