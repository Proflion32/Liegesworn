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
const TEAM_FACTIONS := ["bastion", "horde"]

const BASE_POS := [Vector2(17, 87), Vector2(87, 17)]

const LANES := ["top", "mid", "bot"]
const LANE_PATHS := {
	"top": [Vector2(20, 82), Vector2(17, 39), Vector2(17, 17), Vector2(39, 17), Vector2(82, 20)],
	"mid": [Vector2(22, 82), Vector2(52, 52), Vector2(82, 22)],
	"bot": [Vector2(22, 85), Vector2(65, 87), Vector2(87, 87), Vector2(87, 65), Vector2(85, 22)],
}
const TOWER_FRACTIONS := [[0.24, 0.44], [0.76, 0.56]]

const AUTO_WAVE_FIRST := 12.0
const AUTO_WAVE_INTERVAL := 28.0
const AUTO_WAVE_PER_LANE := 5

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
	"tower": {"name": "Watchtower", "hp": 2600.0, "armor": 6.0, "dmg": 92.0, "range": 6.8,
		"atk_cd": 0.85, "radius": 1.0, "sight": 9.0, "xp": 120.0, "team_bounty": 120.0, "proj_speed": 16.0},
}

const HERO_CLASSES := {
	"tank": {"name": "Tank", "ranged": false, "radius": 0.42, "hp": 710.0, "hp_grow": 95.0,
		"mana": 255.0, "mana_grow": 29.0, "dmg": 56.0, "dmg_grow": 5.7, "range": 1.2,
		"atk_cd": 1.25, "speed": 3.0, "armor": 4.0, "armor_grow": 0.9, "hp_regen": 2.2, "mana_regen": 0.9},
	"melee": {"name": "Melee DPS", "ranged": false, "radius": 0.38, "hp": 560.0, "hp_grow": 70.0,
		"mana": 275.0, "mana_grow": 31.0, "dmg": 64.0, "dmg_grow": 7.5, "range": 1.2,
		"atk_cd": 1.0, "speed": 3.25, "armor": 2.0, "armor_grow": 0.6, "hp_regen": 1.8, "mana_regen": 1.0},
	"ranged": {"name": "Ranged DPS", "ranged": true, "proj_speed": 13.0, "radius": 0.36, "hp": 540.0,
		"hp_grow": 67.0, "mana": 300.0, "mana_grow": 34.0, "dmg": 56.0, "dmg_grow": 7.0, "range": 5.4,
		"atk_cd": 1.05, "speed": 3.05, "armor": 2.0, "armor_grow": 0.6, "hp_regen": 1.8, "mana_regen": 1.1},
	"bruiser": {"name": "Bruiser", "ranged": false, "radius": 0.44, "hp": 675.0, "hp_grow": 91.0,
		"mana": 250.0, "mana_grow": 28.0, "dmg": 60.0, "dmg_grow": 6.5, "range": 1.3,
		"atk_cd": 1.2, "speed": 3.0, "armor": 3.0, "armor_grow": 0.85, "hp_regen": 2.4, "mana_regen": 0.8},
	"mage": {"name": "Mage", "ranged": true, "proj_speed": 11.0, "radius": 0.36, "hp": 525.0,
		"hp_grow": 63.0, "mana": 400.0, "mana_grow": 50.0, "dmg": 46.0, "dmg_grow": 4.4, "range": 4.8,
		"atk_cd": 1.3, "speed": 2.95, "armor": 1.0, "armor_grow": 0.5, "hp_regen": 1.6, "mana_regen": 1.6},
}
const CLASS_KEYS := ["tank", "melee", "ranged", "bruiser", "mage"]

