extends RefCounted

const TICK_RATE := 20
const TICK_DT := 1.0 / 20.0
const ATTACK_POINT := 0.15
const MELEE_SLACK := 0.6
const SNAPSHOT_EVERY := 2

const MAP_W := 104
const MAP_H := 104

const TEAM_NAMES := ["Blue", "Red"]
const TEAM_COLORS := [Color("#3b82f6"), Color("#ef4444")]
const TEAM_DARK := [Color("#1d4ed8"), Color("#b91c1c")]

const FACTIONS := {
	"bastion": {"name": "Oakhollow Crown", "theme": "theme_oakhollow"},
	"horde": {"name": "Emberhoof Clans", "theme": "theme_emberhoof"},
	"covenant": {"name": "Lanternwake Circle", "theme": "theme_lanternwake"},
}
const FACTION_KEYS := ["bastion", "horde", "covenant"]
const DEFAULT_FACTIONS := ["bastion", "horde"]
const Items = preload("res://scripts/items.gd")
const KITS := {
	"bastion": preload("res://scripts/kits/bastion.gd"),
	"horde": preload("res://scripts/kits/horde.gd"),
	"covenant": preload("res://scripts/kits/covenant.gd"),
}
# Every ability has a number that stands for it in snapshots: faction * 100 + class * 10 + slot for heroes, with the
# passive in slot 5, then soldiers' passives, then items.
const PASSIVE_SLOT := 5
const SOLDIER_CODE := 500
const ITEM_CODE := 1000

const BASE_POS := [Vector2(17, 87), Vector2(87, 17)]

const LANES := ["top", "mid", "bot"]
const LANE_PATHS := {
	"top": [Vector2(20, 82), Vector2(17, 39), Vector2(17, 17), Vector2(39, 17), Vector2(82, 20)],
	"mid": [Vector2(22, 82), Vector2(52, 52), Vector2(82, 22)],
	"bot": [Vector2(22, 84), Vector2(65, 87), Vector2(87, 87), Vector2(87, 65), Vector2(84, 22)],
}
# The lane that is to the red side what a lane is to the blue one.
const MIRRORED_LANE := {"top": "bot", "mid": "mid", "bot": "top"}
# Where a side's towers stand along each lane, counted from its own base.
const TOWER_FRACTIONS := [0.24, 0.44]

const AUTO_WAVE_FIRST := 12.0
const AUTO_WAVE_INTERVAL := 28.0
const AUTO_WAVE_PER_LANE := 5
# Levies hit buildings for one more time their damage for every so many seconds into the match.
const LEVY_SIEGE_TIME := 200.0

const FOUNTAIN_RADIUS := 6.5
const FOUNTAIN_HEAL_FRAC := 0.06
const XP_RANGE := 9.0
const PASSIVE_GOLD := 1.5
const SUDDEN_DEATH_AT := 1800.0
const SUDDEN_DEATH_DPS := 6.0

const HEROES_PER_TEAM := 5
const HERO_LANES := ["top", "top", "mid", "bot", "bot"]
const MAX_LEVEL := 18

const UNITS := {
	"levy": {"name": "Levy", "hp": 60.0, "dmg": 6.0, "range": 1.2, "atk_cd": 1.0, "speed": 2.7,
		"armor": 0.0, "sight": 6.0, "bounty": 14.0, "xp": 22.0, "radius": 0.3},
}

const BUILDINGS := {
	"keep": {"name": "Keep", "hp": 2000.0, "armor": 3.0, "radius": 2.2, "sight": 9.0},
	"tower": {"name": "Watchtower", "hp": 2200.0, "armor": 6.0, "dmg": 92.0, "range": 6.8,
		"atk_cd": 0.85, "radius": 1.0, "sight": 9.0, "xp": 120.0, "team_bounty": 120.0, "proj_speed": 16.0},
}

