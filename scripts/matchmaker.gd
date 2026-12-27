extends Node

# Finds a ranked match with no server of our own. The pool is a set of Steam lobbies: a player joins the best one or
# opens another, and lobbies that suit each other merge. A lobby's owner decides when to start, who plays where and who
# hosts, and writes that plan into the lobby for everyone to read.

const Rules = preload("res://scripts/match_rules.gd")
const SteamLobby = preload("res://scripts/steam_lobby.gd")

signal progress(text: String)
signal found(plan: Dictionary)

const TICK := 1.0
# How often a waiting lobby looks for another to merge with.
const LOOK_EVERY := 4.0
# A lobby search or join that takes longer than this is tried again.
const PATIENCE := 10.0
# How long a lobby must go without anyone coming or going before a short-handed match starts.
const SETTLED := 5.0

enum State { IDLE, LOOKING, ENTERING, WAITING, FOUND }

var steam: SteamLobby
var state := State.IDLE
var me := {}
var waited := 0.0
var _tick := 0.0
var _look := 0.0
var _busy := 0.0
var _count_seen := 0
var _quiet := 0.0


func _init(lobby: SteamLobby) -> void:
	steam = lobby
	steam.pools_found.connect(_on_pools)


func start(player: Dictionary) -> void:
	me = player
	waited = 0.0
	_search()


# Goes back to the pool, keeping the time already waited, after `host` could not be reached.
func retry(host := "") -> void:
	if host != "":
		me["avoid"].append(host)
	_search()


func stop() -> void:
	if state != State.IDLE:
		state = State.IDLE
		steam.leave()


func searching() -> bool:
	return state in [State.LOOKING, State.ENTERING, State.WAITING]


func entered(ok: bool) -> void:
	if state != State.ENTERING:
		return
	if not ok:
		_search()
		return
	state = State.WAITING
	_look = 0.0
	_quiet = 0.0
	steam.set_member("player", JSON.stringify(me))


func _search() -> void:
	steam.leave()
	state = State.LOOKING
	_busy = 0.0
	_tick = 0.0
	steam.find_pools()


func _process(delta: float) -> void:
	if not searching():
		return
	waited += delta
	_busy += delta
	_look += delta
	_tick += delta
	if state != State.WAITING:
		if _busy > PATIENCE:
			_search()
		return
	if _tick >= TICK:
		_tick = 0.0
		_check_lobby()


func _check_lobby() -> void:
	var plan := steam.data("plan")
	if plan != "":
		_read_plan(JSON.parse_string(plan))
		return
	var goto := steam.data("goto")
	if goto != "" and int(goto) != steam.lobby_id:
		_enter(int(goto))
		return
	if me["place"] == "":
		me["place"] = steam.place()
		steam.set_member("player", JSON.stringify(me))
	var players := _players()
	var seated := Rules.seated(players)
	_quiet = _quiet + TICK if seated.size() == _count_seen else 0.0
	_count_seen = seated.size()
	progress.emit("%d of %d players found" % [seated.size(), Rules.MAX_PLAYERS])
	if steam.owner() != steam.my_id() or players.is_empty():
		return
	var commanders := _count(seated, "commander")
	steam.set_data({"heroes": str(seated.size() - commanders), "commanders": str(commanders), "rank": "%.0f" % Rules.mean_rank(seated)})
	if Rules.can_start(seated.size(), waited) and (_quiet >= SETTLED or seated.size() == Rules.MAX_PLAYERS):
		_plan(seated)
	elif _look >= LOOK_EVERY:
		_look = 0.0
		steam.find_pools()


# Everyone in the lobby whose details have arrived, in the order they joined the pool.
func _players() -> Array:
	var out := []
	for id in steam.members():
		var p = JSON.parse_string(steam.member(id, "player"))
		if p is Dictionary and p.get("role") in ["hero", "commander"] and Rules.Cfg.HERO_CLASSES.has(p.get("cls")):
			out.append({"id": str(id), "name": str(p.get("name", "Player")).left(16), "role": p["role"], "cls": p["cls"],
				"faction": p["faction"] if Rules.Cfg.FACTIONS.has(p.get("faction")) else "",
				"rank": clampf(float(p.get("rank", 1000)), 0.0, 4000.0), "hardware": clampf(float(p.get("hardware", 0)), 0.0, 100.0),
				"place": str(p.get("place", "")), "avoid": p.get("avoid", []) if p.get("avoid") is Array else []})
	return out


func _count(players: Array, role: String) -> int:
	return players.reduce(func(n: int, p: Dictionary) -> int: return n + int(p["role"] == role), 0)


func _on_pools(pools: Array) -> void:
	if state == State.LOOKING:
		var is_commander := int(me["role"] == "commander")
		var pool := Rules.best_lobby(pools, 1 - is_commander, is_commander, me["rank"], waited)
		if pool.is_empty():
			state = State.ENTERING
			steam.open_pool({"heroes": str(1 - is_commander), "commanders": str(is_commander), "rank": "%.0f" % me["rank"]})
		else:
			_enter(int(pool["id"]))
	elif state == State.WAITING and steam.owner() == steam.my_id():
		_merge(pools)


# Moves the whole lobby into a bigger one, or an equal one with a lower id so that two never swap places.
func _merge(pools: Array) -> void:
	var seated := Rules.seated(_players())
	var commanders := _count(seated, "commander")
	var bigger := pools.filter(func(pool: Dictionary) -> bool:
		var size := int(pool["heroes"]) + int(pool["commanders"])
		return pool["id"] != steam.lobby_id and (size > seated.size() or (size == seated.size() and pool["id"] < steam.lobby_id)))
	var pool := Rules.best_lobby(bigger, seated.size() - commanders, commanders, Rules.mean_rank(seated), waited)
	if not pool.is_empty():
		steam.set_data({"goto": str(pool["id"]), "state": "closed"})


func _enter(id: int) -> void:
	steam.leave()
	state = State.ENTERING
	_busy = 0.0
	steam.join(id)


func _plan(players: Array) -> void:
	var ping := func(a: Dictionary, b: Dictionary) -> float: return steam.ping_between(a["place"], b["place"])
	var order := Rules.host_order(players, ping)
	var seats := []
	for seat in Rules.assign(players):
		var p: Dictionary = seat[0]
		seats.append({"id": p["id"], "name": p["name"], "role": p["role"], "cls": p["cls"], "rank": p["rank"], "team": seat[1], "slot": seat[2], "faction": p["faction"]})
	steam.set_open(false)
	steam.set_data({"state": "closed", "plan": JSON.stringify({"host": order[0]["id"], "seats": seats, "factions": Rules.factions_for(seats),
		"heirs": order.slice(1).map(func(p: Dictionary) -> String: return p["id"])})})


func _read_plan(plan: Variant) -> void:
	if not plan is Dictionary or not plan["seats"].any(func(s: Dictionary) -> bool: return s["id"] == str(steam.my_id())):
		_search()
		return
	state = State.FOUND
	found.emit(plan)
