extends RefCounted

# Plays the heroes nobody controls: where they go, when they fight, what they cast and what they buy. The numbers it goes
# by are in bot_numbers.gd.

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Abilities = preload("res://scripts/abilities.gd")
const Items = preload("res://scripts/items.gd")
const Sense = preload("res://scripts/bot_sense.gd")

const THINK_EVERY := 4
const SLOT_ORDER := [3, 0, 1, 2]
const FIGHTERS := [Sim.Kind.LEVY, Sim.Kind.SOLDIER, Sim.Kind.SUMMON]
const FIGHT_RANGE := 10.0
# How long it takes a bot to notice something coming at it.
const REACTION := 0.2
const GATHER_LANE_TIME := 150.0
# A creature this close would break off any recall.
const CREEP_REACH := 6.5
const CLEAR_AT_LEAST := 3
const HOME_GROUND := 7.0
const FAR_CAMP := 40.0
const NEAR_CAMP := 8.0
const TOGETHER := 11.0


static func think(sim: Sim, e: Sim.Ent) -> void:
	_learn(sim, e)
	if Sim.can_shop(e):
		_shop(sim, e)
	if not e.alive or e.flags & Sim.Flag.TAUNT or not e.casting.is_empty() or not e.motion.is_empty() or e.stun > 0.0:
		return
	var n: Dictionary = sim.bots[e.team]
	var foes := _heroes_near(sim, e, 1 - e.team)
	var friends := _heroes_near(sim, e, e.team)
	var hp := e.hp / e.max_hp
	var home := e.pos.distance_to(Cfg.BASE_POS[e.team])
	var balance := Sense.balance(sim, e, FIGHT_RANGE) if not foes.is_empty() else 1.0
	var prey := _pick(sim, e, foes, n)
	var kill: bool = prey != null and _burst(e, prey) > (prey.hp + prey.shield) * n["finish"]
	if (hp < n["leave_at"] and not (kill and hp > 0.12)) or (foes.is_empty() and hp < n["rest_at"]):
		e.bot_retreat = true
	elif hp > n["return_at"] and (home > 12.0 or hp > 0.95):
		e.bot_retreat = false
	if _dodge(sim, e, n):
		return
	if e.recall > 0.0 and foes.is_empty():
		return
	# Nobody outruns a fight that has begun, and the healing at home makes it the best place to stand.
	var closed: bool = not foes.is_empty() and _closest(e, foes).pos.distance_to(e.pos) < n["in_it"]
	var brave: bool = kill or closed or home < HOME_GROUND or balance >= n["brave"]
	if not brave or (e.bot_retreat and (home > HOME_GROUND or foes.is_empty())):
		_retreat(sim, e, foes, friends, home, hp, n)
		return
	if foes.is_empty() and home > 25.0 and e.gold >= n["trip_gold"] and _wanted(e) != "" and sim.nearest_enemy(e, 9.0, true) == null:
		sim.start_recall(e)
		return
	if _use_abilities(sim, e, prey, foes, friends, true, kill, n):
		return
	if e.order == "cast":
		return
	if foes.is_empty() and sim.time > n["gather_at"] and (_form_up(sim, e, n) or _press_home(sim, e, n)):
		return
	var tower: Sim.Ent = sim.nearest(e.pos, 9.5, [Sim.Kind.TOWER], 1 - e.team)
	if tower != null and not kill:
		if _worth_siege(sim, e, tower, friends, n):
			_attack(e, tower)
			return
		if _covered(sim, e, tower, n):
			tower = null
		elif e.pos.distance_to(tower.pos) < tower.atk_range + 1.0:
			_walk(e, _outside(e, tower))
			return
	if prey != null and _fight(sim, e, prey, foes, hp, n):
		return
	if _farm(sim, e, foes.is_empty(), tower):
		return
	if e.order == "attack" and sim.ents.has(e.target_id) and sim.ents[e.target_id].alive and sim.ents[e.target_id].kind != Sim.Kind.HERO:
		return
	var creep := _camp(sim, e, n)
	if creep != null and hp > 0.55 and sim.nearest_enemy(e, 9.0, false) == null:
		_attack(e, creep)
		return
	if tower != null:
		# No use waiting for soldiers to hide behind while too hurt to follow them in.
		e.bot_retreat = hp < 0.5
		_walk(e, _outside(e, tower))
		return
	e.order = "amove"
	var threat := _threat(sim, e, n["guard"])
	e.order_pos = threat if threat != Vector2.INF else _front(sim, e, n)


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


