extends RefCounted

# The numbers a bot hero plays by, as [value, least, most]. tools/train_bots.gd looks for better ones by playing matches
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
	"stray": [2.0, -8.0, 25.0],
	# The match: seconds at which the team gathers and a jungler stops, gold worth a trip home, and when to group or guard.
	"gather_at": [600.0, 240.0, 1200.0],
	# The share of the team that has to be there before it moves on.
	"muster": [0.7, 0.2, 1.0],
	"trip_gold": [1300.0, 500.0, 3000.0],
	"guard": [30.0, 15.0, 50.0],
	"press_edge": [2.0, 1.0, 4.0],
}
const TRAINED := {}


static func standard() -> Dictionary:
	var out := {}
	for key in ALL:
		out[key] = TRAINED.get(key, ALL[key][0])
	return out
