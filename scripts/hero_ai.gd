extends RefCounted

# Plays the heroes nobody controls: where they go, when they fight, what they cast and what they buy.

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Abilities = preload("res://scripts/abilities.gd")
const Items = preload("res://scripts/items.gd")

const THINK_EVERY := 5
const SLOT_ORDER := [3, 0, 1, 2]
const FIGHT_RANGE := 9.0
const FIGHTERS := [Sim.Kind.LEVY, Sim.Kind.SOLDIER, Sim.Kind.SUMMON]
const SHOP_TRIP_GOLD := 1500.0
# From this time on a team gathers in one lane instead of holding all three.
const GROUP_AT := 600.0
const GROUP_LANE_TIME := 150.0
const DEFEND_RANGE := 30.0
const WINNING_EDGE := 2
# A creature this close would break off any recall.
const CREEP_REACH := 5.0


static func think(sim: Sim, e: Sim.Ent) -> void:
	_learn(sim, e)
	if Sim.can_shop(e):
		_shop(sim, e)
	if not e.alive or e.flags & Sim.Flag.TAUNT or not e.casting.is_empty() or not e.motion.is_empty() or e.stun > 0.0:
		return
	var foes := _heroes_near(sim, e, 1 - e.team, FIGHT_RANGE)
	var friends := _heroes_near(sim, e, e.team, FIGHT_RANGE)
	var hp := e.hp / e.max_hp
	var home := e.pos.distance_to(Cfg.BASE_POS[e.team])
	if hp < 0.3 or (foes.size() >= friends.size() + 2 and hp < 0.75):
		e.bot_retreat = true
	elif hp > 0.92 or (hp > 0.6 and foes.is_empty() and home > 30.0):
		e.bot_retreat = false
	if e.recall > 0.0 and foes.is_empty():
		return
	if e.bot_retreat:
		_retreat(sim, e, foes, home, hp)
		return
	if foes.is_empty() and home > 25.0 and e.gold >= SHOP_TRIP_GOLD and _wanted(e) != "" and sim.nearest_enemy(e, 9.0, true) == null:
		sim.start_recall(e)
		return
	if _use_abilities(sim, e, foes, friends, hp):
		return
	if e.order == "cast":
		return
	if foes.is_empty() and sim.time > GROUP_AT and _press_home(sim, e):
		return
	if _mind_tower(sim, e):
		return
	var prey := _weakest(e, foes, 7.0)
	if prey != null:
		_attack(e, prey)
		return
	if e.order == "attack" and sim.ents.has(e.target_id) and sim.ents[e.target_id].alive and sim.ents[e.target_id].kind != Sim.Kind.HERO:
		return
	var creep: Sim.Ent = sim.nearest(e.pos, 40.0 if e.cls == "bruiser" and sim.time < GROUP_AT else 8.0, [Sim.Kind.CREEP], Cfg.CREEP_TEAM)
	if creep != null and hp > 0.65 and sim.nearest_enemy(e, 10.0, false) == null:
		_attack(e, creep)
		return
	e.order = "amove"
	var threat := _threat(sim, e)
	e.order_pos = threat if threat != Vector2.INF else _front(sim, e)


static func _attack(e: Sim.Ent, t: Sim.Ent) -> void:
	e.order = "attack"
	e.target_id = t.id


static func _walk(e: Sim.Ent, to: Vector2) -> void:
	e.order = "move"
	e.order_pos = to
	e.target_id = -1


static func _learn(sim: Sim, e: Sim.Ent) -> void:
	while e.points > 0:
		var pick := -1
		for k in SLOT_ORDER:
			if Sim.can_learn(e, k) and (pick < 0 or (k < 3 and e.ranks[k] == 0 and e.ranks[pick] > 0 and pick != 3)):
				pick = k
		if pick < 0:
			return
		sim.learn(e, pick)


# The next thing to save for: the first item of the build not owned yet, or the next piece that goes into it.
static func _wanted(e: Sim.Ent) -> String:
	var build: Array = Cfg.hero(e.faction, e.cls).get("build", Items.BUILDS[e.cls])
	var owned := e.items.duplicate()
	for key in build:
		var at := owned.find(key)
		if at >= 0:
			owned[at] = ""
			continue
		if _made_from(key, owned):
			continue
		var need: Array = Items.ALL[key].get("from", []).duplicate()
		for part in e.items:
			need.erase(part)
		return key if need.is_empty() or e.gold >= Items.price(key, e.items)[0] else need[0]
	return ""


# Whether something already bought was built out of `key`, which is then done with.
static func _made_from(key: String, owned: Array) -> bool:
	return owned.any(func(have: String) -> bool: return have != "" and key in Items.ALL[have].get("from", []))


static func _shop(sim: Sim, e: Sim.Ent) -> void:
	for i in Items.SLOTS:
		var key := _wanted(e)
		if key == "" or not sim.buy(e, key):
			break
	if e.level < 9 and e.items.size() < Items.SLOTS and e.items.count("draught") == 0 and e.gold >= 50.0:
		sim.buy(e, "draught")