static func _heroes_near(sim: Sim, e: Sim.Ent, team: int) -> Array:
	return sim.heroes(team).filter(func(o: Sim.Ent) -> bool:
		return o.alive and o.pos.distance_to(e.pos) < FIGHT_RANGE and (team == e.team or sim.sees(e, o)))


static func _closest(e: Sim.Ent, units: Array) -> Sim.Ent:
	var best: Sim.Ent = null
	for o: Sim.Ent in units:
		if best == null or o.pos.distance_to(e.pos) < best.pos.distance_to(e.pos):
			best = o
	return best


# --- fighting ---

# The enemy hero that dies soonest for the trouble of getting to it, with friends drawn to the same one.
static func _pick(sim: Sim, e: Sim.Ent, foes: Array, n: Dictionary) -> Sim.Ent:
	var best: Sim.Ent = null
	var least := INF
	for o: Sim.Ent in foes:
		if o.flags & Sim.Flag.IMMUNE:
			continue
		var gap := maxf(0.0, o.pos.distance_to(e.pos) - e.atk_range - o.radius)
		if gap > 0.0 and Sense.leaving(e, o):
			gap = gap * 2.0 + 2.0
		var worth: float = (o.hp + o.shield) * (1.0 + 0.04 * o.armor) * (1.0 + n["far_off"] * gap) / sqrt(o.dmg / o.atk_cd + 10.0 * o.level)
		for ally: Sim.Ent in sim.heroes(e.team):
			if ally != e and ally.alive and ally.target_id == o.id:
				worth *= 1.0 - n["focus"]
				break
		if worth < least:
			least = worth
			best = o
	return best


# The damage a hero could do to another in the next moments: everything it has ready, and two attacks.
static func _burst(e: Sim.Ent, t: Sim.Ent) -> float:
	var sum := 0.0
	if e.pos.distance_to(t.pos) < e.atk_range + 2.0:
		sum += 2.0 * (e.dmg + e.mods.get("dmg", 0.0)) * (1.0 - Cfg.armor_reduction(t.armor + t.mods.get("armor", 0.0)))
	var mana := e.mana
	for slot in SLOT_ORDER:
		if not Abilities.ready(e, slot) or _tag(e, slot) == "escape":
			continue
		var info := Abilities.slot_info(e, slot)
		mana -= Abilities.val(info[0].get("mana", 0.0), info[2])
		if mana < 0.0 or e.pos.distance_to(t.pos) > _reach(e, slot) + t.radius:
			continue
		for hit in Sense.hits_of(info[0], info[1], info[2]):
			sum += Sense.toll(e, t, hit).x * (0.6 if hit["share"] > 1.0 else 1.0)
	return sum


static func _dodge(sim: Sim, e: Sim.Ent, n: Dictionary) -> bool:
	if e.flags & (Sim.Flag.ROOT | Sim.Flag.IMMUNE):
		return false
	var dangers := Sense.dangers(sim, e, REACTION)
	if dangers.is_empty():
		return false
	var spot := Sense.way_out(sim, e, dangers, e.order_pos if e.order != "idle" else e.pos, n["dodge_worth"])
	if spot == Vector2.INF:
		return false
	_walk(e, spot)
	return true