const HERO_CLASSES := {
	"tank": {"name": "Tank", "ranged": false, "radius": 0.42, "hp": 710.0, "hp_grow": 95.0,
		"mana": 255.0, "mana_grow": 29.0, "dmg": 56.0, "dmg_grow": 5.7, "range": 1.2,
		"atk_cd": 1.25, "speed": 3.0, "armor": 4.0, "armor_grow": 0.9, "hp_regen": 2.2, "mana_regen": 0.9, "power": 0.0, "power_grow": 3.0},
	"melee": {"name": "Melee DPS", "ranged": false, "radius": 0.38, "hp": 560.0, "hp_grow": 70.0,
		"mana": 275.0, "mana_grow": 31.0, "dmg": 64.0, "dmg_grow": 7.5, "range": 1.2,
		"atk_cd": 1.0, "speed": 3.25, "armor": 2.0, "armor_grow": 0.6, "hp_regen": 1.8, "mana_regen": 1.0, "power": 0.0, "power_grow": 3.0},
	"ranged": {"name": "Ranged DPS", "ranged": true, "proj_speed": 13.0, "radius": 0.36, "hp": 540.0,
		"hp_grow": 67.0, "mana": 300.0, "mana_grow": 34.0, "dmg": 56.0, "dmg_grow": 7.0, "range": 5.4,
		"atk_cd": 1.05, "speed": 3.05, "armor": 2.0, "armor_grow": 0.6, "hp_regen": 1.8, "mana_regen": 1.1, "power": 0.0, "power_grow": 3.0},
	"bruiser": {"name": "Bruiser", "ranged": false, "radius": 0.44, "hp": 675.0, "hp_grow": 91.0,
		"mana": 250.0, "mana_grow": 28.0, "dmg": 60.0, "dmg_grow": 6.5, "range": 1.3,
		"atk_cd": 1.2, "speed": 3.0, "armor": 3.0, "armor_grow": 0.85, "hp_regen": 2.4, "mana_regen": 0.8, "power": 0.0, "power_grow": 3.0},
	"mage": {"name": "Mage", "ranged": true, "proj_speed": 11.0, "radius": 0.36, "hp": 525.0,
		"hp_grow": 63.0, "mana": 400.0, "mana_grow": 50.0, "dmg": 46.0, "dmg_grow": 4.4, "range": 4.8,
		"atk_cd": 1.3, "speed": 2.95, "armor": 1.0, "armor_grow": 0.5, "hp_regen": 1.6, "mana_regen": 1.6, "power": 20.0, "power_grow": 7.0},
}
const CLASS_KEYS := ["tank", "melee", "ranged", "bruiser", "mage"]

const HERO_RESIST := 4.7
const MAX_CDR := 0.4
const MAX_DR := 0.75
const BASIC_RANKS := 5
const ULTIMATE_LEVELS := [6, 11, 16]
const SHOP_RADIUS := 12.0
const RECALL_TIME := 6.0
const ASSIST_TIME := 10.0
const ASSIST_SHARE := 0.4

const COMMANDER_SLOTS := [10, 11]
const START_GOLD := 250.0
const START_WORKERS := 3
const COMMANDER_INCOME := 1.0
const MINE_OFFSET := 11.5
const MINE_ANGLE := 100.0
const MINE_RADIUS := 1.6
const MINE_TIME := 1.6
const MINE_LOAD := 8.0
const BUILD_RADIUS := 24.0
const KEEP_SUPPLY := 10
const MAX_SUPPLY := 60
const QUEUE_MAX := 5

const WORKER := {"name": "Worker", "cost": 50.0, "time": 12.0, "supply": 1, "hp": 140.0, "speed": 3.1,
	"armor": 0.0, "radius": 0.3, "sight": 6.0, "bounty": 20.0, "xp": 20.0, "height": 1.25,
	"desc": "Mines gold and raises buildings."}

const SOLDIERS := {
	"melee": {"cost": 75.0, "time": 18.0, "supply": 2, "hp": 280.0, "dmg": 19.0, "range": 1.2, "atk_cd": 1.0,
		"speed": 2.9, "armor": 2.0, "radius": 0.34, "sight": 7.0, "bounty": 28.0, "xp": 36.0, "height": 1.4},
	"ranged": {"cost": 90.0, "time": 20.0, "supply": 2, "hp": 185.0, "dmg": 17.0, "range": 5.0, "atk_cd": 1.15,
		"speed": 2.9, "armor": 0.0, "radius": 0.32, "sight": 8.0, "bounty": 30.0, "xp": 36.0, "height": 1.35,
		"ranged": true, "proj_speed": 13.0},
	"tank": {"cost": 125.0, "time": 26.0, "supply": 3, "hp": 520.0, "dmg": 15.0, "range": 1.3, "atk_cd": 1.3,
		"speed": 2.6, "armor": 5.0, "radius": 0.42, "sight": 7.0, "bounty": 40.0, "xp": 50.0, "height": 1.6},
	"support": {"cost": 100.0, "time": 22.0, "supply": 2, "hp": 175.0, "dmg": 10.0, "range": 4.5, "atk_cd": 1.4,
		"speed": 2.9, "armor": 0.0, "radius": 0.32, "sight": 8.0, "bounty": 30.0, "xp": 36.0, "height": 1.35,
		"ranged": true, "proj_speed": 12.0},
	"elite": {"cost": 210.0, "time": 34.0, "supply": 4, "hp": 900.0, "dmg": 46.0, "range": 1.3, "atk_cd": 1.1,
		"speed": 3.0, "armor": 4.0, "radius": 0.45, "sight": 8.0, "bounty": 60.0, "xp": 80.0, "height": 1.75},
	"siege": {"cost": 180.0, "time": 30.0, "supply": 3, "hp": 300.0, "dmg": 48.0, "range": 7.5, "atk_cd": 2.6,
		"speed": 2.4, "armor": 1.0, "radius": 0.4, "sight": 9.0, "bounty": 45.0, "xp": 60.0, "height": 1.5,
		"ranged": true, "proj_speed": 9.0, "splash": 1.3, "vs_struct": 2.5},
}
const ROLE_KEYS := ["melee", "ranged", "tank", "support", "elite", "siege"]