const ABILITIES := {
	"slam": {"name": "Shockwave Slam", "mana": 70.0, "cd": 9.0, "radius": 2.6, "dmg": 90.0, "dmg_grow": 14.0, "stun": 1.1},
	"bolt": {"name": "Arcane Bolt", "mana": 65.0, "cd": 7.0, "range": 7.0, "dmg": 120.0, "dmg_grow": 18.0, "speed": 18.0},
}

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
	"armor": 0.0, "radius": 0.3, "sight": 6.0, "bounty": 20.0, "xp": 20.0, "height": 1.15,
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
	"bastion": {"worker": "Beaver Builder", "melee": "Hedgehog Pikeman", "ranged": "Squirrel Crossbow",
		"tank": "Badger Shieldbearer", "support": "Rabbit Cleric", "elite": "Rabbit Lancer", "siege": "Beaver Sapper"},
	"horde": {"worker": "Goat Hauler", "melee": "Boar Brawler", "ranged": "Lynx Spearthrower",
		"tank": "Ram Charger", "support": "Ox War Drummer", "elite": "Bull Ravager", "siege": "Ram Boulder Hurler"},
	"covenant": {"worker": "Bat Lamplighter", "melee": "Raven Blade", "ranged": "Owl Archer",
		"tank": "Cat Knight", "support": "Moth Mage", "elite": "Lynx Shadowblade", "siege": "Raven Hexcaster"},
}
const SUPPORT_ROLE := {
	"bastion": {"kind": "heal", "amount": 22.0, "desc": "Heals the most wounded ally nearby."},
	"horde": {"kind": "warcry", "radius": 5.0, "bonus": 0.2, "desc": "Drums give nearby allies +20% damage."},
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
	"bastion": {"desc": "Hearthlight: buildings have +25% health.", "struct_hp": 1.25},
	"horde": {"desc": "Warpath: soldiers deal +10% damage.", "soldier_dmg": 1.1},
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

const HERO_NAMES := {
	"tank": ["Vanguard", "Greywall", "Ironvow"],
	"melee": ["Stormblade", "Swiftfang", "Razorwind"],
	"ranged": ["Sylvan Archer", "Skyfletch", "Galeshot"],
	"bruiser": ["Stonefist", "Ironjaw", "Boulderbrow"],
	"mage": ["Pyromancer", "Frostweaver", "Stormsinger"],
}

const MAGIC_RESIST_HERO := 0.22


static func mine_pos(team: int) -> Vector2:
	var base: Vector2 = BASE_POS[team]
	var away := (base - Vector2(MAP_W / 2.0, MAP_H / 2.0)).normalized()
	return base + away.rotated(deg_to_rad(MINE_ANGLE)) * MINE_OFFSET


static func ability_for_class(cls: String) -> String:
	return "bolt" if HERO_CLASSES[cls]["ranged"] else "slam"


static func armor_reduction(armor: float) -> float:
	return (armor * 0.06) / (1.0 + absf(armor) * 0.06)


static func xp_to_next(level: int) -> float:
	return 180.0 + 110.0 * level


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
	"thornling": {"name": "Thornling", "hp": 300.0, "dmg": 16.0, "range": 0.9, "atk_cd": 1.1, "speed": 2.8, "armor": 1.0,
		"radius": 0.35, "height": 1.0, "bounty": 22.0, "xp": 35.0},
	"toadstool-sprout": {"name": "Toadstool Sprout", "hp": 260.0, "dmg": 13.0, "range": 0.9, "atk_cd": 1.0, "speed": 2.6,
		"armor": 0.0, "radius": 0.33, "height": 0.9, "bounty": 18.0, "xp": 28.0},
	"puffcap-caller": {"name": "Puffcap Caller", "hp": 240.0, "dmg": 18.0, "range": 4.5, "atk_cd": 1.6, "speed": 2.4,
		"armor": 0.0, "radius": 0.33, "height": 1.0, "bounty": 26.0, "xp": 40.0, "ranged": true, "magic": true},
	"shellback-crab": {"name": "Shellback Crab", "hp": 620.0, "dmg": 24.0, "range": 1.0, "atk_cd": 1.4, "speed": 2.2,
		"armor": 5.0, "radius": 0.55, "height": 1.1, "bounty": 45.0, "xp": 70.0},
	"stag-beetle-brute": {"name": "Stag Beetle Brute", "hp": 1000.0, "dmg": 38.0, "range": 1.2, "atk_cd": 1.6, "speed": 2.4,
		"armor": 4.0, "radius": 0.7, "height": 1.6, "bounty": 90.0, "xp": 140.0},
	"mossback": {"name": "Mossback", "hp": 1600.0, "dmg": 48.0, "range": 1.4, "atk_cd": 1.8, "speed": 2.0,
		"armor": 6.0, "radius": 0.9, "height": 2.2, "bounty": 160.0, "xp": 240.0},
	"briar-wolf": {"name": "Briar Wolf", "hp": 380.0, "dmg": 20.0, "range": 0.9, "atk_cd": 0.9, "speed": 3.4, "armor": 1.0,
		"radius": 0.4, "height": 1.25, "bounty": 30.0, "xp": 45.0},
	"pond-toad": {"name": "Pond Toad", "hp": 900.0, "dmg": 30.0, "range": 1.1, "atk_cd": 1.6, "speed": 2.0, "armor": 5.0,
		"radius": 0.75, "height": 1.5, "bounty": 70.0, "xp": 110.0},
	"lantern-wisp": {"name": "Lantern Wisp", "hp": 220.0, "dmg": 20.0, "range": 4.5, "atk_cd": 1.5, "speed": 2.8,
		"armor": 0.0, "radius": 0.3, "height": 0.95, "bounty": 24.0, "xp": 36.0, "ranged": true, "magic": true},
}
const CAMP_TYPES := {
	"small": ["thornling", "thornling", "puffcap-caller"],
	"medium": ["shellback-crab", "toadstool-sprout", "toadstool-sprout"],
	"large": ["stag-beetle-brute", "thornling", "puffcap-caller"],
	"ancient": ["mossback"],
	"den": ["briar-wolf", "briar-wolf", "lantern-wisp"],
	"pond": ["pond-toad", "lantern-wisp", "toadstool-sprout"],
}
const CREEP_CAMPS := [
	[Vector2(30, 58), "small"], [Vector2(74, 46), "small"],
	[Vector2(46, 62), "medium"], [Vector2(58, 42), "medium"],
	[Vector2(38, 30), "small"], [Vector2(66, 74), "small"],
	[Vector2(26, 44), "large"], [Vector2(78, 60), "large"],
	[Vector2(20, 22), "den"], [Vector2(84, 82), "den"],
	[Vector2(50, 18), "pond"], [Vector2(54, 86), "pond"],
]