# Goes for the target, or steps back from whoever comes too close while its weapon is not ready. False leaves the hero to other work.
static func _fight(sim: Sim, e: Sim.Ent, prey: Sim.Ent, foes: Array, hp: float, n: Dictionary) -> bool:
	var gap := e.pos.distance_to(prey.pos)
	if e.ranged and e.atk_timer > 0.2:
		var near := _closest(e, foes.filter(func(o: Sim.Ent) -> bool: return not o.ranged))
		if near != null and near.pos.distance_to(e.pos) < e.atk_range * n["kite"]:
			var away: Vector2 = e.pos + (e.pos - near.pos).normalized() * 2.0
			if sim.map.is_walkable(away):
				_walk(e, away)
				return true
	if gap > e.atk_range + 1.0:
		if (Sense.leaving(e, prey) and gap > e.atk_range + 2.5) or gap > n["chase"] or (_under_tower(sim, e, prey.pos) and hp < n["dive_at"]):
			return false
	_attack(e, prey)
	return true


static func _retreat(sim: Sim, e: Sim.Ent, foes: Array, friends: Array, home: float, hp: float, n: Dictionary) -> void:
	var chaser := _closest(e, foes)
	for i in e.items.size():
		var tag := _tag(e, 10 + i)
		if (tag == "sip" and hp < 0.5) or (tag == "panic" and chaser != null and hp < 0.25):
			Abilities.cast(sim, e, 10 + i, e.pos, -1)
	if chaser != null and chaser.pos.distance_to(e.pos) < 6.0:
		var away: Vector2 = e.pos + (Cfg.BASE_POS[e.team] - e.pos).normalized() * 6.0
		for k in 4:
			if _tag(e, k) in ["escape", "heal"] and Abilities.ready(e, k):
				# A leap backwards is aimed at what it leaves behind.
				var back: bool = Abilities.slot_info(e, k)[0]["steps"][0].get("to", "") == "away"
				if Abilities.cast(sim, e, k, e.pos * 2.0 - away if back else away, e.id):
					return
		if _use_abilities(sim, e, chaser, foes, friends, false, false, n):
			return
	if chaser == null and home > 22.0 and sim.nearest_enemy(e, 9.0, true) == null and sim.nearest(e.pos, CREEP_REACH, [Sim.Kind.CREEP], Cfg.CREEP_TEAM) == null:
		if e.recall <= 0.0:
			sim.start_recall(e)
		return
	_walk(e, Cfg.BASE_POS[e.team])


# --- abilities ---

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
	for hit in Sense.hits_of(ab, info[1], info[2]):
		far = maxf(far, hit["size"].x)
	return far if far > 0.0 else 5.0


static func _use_abilities(sim: Sim, e: Sim.Ent, prey: Sim.Ent, foes: Array, friends: Array, brave: bool, kill: bool, n: Dictionary) -> bool:
	var best_worth := 0.0
	var best := []
	for slot in SLOT_ORDER + range(10, 10 + e.items.size()):
		if not Abilities.ready(e, slot):
			continue
		var tag := _tag(e, slot)
		var pick := []
		var least: float = n["ult_worth"] if tag == "ult" else n["spell_worth"]
		match tag:
			"damage", "ult", "engage":
				if tag == "engage" and (not brave or (_under_tower(sim, e, prey.pos) if prey != null else true)):
					continue
				if not foes.is_empty():
					pick = _best_aim(sim, e, slot, foes, n)
				elif e.mana > e.max_mana * n["clear_mana"] and tag == "damage" and slot < 4:
					pick = _best_clear(sim, e, slot)
			"heal":
				var hurt := _most_hurt(friends, _reach(e, slot))
				if hurt != null and hurt.hp < hurt.max_hp * n["heal_at"]:
					pick = [2.0 - hurt.hp / hurt.max_hp, hurt.pos, hurt.id]
			"buff":
				if prey != null and prey.pos.distance_to(e.pos) < 6.0 and (brave or e.hp < e.max_hp * 0.6):
					pick = [0.8, prey.pos, e.id]
			"sip":
				if e.hp < e.max_hp * 0.55:
					pick = [1.0, e.pos, -1]
		if not pick.is_empty() and pick[0] > (0.02 if kill else least) and pick[0] > best_worth:
			best_worth = pick[0]
			best = [slot, pick[1], pick[2]]
	return not best.is_empty() and Abilities.cast(sim, e, best[0], best[1], best[2])


