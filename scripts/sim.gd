extends RefCounted

const Cfg = preload("res://scripts/config.gd")
const MapData = preload("res://scripts/map_data.gd")
const CommanderAI = preload("res://scripts/commander_ai.gd")
const HeroAI = preload("res://scripts/hero_ai.gd")
const Abilities = preload("res://scripts/abilities.gd")
const Items = preload("res://scripts/items.gd")

enum Kind { HERO, LEVY, TOWER, KEEP, WORKER, SOLDIER, STRUCT, MINE, CREEP, SUMMON }
enum Flag { STUN = 1, ROOT = 2, SILENCE = 4, SLOW = 8, HIDDEN = 16, IMMUNE = 32, TAUNT = 64, STEADY = 128, RECALL = 256, DASH = 512, CAST = 1024 }
# What dealt some damage: a plain attack, an ability, or a passive or lingering effect, which sets off no more passives.
enum Hit { ATTACK, SPELL, PROC }
# Columns of a hero's row in a snapshot.
enum Hero { ID, SLOT, PEER, NAME, CLS, LEVEL, XP, XP_NEXT, GOLD, MANA, MAX_MANA, Q_CD, RESPAWN, KILLS, DEATHS, TEAM, CDS, RANKS, POINTS,
	ITEMS, ITEM_CDS, STATUS, ASSISTS, CASTING, DMG, ARMOR, POWER, CAN_SHOP, DAMAGE_DONE }

const UNIT_KINDS := [Kind.WORKER, Kind.SOLDIER]
const FIXED_KINDS := [Kind.TOWER, Kind.KEEP, Kind.STRUCT, Kind.MINE]
const PASSING_KINDS := [Kind.LEVY, Kind.WORKER, Kind.SOLDIER, Kind.STRUCT, Kind.CREEP, Kind.SUMMON]
static var SUB_KEYS := ["", "worker", "melee", "ranged", "tank", "support", "barracks", "supply", "workshop", "tower", "shrine", "mine",
	"elite", "siege"] + Cfg.CREEPS.keys() + Cfg.summon_keys()


class Ent:
	var id := 0
	var kind := 0
	var team := 0
	var pos := Vector2.ZERO
	var facing := 0.0
	var radius := 0.3
	var hp := 1.0
	var max_hp := 1.0
	var armor := 0.0
	var dmg := 0.0
	var atk_range := 1.0
	var atk_cd := 1.0
	var atk_timer := 0.0
	var swing := 0.0
	var swing_target := -1
	var vs_struct := 1.0
	var queued := []
	var lane_side := 0.0
	var speed := 0.0
	var sight := 6.0
	var ranged := false
	var proj_speed := 12.0
	var bounty := 0.0
	var xp_reward := 0.0
	var alive := true
	var stun := 0.0
	var target_id := -1
	var lane := ""
	var wp := PackedVector2Array()
	var wp_i := 0
	var path := PackedVector2Array()
	var path_i := 0
	var path_goal := Vector2.INF
	var repath_timer := 0.0
	var order := "idle"
	var order_pos := Vector2.ZERO
	var last_hitter := -1
	var attacked_this_tick := false
	var slot := -1
	var peer := 0
	var hero_name := ""
	var cls := ""
	var level := 1
	var xp := 0.0
	var gold := 0.0
	var mana := 0.0
	var max_mana := 0.0
	var hp_regen := 0.0
	var mana_regen := 0.0
	var faction := ""
	var ranks := [0, 0, 0, 0]
	var points := 1
	var cds := [0.0, 0.0, 0.0, 0.0]
	var items := []
	var item_cds := []
	var power := 0.0
	var resist := 0.0
	var cdr := 0.0
	# Bonuses in force: the lasting ones from the kit and items, and those with every status added.
	var base_mods := {}
	var mods := {}
	var pace := 1.0
	var shield := 0.0
	var flags := 0
	var status := []
	var casting := {}
	# The dash or shove carrying the unit along.
	var motion := {}
	# An aimed ability waiting for its target to come into range.
	var wish := {}
	# Counters and cooldowns of passives, by ability code.
	var memo := {}
	var recall := 0.0
	var assists := 0
	var hurt_by := {}
	var damage_done := 0.0
	var earned := 0.0
	var owner := -1
	var life := 0.0
	var respawn := 0.0
	var kills := 0
	var deaths := 0
	var bot_retreat := false
	var spawn := Vector2.ZERO
	var sub := ""
	var progress := 1.0
	var queue := []
	var queue_t := 0.0
	var research := ""
	var research_t := 0.0
	var rally := Vector2.INF
	var carry := 0.0
	var task := ""
	var task_id := -1
	var task_timer := 0.0
	var heal_t := 0.0
	var magic := false
	var splash := 0.0
	var camp := -1


# What a save holds besides the units, the map and the computer commanders.
const SAVED := ["time", "tick", "next_id", "projectiles", "_next_projectile", "next_wave", "winner", "team_kills", "gold", "upgrades",
	"commander_peer", "gold_mined", "camp_respawn", "factions", "pending", "zones", "next_zone"]
const ID_GAP := 1000
const LOOK_EVERY := 4
const STRIP := 2.0

static var _fields := []

var map: MapData
var time := 0.0
var tick := 0
var ents := {}
var next_id := 1
var projectiles := []
var _next_projectile := 0
var next_wave := Cfg.AUTO_WAVE_FIRST
var winner := -1
var events := []
var team_kills := [0, 0]
var rng := RandomNumberGenerator.new()
var gold := [0.0, 0.0]
var upgrades := [{"weapons": 0, "armor": 0}, {"weapons": 0, "armor": 0}]
var commander_peer := [0, 0]
var gold_mined := [0.0, 0.0]
var _builders := {}
var _ai: Array = []
var camp_respawn: Array = []
var factions := Cfg.DEFAULT_FACTIONS.duplicate()
# Ability steps still to come, and ability areas that stay on the ground.
var pending := []
var zones := []
var next_zone := 0


func save() -> PackedByteArray:
	var state := {"seed": map.seed_value, "rng": rng.state, "occupied": map.occupied}
	for key in SAVED:
		state[key] = get(key)
	state["ents"] = ents.values().map(func(e: Ent) -> Array: return _ent_fields().map(func(key: String) -> Variant: return e.get(key)))
	state["ai"] = _ai.map(func(ai: CommanderAI) -> int: return ai.attack_lane if ai != null else -1)
	return var_to_bytes(state)


static func restore(bytes: PackedByteArray) -> RefCounted:
	var state: Dictionary = bytes_to_var(bytes)
	var sim := new(state["seed"], [], state["factions"])
	sim.rng.state = state["rng"]
	sim.map.set_occupied(state["occupied"])
	for key in SAVED:
		sim.set(key, state[key])
	sim.ents = {}
	for row in state["ents"]:
		var e := Ent.new()
		var fields := _ent_fields()
		for i in fields.size():
			e.set(fields[i], row[i])
		sim.ents[e.id] = e
	for team in 2:
		sim._ai[team] = CommanderAI.new(sim, team) if state["ai"][team] >= 0 else null
		if sim._ai[team] != null:
			sim._ai[team].attack_lane = state["ai"][team]
	return sim


static func _ent_fields() -> Array:
	if _fields.is_empty():
		for p in Ent.new().get_property_list():
			if p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
				_fields.append(p["name"])
	return _fields


# Starts numbering well past anything already handed out, so nothing made from here on is mistaken for something the
# players saw after the save was taken.
func skip_ids() -> void:
	next_id += ID_GAP
	_next_projectile += ID_GAP


func change_peer(from: int, to: int) -> void:
	var hero := hero_for_peer(from)
	if hero != null:
		hero.peer = to
	var team := commander_peer.find(from)
	if team >= 0:
		commander_peer[team] = to