const FACTION_UNITS := {
	"bastion": {"worker": "worker", "melee": "pikeman", "ranged": "crossbow", "tank": "shieldbearer", "support": "cleric",
		"elite": "lancer", "siege": "sapper"},
	"horde": {"worker": "worker", "melee": "brawler", "ranged": "spearthrower", "tank": "charger", "support": "drummer",
		"elite": "ravager", "siege": "hurler"},
	"covenant": {"worker": "worker", "melee": "ravenblade", "ranged": "owlarcher", "tank": "catknight", "support": "mothmage",
		"elite": "shadowblade", "siege": "hexcaster"},
}
const UNIT_NAMES := {
	"bastion": {"worker": "Mason", "melee": "Pikeman", "ranged": "Crossbowman",
		"tank": "Shieldbearer", "support": "Cleric", "elite": "Lancer", "siege": "Sapper"},
	"horde": {"worker": "Hauler", "melee": "Brawler", "ranged": "Spearthrower",
		"tank": "Hammer Charger", "support": "War Drummer", "elite": "Ravager", "siege": "Boulder Hurler"},
	"covenant": {"worker": "Lamplighter", "melee": "Ravenblade", "ranged": "Nightwatch Arbalest",
		"tank": "Violet Knight", "support": "Moon Mage", "elite": "Shadowblade", "siege": "Hexcaster"},
}
const SUPPORT_ROLE := {
	"bastion": {"kind": "heal", "amount": 18.0, "desc": "Heals the most wounded ally nearby."},
	"horde": {"kind": "warcry", "radius": 5.0, "bonus": 0.15, "desc": "Drums give nearby allies +15% damage."},
	"covenant": {"kind": "arcane", "splash": 1.4, "desc": "Magic bolts ignore armour and splash nearby foes."},
}
const ROLE_DESC := {
	"melee": "Sturdy frontline fighter.",
	"ranged": "Fires from range; fragile up close.",
	"tank": "Heavily armoured, soaks damage and towers.",
	"elite": "Costly champion that wins close fights.",
	"siege": "Long-range splash, deals 2.5x damage to buildings.",
}
const FACTION_PERKS := {
	"bastion": {"desc": "Hearthlight: buildings have +8% health.", "struct_hp": 1.08},
	"horde": {"desc": "Warpath: soldiers deal +7% damage.", "soldier_dmg": 1.07},
	"covenant": {"desc": "Lanternstep: soldiers move 12% faster.", "soldier_speed": 1.12},
}

const STRUCTURES := {
	"barracks": {"name": "Barracks", "cost": 150.0, "time": 25.0, "hp": 1300.0, "armor": 3.0, "radius": 1.7,
		"desc": "Trains soldiers."},
	"supply": {"name": "Supply Post", "cost": 75.0, "time": 15.0, "hp": 550.0, "armor": 2.0, "radius": 1.2,
		"supply": 8, "desc": "+8 supply."},
	"workshop": {"name": "Workshop", "cost": 125.0, "time": 25.0, "hp": 900.0, "armor": 2.0, "radius": 1.5,
		"desc": "Researches weapon and armour upgrades."},
	"tower": {"name": "Guard Tower", "cost": 125.0, "time": 25.0, "hp": 950.0, "armor": 4.0, "radius": 0.9,
		"dmg": 42.0, "range": 6.0, "atk_cd": 1.0, "proj_speed": 15.0, "desc": "Defends the base."},
	"shrine": {"name": "Shrine", "cost": 100.0, "time": 20.0, "hp": 700.0, "armor": 2.0, "radius": 1.3,
		"heal": 6.0, "heal_radius": 7.0, "desc": "Slowly heals nearby allies."},
}
const STRUCT_KEYS := ["barracks", "supply", "workshop", "tower", "shrine"]
const STRUCT_SIZE := {"keep": 5.4, "barracks": 3.6, "supply": 2.6, "workshop": 3.2, "tower": 2.2, "shrine": 3.0}