# The aim that does the most to the enemy heroes in reach, as [worth, where, whom]. Worth is the health it takes, as a
# share of what they have left, and the time it holds them.
static func _best_aim(sim: Sim, e: Sim.Ent, slot: int, foes: Array, n: Dictionary) -> Array:
	var info := Abilities.slot_info(e, slot)
	var hits := Sense.hits_of(info[0], info[1], info[2])
	var reach := _reach(e, slot)
	var best := []
	for t: Sim.Ent in foes:
		if hits.is_empty() or e.pos.distance_to(t.pos) > reach + t.radius:
			continue
		var lag: float = hits[0]["when"] + (e.pos.distance_to(t.pos) / hits[0]["speed"] if hits[0]["speed"] > 0.0 else 0.0)
		var at := Sense.soon(t, lag)
		if info[0]["aim"] == "point" and at.distance_to(e.pos) > reach:
			at = e.pos + (at - e.pos).normalized() * reach
		var worth := 0.0
		for hit in hits:
			if hit["stops"] and _in_the_way(sim, e, at, hit["size"].y):
				continue
			for o: Sim.Ent in foes:
				var wait: float = hit["when"] + (e.pos.distance_to(o.pos) / hit["speed"] if hit["speed"] > 0.0 else 0.0)
				var spot := Sense.soon(o, wait)
				if o.flags & Sim.Flag.IMMUNE or not Sense.covers(hit, e.pos, at, t, spot, o.radius) or (hit["stops"] and o != t):
					continue
				var toll := Sense.toll(e, o, hit)
				var left := o.hp + o.shield
				var gain: float = minf(1.0, toll.x / left) + toll.y * n["hold_worth"] + (0.5 if toll.x > left else 0.0)
				if hit["where"] != "target":
					var room := maxf(0.0, spot.distance_to(o.pos) - 0.5 * maxf(hit["size"].y, 0.6 if hit["shape"] == "line" else hit["size"].x))
					gain /= 1.0 + n["doubt"] * room
				worth += gain
		if best.is_empty() or worth > best[0]:
			best = [worth, at, t.id]
	return best


# Whether a shot at a spot would hit a soldier on the way.
static func _in_the_way(sim: Sim, e: Sim.Ent, at: Vector2, width: float) -> bool:
	var d := at - e.pos
	var length := d.length()
	var dir := d / maxf(length, 0.01)
	for o: Sim.Ent in sim.rivals(e.team):
		if o.alive and o.kind != Sim.Kind.HERO:
			var off := o.pos - e.pos
			var along := off.dot(dir)
			if along > 0.0 and along < length and absf(off.cross(dir)) < width * 0.5 + o.radius:
				return true
	return false


# The same for clearing soldiers: worth it from a few at a time.
static func _best_clear(sim: Sim, e: Sim.Ent, slot: int) -> Array:
	var info := Abilities.slot_info(e, slot)
	var hits := Sense.hits_of(info[0], info[1], info[2])
	var reach := _reach(e, slot)
	var near := sim.rivals(e.team).filter(func(o: Sim.Ent) -> bool:
		return o.alive and o.kind in FIGHTERS and o.pos.distance_to(e.pos) < reach + 1.0)
	if near.size() < CLEAR_AT_LEAST or hits.is_empty() or hits[0]["stops"]:
		return []
	for t: Sim.Ent in near:
		var caught := near.filter(func(o: Sim.Ent) -> bool: return Sense.covers(hits[0], e.pos, t.pos, t, o.pos, o.radius)).size()
		if caught >= CLEAR_AT_LEAST:
			return [0.1 * caught + 0.2, t.pos, t.id]
	return []


static func _most_hurt(friends: Array, within: float) -> Sim.Ent:
	var best: Sim.Ent = null
	for o: Sim.Ent in friends:
		if o.pos.distance_to(friends[0].pos) <= maxf(within, 0.1) + 6.0 and (best == null or o.hp / o.max_hp < best.hp / best.max_hp):
			best = o
	return best


# --- the lanes ---