func _init(map_seed: int = 1, slots: Array = [], teams: Array = Cfg.DEFAULT_FACTIONS) -> void:
	factions = teams.duplicate()
	map = MapData.new(map_seed)
	rng.seed = map_seed * 7919 + 17
	for team in 2:
		var k := _add(Kind.KEEP, team, Cfg.BASE_POS[team])
		var b: Dictionary = Cfg.BUILDINGS["keep"]
		k.max_hp = b["hp"]; k.hp = k.max_hp; k.armor = b["armor"]; k.radius = b["radius"]; k.sight = b["sight"]
		map.occupy(k.pos, path_block(Kind.KEEP, ""), true)
	for t in map.towers:
		var e := _add(Kind.TOWER, t["team"], t["pos"])
		var b: Dictionary = Cfg.BUILDINGS["tower"]
		e.max_hp = b["hp"]; e.hp = e.max_hp; e.armor = b["armor"]; e.dmg = b["dmg"]; e.atk_range = b["range"]
		e.atk_cd = b["atk_cd"]; e.radius = b["radius"]; e.sight = b["sight"]; e.xp_reward = b["xp"]
		e.ranged = true; e.proj_speed = b["proj_speed"]; e.lane = t["lane"]
	var taken := {}
	for s in slots:
		taken[int(s["slot"])] = s
	for team in 2:
		gold[team] = Cfg.START_GOLD
		var mine := _add(Kind.MINE, -1, Cfg.mine_pos(team))
		mine.sub = "mine"
		mine.radius = Cfg.MINE_RADIUS
		mine.max_hp = 1.0
		mine.hp = 1.0
		mine.spawn = Vector2(team, 0)
		map.occupy(mine.pos, path_block(Kind.MINE, ""), true)
		var info: Dictionary = taken.get(Cfg.COMMANDER_SLOTS[team], {})
		commander_peer[team] = int(info.get("peer", 0))
		_ai.append(CommanderAI.new(self, team) if commander_peer[team] == 0 else null)
		var keep := _keep(team)
		for i in Cfg.START_WORKERS:
			var w := _spawn_worker(team, keep.pos.lerp(mine.pos, 0.45) + Vector2(i * 0.7 - 0.7, 0.5) * (1.0 if team == 0 else -1.0))
			w.task = "mine"
			w.task_id = mine.id
	for i in Cfg.CREEP_CAMPS.size():
		camp_respawn.append(0.0)
		_spawn_camp(i)
	for slot in Cfg.HEROES_PER_TEAM * 2:
		var team := slot % 2
		var idx := slot / 2
		var info: Dictionary = taken.get(slot, {})
		var cls: String = info.get("cls", Cfg.CLASS_KEYS[idx % Cfg.CLASS_KEYS.size()])
		var hname: String = info.get("name", Cfg.hero(factions[team], cls)["name"])
		_add_hero(slot, team, cls, hname, int(info.get("peer", 0)))


func _add(kind: int, team: int, pos: Vector2) -> Ent:
	var e := Ent.new()
	e.id = next_id
	next_id += 1
	e.kind = kind
	e.team = team
	e.pos = pos
	e.facing = 0.0 if team == 0 else PI
	if team in [0, 1]:
		e.faction = factions[team]
	ents[e.id] = e
	return e


func _add_hero(slot: int, team: int, cls: String, hname: String, peer: int) -> Ent:
	var spread := Vector2(float(slot / 2) - 2.0, float(slot / 2) - 2.0) * Vector2(1.1, 1.1)
	var e := _add(Kind.HERO, team, hero_spawn(team) + Vector2(spread.x, -spread.y) * 0.6)
	e.slot = slot
	e.peer = peer
	e.cls = cls
	e.hero_name = hname
	e.spawn = e.pos
	e.lane = Cfg.HERO_LANES[slot / 2]
	_apply_hero_stats(e, true)
	return e


func _apply_hero_stats(e: Ent, full: bool) -> void:
	var c: Dictionary = Cfg.hero_stats(e.faction, e.cls)
	var lv := e.level - 1
	var hp_frac := 1.0 if full else e.hp / e.max_hp
	var mana_frac := 1.0 if full else e.mana / e.max_mana
	e.max_hp = c["hp"] + c["hp_grow"] * lv + Items.total(e.items, "hp")
	e.max_mana = c["mana"] + c["mana_grow"] * lv + Items.total(e.items, "mana")
	e.hp = e.max_hp * hp_frac
	e.mana = e.max_mana * mana_frac
	e.dmg = c["dmg"] + c["dmg_grow"] * lv + Items.total(e.items, "dmg")
	e.armor = c["armor"] + c["armor_grow"] * lv + Items.total(e.items, "armor")
	e.resist = Cfg.HERO_RESIST + Items.total(e.items, "resist")
	e.power = c["power"] + c["power_grow"] * lv + Items.total(e.items, "power")
	e.cdr = minf(Items.total(e.items, "cdr"), Cfg.MAX_CDR)
	e.atk_range = c["range"]
	e.atk_cd = c["atk_cd"]
	e.speed = c["speed"]
	e.radius = c["radius"]
	e.ranged = c["ranged"]
	e.proj_speed = c.get("proj_speed", 12.0)
	e.hp_regen = c["hp_regen"] + Items.total(e.items, "hp_regen")
	e.mana_regen = c["mana_regen"] + Items.total(e.items, "mana_regen")
	e.sight = 9.0
	e.base_mods = {}
	for key in ["speed", "haste", "lifesteal"]:
		var sum := Items.total(e.items, key)
		if sum != 0.0:
			e.base_mods[key] = sum
	_add_passive_stats(e, e.level)
	Abilities.refresh(e)


func _add_passive_stats(e: Ent, rank: int) -> void:
	for entry in Abilities.passives(e):
		var stats: Dictionary = entry[0].get("stats", {})
		for key in stats:
			e.base_mods[key] = e.base_mods.get(key, 0.0) + Abilities.val(stats[key], rank)


func apply_command(peer: int, cmd: Dictionary) -> void:
	if peer != 0 and peer in commander_peer:
		if winner < 0:
			_commander_command(commander_peer.find(peer), cmd)
		return
	var hero := hero_for_peer(peer)
	if hero == null or winner >= 0 or _manage_hero(hero, cmd) or not hero.alive or hero.flags & Flag.TAUNT:
		return
	var at := clamp_map(Vector2(float(cmd.get("x", hero.pos.x)), float(cmd.get("y", hero.pos.y))))
	hero.recall = 0.0
	match String(cmd.get("t", "")):
		"move":
			hero.order = "move"
			hero.order_pos = at
			hero.target_id = -1
			hero.path = PackedVector2Array()
		"amove":
			hero.order = "amove"
			hero.order_pos = at
			hero.target_id = -1
			hero.path = PackedVector2Array()
		"attack":
			var t: Ent = ents.get(int(cmd.get("target", -1)))
			if t != null and t.alive and t.team != hero.team:
				hero.order = "attack"
				hero.target_id = t.id
				hero.path = PackedVector2Array()
		"stop":
			hero.order = "idle"
			hero.target_id = -1
			hero.path = PackedVector2Array()
		"cast":
			Abilities.cast(self, hero, clampi(int(cmd.get("k", 0)), 0, 3), at, int(cmd.get("target", -1)))
		"use":
			Abilities.cast(self, hero, 10 + int(cmd.get("i", 0)), at, int(cmd.get("target", -1)))
		"recall":
			start_recall(hero)


# Orders a hero can give at any time, dead or alive. Returns whether this was one.
func _manage_hero(hero: Ent, cmd: Dictionary) -> bool:
	match String(cmd.get("t", "")):
		"learn":
			learn(hero, int(cmd.get("k", -1)))
		"buy":
			buy(hero, String(cmd.get("item", "")))
		"sell":
			sell(hero, int(cmd.get("i", -1)))
		_:
			return false
	return true


static func can_learn(e: Ent, k: int) -> bool:
	if k < 0 or k > 3 or e.points < 1:
		return false
	return e.ranks[k] < Cfg.rank_cap(k, e.level)


func learn(e: Ent, k: int) -> void:
	if can_learn(e, k):
		e.points -= 1
		e.ranks[k] += 1
		events.append(["learn", e.id, k])


static func can_shop(e: Ent) -> bool:
	return not e.alive or e.pos.distance_to(Cfg.BASE_POS[e.team]) < Cfg.SHOP_RADIUS


func buy(e: Ent, key: String) -> bool:
	if not Items.ALL.has(key) or not can_shop(e):
		return false
	var deal: Array = Items.price(key, e.items)
	var free := e.items.find("")
	if e.gold < deal[0] or (deal[1].is_empty() and free < 0 and e.items.size() >= Items.SLOTS):
		return false
	e.gold -= deal[0]
	for i in deal[1]:
		e.items[i] = ""
	free = e.items.find("")
	if free < 0:
		free = e.items.size()
		e.items.append("")
		e.item_cds.append(0.0)
	e.items[free] = key
	e.item_cds[free] = 0.0
	_apply_hero_stats(e, false)
	events.append(["buy", e.id, key])
	return true


func sell(e: Ent, i: int) -> void:
	if i < 0 or i >= e.items.size() or e.items[i] == "" or not can_shop(e):
		return
	e.gold += Items.ALL[e.items[i]]["cost"] * Items.SELL_BACK
	e.items[i] = ""
	_apply_hero_stats(e, false)