const UPGRADES := {
	"weapons": {"name": "Sharpened Steel", "costs": [100.0, 175.0, 250.0], "time": 30.0, "dmg": 0.12,
		"desc": "+12% damage for soldiers and levies."},
	"armor": {"name": "Reinforced Plate", "costs": [100.0, 175.0, 250.0], "time": 30.0, "armor": 1.5,
		"desc": "+1.5 armour for soldiers, levies and workers."},
}

static var _soldiers := {}
static var _hero_stats := {}


static func mine_pos(team: int) -> Vector2:
	var base: Vector2 = BASE_POS[team]
	var away := (base - Vector2(MAP_W / 2.0, MAP_H / 2.0)).normalized()
	return base + away.rotated(deg_to_rad(MINE_ANGLE)) * MINE_OFFSET


static func hero(faction: String, cls: String) -> Dictionary:
	return KITS[faction].HEROES[cls]


# A class's numbers with the kit's own multipliers applied.
static func hero_stats(faction: String, cls: String) -> Dictionary:
	var key := faction + "/" + cls
	if not _hero_stats.has(key):
		_hero_stats[key] = _scaled(HERO_CLASSES[cls], hero(faction, cls).get("stats", {}))
	return _hero_stats[key]


static func soldier(faction: String, role: String) -> Dictionary:
	var key := faction + "/" + role
	if not _soldiers.has(key):
		var own: Dictionary = KITS[faction].SOLDIERS.get(role, {})
		_soldiers[key] = _scaled(SOLDIERS[role], own.get("stats", {}))
		if own.has("passive"):
			_soldiers[key]["passive"] = own["passive"]
	return _soldiers[key]


static func soldier_desc(faction: String, role: String) -> String:
	if role == "support":
		return SUPPORT_ROLE[faction]["desc"]
	return KITS[faction].SOLDIERS.get(role, {}).get("desc", ROLE_DESC[role])


static func _scaled(base: Dictionary, by: Dictionary) -> Dictionary:
	var out := base.duplicate()
	for key in by:
		out[key] = out[key] * by[key]
	return out


static func summon_keys() -> Array:
	var out := []
	for faction in FACTION_KEYS:
		out.append_array(KITS[faction].SUMMONS.keys())
	return out


static func summon(key: String) -> Dictionary:
	for faction in FACTION_KEYS:
		if KITS[faction].SUMMONS.has(key):
			return KITS[faction].SUMMONS[key]
	return {}


static func ability_code(faction: String, cls: String, slot: int) -> int:
	return FACTION_KEYS.find(faction) * 100 + CLASS_KEYS.find(cls) * 10 + slot


static func soldier_code(faction: String, role: String) -> int:
	return SOLDIER_CODE + FACTION_KEYS.find(faction) * 10 + ROLE_KEYS.find(role)


static func item_code(key: String) -> int:
	return ITEM_CODE + Items.ALL.keys().find(key)


# The ability, passive or item effect a number stands for.
static func ability(code: int) -> Dictionary:
	if code >= ITEM_CODE:
		var item: Dictionary = Items.ALL.values()[code - ITEM_CODE]
		return item.get("active", item.get("passive", {}))
	if code >= SOLDIER_CODE:
		return soldier(FACTION_KEYS[(code - SOLDIER_CODE) / 10], ROLE_KEYS[(code - SOLDIER_CODE) % 10]).get("passive", {})
	if code < 0:
		return {}
	var kit := hero(FACTION_KEYS[code / 100], CLASS_KEYS[code / 10 % 10])
	return kit["passive"] if code % 10 == PASSIVE_SLOT else kit["abilities"][code % 10]


# The most ranks a hero of this level can have in a slot.
static func rank_cap(slot: int, level: int) -> int:
	if slot == 3:
		return ULTIMATE_LEVELS.filter(func(at: int) -> bool: return level >= at).size()
	return mini(BASIC_RANKS, (level + 1) / 2)


static func armor_reduction(armor: float) -> float:
	return (armor * 0.06) / (1.0 + absf(armor) * 0.06)


static func xp_to_next(level: int) -> float:
	return 120.0 + 70.0 * level


static func hero_kill_bounty(level: int) -> float:
	return 150.0 + 30.0 * level


static func hero_kill_xp(level: int) -> float:
	return 120.0 + 50.0 * level


