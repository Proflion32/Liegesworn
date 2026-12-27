extends RefCounted

# The decisions behind matchmaking, kept free of Steam and the scene tree. A player is a dictionary with id, name,
# role, cls, rank, hardware (0 to 100) and avoid (ids of hosts they could not reach).

const Cfg = preload("res://scripts/config.gd")

const MAX_HEROES := Cfg.HEROES_PER_TEAM * 2
const MAX_COMMANDERS := 2
const MAX_PLAYERS := MAX_HEROES + MAX_COMMANDERS
# How far apart ranks may be, and how much that loosens for every second of waiting.
const RANK_RANGE := 150.0
const RANK_RANGE_GROWTH := 10.0
# Fewest players worth starting with after each wait, longest wait first; bots take the empty places.
const START_AFTER := [[45.0, 2], [20.0, 8], [0.0, MAX_PLAYERS]]
const BOT_RANK := 1000.0
# A second player of the same class on a team weighs as much as this much rank.
const REPEAT_CLASS := 60.0
# What a millisecond of ping costs a would-be host, against hardware scored out of 100.
const MEAN_PING_COST := 0.35
const WORST_PING_COST := 0.15
const UNKNOWN_PING := 150.0
const WEAK_HOST := 20.0


static func rank_range(waited: float) -> float:
	return RANK_RANGE + RANK_RANGE_GROWTH * waited


# Whether `heroes` and `commanders` more players of `rank` can go into a lobby.
static func fits(lobby: Dictionary, heroes: int, commanders: int, rank: float, waited: float) -> bool:
	return int(lobby["heroes"]) + heroes <= MAX_HEROES and int(lobby["commanders"]) + commanders <= MAX_COMMANDERS \
		and absf(float(lobby["rank"]) - rank) <= rank_range(waited)


# The fullest lobby that fits, then the closest in rank, or {}.
static func best_lobby(lobbies: Array, heroes: int, commanders: int, rank: float, waited: float) -> Dictionary:
	var best := {}
	for lobby in lobbies:
		if fits(lobby, heroes, commanders, rank, waited) and (best.is_empty() or _better(lobby, best, rank)):
			best = lobby
	return best


static func _better(a: Dictionary, b: Dictionary, rank: float) -> bool:
	var size_a := int(a["heroes"]) + int(a["commanders"])
	var size_b := int(b["heroes"]) + int(b["commanders"])
	if size_a != size_b:
		return size_a > size_b
	return absf(float(a["rank"]) - rank) < absf(float(b["rank"]) - rank)


# The players a match has room for, first come first served.
static func seated(players: Array) -> Array:
	var room := {"hero": MAX_HEROES, "commander": MAX_COMMANDERS}
	var out := []
	for p in players:
		if room[p["role"]] > 0:
			room[p["role"]] -= 1
			out.append(p)
	return out


static func can_start(count: int, waited: float) -> bool:
	return START_AFTER.any(func(rule: Array) -> bool: return waited >= rule[0] and count >= rule[1])


static func mean_rank(players: Array) -> float:
	return players.reduce(func(sum: float, p: Dictionary) -> float: return sum + float(p["rank"]), 0.0) / maxf(players.size(), 1.0)


# Splits players into two teams of near equal rank with few repeated classes. Returns [[player, team, slot]].
static func assign(players: Array) -> Array:
	var commanders := players.filter(func(p: Dictionary) -> bool: return p["role"] == "commander")
	var heroes := players.filter(func(p: Dictionary) -> bool: return p["role"] == "hero")
	var best := 0
	var least := INF
	for split in 1 << heroes.size():
		var teams := [[], []]
		for i in heroes.size():
			teams[split >> i & 1].append(heroes[i])
		if absi(teams[0].size() - teams[1].size()) > 1:
			continue
		var cost := _unfairness(teams, commanders)
		if cost < least:
			least = cost
			best = split
	var out := []
	for team in commanders.size():
		out.append([commanders[team], team, Cfg.COMMANDER_SLOTS[team]])
	var taken := [0, 0]
	for i in heroes.size():
		var team := best >> i & 1
		out.append([heroes[i], team, team + 2 * taken[team]])
		taken[team] += 1
	return out


# The two factions that suit the most players' wishes, one for each team and never the same.
static func factions_for(seats: Array) -> Array:
	var best := Cfg.DEFAULT_FACTIONS
	var most := -1
	for a in Cfg.FACTION_KEYS:
		for b in Cfg.FACTION_KEYS:
			var pleased := seats.filter(func(s: Dictionary) -> bool: return s["faction"] == [a, b][s["team"]]).size()
			if a != b and pleased > most:
				most = pleased
				best = [a, b]
	return best


static func _unfairness(teams: Array, commanders: Array) -> float:
	var strength := [0.0, 0.0]
	var repeats := 0
	for team in 2:
		var classes := {}
		for p in teams[team]:
			strength[team] += float(p["rank"])
			repeats += int(classes.has(p["cls"]))
			classes[p["cls"]] = true
		strength[team] += BOT_RANK * (Cfg.HEROES_PER_TEAM - teams[team].size())
		strength[team] += float(commanders[team]["rank"]) if team < commanders.size() else BOT_RANK
	return absf(strength[0] - strength[1]) + REPEAT_CLASS * repeats + 0.5 * BOT_RANK * absi(teams[0].size() - teams[1].size())


# The players from best to worst suited to host, by machine and place in the network. `ping` gives the milliseconds between two
# players, or less than zero when unknown.
static func host_order(players: Array, ping: Callable) -> Array:
	var scores := {}
	for p in players:
		var pings := pings_to(p, players, ping)
		var score := float(p["hardware"]) - MEAN_PING_COST * _mean(pings) - WORST_PING_COST * float(pings.max() if not pings.is_empty() else 0.0)
		if float(p["hardware"]) < WEAK_HOST:
			score -= 1000.0
		if players.any(func(other: Dictionary) -> bool: return p["id"] in other["avoid"]):
			score -= 10000.0
		scores[p["id"]] = score
	var order := players.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return scores[a["id"]] > scores[b["id"]])
	return order


static func pings_to(host: Dictionary, players: Array, ping: Callable) -> Array:
	var out := []
	for p in players:
		if p != host:
			var ms := float(ping.call(host, p))
			out.append(ms if ms >= 0.0 else UNKNOWN_PING)
	return out


static func _mean(values: Array) -> float:
	return values.reduce(func(sum: float, v: float) -> float: return sum + v, 0.0) / maxf(values.size(), 1.0)