# Only the hero who strikes last is paid for a soldier, so the ones a single blow would kill come first.
# Those under a tower to keep out of are left alone.
static func _farm(sim: Sim, e: Sim.Ent, alone: bool, tower: Sim.Ent) -> bool:
	var within := maxf(e.atk_range + 1.0, 7.0) if alone else e.atk_range + 0.5
	var best: Sim.Ent = null
	var least := INF
	for o: Sim.Ent in sim.rivals(e.team):
		if not o.alive or not o.kind in FIGHTERS or not sim.sees(e, o):
			continue
		var gap := o.pos.distance_to(e.pos)
		if gap > within + o.radius or (tower != null and o.pos.distance_to(tower.pos) < tower.atk_range + 1.0 - e.atk_range):
			continue
		var blow := e.dmg * (1.0 - Cfg.armor_reduction(o.armor))
		var worth := gap + o.hp / blow * (1.0 if o.hp <= blow else 3.0)
		if worth < least:
			least = worth
			best = o
	if best == null:
		return false
	_attack(e, best)
	return true


# The nearest camp worth a walk that no friend is after. While the lanes are held it has to be done before the next wave
# comes, unless the hero is a bruiser, whose work it is.
static func _camp(sim: Sim, e: Sim.Ent, n: Dictionary) -> Sim.Ent:
	var laning: bool = sim.time < n["gather_at"]
	var taken := []
	for o: Sim.Ent in sim.heroes(e.team):
		if o != e and o.alive and sim.ents.has(o.target_id) and sim.ents[o.target_id].kind == Sim.Kind.CREEP:
			taken.append(sim.ents[o.target_id].camp)
	var best: Sim.Ent = null
	var nearest := FAR_CAMP if laning else NEAR_CAMP
	for o: Sim.Ent in sim.creeps():
		var d := o.pos.distance_to(e.pos)
		if o.alive and d < nearest and not o.camp in taken and o.pos.distance_to(Cfg.BASE_POS[e.team]) < o.pos.distance_to(Cfg.BASE_POS[1 - e.team]) + 8.0:
			nearest = d
			best = o
	if best == null or not laning or e.cls == "bruiser":
		return best
	var front := _front(sim, e, n)
	var health := 0.0
	for o: Sim.Ent in sim.creeps():
		if o.alive and o.camp == best.camp:
			health += o.hp
	var trip: float = (nearest + best.pos.distance_to(front)) / e.speed + health * e.atk_cd / e.dmg
	return best if trip < _quiet(sim, e, front) + n["stray"] else null


# Seconds until enemy levies next come to the front of the hero's lane.
static func _quiet(sim: Sim, e: Sim.Ent, front: Vector2) -> float:
	var soonest := INF
	for o: Sim.Ent in sim.rivals(e.team):
		if o.alive and o.kind == Sim.Kind.LEVY and o.lane == e.lane:
			soonest = minf(soonest, o.pos.distance_to(front) / o.speed)
	return minf(soonest, sim.next_wave - sim.time + front.distance_to(Cfg.BASE_POS[1 - e.team]) / Cfg.LEVY["speed"])


static func _under_tower(sim: Sim, e: Sim.Ent, at: Vector2) -> bool:
	return sim.rivals(e.team).any(func(o: Sim.Ent) -> bool:
		return o.kind == Sim.Kind.TOWER and o.alive and o.pos.distance_to(at) < o.atk_range)


# Whether the heroes here can bring a tower down before it costs them too much, or have soldiers for it to shoot at instead.
static func _worth_siege(sim: Sim, e: Sim.Ent, tower: Sim.Ent, friends: Array, n: Dictionary) -> bool:
	var blows := 0.0
	var health := 0.0
	for o: Sim.Ent in friends:
		if not o.bot_retreat:
			blows += (o.dmg + o.mods.get("dmg", 0.0)) / o.atk_cd
			health += o.hp
	var secs := tower.hp / maxf(1.0, blows * (1.0 - Cfg.armor_reduction(tower.armor)))
	return secs * tower.dmg / tower.atk_cd < health * n["siege"] or (_covered(sim, e, tower, n) and sim.nearest_enemy(e, 6.0, false) == null)


