extends RefCounted

# Everything heroes can buy. Stats are fractions for speed, haste, lifesteal, cdr, out and dr, and flat for the rest.
# Actives and passives use the same words as the hero kits (see scripts/abilities.gd).

const SLOTS := 6
const SELL_BACK := 0.6

const ALL := {
	"draught": {"name": "Healing Draught", "cost": 50.0, "tag": "potion", "stats": {}, "uses": 1,
		"desc": "Drink to heal 160 health over 8 seconds.",
		"active": {"name": "Healing Draught", "aim": "none", "cd": 8.0, "mana": 0.0, "cast": 0.0, "bot": "sip",
			"steps": [{"do": "self", "hit": [{"do": "status", "id": "draught", "time": 8.0, "hot": {"amt": 20.0}}]}],
			"look": {"color": "#f87171", "shape": "ring", "sound": "cast_drink"}}},
	"boots": {"name": "Road Boots", "cost": 400.0, "tag": "speed", "stats": {"speed": 0.13}, "desc": "Walk 13% faster."},
	"ironcap": {"name": "Iron Cap", "cost": 350.0, "tag": "guard", "stats": {"hp": 140.0}, "desc": "A plain, thick helmet."},
	"whetstone": {"name": "Riverstone Hone", "cost": 350.0, "tag": "attack", "stats": {"dmg": 11.0}, "desc": "Keeps any edge keen."},
	"charm": {"name": "Moonwater Charm", "cost": 350.0, "tag": "magic", "stats": {"power": 20.0}, "desc": "Spells bite a little deeper."},
	"mail": {"name": "Ring Mail", "cost": 350.0, "tag": "guard", "stats": {"armor": 3.0}, "desc": "Turns blades."},
	"cloak": {"name": "Warded Cloak", "cost": 350.0, "tag": "guard", "stats": {"resist": 3.0}, "desc": "Turns spells."},
	"gloves": {"name": "Quick Gloves", "cost": 350.0, "tag": "attack", "stats": {"haste": 0.14}, "desc": "Strike 14% faster."},
	"greatblade": {"name": "Stormcut Greatblade", "cost": 1500.0, "tag": "attack", "from": ["whetstone", "whetstone"], "stats": {"dmg": 42.0},
		"desc": "Attacks on heroes cut their armour by 1 for 4 seconds, up to 5 times.",
		"passive": {"name": "Sunder", "on": "attack", "heroes": true,
			"hit": [{"do": "status", "id": "sunder", "time": 4.0, "max": 5, "stats": {"armor": -1.0}}]}},
	"chalice": {"name": "Red Chalice", "cost": 1350.0, "tag": "attack", "from": ["whetstone", "ironcap"],
		"stats": {"dmg": 20.0, "hp": 150.0, "lifesteal": 0.14}, "desc": "Attacks give back 14% of their damage as health."},
	"gauntlets": {"name": "Twinbeat Gauntlets", "cost": 1400.0, "tag": "attack", "from": ["gloves", "whetstone"],
		"stats": {"dmg": 14.0, "haste": 0.32}, "desc": "Every third attack deals 45 extra magic damage.",
		"passive": {"name": "Third Beat", "on": "attack", "every": 3, "hit": [{"do": "damage", "amt": 45.0, "kind": "magic"}]}},
	"orb": {"name": "Starwell Orb", "cost": 1600.0, "tag": "magic", "from": ["charm", "charm"], "stats": {"power": 80.0},
		"desc": "Raw power, and nothing else."},
	"tome": {"name": "Everburning Tome", "cost": 1300.0, "tag": "magic", "from": ["charm"],
		"stats": {"power": 38.0, "mana": 250.0, "mana_regen": 1.5, "cdr": 0.12},
		"desc": "Abilities return 12% sooner and set enemies alight for 2 seconds.",
		"passive": {"name": "Kindle", "on": "spell",
			"hit": [{"do": "status", "id": "kindle", "time": 2.0, "dot": {"amt": 12.0, "ap": 0.06, "kind": "magic"}}]}},
	"plate": {"name": "Oathplate", "cost": 1400.0, "tag": "guard", "from": ["mail", "ironcap"], "stats": {"hp": 250.0, "armor": 8.0},
		"desc": "Anyone who strikes the wearer strikes 18% slower for 2 seconds.",
		"passive": {"name": "Heavy Vow", "on": "hurt", "hit": [{"do": "status", "id": "heavy_vow", "time": 2.0, "stats": {"haste": -0.18}}]}},
	"heart": {"name": "Mountain Heart", "cost": 1550.0, "tag": "guard", "from": ["ironcap", "ironcap"], "stats": {"hp": 620.0, "hp_regen": 6.0},
		"desc": "A great deal of health that never stops coming back."},
	"veil": {"name": "Mirrorweave Veil", "cost": 1300.0, "tag": "guard", "from": ["cloak", "ironcap"], "stats": {"hp": 220.0, "resist": 7.0},
		"desc": "Falling below 35% health grants a 250 shield for 5 seconds. 60 second cooldown.",
		"passive": {"name": "Mirrorweave", "on": "hurt", "below": 0.35, "cd": 60.0, "self": [{"do": "shield", "amt": 250.0, "time": 5.0}]}},
	"horn": {"name": "Captain's Horn", "cost": 1200.0, "tag": "team", "from": ["ironcap", "gloves"],
		"stats": {"hp": 200.0, "haste": 0.1, "cdr": 0.1}, "desc": "Sound it: nearby allies run 30% faster for 3 seconds and gain a 100 shield.",
		"active": {"name": "Captain's Horn", "aim": "none", "cd": 45.0, "mana": 0.0, "cast": 0.0, "bot": "buff",
			"steps": [{"do": "area", "shape": "circle", "at": "self", "radius": 6.0, "who": "ally",
				"hit": [{"do": "shield", "amt": 100.0, "time": 3.0}, {"do": "status", "id": "horn", "time": 3.0, "stats": {"speed": 0.3}}]}],
			"look": {"color": "#fbbf24", "shape": "ring", "sound": "cast_horn"}}},
	"glass": {"name": "Stillwater Glass", "cost": 1350.0, "tag": "magic", "from": ["charm", "mail"], "stats": {"power": 35.0, "armor": 5.0},
		"desc": "Turn it: nothing can harm you for 2 seconds, but you cannot act.",
		"active": {"name": "Stillwater Glass", "aim": "none", "cd": 75.0, "mana": 0.0, "cast": 0.0, "bot": "panic",
			"steps": [{"do": "self", "hit": [{"do": "status", "id": "stillwater", "time": 2.0, "immune": true}, {"do": "stun", "time": 2.0}]}],
			"look": {"color": "#7dd3fc", "shape": "pillar", "sound": "cast_glass"}}},
}

# What bots of each class buy, in order, when their kit does not say.
const BUILDS := {
	"tank": ["ironcap", "boots", "plate", "veil", "heart", "horn"],
	"melee": ["whetstone", "boots", "chalice", "greatblade", "gauntlets", "veil"],
	"ranged": ["whetstone", "boots", "gauntlets", "greatblade", "chalice", "veil"],
	"bruiser": ["ironcap", "boots", "chalice", "plate", "heart", "greatblade"],
	"mage": ["charm", "boots", "tome", "orb", "glass", "orb"],
}


# What `key` costs someone who already owns `owned`, and which of those items go into it.
static func price(key: String, owned: Array) -> Array:
	var cost: float = ALL[key]["cost"]
	var used := []
	var left := owned.duplicate()
	for part in ALL[key].get("from", []):
		var at := left.find(part)
		if at >= 0:
			left[at] = ""
			used.append(at)
			cost -= ALL[part]["cost"]
	return [cost, used]


static func total(owned: Array, stat: String) -> float:
	var sum := 0.0
	for key in owned:
		if key != "":
			sum += float(ALL[key]["stats"].get(stat, 0.0))
	return sum
