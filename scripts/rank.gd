extends RefCounted

# The player's rating, one for heroes and one for commanders, kept in user://rank.cfg. A match is written down as lost
# when it starts and corrected when it ends, so quitting or crashing out counts as a loss.

const START := 1000.0
const K := 32.0
# Ratings move faster over a player's first matches.
const K_NEW := 56.0
const NEW_MATCHES := 10
const TIERS := [[1600, "Highlord"], [1400, "Oathbound"], [1200, "Knight"], [1050, "Man-at-Arms"], [900, "Footman"], [0, "Recruit"]]

var path := "user://rank.cfg"
var _file := ConfigFile.new()
var _open := {}


func _init(at := "user://rank.cfg") -> void:
	path = at
	_file.load(path)


func rating(role: String) -> float:
	return _file.get_value(role, "rating", START)


func played(role: String) -> int:
	return _file.get_value(role, "played", 0)


func title(role: String) -> String:
	for tier in TIERS:
		if rating(role) >= tier[0]:
			return "%s, %d" % [tier[1], roundi(rating(role))]
	return ""


static func change(mine: float, theirs: float, won: bool, matches: int) -> float:
	var expected := 1.0 / (1.0 + pow(10.0, (theirs - mine) / 400.0))
	return (K_NEW if matches < NEW_MATCHES else K) * (float(won) - expected)


func begin(role: String, my_team: float, other_team: float) -> void:
	_open = {"role": role, "rating": rating(role), "played": played(role), "mine": my_team, "theirs": other_team}
	_write(false)


# Settles the match in progress and returns how much the rating moved.
func finish(won: bool) -> float:
	if _open.is_empty():
		return 0.0
	_write(won)
	var moved: float = rating(_open["role"]) - float(_open["rating"])
	_open = {}
	return moved


# Forgets the match in progress, for when the host drops out.
func cancel() -> void:
	if _open.is_empty():
		return
	_file.set_value(_open["role"], "rating", _open["rating"])
	_file.set_value(_open["role"], "played", _open["played"])
	_file.save(path)
	_open = {}


func _write(won: bool) -> void:
	var moved := change(_open["mine"], _open["theirs"], won, _open["played"])
	_file.set_value(_open["role"], "rating", maxf(0.0, float(_open["rating"]) + moved))
	_file.set_value(_open["role"], "played", int(_open["played"]) + 1)
	_file.save(path)