static func _covered(sim: Sim, e: Sim.Ent, tower: Sim.Ent, n: Dictionary) -> bool:
	var cover := 0
	for o: Sim.Ent in sim.rivals(1 - e.team):
		if o.alive and o.kind in FIGHTERS and o.pos.distance_to(tower.pos) < tower.atk_range + 0.5:
			cover += 1
	return cover >= roundi(n["cover"])


static func _outside(e: Sim.Ent, tower: Sim.Ent) -> Vector2:
	return tower.pos + (e.pos - tower.pos).normalized() * (tower.atk_range + 2.5)


# Where an enemy hero or soldier has come close to the keep, if one has.
static func _threat(sim: Sim, e: Sim.Ent, within: float) -> Vector2:
	var home: Vector2 = Cfg.BASE_POS[e.team]
	var nearest := within
	var at := Vector2.INF
	for o: Sim.Ent in sim.ents.values():
		if o.team == 1 - e.team and o.alive and (o.kind == Sim.Kind.HERO or o.kind == Sim.Kind.SOLDIER):
			var d := o.pos.distance_to(home)
			if d < nearest and sim.sees(e, o):
				nearest = d
				at = o.pos
	return at


# Once the team plays together, nobody walks ahead of it: whoever is short of company goes to where most of them are.
static func _form_up(sim: Sim, e: Sim.Ent, n: Dictionary) -> bool:
	var fit := sim.heroes(e.team).filter(func(o: Sim.Ent) -> bool: return o.alive and not o.bot_retreat)
	var most := 0
	var heart := e
	for o: Sim.Ent in fit:
		var company := fit.filter(func(p: Sim.Ent) -> bool: return p.pos.distance_to(o.pos) < TOGETHER).size()
		if o == e and company >= fit.size() * n["muster"]:
			return false
		if company > most:
			most = company
			heart = o
	if heart == e or heart.pos.distance_to(e.pos) < 3.0:
		if not _farm(sim, e, true, null):
			e.order = "idle"
		return true
	e.order = "amove"
	e.order_pos = heart.pos
	return true


# How many more heroes a team has alive than the other.
static func _edge(sim: Sim, team: int) -> int:
	var standing := func(side: int) -> int: return sim.heroes(side).filter(func(o: Sim.Ent) -> bool: return o.alive).size()
	return standing.call(team) - standing.call(1 - team)


# With enough more heroes alive than the enemy, the whole team goes for the next building between it and victory.
static func _press_home(sim: Sim, e: Sim.Ent, n: Dictionary) -> bool:
	if _edge(sim, e.team) < roundi(n["press_edge"]):
		return false
	var goal: Sim.Ent = null
	var keep: Sim.Ent = null
	for o: Sim.Ent in sim.rivals(e.team):
		if o.kind == Sim.Kind.KEEP:
			keep = o
		elif o.kind == Sim.Kind.TOWER and o.alive and o.lane == group_lane(sim) and (goal == null or o.pos.distance_to(e.pos) < goal.pos.distance_to(e.pos)):
			goal = o
	goal = goal if goal != null else keep
	e.target_id = goal.id if goal.pos.distance_to(e.pos) < FIGHT_RANGE else -1
	e.order = "attack" if e.target_id >= 0 else "amove"
	e.order_pos = goal.pos
	return true


static func group_lane(sim: Sim) -> String:
	return Cfg.LANES[(int(sim.time / GATHER_LANE_TIME) + sim.map.seed_value) % Cfg.LANES.size()]


# Just behind the leading troops of the hero's lane, or back at the inner tower while the gathered team is short of heroes.
static func _front(sim: Sim, e: Sim.Ent, n: Dictionary) -> Vector2:
	var lane := e.lane if sim.time < n["gather_at"] else group_lane(sim)
	var wps := sim.map.lane_waypoints_for(lane, e.team)
	if sim.time >= n["gather_at"] and _edge(sim, e.team) < 0:
		return wps[int(wps.size() * 0.2)]
	var best := 0
	for o: Sim.Ent in sim.ents.values():
		if o.alive and o.kind == Sim.Kind.LEVY and o.team == e.team and o.lane == lane:
			best = maxi(best, o.wp_i - 1)
	return wps[clampi(best + 3, int(wps.size() * 0.2), wps.size() - 1)]