static func _heroes_near(sim: Sim, e: Sim.Ent, team: int, within: float) -> Array:
	return sim.ents.values().filter(func(o: Sim.Ent) -> bool:
		return o.kind == Sim.Kind.HERO and o.team == team and o.alive and o.pos.distance_to(e.pos) < within and (team == e.team or sim.sees(e, o)))


static func _weakest(e: Sim.Ent, foes: Array, within: float) -> Sim.Ent:
	var best: Sim.Ent = null
	var least := INF
	for o: Sim.Ent in foes:
		var d := o.pos.distance_to(e.pos)
		var worth := (o.hp + o.shield) * (1.0 + 0.04 * o.armor) * (1.0 + 0.12 * maxf(0.0, d - e.atk_range))
		if d < within and worth < least and not o.flags & Sim.Flag.IMMUNE:
			least = worth
			best = o
	return best


static func _retreat(sim: Sim, e: Sim.Ent, foes: Array, home: float, hp: float) -> void:
	var chaser := _closest(e, foes)
	for i in e.items.size():
		var tag := _tag(e, 10 + i)
		if (tag == "sip" and hp < 0.5) or (tag == "panic" and chaser != null and hp < 0.25):
			Abilities.cast(sim, e, 10 + i, e.pos, -1)
	if chaser != null and chaser.pos.distance_to(e.pos) < 6.0:
		var away: Vector2 = e.pos + (Cfg.BASE_POS[e.team] - e.pos).normalized() * 6.0
		for k in 4:
			var tag := _tag(e, k)
			if not Abilities.ready(e, k):
				continue
			if tag in ["escape", "heal"] and Abilities.cast(sim, e, k, away, e.id):
				return
			if tag == "damage" and _in_reach(e, k, chaser) and Abilities.cast(sim, e, k, chaser.pos, chaser.id):
				return
	if chaser == null and home > 22.0 and sim.nearest_enemy(e, 9.0, true) == null and sim.nearest(e.pos, CREEP_REACH, [Sim.Kind.CREEP], Cfg.CREEP_TEAM) == null:
		if e.recall <= 0.0:
			sim.start_recall(e)
		return
	_walk(e, Cfg.BASE_POS[e.team])


static func _closest(e: Sim.Ent, units: Array) -> Sim.Ent:
	var best: Sim.Ent = null
	for o: Sim.Ent in units:
		if best == null or o.pos.distance_to(e.pos) < best.pos.distance_to(e.pos):
			best = o
	return best


static func _tag(e: Sim.Ent, slot: int) -> String:
	var info := Abilities.slot_info(e, slot)
	return info[0].get("bot", "damage") if not info.is_empty() else ""


# How far off an ability can still do something: its range, or its size if it goes off around the caster.
static func _reach(e: Sim.Ent, slot: int) -> float:
	var info := Abilities.slot_info(e, slot)
	var ab: Dictionary = info[0]
	if ab["aim"] in ["enemy", "ally", "point"] or ab.has("range"):
		return Abilities.val(ab.get("range", 0.0), info[2])
	var far := 0.0
	for step in ab["steps"]:
		for key in ["radius", "length", "range", "dist"]:
			if step.has(key):
				far = maxf(far, Abilities.val(step[key], info[2]))
	return far if far > 0.0 else 5.0


static func _in_reach(e: Sim.Ent, slot: int, t: Sim.Ent) -> bool:
	return e.pos.distance_to(t.pos) < _reach(e, slot) + t.radius


# Where to aim to catch a moving unit.
static func _lead(e: Sim.Ent, t: Sim.Ent) -> Vector2:
	if t.path.is_empty() or t.swing > 0.0:
		return t.pos
	return t.pos + Vector2.from_angle(t.facing) * t.speed * t.pace * minf(0.6, 0.2 + e.pos.distance_to(t.pos) / 30.0)


static func _use_abilities(sim: Sim, e: Sim.Ent, foes: Array, friends: Array, hp: float) -> bool:
	var slots := SLOT_ORDER.duplicate()
	for i in e.items.size():
		slots.append(10 + i)
	var prey := _weakest(e, foes, FIGHT_RANGE)
	for slot in slots:
		if not Abilities.ready(e, slot):
			continue
		var at := e.pos
		var target := -1
		match _tag(e, slot):
			"damage":
				var t := prey if prey != null and _in_reach(e, slot, prey) else null
				if t == null and foes.is_empty() and e.mana > e.max_mana * 0.6 and slot < 3:
					t = _crowd(sim, e, _reach(e, slot))
				if t == null:
					continue
				at = _lead(e, t)
				target = t.id
			"engage":
				if prey == null or not _in_reach(e, slot, prey) or hp < 0.45 or friends.size() < foes.size() or _under_tower(sim, e, prey.pos):
					continue
				at = _lead(e, prey)
				target = prey.id
			"heal":
				var hurt := _most_hurt(friends, _reach(e, slot))
				if hurt == null or hurt.hp > hurt.max_hp * 0.65:
					continue
				at = hurt.pos
				target = hurt.id
			"buff":
				if prey == null or prey.pos.distance_to(e.pos) > 6.0:
					continue
				at = prey.pos
				target = e.id
			"ult":
				if prey == null or not _in_reach(e, slot, prey) or (foes.size() < 2 and prey.hp > prey.max_hp * 0.55):
					continue
				at = _lead(e, prey)
				target = prey.id
			"sip":
				if hp > 0.55:
					continue
			_:
				continue
		if Abilities.cast(sim, e, slot, at, target):
			return true
	return false


