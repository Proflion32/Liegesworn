extends RefCounted

# What a bot hero buys: whatever adds most, for its price, to the damage it deals and the punishment it takes, given how
# the heroes it is up against deal theirs.

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Abilities = preload("res://scripts/abilities.gd")
const Items = preload("res://scripts/items.gd")
const Sense = preload("res://scripts/bot_sense.gd")

const DRAUGHT := "draught"
const DRAUGHT_UNTIL_LEVEL := 9
# How long after its cooldown an ability is cast, on average, and how long a hero stands in a fight.
const LATE := 2.5
const FIGHT_SECS := 6.0
# How much of a fight goes by in attacking, and how many enemies an ability with some reach around it hits.
const SWINGING := 0.45
const CAUGHT := 1.6
const WIDE := 1.5
# What an item does beyond its stats, as a share of damage and of toughness.
const BEYOND := {
	"greatblade": Vector2(0.1, 0.0), "tome": Vector2(0.08, 0.0), "horn": Vector2(0.04, 0.06), "plate": Vector2(0.0, 0.08),
	"veil": Vector2(0.0, 0.08), "glass": Vector2(0.0, 0.1),
}


static func visit(sim: Sim, e: Sim.Ent) -> void:
	for i in Items.SLOTS * 2:
		var key := wanted(sim, e)
		if key == "" or not sim.buy(e, key):
			break
		if key == e.bot_goal:
			e.bot_goal = ""
	if e.level < DRAUGHT_UNTIL_LEVEL and e.items.size() < Items.SLOTS and not DRAUGHT in e.items and e.gold >= Items.ALL[DRAUGHT]["cost"]:
		sim.buy(e, DRAUGHT)


# The item it is saving for, or the next piece of it while the whole is out of reach.
static func wanted(sim: Sim, e: Sim.Ent) -> String:
	if e.bot_goal == "":
		e.bot_goal = _best(sim, e)
	if e.bot_goal == "" or e.gold >= Items.price(e.bot_goal, e.items)[0]:
		return e.bot_goal
	var need: Array = Items.ALL[e.bot_goal].get("from", []).duplicate()
	for part in e.items:
		need.erase(part)
	return need[0] if not need.is_empty() and e.items.size() - e.items.count("") < Items.SLOTS else e.bot_goal


static func _best(sim: Sim, e: Sim.Ent) -> String:
	var n: Dictionary = sim.bots[e.team]
	var foes := sim.heroes(1 - e.team)
	var target := foes[0]
	var taken := Vector2.ZERO
	for o in foes:
		taken += _output(o, e, {})
		if o.earned > target.earned:
			target = o
	taken /= taken.x + taken.y
	var full := e.items.size() - e.items.count("") >= Items.SLOTS
	var guard: float = n["guard_" + e.cls]
	var before := _strength(e, target, taken, {})
	var best := ""
	var most := 0.0
	for key in Items.ALL:
		var item: Dictionary = Items.ALL[key]
		var deal := Items.price(key, e.items)
		if (not item.has("from") and key != "boots") or (full and deal[1].is_empty()) or (key in e.items and (key == "boots" or item.has("passive") or item.has("active"))):
			continue
		if item["tag"] == ("attack" if e.cls == "mage" else "magic"):
			continue
		var stats: Dictionary = item["stats"].duplicate()
		for at in deal[1]:
			for stat in Items.ALL[e.items[at]]["stats"]:
				stats[stat] = stats.get(stat, 0.0) - Items.ALL[e.items[at]]["stats"][stat]
		var gain: Vector2 = _strength(e, target, taken, stats) - before + BEYOND.get(key, Vector2.ZERO)
		var worth: float = (gain.x * (1.0 - guard) + gain.y * guard + stats.get("speed", 0.0) * n["haste_worth"]) / pow(deal[0], n["thrift"])
		if worth > most:
			most = worth
			best = key
	return best


# The logarithms of a hero's damage and toughness with some more stats, so that a tenth more of either counts the same.
static func _strength(e: Sim.Ent, target: Sim.Ent, taken: Vector2, more: Dictionary) -> Vector2:
	var dealt := _output(e, target, more)
	var blows := _blows(e, more)
	var life: float = e.max_hp + more.get("hp", 0.0) + (e.hp_regen + more.get("hp_regen", 0.0)) * FIGHT_SECS \
		+ blows * (e.base_mods.get("lifesteal", 0.0) + more.get("lifesteal", 0.0)) * FIGHT_SECS
	var through: float = taken.x * (1.0 - Cfg.armor_reduction(e.armor + more.get("armor", 0.0))) \
		+ taken.y * (1.0 - Cfg.armor_reduction(e.resist + more.get("resist", 0.0)))
	return Vector2(log(dealt.x + dealt.y), log(life / through))


static func _blows(e: Sim.Ent, more: Dictionary) -> float:
	return (e.dmg + more.get("dmg", 0.0)) \
		* (1.0 + e.base_mods.get("haste", 0.0) + more.get("haste", 0.0)) / e.atk_cd * SWINGING


# The physical and magic damage a hero deals to another each second, with some more stats.
static func _output(e: Sim.Ent, t: Sim.Ent, more: Dictionary) -> Vector2:
	var out := Vector2(_blows(e, more) * (1.0 - Cfg.armor_reduction(t.armor)), 0.0)
	var held := [e.dmg, e.power]
	e.dmg += more.get("dmg", 0.0)
	e.power += more.get("power", 0.0)
	for slot in 4:
		if e.ranks[slot] == 0:
			continue
		var info := Abilities.slot_info(e, slot)
		var every: float = Abilities.val(info[0]["cd"], info[2]) * (1.0 - minf(Cfg.MAX_CDR, e.cdr + more.get("cdr", 0.0))) + LATE
		for hit in Sense.hits_of(info[0], info[1], info[2]):
			var share: float = hit["share"] * (CAUGHT if hit["size"].x >= WIDE and not hit["stops"] else 1.0)
			for eff in hit["effects"]:
				if eff["do"] == "damage":
					var hurt := Abilities.amount(eff, e, t, info[2]) * share / every
					if eff.get("kind", "magic") == "physical":
						out.x += hurt * (1.0 - Cfg.armor_reduction(t.armor))
					else:
						out.y += hurt * (1.0 - Cfg.armor_reduction(t.resist))
	e.dmg = held[0]
	e.power = held[1]
	return out
