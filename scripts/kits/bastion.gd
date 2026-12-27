extends RefCounted

const HEROES := {
	"tank": {"name": "Greywall", "title": "Placeholder", "blurb": "", "tip": "",
		"passive": {"name": "Seasoned", "desc": "Attacks on heroes hit a little harder.", "on": "attack", "every": 3, "hit": [{"do": "damage", "amt": [12.0, 3.0], "kind": "physical"}]},
		"abilities": [
			{"name": "Slam", "desc": "Slam.", "aim": "none", "cd": 9.0, "mana": 60.0, "bot": "damage", "steps": [{"do": "area", "radius": 2.6, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ad": 0.6, "kind": "physical"}, {"do": "stun", "time": 0.9}]}], "look": {"color": "#7dd3fc", "shape": "quake", "sound": "cast_steel"}},
			{"name": "Guard", "desc": "Guard.", "aim": "none", "cd": 13.0, "mana": 60.0, "bot": "buff", "steps": [{"do": "self", "hit": [{"do": "shield", "amt": [90.0, 40.0], "max_hp": 0.05, "time": 4.0}]}], "look": {"color": "#7dd3fc", "shape": "ring", "sound": "cast_steel"}},
			{"name": "Charge", "desc": "Charge.", "aim": "dir", "cd": 13.0, "mana": 60.0, "bot": "engage", "range": 5.0, "steps": [{"do": "dash", "dist": 5.0, "speed": 16.0, "stop": true, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ad": 0.6, "kind": "physical"}]}], "look": {"color": "#7dd3fc", "shape": "wave", "sound": "cast_steel"}},
			{"name": "Onslaught", "desc": "Onslaught.", "aim": "none", "cd": [90.0, -10.0], "mana": 100.0, "bot": "buff", "steps": [{"do": "self", "hit": [{"do": "status", "id": "onslaught", "time": 6.0, "stats": {"out": [0.2, 0.05], "haste": 0.3, "dr": 0.15}}]}], "look": {"color": "#7dd3fc", "shape": "ring", "sound": "cast_steel"}},
		]},
	"melee": {"name": "Stormblade", "title": "Placeholder", "blurb": "", "tip": "",
		"passive": {"name": "Seasoned", "desc": "Attacks on heroes hit a little harder.", "on": "attack", "every": 3, "hit": [{"do": "damage", "amt": [12.0, 3.0], "kind": "physical"}]},
		"abilities": [
			{"name": "Slam", "desc": "Slam.", "aim": "none", "cd": 9.0, "mana": 60.0, "bot": "damage", "steps": [{"do": "area", "radius": 2.6, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ad": 0.6, "kind": "physical"}, {"do": "stun", "time": 0.9}]}], "look": {"color": "#7dd3fc", "shape": "quake", "sound": "cast_steel"}},
			{"name": "Guard", "desc": "Guard.", "aim": "none", "cd": 13.0, "mana": 60.0, "bot": "buff", "steps": [{"do": "self", "hit": [{"do": "shield", "amt": [90.0, 40.0], "max_hp": 0.05, "time": 4.0}]}], "look": {"color": "#7dd3fc", "shape": "ring", "sound": "cast_steel"}},
			{"name": "Charge", "desc": "Charge.", "aim": "dir", "cd": 13.0, "mana": 60.0, "bot": "engage", "range": 5.0, "steps": [{"do": "dash", "dist": 5.0, "speed": 16.0, "stop": true, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ad": 0.6, "kind": "physical"}]}], "look": {"color": "#7dd3fc", "shape": "wave", "sound": "cast_steel"}},
			{"name": "Onslaught", "desc": "Onslaught.", "aim": "none", "cd": [90.0, -10.0], "mana": 100.0, "bot": "buff", "steps": [{"do": "self", "hit": [{"do": "status", "id": "onslaught", "time": 6.0, "stats": {"out": [0.2, 0.05], "haste": 0.3, "dr": 0.15}}]}], "look": {"color": "#7dd3fc", "shape": "ring", "sound": "cast_steel"}},
		]},
	"ranged": {"name": "Skyfletch", "title": "Placeholder", "blurb": "", "tip": "",
		"passive": {"name": "Seasoned", "desc": "Attacks on heroes hit a little harder.", "on": "attack", "every": 3, "hit": [{"do": "damage", "amt": [12.0, 3.0], "kind": "physical"}]},
		"abilities": [
			{"name": "Bolt", "desc": "Bolt.", "aim": "dir", "cd": 8.0, "mana": 60.0, "bot": "damage", "range": 8.0, "steps": [{"do": "shot", "speed": 18.0, "range": 8.0, "width": 0.7, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ad": 0.6, "kind": "physical"}]}], "look": {"color": "#7dd3fc", "shape": "bolt", "sound": "cast_steel"}},
			{"name": "Burst", "desc": "Burst.", "aim": "point", "cd": 11.0, "mana": 70.0, "bot": "damage", "range": 7.0, "steps": [{"do": "area", "at": "point", "radius": 2.2, "after": 0.5, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ap": 0.6}, {"do": "slow", "pct": 0.3, "time": 1.5}]}], "look": {"color": "#7dd3fc", "shape": "pillar", "sound": "cast_steel"}},
			{"name": "Slip Away", "desc": "Slip Away.", "aim": "dir", "cd": 15.0, "mana": 50.0, "bot": "escape", "range": 4.0, "steps": [{"do": "dash", "dist": 4.0, "speed": 15.0}], "look": {"color": "#7dd3fc", "shape": "smoke", "sound": "cast_steel"}},
			{"name": "Storm", "desc": "Storm.", "aim": "point", "cd": [90.0, -10.0], "mana": 100.0, "bot": "ult", "range": 7.5, "steps": [{"do": "zone", "at": "point", "radius": 3.0, "time": 4.0, "every": 0.5, "hit": [{"do": "damage", "amt": [35.0, 18.0], "ap": 0.15, "ad": 0.1}]}], "look": {"color": "#7dd3fc", "shape": "star", "sound": "cast_steel"}},
		]},
	"bruiser": {"name": "Stonefist", "title": "Placeholder", "blurb": "", "tip": "",
		"passive": {"name": "Seasoned", "desc": "Attacks on heroes hit a little harder.", "on": "attack", "every": 3, "hit": [{"do": "damage", "amt": [12.0, 3.0], "kind": "physical"}]},
		"abilities": [
			{"name": "Slam", "desc": "Slam.", "aim": "none", "cd": 9.0, "mana": 60.0, "bot": "damage", "steps": [{"do": "area", "radius": 2.6, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ad": 0.6, "kind": "physical"}, {"do": "stun", "time": 0.9}]}], "look": {"color": "#7dd3fc", "shape": "quake", "sound": "cast_steel"}},
			{"name": "Guard", "desc": "Guard.", "aim": "none", "cd": 13.0, "mana": 60.0, "bot": "buff", "steps": [{"do": "self", "hit": [{"do": "shield", "amt": [90.0, 40.0], "max_hp": 0.05, "time": 4.0}]}], "look": {"color": "#7dd3fc", "shape": "ring", "sound": "cast_steel"}},
			{"name": "Charge", "desc": "Charge.", "aim": "dir", "cd": 13.0, "mana": 60.0, "bot": "engage", "range": 5.0, "steps": [{"do": "dash", "dist": 5.0, "speed": 16.0, "stop": true, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ad": 0.6, "kind": "physical"}]}], "look": {"color": "#7dd3fc", "shape": "wave", "sound": "cast_steel"}},
			{"name": "Onslaught", "desc": "Onslaught.", "aim": "none", "cd": [90.0, -10.0], "mana": 100.0, "bot": "buff", "steps": [{"do": "self", "hit": [{"do": "status", "id": "onslaught", "time": 6.0, "stats": {"out": [0.2, 0.05], "haste": 0.3, "dr": 0.15}}]}], "look": {"color": "#7dd3fc", "shape": "ring", "sound": "cast_steel"}},
		]},
	"mage": {"name": "Lightcaller", "title": "Placeholder", "blurb": "", "tip": "",
		"passive": {"name": "Seasoned", "desc": "Attacks on heroes hit a little harder.", "on": "attack", "every": 3, "hit": [{"do": "damage", "amt": [12.0, 3.0], "kind": "physical"}]},
		"abilities": [
			{"name": "Bolt", "desc": "Bolt.", "aim": "dir", "cd": 8.0, "mana": 60.0, "bot": "damage", "range": 8.0, "steps": [{"do": "shot", "speed": 18.0, "range": 8.0, "width": 0.7, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ap": 0.6}]}], "look": {"color": "#7dd3fc", "shape": "bolt", "sound": "cast_steel"}},
			{"name": "Burst", "desc": "Burst.", "aim": "point", "cd": 11.0, "mana": 70.0, "bot": "damage", "range": 7.0, "steps": [{"do": "area", "at": "point", "radius": 2.2, "after": 0.5, "hit": [{"do": "damage", "amt": [70.0, 40.0], "ap": 0.6}, {"do": "slow", "pct": 0.3, "time": 1.5}]}], "look": {"color": "#7dd3fc", "shape": "pillar", "sound": "cast_steel"}},
			{"name": "Slip Away", "desc": "Slip Away.", "aim": "dir", "cd": 15.0, "mana": 50.0, "bot": "escape", "range": 4.0, "steps": [{"do": "dash", "dist": 4.0, "speed": 15.0}], "look": {"color": "#7dd3fc", "shape": "smoke", "sound": "cast_steel"}},
			{"name": "Storm", "desc": "Storm.", "aim": "point", "cd": [90.0, -10.0], "mana": 100.0, "bot": "ult", "range": 7.5, "steps": [{"do": "zone", "at": "point", "radius": 3.0, "time": 4.0, "every": 0.5, "hit": [{"do": "damage", "amt": [35.0, 18.0], "ap": 0.15, "ad": 0.1}]}], "look": {"color": "#7dd3fc", "shape": "star", "sound": "cast_steel"}},
		]},
}
const SOLDIERS := {}
const SUMMONS := {}