func start_recall(e: Ent) -> void:
	if e.stun > 0.0 or not e.casting.is_empty() or not e.motion.is_empty():
		return
	e.order = "idle"
	e.target_id = -1
	e.path = PackedVector2Array()
	e.recall = Cfg.RECALL_TIME
	events.append(["recall", e.id, Cfg.RECALL_TIME])


static func earn(e: Ent, amount: float) -> void:
	e.gold += amount
	e.earned += amount


func commander_left(peer: int) -> void:
	var team := commander_peer.find(peer)
	if team >= 0:
		commander_peer[team] = 0
		_ai[team] = CommanderAI.new(self, team)


func hero_for_peer(peer: int) -> Ent:
	for e: Ent in ents.values():
		if e.kind == Kind.HERO and e.peer == peer and peer != 0:
			return e
	return null


func clamp_map(p: Vector2) -> Vector2:
	return Vector2(clampf(p.x, 1.0, map.w - 1.0), clampf(p.y, 1.0, map.h - 1.0))


func step() -> void:
	if winner >= 0:
		return
	var dt := Cfg.TICK_DT
	time += dt
	tick += 1

	if time >= next_wave:
		_spawn_waves()
		next_wave += Cfg.AUTO_WAVE_INTERVAL

	for team in 2:
		gold[team] += Cfg.COMMANDER_INCOME * dt
		if _ai[team] != null and tick % Cfg.TICK_RATE == team * 7:
			_ai[team].think()

	_builders.clear()
	# Whoever acts first in a tick has a small edge, so the order turns round every time.
	var order := ents.values()
	if tick % 2 == 1:
		order.reverse()
	for e: Ent in order:
		e.attacked_this_tick = false
		if e.kind == Kind.HERO:
			_hero_upkeep(e, dt)
		if e.alive and not e.status.is_empty():
			Abilities.tick_status(self, e, dt)
		if not e.alive:
			continue
		if not e.motion.is_empty():
			Abilities.move(self, e, dt)
			continue
		if e.stun > 0.0:
			e.stun -= dt
			e.swing = 0.0
			continue
		if not e.casting.is_empty() and Abilities.wind_up(self, e, dt):
			continue
		if tick % Cfg.TICK_RATE == e.id % Cfg.TICK_RATE and e.kind in [Kind.HERO, Kind.SOLDIER]:
			Abilities.trigger(self, e, "tick", null)
		e.atk_timer = maxf(0.0, e.atk_timer - dt)
		if e.swing > 0.0:
			e.swing -= dt
			if e.swing <= 0.0:
				_release(e)
			continue
		match e.kind:
			Kind.LEVY:
				_levy_ai(e, dt)
			Kind.TOWER:
				_tower_ai(e)
			Kind.HERO:
				if e.peer == 0 and (tick + e.slot) % HeroAI.THINK_EVERY == 0:
					HeroAI.think(self, e)
				if e.recall > 0.0:
					_recall(e, dt)
				else:
					_unit_act(e, dt, 5.5)
			Kind.WORKER:
				_worker_ai(e, dt)
			Kind.SOLDIER:
				_soldier_ai(e, dt)
			Kind.STRUCT:
				_struct_ai(e, dt)
			Kind.KEEP:
				_production(e, dt)
			Kind.CREEP:
				_creep_ai(e, dt)
			Kind.SUMMON:
				_summon_ai(e, dt)

	Abilities.update(self, dt)
	for id in _builders:
		_construct(ents[id], _builders[id], dt)
	_respawn_camps(dt)
	_separate()
	_update_projectiles(dt)

	if time >= Cfg.SUDDEN_DEATH_AT:
		for e: Ent in ents.values():
			if e.kind == Kind.KEEP and e.alive:
				damage(e, Cfg.SUDDEN_DEATH_DPS * dt, -1, "physical", Hit.PROC)

	for id in ents.keys():
		var e: Ent = ents[id]
		if not e.alive and e.kind in PASSING_KINDS:
			ents.erase(id)


func _spawn_waves() -> void:
	var u: Dictionary = Cfg.UNITS["levy"]
	for team in 2:
		for lane in Cfg.LANES:
			var wps := map.lane_waypoints_for(lane, team)
			for i in Cfg.AUTO_WAVE_PER_LANE:
				var start := wps[0] + Vector2(rng.randf_range(-0.8, 0.8), rng.randf_range(-0.8, 0.8))
				var e := _add(Kind.LEVY, team, start)
				e.max_hp = u["hp"]; e.hp = e.max_hp; e.dmg = u["dmg"]; e.atk_range = u["range"]
				e.atk_cd = u["atk_cd"]; e.speed = u["speed"]; e.armor = u["armor"]; e.sight = u["sight"]
				e.bounty = u["bounty"]; e.xp_reward = u["xp"]; e.radius = u["radius"]
				e.vs_struct = 1.0 + time / Cfg.LEVY_SIEGE_TIME
				e.lane = lane
				e.wp = wps
				e.wp_i = 1
				e.atk_timer = 0.0
				e.lane_side = Cfg.LEVY_SPREAD * (1.0 if i % 2 == 0 else -1.0)
				var dir := (wps[1] - wps[0]).normalized()
				e.pos += dir.orthogonal() * e.lane_side - dir * (i / 2) * 1.1


# Units without a target look for one a few times a second, not all in the same tick.
func _looks(e: Ent) -> bool:
	return (tick + e.id) % LOOK_EVERY == 0


func _levy_ai(e: Ent, dt: float) -> void:
	var t := _valid_target(e)
	if t == null and _looks(e):
		t = nearest_enemy(e, e.sight, true)
		e.target_id = t.id if t != null else -1
	if t != null:
		if _in_range(e, t):
			_attack(e, t)
		else:
			_move_toward(e, t.pos, dt, false)
		return
	if e.wp_i < e.wp.size():
		var goal := e.wp[e.wp_i]
		if e.wp_i > 0:
			goal += (goal - e.wp[e.wp_i - 1]).normalized().orthogonal() * e.lane_side
		if e.pos.distance_to(goal) < 1.2:
			e.wp_i += 1
		else:
			_move_toward(e, goal, dt, false)
	else:
		var keep := _keep(1 - e.team)
		if keep != null:
			_move_toward(e, keep.pos, dt, false)


func _tower_ai(e: Ent) -> void:
	var t := _valid_target(e)
	if t != null and not _in_range(e, t):
		t = null
	if t == null and _looks(e):
		var best: Ent = null
		var best_d := INF
		for o: Ent in ents.values():
			if not o.alive or o.team == e.team or o.kind in [Kind.TOWER, Kind.KEEP, Kind.STRUCT, Kind.MINE]:
				continue
			var d := e.pos.distance_to(o.pos) - o.radius
			if d > e.atk_range or o.flags & Flag.IMMUNE:
				continue
			var score := d + (20.0 if o.kind == Kind.HERO else 0.0)
			if score < best_d:
				best_d = score
				best = o
		t = best
		e.target_id = t.id if t != null else -1
	if t != null:
		_attack(e, t)


func _hero_upkeep(e: Ent, dt: float) -> void:
	if not e.alive:
		e.respawn -= dt
		if e.respawn <= 0.0:
			e.alive = true
			e.pos = e.spawn
			e.hp = e.max_hp
			e.mana = e.max_mana
			e.order = "idle"
			e.target_id = -1
			e.path = PackedVector2Array()
			e.stun = 0.0
			e.hurt_by = {}
			events.append(["respawn", e.id])
		return
	for i in 4:
		e.cds[i] = maxf(0.0, e.cds[i] - dt)
	for i in e.item_cds.size():
		e.item_cds[i] = maxf(0.0, e.item_cds[i] - dt)
	earn(e, Cfg.PASSIVE_GOLD * dt)
	e.hp = minf(e.max_hp, e.hp + e.hp_regen * dt)
	e.mana = minf(e.max_mana, e.mana + e.mana_regen * dt)
	if e.pos.distance_to(Cfg.BASE_POS[e.team]) < Cfg.FOUNTAIN_RADIUS + 2.5:
		e.hp = minf(e.max_hp, e.hp + e.max_hp * Cfg.FOUNTAIN_HEAL_FRAC * dt)
		e.mana = minf(e.max_mana, e.mana + e.max_mana * Cfg.FOUNTAIN_HEAL_FRAC * dt)


