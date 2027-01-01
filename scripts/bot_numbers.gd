extends RefCounted

# The numbers bots play by, as [value, least, most]. tools/train_bots.gd looks for better ones by playing matches
# and writes what it finds to TRAINED.

const ALL := {
	# Share of health at which it leaves a fight, and at which it comes back.
	"leave_at": [0.28, 0.1, 0.55],
	"return_at": [0.75, 0.5, 0.98],
	# Health below which it goes home once nobody is about.
	"rest_at": [0.45, 0.2, 0.7],
	# How its side of a fight has to compare with the other for it to go in.
	"brave": [0.95, 0.4, 1.5],
	# With an enemy hero this near it is too late to back off.
	"in_it": [3.5, 0.0, 10.0],
	# How much of a target's health it must be able to take at once to go for the kill.
	"finish": [1.0, 0.6, 1.6],
	# Health it wants before following someone under a tower, and soldiers it wants in front of it there.
	"dive_at": [0.6, 0.3, 1.0],
	"cover": [2.0, 1.0, 5.0],
	# How much of the health of the heroes there it would spend on bringing down a tower.
	"siege": [0.4, 0.0, 1.2],
	# What an ability has to be worth, and how that is counted.
	"spell_worth": [0.1, 0.02, 0.4],
	"ult_worth": [0.5, 0.15, 1.2],
	"hold_worth": [0.12, 0.0, 0.5],
	"doubt": [0.5, 0.0, 2.0],
	"clear_mana": [0.55, 0.2, 1.0],
	"heal_at": [0.7, 0.4, 0.95],
	# What a hit has to cost it, as a share of its health, to step out of the way.
	"dodge_worth": [0.07, 0.0, 0.25],
	# How a target is picked: the pull of one a friend is already on, and how much distance puts it off.
	"focus": [0.25, 0.0, 0.7],
	"far_off": [0.35, 0.03, 0.8],
	# How near its own reach a shooter lets someone come before stepping back.
	"kite": [0.75, 0.3, 1.0],
	"chase": [7.0, 4.0, 11.0],
	# How many seconds of a wave it would miss to finish a jungle camp.
	"stray": [9.0, -8.0, 25.0],
	# The match: seconds at which the team gathers and a jungler stops, gold worth a trip home, and when to group or guard.
	"gather_at": [600.0, 240.0, 1200.0],
	# The share of the team that has to be there before it moves on.
	"muster": [0.7, 0.2, 1.0],
	"trip_gold": [1300.0, 500.0, 3000.0],
	"guard": [30.0, 15.0, 50.0],
	"press_edge": [2.0, 1.0, 4.0],
	# The commander: workers and guard towers to have, the minute to start on upgrades, the soldiers it wants before
	# marching, how a battle has to stand for them to stay in it, and how many of each kind it trains.
	"workers": [12.0, 4.0, 24.0],
	"walls": [1.0, 0.0, 4.0],
	"study_at": [3.0, 0.0, 12.0],
	"march": [12.0, 3.0, 25.0],
	"stand": [0.9, 0.2, 1.5],
	"mix_melee": [0.5, 0.0, 1.0],
	"mix_ranged": [0.5, 0.0, 1.0],
	"mix_tank": [0.3, 0.0, 1.0],
	"mix_support": [0.2, 0.0, 1.0],
	"mix_elite": [0.4, 0.0, 1.0],
	"mix_siege": [0.2, 0.0, 1.0],
	# Shopping: how much each class cares for staying alive over dealing damage, what walking faster is worth, and how
	# much a low price counts for.
	"guard_tank": [0.75, 0.1, 0.95],
	"guard_melee": [0.45, 0.05, 0.95],
	"guard_bruiser": [0.55, 0.05, 0.95],
	"guard_ranged": [0.3, 0.05, 0.95],
	"guard_mage": [0.3, 0.05, 0.95],
	"haste_worth": [1.0, 0.0, 3.0],
	"thrift": [0.8, 0.0, 1.2],
}
# These only show over a longer stretch of a match, not in a single fight.
const OVER_A_MATCH := ["return_at", "rest_at", "dive_at", "cover", "siege", "clear_mana", "stray", "gather_at", "muster", "trip_gold", "guard",
	"press_edge", "workers", "walls", "study_at", "march", "stand", "mix_melee", "mix_ranged", "mix_tank", "mix_support", "mix_elite", "mix_siege"]
const TRAINED := {
	"leave_at": 0.352, "return_at": 0.69, "rest_at": 0.45, "brave": 0.637, "in_it": 0.0, "finish": 0.747, "dive_at": 0.48,
	"cover": 1.2, "siege": 0.882, "spell_worth": 0.043, "ult_worth": 0.213, "hold_worth": 0.105, "doubt": 0.725,
	"clear_mana": 0.706, "heal_at": 0.74, "dodge_worth": 0.169, "focus": 0.242, "far_off": 0.777, "kite": 0.66, "chase": 10.134,
	"stray": 3.487, "gather_at": 240.0, "muster": 0.447, "trip_gold": 1399.48, "guard": 42.733, "press_edge": 1.504,
	"workers": 7.574, "walls": 0.137, "study_at": 8.786, "march": 6.172, "stand": 1.055, "mix_melee": 0.397, "mix_ranged": 0.553,
	"mix_tank": 0.721, "mix_support": 0.112, "mix_elite": 0.496, "mix_siege": 0.066, "guard_tank": 0.501, "guard_melee": 0.71,
	"guard_bruiser": 0.5, "guard_ranged": 0.174, "guard_mage": 0.352, "haste_worth": 1.394, "thrift": 1.031,
}


static func standard() -> Dictionary:
	var out := {}
	for key in ALL:
		out[key] = TRAINED.get(key, ALL[key][0])
	return out