static func _most_hurt(friends: Array, within: float) -> Sim.Ent:
	var best: Sim.Ent = null
	for o: Sim.Ent in friends:
		if o.pos.distance_to(friends[0].pos) <= maxf(within, 0.1) + 6.0 and (best == null or o.hp / o.max_hp < best.hp / best.max_hp):
			best = o
	return best


# An enemy with at least two more around it, worth a spell while clearing a lane.
static func _crowd(sim: Sim, e: Sim.Ent, reach: float) -> Sim.Ent:
	var near := sim.ents.values().filter(func(o: Sim.Ent) -> bool:
		return o.alive and o.team == 1 - e.team and o.kind in FIGHTERS and o.pos.distance_to(e.pos) < reach + 1.5)
	for o: Sim.Ent in near:
		if near.filter(func(p: Sim.Ent) -> bool: return p.pos.distance_to(o.pos) < 2.2).size() >= 3:
			return o
	return null


static func _under_tower(sim: Sim, e: Sim.Ent, at: Vector2) -> bool:
	return sim.ents.values().any(func(o: Sim.Ent) -> bool:
		return o.kind == Sim.Kind.TOWER and o.alive and o.team != e.team and o.pos.distance_to(at) < o.atk_range)


# Keeps out of a tower's range until enough troops are there to take its fire. Returns true if that decided what to do.
static func _mind_tower(sim: Sim, e: Sim.Ent) -> bool:
	var tower: Sim.Ent = sim.nearest(e.pos, 8.5, [Sim.Kind.TOWER], 1 - e.team)
	if tower == null:
		return false
	var cover := 0
	for o: Sim.Ent in sim.ents.values():
		if o.alive and o.kind in FIGHTERS and o.team == e.team and o.pos.distance_to(tower.pos) < tower.atk_range + 0.5:
			cover += 1
	if cover < 2:
		# No use waiting for soldiers to hide behind while too hurt to follow them in.
		if e.hp < e.max_hp * 0.5:
			e.bot_retreat = true
		_walk(e, tower.pos + (e.pos - tower.pos).normalized() * (tower.atk_range + 2.5))
		return true
	if sim.nearest_enemy(e, 6.0, false) == null:
		_attack(e, tower)
		return true
	return false


# Where an enemy hero or soldier has come close to the keep, if one has.
static func _threat(sim: Sim, e: Sim.Ent) -> Vector2:
	var home: Vector2 = Cfg.BASE_POS[e.team]
	var nearest := DEFEND_RANGE
	var at := Vector2.INF
	for o: Sim.Ent in sim.ents.values():
		if o.team == 1 - e.team and o.alive and (o.kind == Sim.Kind.HERO or o.kind == Sim.Kind.SOLDIER):
			var d := o.pos.distance_to(home)
			if d < nearest and sim.sees(e, o):
				nearest = d
				at = o.pos
	return at


# With two more heroes alive than the enemy, the whole team goes for the next building between it and victory.
static func _press_home(sim: Sim, e: Sim.Ent) -> bool:
	var edge := 0
	var goal: Sim.Ent = null
	var keep: Sim.Ent = null
	for o: Sim.Ent in sim.ents.values():
		if not o.alive:
			continue
		if o.kind == Sim.Kind.HERO:
			edge += 1 if o.team == e.team else -1
		elif o.team != 1 - e.team:
			continue
		elif o.kind == Sim.Kind.KEEP:
			keep = o
		elif o.kind == Sim.Kind.TOWER and o.lane == group_lane(sim) and (goal == null or o.pos.distance_to(e.pos) < goal.pos.distance_to(e.pos)):
			goal = o
	if edge < WINNING_EDGE or keep == null:
		return false
	goal = goal if goal != null else keep
	e.target_id = goal.id if goal.pos.distance_to(e.pos) < FIGHT_RANGE else -1
	e.order = "attack" if e.target_id >= 0 else "amove"
	e.order_pos = goal.pos
	return true


static func group_lane(sim: Sim) -> String:
	return Cfg.LANES[(int(sim.time / GROUP_LANE_TIME) + sim.map.seed_value) % Cfg.LANES.size()]


# Just behind the leading troops of the hero's lane.
static func _front(sim: Sim, e: Sim.Ent) -> Vector2:
	var lane := e.lane if sim.time < GROUP_AT else group_lane(sim)
	var wps := sim.map.lane_waypoints_for(lane, e.team)
	var best := 0
	for o: Sim.Ent in sim.ents.values():
		if o.alive and o.kind == Sim.Kind.LEVY and o.team == e.team and o.lane == lane:
			best = maxi(best, o.wp_i - 1)
	return wps[clampi(best + 3, int(wps.size() * 0.2), wps.size() - 1)]