func _unit_act(e: Ent, dt: float, idle_range: float) -> void:
	match e.order:
		"move":
			if _follow_path(e, e.order_pos, dt):
				_finish_order(e)
		"attack":
			var t := _valid_target(e)
			if t == null:
				_finish_order(e)
				return
			if _in_range(e, t):
				_attack(e, t)
			else:
				_follow_path(e, t.pos, dt)
		"cast":
			var t: Ent = ents.get(e.wish["target"])
			if t == null or not t.alive or not sees(e, t):
				e.order = "idle"
			elif not Abilities.cast(self, e, e.wish["slot"], t.pos, t.id):
				if e.order == "cast":
					_follow_path(e, t.pos, dt)
		"amove", "idle":
			var t := _valid_target(e)
			if t == null and _looks(e):
				t = nearest_enemy(e, idle_range if e.order == "idle" else 7.0, false)
				if t == null and e.order == "amove":
					t = nearest_enemy(e, 7.0, true)
				if t == null and ents.has(e.last_hitter) and ents[e.last_hitter].alive and ents[e.last_hitter].team != e.team \
						and ents[e.last_hitter].pos.distance_to(e.pos) < idle_range + 3.0:
					t = ents[e.last_hitter]
				e.target_id = t.id if t != null else -1
			if t != null:
				if e.order == "idle" and e.pos.distance_to(t.pos) > idle_range + 2.0:
					e.target_id = -1
					return
				if _in_range(e, t):
					_attack(e, t)
				else:
					_follow_path(e, t.pos, dt)
			elif e.order == "amove":
				if _follow_path(e, e.order_pos, dt):
					_finish_order(e)


func _recall(e: Ent, dt: float) -> void:
	e.recall -= dt
	if e.recall <= 0.0:
		var from := e.pos
		e.pos = e.spawn
		e.path = PackedVector2Array()
		events.append(["blink", e.id, -1, from.x, from.y, e.pos.x, e.pos.y])


func nearest_creep(at: Vector2, within: float) -> Ent:
	var best: Ent = null
	var best_d := within
	for o: Ent in ents.values():
		if o.alive and o.kind == Kind.CREEP:
			var d := at.distance_to(o.pos)
			if d < best_d:
				best_d = d
				best = o
	return best


func _keep(team: int) -> Ent:
	for e: Ent in ents.values():
		if e.kind == Kind.KEEP and e.team == team:
			return e
	return null


func _valid_target(e: Ent) -> Ent:
	if e.target_id < 0:
		return null
	var t: Ent = ents.get(e.target_id)
	if t == null or not t.alive or t.team == e.team or t.kind == Kind.MINE or not sees(e, t):
		e.target_id = -1
		return null
	return t


# Hidden units can only be made out from close by, or by a tower in range of them.
func sees(e: Ent, t: Ent) -> bool:
	if not t.flags & Flag.HIDDEN:
		return true
	var d := e.pos.distance_to(t.pos)
	if d < Abilities.REVEAL_RANGE + t.radius:
		return true
	return e.kind == Kind.TOWER or (e.kind == Kind.STRUCT and e.sub == "tower")


func nearest_enemy(e: Ent, within: float, include_buildings: bool, heroes_only: bool = false) -> Ent:
	var best: Ent = null
	var best_d := within
	for o: Ent in ents.values():
		if not o.alive or o.team == e.team or o.kind == Kind.MINE or o.kind == Kind.CREEP:
			continue
		if heroes_only and o.kind != Kind.HERO:
			continue
		if not include_buildings and o.kind in [Kind.TOWER, Kind.KEEP, Kind.STRUCT] and e.kind in [Kind.HERO, Kind.SOLDIER, Kind.SUMMON]:
			continue
		var d := e.pos.distance_to(o.pos) - o.radius
		if d < best_d and not o.flags & Flag.IMMUNE and sees(e, o):
			best_d = d
			best = o
	return best


func _spawn_camp(i: int) -> void:
	var home: Vector2 = Cfg.CREEP_CAMPS[i][0]
	var members: Array = Cfg.CAMP_TYPES[Cfg.CREEP_CAMPS[i][1]]
	for j in members.size():
		var c: Dictionary = Cfg.CREEPS[members[j]]
		var at := home + Vector2.from_angle(TAU * j / members.size() + PI * (i % 2)) * (0.0 if members.size() == 1 else 1.3)
		var e := _add(Kind.CREEP, Cfg.CREEP_TEAM, at)
		e.sub = members[j]
		e.camp = i
		e.spawn = at
		e.max_hp = c["hp"]
		e.hp = e.max_hp
		e.dmg = c["dmg"]
		e.atk_range = c["range"]
		e.atk_cd = c["atk_cd"]
		e.speed = c["speed"]
		e.armor = c["armor"]
		e.radius = c["radius"]
		e.bounty = c["bounty"]
		e.xp_reward = c["xp"]
		e.ranged = c.get("ranged", false)
		e.magic = c.get("magic", false)
		e.facing = rng.randf() * TAU


func camp_alive(i: int) -> bool:
	for e: Ent in ents.values():
		if e.kind == Kind.CREEP and e.camp == i and e.alive:
			return true
	return false


func _respawn_camps(dt: float) -> void:
	if tick % Cfg.TICK_RATE != 3:
		return
	for i in camp_respawn.size():
		if camp_alive(i):
			camp_respawn[i] = 0.0
			continue
		camp_respawn[i] += 1.0
		if camp_respawn[i] >= Cfg.CREEP_RESPAWN:
			camp_respawn[i] = 0.0
			_spawn_camp(i)


# Creeps stay home until someone hits them or their campmates, chase within a leash, then walk home healed.
func _creep_ai(e: Ent, dt: float) -> void:
	var t := _valid_target(e)
	if t == null and e.last_hitter >= 0 and ents.has(e.last_hitter):
		t = ents[e.last_hitter]
	if t == null and _looks(e):
		for o: Ent in ents.values():
			if o.kind == Kind.CREEP and o.camp == e.camp and o.alive and o.target_id >= 0 and ents.has(o.target_id):
				t = ents[o.target_id]
				break
	if t != null and (not t.alive or t.pos.distance_to(e.spawn) > Cfg.CREEP_LEASH or e.pos.distance_to(e.spawn) > Cfg.CREEP_LEASH):
		t = null
		e.last_hitter = -1
		e.order = "home"
	e.target_id = t.id if t != null else -1
	if t != null:
		e.order = "idle"
		if _in_range(e, t):
			_attack(e, t)
		else:
			_move_toward(e, t.pos, dt, false)
		return
	if e.pos.distance_to(e.spawn) > 0.3:
		_follow_path(e, e.spawn, dt)
	elif e.order == "home":
		e.order = "idle"
	if e.order == "home" or e.pos.distance_to(e.spawn) < 0.5:
		e.hp = minf(e.max_hp, e.hp + e.max_hp * (0.25 if e.order == "home" else 0.02) * dt)


func nearest_enemy_tower(e: Ent, within: float) -> Ent:
	var best: Ent = null
	var best_d := within
	for o: Ent in ents.values():
		if o.alive and o.kind == Kind.TOWER and o.team != e.team:
			var d := e.pos.distance_to(o.pos)
			if d < best_d:
				best_d = d
				best = o
	return best


func _in_range(e: Ent, t: Ent) -> bool:
	return e.pos.distance_to(t.pos) <= e.atk_range + e.radius + t.radius + 0.1


func _attack(e: Ent, t: Ent) -> void:
	e.facing = (t.pos - e.pos).angle()
	if e.atk_timer > 0.0:
		return
	Abilities.unhide(e)
	e.atk_timer = e.atk_cd / maxf(0.3, 1.0 + e.mods.get("haste", 0.0))
	e.attacked_this_tick = true
	events.append(["atk", e.id, t.id])
	e.swing_target = t.id
	if e.kind in [Kind.TOWER, Kind.STRUCT, Kind.KEEP]:
		_release(e)
	else:
		e.swing = Cfg.ATTACK_POINT


func _release(e: Ent) -> void:
	var t: Ent = ents.get(e.swing_target)
	e.swing = 0.0
	if t == null or not t.alive:
		return
	var dmg: float = (e.dmg + e.mods.get("dmg", 0.0)) * _dmg_mult(e)
	if t.kind in [Kind.TOWER, Kind.STRUCT, Kind.KEEP]:
		dmg *= e.vs_struct
	if e.ranged:
		var kind := "arrow"
		if e.kind == Kind.TOWER or (e.kind == Kind.STRUCT and e.sub == "tower"):
			kind = "tower"
		elif e.magic:
			kind = "bolt"
		elif e.sub == "siege":
			kind = "shell"
		launch({"pos": e.pos, "target": t.id, "dmg": dmg, "speed": e.proj_speed,
			"src": e.id, "magic": e.magic, "kind": kind, "team": e.team, "splash": e.splash})
	elif e.pos.distance_to(t.pos) <= e.atk_range + e.radius + t.radius + Cfg.MELEE_SLACK:
		damage(t, dmg, e.id, "physical", Hit.ATTACK)