static func respawn_time(level: int) -> float:
	return 6.0 + 2.2 * level

const CREEP_TEAM := 2
const CREEP_RESPAWN := 90.0
const HERO_SPAWN_CLEAR := 2.5
const LEVY_SPREAD := 0.55
const CREEP_LEASH := 9.0
const CREEPS := {
	"bramblefox": {"name": "Bramblefox", "desc": "Quick thief of the hedgerows, thorns grown into its coat.",
		"hp": 300.0, "dmg": 16.0, "range": 0.9, "atk_cd": 1.1, "speed": 2.8, "armor": 1.0,
		"radius": 0.38, "height": 1.0, "bounty": 22.0, "xp": 35.0},
	"mosshound": {"name": "Mosshound", "desc": "Slept so long that the forest floor grew over it.",
		"hp": 260.0, "dmg": 13.0, "range": 0.9, "atk_cd": 1.0, "speed": 2.6, "armor": 0.0,
		"radius": 0.36, "height": 1.1, "bounty": 18.0, "xp": 28.0},
	"moonhind": {"name": "Moonhind", "desc": "Throws cold moonlight from between its antlers.",
		"hp": 240.0, "dmg": 18.0, "range": 4.5, "atk_cd": 1.6, "speed": 2.6, "armor": 0.0,
		"radius": 0.36, "height": 1.7, "bounty": 26.0, "xp": 40.0, "ranged": true, "magic": true},
	"stonehide": {"name": "Stonehide", "desc": "Half bull, half hillside. Blades skid off its back.",
		"hp": 620.0, "dmg": 24.0, "range": 1.0, "atk_cd": 1.4, "speed": 2.2, "armor": 5.0,
		"radius": 0.6, "height": 1.45, "bounty": 45.0, "xp": 70.0},
	"thunderhorn": {"name": "Thunderhorn", "desc": "The storm that made it still runs under its hide.",
		"hp": 1000.0, "dmg": 38.0, "range": 1.2, "atk_cd": 1.6, "speed": 2.6, "armor": 4.0,
		"radius": 0.75, "height": 1.95, "bounty": 90.0, "xp": 140.0},
	"elderwood": {"name": "The Elderwood Stag", "desc": "Guardian of the Vale. Older than all three crowns.",
		"hp": 1600.0, "dmg": 48.0, "range": 1.5, "atk_cd": 1.8, "speed": 2.4, "armor": 6.0,
		"radius": 0.95, "height": 3.9, "bounty": 160.0, "xp": 240.0},
	"briar-wolf": {"name": "Briar Wolf", "desc": "Hunts beside its alpha and never far from it.",
		"hp": 340.0, "dmg": 18.0, "range": 0.9, "atk_cd": 0.9, "speed": 3.4, "armor": 1.0,
		"radius": 0.42, "height": 1.15, "bounty": 27.0, "xp": 40.0},
	"grimfang": {"name": "Grimfang", "desc": "Alpha of the den, with the night's cold in its spine.",
		"hp": 560.0, "dmg": 28.0, "range": 1.0, "atk_cd": 1.1, "speed": 3.4, "armor": 2.0,
		"radius": 0.58, "height": 1.65, "bounty": 48.0, "xp": 74.0},
	"kelpie": {"name": "Kelpie", "desc": "Asks travellers to ride. Drowns the ones who do.",
		"hp": 900.0, "dmg": 30.0, "range": 1.1, "atk_cd": 1.6, "speed": 2.6, "armor": 5.0,
		"radius": 0.65, "height": 2.15, "bounty": 70.0, "xp": 110.0},
}
const CAMP_TYPES := {
	"small": ["bramblefox", "bramblefox", "moonhind"],
	"medium": ["stonehide", "mosshound", "mosshound"],
	"large": ["thunderhorn", "bramblefox", "moonhind"],
	"ancient": ["elderwood"],
	"den": ["grimfang", "briar-wolf", "briar-wolf"],
	"pond": ["kelpie", "moonhind", "mosshound"],
}
const CREEP_CAMPS := [
	[Vector2(30, 58), "small"], [Vector2(74, 46), "small"],
	[Vector2(44, 68), "medium"], [Vector2(60, 36), "medium"],
	[Vector2(38, 30), "small"], [Vector2(66, 74), "small"],
	[Vector2(26, 44), "large"], [Vector2(78, 60), "large"],
	[Vector2(27, 25), "den"], [Vector2(77, 79), "den"],
	[Vector2(44, 25), "pond"], [Vector2(60, 79), "pond"],
	[Vector2(52, 31), "ancient"], [Vector2(52, 73), "ancient"],
]