func _dmg_mult(e: Ent) -> float:
	if not e.kind in [Kind.SOLDIER, Kind.LEVY]:
		return 1.0
	var m: float = 1.0 + Cfg.UPGRADES["weapons"]["dmg"] * upgrades[e.team]["weapons"]
	var faction: String = e.faction
	if e.kind == Kind.SOLDIER:
		m *= Cfg.FACTION_PERKS[faction].get("soldier_dmg", 1.0)
	var cry: Dictionary = Cfg.SUPPORT_ROLE[faction]
	if cry["kind"] == "warcry":
		for o: Ent in ents.values():
			if o.alive and o.kind == Kind.SOLDIER and o.team == e.team and o.sub == "support" and o.pos.distance_to(e.pos) < cry["radius"]:
				m *= 1.0 + cry["bonus"]
				break
	return m


# Deals damage of a kind ("physical" is met by armour, "magic" by resistance, "true" by neither) and runs what follows from it.
func damage(t: Ent, amount: float, src_id: int, kind: String, hit: Hit) -> void:
	if not t.alive or t.flags & Flag.IMMUNE:
		return
	var src: Ent = ents.get(src_id)
	var dealt := amount
	if kind == "magic":
		dealt *= 1.0 - Cfg.armor_reduction(t.resist + t.mods.get("resist", 0.0))
	elif kind == "physical":
		var armor: float = t.armor + t.mods.get("armor", 0.0)
		if t.kind in [Kind.SOLDIER, Kind.LEVY, Kind.WORKER]:
			armor += Cfg.UPGRADES["armor"]["armor"] * upgrades[t.team]["armor"]
		dealt *= 1.0 - Cfg.armor_reduction(armor)
	if src != null:
		dealt *= 1.0 + src.mods.get("out", 0.0)
	dealt *= 1.0 - minf(Cfg.MAX_DR, t.mods.get("dr", 0.0))
	events.append(["hit", t.id, int(roundf(dealt)), src_id, kind, hit])
	var through := Abilities.absorb(t, dealt) if t.shield > 0.0 else dealt
	t.hp -= through
	if t.kind == Kind.HERO and through > 0.0:
		t.recall = 0.0
	if src == null:
		if t.hp <= 0.0:
			_kill(t)
		return
	t.last_hitter = src_id
	var hero := _credit(src)
	if hero != null and t.kind == Kind.HERO:
		hero.damage_done += dealt
		t.hurt_by[hero.id] = time
	if hit == Hit.ATTACK and src.alive and not t.kind in Abilities.STRUCTURES:
		var steal: float = src.mods.get("lifesteal", 0.0)
		if steal > 0.0:
			heal(src, dealt * steal, src_id)
		Abilities.trigger(self, src, "attack", t)
	if t.hp <= 0.0:
		if t.alive:
			_kill(t)
			if src.alive:
				Abilities.trigger(self, src, "kill", t)
	elif hit != Hit.PROC:
		Abilities.trigger(self, t, "hurt", src)


func heal(t: Ent, amount: float, _src_id: int) -> void:
	if not t.alive:
		return
	var given := minf(amount, t.max_hp - t.hp)
	t.hp += given
	if given >= 10.0:
		events.append(["healed", t.id, int(roundf(given))])


# The hero who gets the credit for what a unit does: itself, or whoever summoned it.
func _credit(e: Ent) -> Ent:
	if e != null and e.kind == Kind.SUMMON:
		e = ents.get(e.owner)
	return e if e != null and e.kind == Kind.HERO else null


# The hero who killed `t`: the last to hit it, or else the enemy hero who most recently hurt it.
func _hero_killer(t: Ent) -> Ent:
	var hero := _credit(ents.get(t.last_hitter))
	if hero != null and hero.team != t.team:
		return hero
	var latest := time - Cfg.ASSIST_TIME
	hero = null
	for id in t.hurt_by:
		if t.hurt_by[id] > latest:
			latest = t.hurt_by[id]
			hero = ents[id]
	return hero


func _kill(t: Ent) -> void:
	t.hp = 0.0
	t.alive = false
	t.status = []
	t.casting = {}
	t.motion = {}
	t.recall = 0.0
	Abilities.refresh(t)
	events.append(["die", t.id])
	var last: Ent = ents.get(t.last_hitter)
	var killer := _credit(last)
	var enemy_team := 1 - t.team if t.team in [0, 1] else -1
	match t.kind:
		Kind.KEEP:
			winner = enemy_team
		Kind.HERO:
			t.deaths += 1
			t.respawn = Cfg.respawn_time(t.level)
			team_kills[enemy_team] += 1
			killer = _hero_killer(t)
			if killer != null:
				killer.kills += 1
				earn(killer, Cfg.hero_kill_bounty(t.level))
				for id in t.hurt_by:
					if id != killer.id and t.hurt_by[id] > time - Cfg.ASSIST_TIME:
						ents[id].assists += 1
						earn(ents[id], Cfg.hero_kill_bounty(t.level) * Cfg.ASSIST_SHARE)
			_share_xp(t.pos, enemy_team, Cfg.hero_kill_xp(t.level))
		Kind.TOWER:
			for h: Ent in ents.values():
				if h.kind == Kind.HERO and h.team == enemy_team:
					earn(h, Cfg.BUILDINGS["tower"]["team_bounty"])
			_share_xp(t.pos, enemy_team, t.xp_reward)
		Kind.LEVY, Kind.WORKER, Kind.SOLDIER:
			if killer != null:
				earn(killer, t.bounty)
			_share_xp(t.pos, enemy_team, t.xp_reward)
		Kind.CREEP:
			if last != null and last.team in [0, 1]:
				if killer != null:
					earn(killer, t.bounty)
				else:
					gold[last.team] += t.bounty
				_share_xp(t.pos, last.team, t.xp_reward)
		Kind.STRUCT:
			map.occupy(t.pos, path_block(Kind.STRUCT, t.sub), false)
			gold[enemy_team] += t.bounty
			_share_xp(t.pos, enemy_team, t.xp_reward)


func _share_xp(at: Vector2, team: int, amount: float) -> void:
	var near := []
	for h: Ent in ents.values():
		if h.kind == Kind.HERO and h.team == team and h.alive and h.pos.distance_to(at) < Cfg.XP_RANGE:
			near.append(h)
	if near.is_empty():
		return
	var each := amount / near.size()
	for h in near:
		_give_xp(h, each)


func _give_xp(h: Ent, amount: float) -> void:
	if h.level >= Cfg.MAX_LEVEL:
		return
	h.xp += amount
	while h.level < Cfg.MAX_LEVEL and h.xp >= Cfg.xp_to_next(h.level):
		h.xp -= Cfg.xp_to_next(h.level)
		h.level += 1
		h.points += 1
		_apply_hero_stats(h, false)
		events.append(["lvl", h.id])


func _follow_path(e: Ent, goal: Vector2, dt: float) -> bool:
	if e.pos.distance_to(goal) < 0.25:
		return true
	e.repath_timer -= dt
	if e.path.is_empty() or e.path_goal.distance_to(goal) > 1.0 or e.repath_timer <= 0.0:
		if map.line_clear(e.pos, goal):
			e.path = PackedVector2Array([goal])
		else:
			e.path = map.find_path(e.pos, goal)
		e.path_i = 0
		e.path_goal = goal
		e.repath_timer = 0.75
		if e.path.is_empty():
			return true
	if e.path_i >= e.path.size():
		return true
	var wp := e.path[e.path_i]
	if e.pos.distance_to(wp) < 0.3:
		e.path_i += 1
		if e.path_i >= e.path.size():
			return true
		wp = e.path[e.path_i]
	_move_toward(e, wp, dt, true)
	return false


func _move_toward(e: Ent, goal: Vector2, dt: float, _exact: bool) -> void:
	var d := goal - e.pos
	var dist := d.length()
	if dist < 0.01:
		return
	e.facing = d.angle()
	if e.flags & Flag.ROOT:
		return
	var nxt := e.pos + d / dist * minf(dist, e.speed * e.pace * dt)
	if map.is_walkable(nxt):
		e.pos = nxt
		return
	var sx := Vector2(nxt.x, e.pos.y)
	var sy := Vector2(e.pos.x, nxt.y)
	if map.is_walkable(sx):
		e.pos = sx
	elif map.is_walkable(sy):
		e.pos = sy
	elif not map.is_walkable(e.pos):
		e.pos = nxt


# Pushes apart units that overlap, and out of buildings. Units are sorted into strips so that each is only held against its neighbours.
func _separate() -> void:
	var strips := {}
	var statics := {}
	for e: Ent in ents.values():
		if not e.alive or e.kind == Kind.CREEP or not e.motion.is_empty():
			continue
		if e.kind in FIXED_KINDS:
			for x in range(int((e.pos.x - e.radius - 1.0) / STRIP), int((e.pos.x + e.radius + 1.0) / STRIP) + 1):
				statics.get_or_add(x, []).append(e)
		else:
			strips.get_or_add(int(e.pos.x / STRIP), []).append(e)
	for x in strips:
		var here: Array = strips[x]
		var near: Array = here + strips.get(x + 1, [])
		for i in here.size():
			var a: Ent = here[i]
			for j in range(i + 1, near.size()):
				var b: Ent = near[j]
				var d := b.pos - a.pos
				var min_d := a.radius + b.radius
				if absf(d.y) >= min_d or absf(d.x) >= min_d:
					continue
				var l := d.length()
				if l < min_d and l > 0.0001:
					var push := d / l * (min_d - l) * 0.5
					if map.is_walkable(a.pos - push):
						a.pos -= push
					if map.is_walkable(b.pos + push):
						b.pos += push
			for s: Ent in statics.get(x, []):
				var d := a.pos - s.pos
				var min_d := a.radius + s.radius
				if absf(d.x) < min_d and absf(d.y) < min_d:
					var l := d.length()
					if l < min_d and l > 0.0001:
						a.pos = s.pos + d / l * min_d


func launch(projectile: Dictionary) -> void:
	projectile["id"] = _next_projectile
	_next_projectile += 1
	projectiles.append(projectile)


func _update_projectiles(dt: float) -> void:
	var keep := []
	var count := projectiles.size()
	for i in count:
		var p: Dictionary = projectiles[i]
		if p.has("step"):
			if Abilities.fly(self, p, dt):
				keep.append(p)
			continue
		var t: Ent = ents.get(p["target"])
		if t == null or not t.alive:
			continue
		var d: Vector2 = t.pos - p["pos"]
		var step_len: float = p["speed"] * dt
		if d.length() <= step_len + t.radius:
			var kind := "magic" if p["magic"] else "physical"
			damage(t, p["dmg"], p["src"], kind, Hit.ATTACK)
			if p.get("splash", 0.0) > 0.0:
				events.append(["splash", t.pos.x, t.pos.y, p["splash"], p["magic"]])
				for o: Ent in ents.values():
					if o != t and o.alive and o.team == t.team and o.kind != Kind.MINE and o.pos.distance_to(t.pos) < p["splash"]:
						damage(o, p["dmg"] * 0.5, p["src"], kind, Hit.PROC)
		else:
			p["pos"] = p["pos"] + d.normalized() * step_len
			keep.append(p)
	# Hits can launch more: those were added behind the ones just gone through.
	projectiles = keep + projectiles.slice(count)


func _spawn_worker(team: int, pos: Vector2) -> Ent:
	var w: Dictionary = Cfg.WORKER
	var e := _add(Kind.WORKER, team, pos)
	e.sub = "worker"
	e.max_hp = w["hp"]; e.hp = e.max_hp; e.speed = w["speed"]; e.armor = w["armor"]; e.radius = w["radius"]
	e.sight = w["sight"]; e.bounty = w["bounty"]; e.xp_reward = w["xp"]
	return e


func _spawn_soldier(team: int, role: String, pos: Vector2) -> Ent:
	var faction: String = factions[team]
	var u := Cfg.soldier(faction, role)
	var e := _add(Kind.SOLDIER, team, pos)
	e.sub = role
	e.max_hp = u["hp"]; e.hp = e.max_hp; e.dmg = u["dmg"]; e.atk_range = u["range"]; e.atk_cd = u["atk_cd"]
	e.speed = u["speed"] * Cfg.FACTION_PERKS[faction].get("soldier_speed", 1.0)
	e.armor = u["armor"]; e.radius = u["radius"]; e.sight = u["sight"]; e.bounty = u["bounty"]; e.xp_reward = u["xp"]
	e.ranged = u.get("ranged", false)
	e.proj_speed = u.get("proj_speed", 12.0)
	e.splash = u.get("splash", 0.0)
	e.vs_struct = u.get("vs_struct", 1.0)
	e.magic = role == "siege" and faction == "covenant"
	if role == "support" and Cfg.SUPPORT_ROLE[faction]["kind"] == "arcane":
		e.magic = true
		e.splash = Cfg.SUPPORT_ROLE[faction]["splash"]
	_add_passive_stats(e, 1)
	Abilities.refresh(e)
	return e


func spawn_summon(master: Ent, key: String, pos: Vector2, life: float, rank: int) -> Ent:
	var u := Cfg.summon(key)
	var e := _add(Kind.SUMMON, master.team, pos)
	e.sub = key
	e.owner = master.id
	e.life = life
	e.facing = master.facing
	e.max_hp = Abilities.val(u["hp"], rank)
	e.hp = e.max_hp
	e.dmg = Abilities.val(u["dmg"], rank)
	e.armor = Abilities.val(u.get("armor", 0.0), rank)
	e.atk_range = u.get("range", 1.0)
	e.atk_cd = u.get("atk_cd", 1.0)
	e.speed = u.get("speed", 3.2)
	e.radius = u.get("radius", 0.35)
	e.ranged = u.get("ranged", false)
	e.magic = u.get("magic", false)
	e.sight = 7.0
	return e


# A summoned creature fights whatever its master fights, or anything close, and otherwise keeps to heel.
func _summon_ai(e: Ent, dt: float) -> void:
	e.life -= dt
	var master: Ent = ents.get(e.owner)
	if e.life <= 0.0 or master == null:
		_kill(e)
		return
	var t := _valid_target(master) if master.alive else null
	if t == null or t.pos.distance_to(e.pos) > 8.0:
		t = _valid_target(e)
		if t == null:
			t = nearest_enemy(e, 6.0, false)
	e.target_id = t.id if t != null else -1
	if t != null and _in_range(e, t):
		_attack(e, t)
	elif e.speed > 0.0 and t != null:
		_follow_path(e, t.pos, dt)
	elif e.speed > 0.0 and master.alive and e.pos.distance_to(master.pos) > 2.2:
		_follow_path(e, master.pos, dt)


func place_struct(team: int, key: String, pos: Vector2) -> Ent:
	var b: Dictionary = Cfg.STRUCTURES[key]
	var e := _add(Kind.STRUCT, team, pos)
	e.sub = key
	e.max_hp = b["hp"] * Cfg.FACTION_PERKS[factions[team]].get("struct_hp", 1.0)
	e.hp = e.max_hp * 0.1
	e.armor = b["armor"]
	e.radius = b["radius"]
	e.sight = 8.0
	e.progress = 0.0
	e.bounty = b["cost"] * 0.5
	e.xp_reward = 60.0
	e.facing = (Vector2(map.w / 2.0, map.h / 2.0) - pos).angle()
	if key == "tower":
		e.dmg = b["dmg"]; e.atk_range = b["range"]; e.atk_cd = b["atk_cd"]; e.ranged = true; e.proj_speed = b["proj_speed"]
	map.occupy(pos, path_block(Kind.STRUCT, key), true)
	return e


static func hero_spawn(team: int) -> Vector2:
	return Cfg.BASE_POS[team] + (Vector2(4.0, -4.0) if team == 0 else Vector2(-4.0, 4.0))


func obstacles() -> Array:
	var out := [[hero_spawn(0), Cfg.HERO_SPAWN_CLEAR], [hero_spawn(1), Cfg.HERO_SPAWN_CLEAR]]
	for e: Ent in ents.values():
		if e.alive and e.kind in [Kind.STRUCT, Kind.KEEP, Kind.TOWER, Kind.MINE]:
			out.append([e.pos, footprint(e.kind, e.sub, e.radius)])
	return out


# How much of a building blocks movement: a little inside its placement footprint, so units can pass
# between buildings that stand at the minimum spacing.
static func path_block(kind: int, sub: String) -> float:
	match kind:
		Kind.KEEP:
			return Cfg.STRUCT_SIZE["keep"] * 0.36
		Kind.MINE:
			return Cfg.MINE_RADIUS
	return Cfg.STRUCT_SIZE[sub] * 0.4


static func footprint(kind: int, sub: String, radius: float) -> float:
	match kind:
		Kind.KEEP:
			return Cfg.STRUCT_SIZE["keep"] * 0.7
		Kind.STRUCT:
			return Cfg.STRUCT_SIZE[sub] * 0.5
		Kind.MINE:
			return Cfg.MINE_RADIUS + 0.6
	return radius


static func can_place(m: MapData, team: int, key: String, pos: Vector2, blockers: Array) -> bool:
	var r: float = Cfg.STRUCT_SIZE[key] * 0.5
	if pos.distance_to(Cfg.BASE_POS[team]) > Cfg.BUILD_RADIUS:
		return false
	for dx in [-r, 0.0, r]:
		for dy in [-r, 0.0, r]:
			var p := pos + Vector2(dx, dy)
			if not m.is_walkable(p) or m.tile_at(int(p.x), int(p.y)) == MapData.T_PATH:
				return false
	for b in blockers:
		if pos.distance_to(b[0]) < r + float(b[1]) + 1.0:
			return false
	return true


func supply_used(team: int) -> int:
	var n := 0
	for e: Ent in ents.values():
		if e.alive and e.team == team:
			if e.kind == Kind.WORKER:
				n += Cfg.WORKER["supply"]
			elif e.kind == Kind.SOLDIER:
				n += Cfg.SOLDIERS[e.sub]["supply"]
	return n


# Supply in use plus what is already queued, which is what a new order must fit under.
func supply_reserved(team: int) -> int:
	var n := supply_used(team)
	for e: Ent in ents.values():
		if e.alive and e.team == team and not e.queue.is_empty():
			for key in e.queue:
				n += int(unit_cost(key)["supply"])
	return n


func supply_cap(team: int) -> int:
	var cap := Cfg.KEEP_SUPPLY
	for e: Ent in ents.values():
		if e.alive and e.team == team and e.kind == Kind.STRUCT and e.sub == "supply" and e.progress >= 1.0:
			cap += Cfg.STRUCTURES["supply"]["supply"]
	return mini(cap, Cfg.MAX_SUPPLY)


func mine_of(team: int) -> Ent:
	for e: Ent in ents.values():
		if e.kind == Kind.MINE and int(e.spawn.x) == team:
			return e
	return null


func structs(team: int, key: String, finished_only := false) -> Array:
	var out := []
	for e: Ent in ents.values():
		if e.alive and e.team == team and e.kind == Kind.STRUCT and e.sub == key and (e.progress >= 1.0 or not finished_only):
			out.append(e)
	return out


static func unit_cost(key: String) -> Dictionary:
	return Cfg.WORKER if key == "worker" else Cfg.SOLDIERS[key]


func _owned(team: int, id: int, kinds: Array) -> Ent:
	var e: Ent = ents.get(id)
	if e == null or not e.alive or e.team != team or not e.kind in kinds:
		return null
	return e


func _commander_command(team: int, cmd: Dictionary) -> void:
	match String(cmd.get("t", "")):
		"order":
			var units := []
			for id in cmd.get("ids", []):
				var u := _owned(team, int(id), UNIT_KINDS)
				if u != null:
					units.append(u)
			_order_units(team, units, String(cmd.get("o", "move")), Vector2(float(cmd.get("x", 0.0)), float(cmd.get("y", 0.0))),
				int(cmd.get("target", -1)), bool(cmd.get("q", false)))
		"train":
			var b := _owned(team, int(cmd.get("b", -1)), [Kind.KEEP, Kind.STRUCT])
			var key := String(cmd.get("u", ""))
			if b == null or b.progress < 1.0 or b.queue.size() >= Cfg.QUEUE_MAX:
				return
			if not ((b.kind == Kind.KEEP and key == "worker") or (b.sub == "barracks" and key in Cfg.ROLE_KEYS)):
				return
			var cost: float = unit_cost(key)["cost"]
			if gold[team] < cost or supply_reserved(team) + int(unit_cost(key)["supply"]) > supply_cap(team):
				return
			gold[team] -= cost
			b.queue.append(key)
		"cancel":
			var b := _owned(team, int(cmd.get("b", -1)), [Kind.KEEP, Kind.STRUCT])
			if b == null:
				return
			if b.research != "":
				gold[team] += Cfg.UPGRADES[b.research]["costs"][upgrades[team][b.research]]
				b.research = ""
				b.research_t = 0.0
			elif not b.queue.is_empty():
				gold[team] += unit_cost(b.queue.pop_back())["cost"]
				if b.queue.is_empty():
					b.queue_t = 0.0
		"build":
			var key := String(cmd.get("s", ""))
			var pos := Vector2(float(cmd.get("x", 0.0)), float(cmd.get("y", 0.0)))
			if not Cfg.STRUCTURES.has(key) or gold[team] < Cfg.STRUCTURES[key]["cost"] or not can_place(map, team, key, pos, obstacles()):
				return
			var workers := []
			for id in cmd.get("ids", []):
				var w := _owned(team, int(id), [Kind.WORKER])
				if w != null:
					workers.append(w)
			if workers.is_empty():
				return
			gold[team] -= Cfg.STRUCTURES[key]["cost"]
			var site := place_struct(team, key, pos)
			for w in workers:
				_set_task(w, "build", site.id)
		"research":
			var b := _owned(team, int(cmd.get("b", -1)), [Kind.STRUCT])
			var key := String(cmd.get("k", ""))
			if b == null or b.sub != "workshop" or b.progress < 1.0 or b.research != "" or not Cfg.UPGRADES.has(key):
				return
			var lvl: int = upgrades[team][key]
			var costs: Array = Cfg.UPGRADES[key]["costs"]
			if lvl >= costs.size() or gold[team] < costs[lvl] or _researching(team, key):
				return
			gold[team] -= costs[lvl]
			b.research = key
			b.research_t = 0.0
		"rally":
			var b := _owned(team, int(cmd.get("b", -1)), [Kind.KEEP, Kind.STRUCT])
			if b != null:
				b.rally = clamp_map(Vector2(float(cmd.get("x", 0.0)), float(cmd.get("y", 0.0))))


func _researching(team: int, key: String) -> bool:
	for b in structs(team, "workshop"):
		if b.research == key:
			return true
	return false


func _order_units(team: int, units: Array, o: String, pos: Vector2, target_id: int, queue := false) -> void:
	var t: Ent = ents.get(target_id)
	pos = clamp_map(pos)
	for i in units.size():
		var u: Ent = units[i]
		var spot := pos + _formation(i, units.size())
		if u.kind == Kind.WORKER:
			if o == "mine" and t != null and t.kind == Kind.MINE:
				_set_task(u, "mine", t.id)
				continue
			if o == "build" and t != null and t.kind == Kind.STRUCT and t.team == team and t.progress < 1.0:
				_set_task(u, "build", t.id)
				continue
			u.task = ""
			u.order = "idle" if o == "stop" else "move"
			u.order_pos = spot
			u.path = PackedVector2Array()
			continue
		if queue and u.order != "idle" and o != "stop":
			u.queued.append([o, spot, target_id])
			continue
		u.queued.clear()
		_apply_order(u, o, spot, t)


func _apply_order(u: Ent, o: String, spot: Vector2, t: Ent) -> void:
	u.path = PackedVector2Array()
	match o:
		"attack":
			if t != null and t.alive and t.team != u.team and t.kind != Kind.MINE:
				u.order = "attack"
				u.target_id = t.id
			else:
				u.order = "move"
				u.order_pos = spot
		"amove":
			u.order = "amove"
			u.order_pos = spot
			u.target_id = -1
		"stop":
			u.order = "idle"
			u.target_id = -1
		_:
			u.order = "move"
			u.order_pos = spot
			u.target_id = -1


func _finish_order(e: Ent) -> void:
	e.order = "idle"
	if not e.queued.is_empty():
		var q: Array = e.queued.pop_front()
		_apply_order(e, q[0], q[1], ents.get(q[2]))


func _formation(i: int, n: int) -> Vector2:
	if n <= 1:
		return Vector2.ZERO
	var cols := ceili(sqrt(float(n)))
	return Vector2(i % cols - (cols - 1) * 0.5, i / cols - (ceili(float(n) / cols) - 1) * 0.5) * 0.9


func _set_task(w: Ent, task: String, id: int) -> void:
	w.task = task
	w.task_id = id
	w.task_timer = 0.0
	w.order = "idle"
	w.path = PackedVector2Array()


func _worker_ai(e: Ent, dt: float) -> void:
	match e.task:
		"build":
			var site: Ent = ents.get(e.task_id)
			if site == null or not site.alive or site.progress >= 1.0:
				var mine := mine_of(e.team)
				_set_task(e, "mine", mine.id if mine != null else -1)
				return
			if e.pos.distance_to(site.pos) > site.radius + e.radius + 0.5:
				_follow_path(e, site.pos, dt)
			else:
				e.facing = (site.pos - e.pos).angle()
				_builders[site.id] = _builders.get(site.id, 0) + 1
		"mine":
			var mine: Ent = ents.get(e.task_id)
			var keep := _keep(e.team)
			if mine == null or keep == null:
				e.task = ""
				return
			if e.carry > 0.0:
				if e.pos.distance_to(keep.pos) > keep.radius + e.radius + 0.6:
					_follow_path(e, keep.pos, dt)
				else:
					gold[e.team] += e.carry
					gold_mined[e.team] += e.carry
					e.carry = 0.0
			elif e.pos.distance_to(mine.pos) > mine.radius + e.radius + 0.5:
				_follow_path(e, mine.pos, dt)
			else:
				e.facing = (mine.pos - e.pos).angle()
				e.task_timer += dt
				if e.task_timer >= Cfg.MINE_TIME:
					e.task_timer = 0.0
					e.carry = Cfg.MINE_LOAD
		_:
			if e.order == "move" and _follow_path(e, e.order_pos, dt):
				e.order = "idle"


func _soldier_ai(e: Ent, dt: float) -> void:
	var role: Dictionary = Cfg.SUPPORT_ROLE[e.faction]
	if e.sub == "support" and role["kind"] == "heal":
		e.heal_t = maxf(0.0, e.heal_t - dt)
		if e.heal_t <= 0.0:
			var best: Ent = null
			var worst := 0.98
			for o: Ent in ents.values():
				if o.alive and o.team == e.team and o.kind in [Kind.SOLDIER, Kind.HERO, Kind.LEVY, Kind.WORKER] \
						and o.pos.distance_to(e.pos) < e.atk_range and o.hp / o.max_hp < worst:
					worst = o.hp / o.max_hp
					best = o
			if best != null:
				heal(best, role["amount"], e.id)
				e.heal_t = e.atk_cd
				e.facing = (best.pos - e.pos).angle()
				events.append(["heal", e.id, best.id])
				if e.order == "idle":
					return
	_unit_act(e, dt, e.sight * 0.8)


func _struct_ai(e: Ent, dt: float) -> void:
	if e.progress < 1.0:
		return
	match e.sub:
		"tower":
			_tower_ai(e)
		"shrine":
			e.heal_t -= dt
			if e.heal_t <= 0.0:
				e.heal_t = 1.0
				var b: Dictionary = Cfg.STRUCTURES["shrine"]
				for o: Ent in ents.values():
					if o.alive and o.team == e.team and o.kind in [Kind.SOLDIER, Kind.HERO, Kind.LEVY, Kind.WORKER] \
							and o.pos.distance_to(e.pos) < b["heal_radius"]:
						o.hp = minf(o.max_hp, o.hp + b["heal"])
		"workshop":
			if e.research != "":
				e.research_t += dt
				if e.research_t >= Cfg.UPGRADES[e.research]["time"]:
					upgrades[e.team][e.research] += 1
					events.append(["upgrade", e.id, e.research])
					e.research = ""
					e.research_t = 0.0
		"barracks":
			_production(e, dt)


func _production(e: Ent, dt: float) -> void:
	if e.queue.is_empty():
		return
	var key: String = e.queue[0]
	var info := unit_cost(key)
	if e.queue_t <= 0.0 and supply_used(e.team) + int(info["supply"]) > supply_cap(e.team):
		return
	e.queue_t += dt
	if e.queue_t < info["time"]:
		return
	e.queue.pop_front()
	e.queue_t = 0.0
	var toward := e.rally if e.rally != Vector2.INF else Vector2(map.w / 2.0, map.h / 2.0)
	var out := e.pos + (toward - e.pos).normalized() * (e.radius + 0.9)
	var u := _spawn_worker(e.team, out) if key == "worker" else _spawn_soldier(e.team, key, out)
	events.append(["trained", e.id, u.id])
	if key == "worker":
		var mine := mine_of(e.team)
		if e.rally == Vector2.INF and mine != null:
			_set_task(u, "mine", mine.id)
		elif e.rally != Vector2.INF:
			u.order = "move"
			u.order_pos = e.rally
	elif e.rally != Vector2.INF:
		u.order = "amove"
		u.order_pos = e.rally


func _construct(site: Ent, workers: int, dt: float) -> void:
	if not site.alive or site.progress >= 1.0:
		return
	var step_frac := dt / float(Cfg.STRUCTURES[site.sub]["time"]) * (1.0 + 0.5 * (workers - 1))
	step_frac = minf(step_frac, 1.0 - site.progress)
	site.progress += step_frac
	site.hp = minf(site.max_hp, site.hp + site.max_hp * 0.9 * step_frac)
	if site.progress >= 1.0:
		site.progress = 1.0
		events.append(["built", site.id])


func _queue_frac(e: Ent) -> float:
	if e.queue.is_empty():
		return 0.0
	return e.queue_t / float(unit_cost(e.queue[0])["time"])


func _research_frac(e: Ent) -> float:
	if e.research == "":
		return 0.0
	return e.research_t / float(Cfg.UPGRADES[e.research]["time"])


const ENT_STRIDE := 15
const PROJ_KINDS := ["arrow", "tower", "bolt", "shell", "ability"]
const PROJ_STRIDE := 8


static func _shown_flags(e: Ent) -> int:
	return e.flags | (Flag.STUN if e.stun > 0.0 else 0) | (Flag.RECALL if e.recall > 0.0 else 0) | (0 if e.motion.is_empty() else Flag.DASH) \
		| (0 if e.casting.is_empty() else Flag.CAST)


# id, ability code, team, shape, x, y, direction, size (see Abilities.size_of), seconds left
static func _zone_row(z: Dictionary) -> Array:
	var size := Abilities.size_of(z["step"], z["ctx"]["rank"])
	return [z["id"], z["ctx"]["code"], z["ctx"]["team"], z["step"].get("shape", "circle"), z["at"].x, z["at"].y, z["ctx"]["dir"].angle(),
		size.x, size.y, z["left"]]


func snapshot() -> Dictionary:
	# id, kind, team, x, y, facing, hp, max_hp, alive, stunned, radius, sub, progress (workers: 1 carrying, -1 idle), flags, shield
	var list := PackedFloat32Array()
	var queues := {}
	for e: Ent in ents.values():
		var prog := e.progress
		if e.kind == Kind.WORKER:
			prog = 1.0 if e.carry > 0.0 else (-1.0 if e.task == "" and e.order == "idle" else 0.0)
		list.append_array([e.id, e.kind, e.team, e.pos.x, e.pos.y, e.facing, e.hp, e.max_hp,
			1.0 if e.alive else 0.0, 1.0 if e.stun > 0.0 else 0.0, e.radius, SUB_KEYS.find(e.sub), prog, _shown_flags(e), e.shield])
		if not e.queue.is_empty() or e.research != "":
			queues[e.id] = [e.queue.duplicate(), _queue_frac(e), e.research, _research_frac(e)]
	var cmd := []
	for team in 2:
		cmd.append([gold[team], supply_reserved(team), supply_cap(team), upgrades[team]["weapons"], upgrades[team]["armor"],
			commander_peer[team]])
	var heroes := []
	for e: Ent in ents.values():
		if e.kind == Kind.HERO:
			heroes.append([e.id, e.slot, e.peer, e.hero_name, e.cls, e.level, e.xp, Cfg.xp_to_next(e.level),
				e.gold, e.mana, e.max_mana, e.cds[0], e.respawn, e.kills, e.deaths, e.team, e.cds.duplicate(), e.ranks.duplicate(), e.points,
				e.items.duplicate(), e.item_cds.duplicate(), e.status.map(func(st: Dictionary) -> Array: return [st["id"], st["left"], st["n"]]),
				e.assists, [e.casting["code"], e.casting["left"]] if not e.casting.is_empty() else [], e.dmg + e.mods.get("dmg", 0.0),
				e.armor + e.mods.get("armor", 0.0), Abilities.power(e), can_shop(e), e.damage_done])
	# id, x, y, kind, team, shooter, target, ability code
	var projs := PackedFloat32Array()
	for p in projectiles:
		projs.append_array([p["id"], p["pos"].x, p["pos"].y, PROJ_KINDS.find(p["kind"]), p["team"], p["src"], p["target"], p.get("code", -1)])
	var snap := {"time": time, "tick": tick, "ents": list, "heroes": heroes, "projs": projs,
		"events": events, "winner": winner, "kills": team_kills.duplicate(), "next_wave": next_wave,
		"cmd": cmd, "queues": queues, "zones": zones.map(_zone_row)}
	events = []
	return snap
