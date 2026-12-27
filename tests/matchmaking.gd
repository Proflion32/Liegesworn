extends SceneTree

# Matchmaking from the start button to the first snapshot, with many players in one process over a pretend Steam.

const Net = preload("res://scripts/net.gd")
const Rules = preload("res://scripts/match_rules.gd")
const Rank = preload("res://scripts/rank.gd")
const Hardware = preload("res://scripts/hardware.gd")
const FakeSteam = preload("res://tests/fake_steam.gd")

const SPEED := 12.0

var failures := 0
var _next_id := 76561198000000000


class FixedHardware extends Hardware:
	var fixed := 50.0

	func measure() -> void:
		pass

	func score() -> float:
		return fixed


class FakeGame extends Node:
	var last_snap := {}
	var commands := []

	func apply_command(peer: int, cmd: Dictionary) -> void:
		commands.append([peer, cmd])

	func on_peer_left(_peer: int) -> void:
		pass


class Client:
	var net: Net
	var steam: FakeSteam
	var id := 0
	var started := {}
	var snaps := []
	var lost := ""


func check(cond: bool, what: String) -> void:
	failures += int(not cond)
	print("  PASS  " if cond else "  FAIL  ", what)


func _init() -> void:
	Engine.time_scale = SPEED
	await process_frame
	_rules()
	await _five_players()
	await _full_lobby()
	await _scattered_lobbies_merge()
	await _rank_gap()
	await _host_out_of_reach()
	await _third_commander()
	await _cancel()
	print("\n%s" % ("ALL TESTS PASSED" if failures == 0 else "%d FAILED" % failures))
	quit(0 if failures == 0 else 1)


func _player(id: int, over := {}) -> Dictionary:
	var p := {"id": str(id), "name": "P%d" % id, "role": "hero", "cls": "melee", "rank": 1000.0, "hardware": 50.0, "place": "", "avoid": []}
	p.merge(over, true)
	return p


func _rules() -> void:
	print("== match rules")
	var near := func(a: Dictionary, b: Dictionary) -> float: return absf(a["x"] - b["x"])
	var players := [_player(1, {"hardware": 100.0, "x": 260.0}), _player(2, {"hardware": 70.0, "x": 20.0}),
		_player(3, {"hardware": 60.0, "x": 0.0}), _player(4, {"hardware": 10.0, "x": 10.0})]
	check(Rules.pick_host(players, near)["id"] == "2", "a strong machine far from everyone loses to a good one nearby")
	players[0]["x"] = 40.0
	check(Rules.pick_host(players, near)["id"] == "1", "the strongest machine hosts when it is close enough")
	players[2]["avoid"] = ["1"]
	check(Rules.pick_host(players, near)["id"] == "2", "a host someone could not reach is passed over")
	check(Rules.pick_host([_player(1, {"hardware": 90.0}), _player(2)], func(_a, _b) -> float: return -1.0)["id"] == "1", "hardware decides when pings are unknown")
	var mixed := []
	for i in 10:
		mixed.append(_player(i, {"rank": 800.0 + i * 60.0, "cls": Rules.Cfg.CLASS_KEYS[i % 5]}))
	mixed.append_array([_player(10, {"role": "commander", "rank": 1300.0}), _player(11, {"role": "commander", "rank": 900.0})])
	var t := Time.get_ticks_msec()
	var seats := Rules.assign(mixed)
	var sums := [0.0, 0.0]
	var slots := {}
	var classes := [{}, {}]
	for s in seats:
		sums[s[1]] += s[0]["rank"]
		slots[s[2]] = true
		if s[0]["role"] == "hero":
			classes[s[1]][s[0]["cls"]] = true
	check(slots.size() == 12 and absf(sums[0] - sums[1]) <= 120.0, "twelve players split evenly (%.0f against %.0f)" % sums)
	check(classes[0].size() == 5 and classes[1].size() == 5, "each team gets one of every class")
	check(Time.get_ticks_msec() - t < 200, "teams are worked out quickly (%d ms)" % (Time.get_ticks_msec() - t))
	var rank := Rank.new("user://test_rank_rules.cfg")
	var before := rank.rating("hero")
	rank.begin("hero", before, before)
	check(Rank.new("user://test_rank_rules.cfg").rating("hero") < before, "quitting mid-match stays a loss")
	check(rank.finish(true) > 0.0 and rank.rating("hero") > before, "winning raises the rating")
	rank.begin("hero", 1000.0, 1000.0)
	var held := rank.rating("hero")
	rank.cancel()
	check(rank.rating("hero") > held, "a match whose host left does not count")
	DirAccess.remove_absolute("user://test_rank_rules.cfg")


func _client(hub: FakeSteam.Hub, hardware: float, place: Vector2, rating := 1000.0) -> Client:
	_next_id += 1
	var c := Client.new()
	c.id = _next_id
	var home := Node.new()
	home.name = "C%d" % _next_id
	root.add_child(home)
	set_multiplayer(MultiplayerAPI.create_default_interface(), home.get_path())
	c.net = Net.new()
	c.net.name = "Net"
	var file := "user://test_rank_%d.cfg" % _next_id
	DirAccess.remove_absolute(file)
	c.net.rank = Rank.new(file)
	for role in ["hero", "commander"]:
		c.net.rank._file.set_value(role, "rating", rating)
	c.net.hardware = FixedHardware.new()
	c.net.hardware.fixed = hardware
	home.add_child(c.net)
	c.steam = FakeSteam.new(hub, _next_id, place)
	c.net.steam.use(c.steam)
	c.net.match_started.connect(func(params: Dictionary):
		c.started = params
		c.net.game = FakeGame.new()
		home.add_child(c.net.game))
	c.net.snapshot_received.connect(func(snap: Dictionary): c.snaps.append(snap))
	c.net.match_lost.connect(func(msg: String): c.lost = msg)
	return c


func _wait(limit: float, done: Callable) -> float:
	var waited := 0.0
	while waited < limit and not done.call():
		await process_frame
		waited += root.get_process_delta_time()
	return waited


func _all_started(clients: Array) -> bool:
	return clients.all(func(c: Client) -> bool: return not c.started.is_empty())


func _clear(clients: Array) -> void:
	for c: Client in clients:
		DirAccess.remove_absolute(c.net.rank.path)
		c.net.leave()
		c.net.get_parent().queue_free()
	await process_frame


func _agree(clients: Array) -> bool:
	return clients.all(func(c: Client) -> bool: return str(c.started["slots"]) == str(clients[0].started["slots"]) and c.started["seed"] == clients[0].started["seed"])


func _five_players() -> void:
	print("== five players, two of them commanders")
	var hub := FakeSteam.Hub.new()
	var clients := [_client(hub, 55, Vector2(0, 0)), _client(hub, 100, Vector2(300, 0)), _client(hub, 80, Vector2(20, 10)),
		_client(hub, 15, Vector2(5, 0)), _client(hub, 60, Vector2(30, 0))]
	for i in 5:
		clients[i].net.find_match("P%d" % i, Rules.Cfg.CLASS_KEYS[i], "commander" if i in [1, 3] else "hero")
	var took := await _wait(90.0, func() -> bool: return _all_started(clients))
	check(_all_started(clients), "everyone is in a match after %.0f s" % took)
	if not _all_started(clients):
		return
	check(_agree(clients), "all five hold the same teams and map")
	check(clients[2].started["host"] and clients.filter(func(c: Client) -> bool: return c.started["host"]).size() == 1, "the strong, central machine is the one host")
	var teams := {}
	for s in clients[0].started["slots"]:
		if s["slot"] in Rules.Cfg.COMMANDER_SLOTS:
			teams[s["team"]] = true
	check(teams.size() == 2, "the commanders face each other")
	clients[0].net.send_command({"t": "stop"})
	var sim := preload("res://scripts/sim.gd").new(7, clients[2].started["slots"])
	var snap := sim.snapshot()
	clients[2].net.broadcast_snapshot(snap)
	await _wait(20.0, func() -> bool: return not clients[0].snaps.is_empty() and not clients[2].net.game.commands.is_empty())
	check(clients[2].net.game.commands == [[clients[0].started["me"], {"t": "stop"}]], "orders reach the host")
	check(clients[0].snaps.size() == 1 and clients[0].snaps[0]["ents"] == snap["ents"], "snapshots reach the players")
	check(sim.hero_for_peer(clients[0].started["me"]) != null, "the player's hero is theirs to command")
	var before := 1000.0
	check(clients[0].net.rank.rating("hero") < before, "a loss is held against the player until the match ends")
	clients[2].net.leave()
	await _wait(20.0, func() -> bool: return clients[0].lost != "")
	check(clients[0].lost != "" and is_equal_approx(clients[0].net.rank.rating("hero"), before), "when the host quits, the others lose no rank")
	check(clients[2].net.rank.rating("hero") < before, "and the host who quit does")
	await _clear(clients)


func _full_lobby() -> void:
	print("== twelve players")
	var hub := FakeSteam.Hub.new()
	var clients := []
	for i in 12:
		clients.append(_client(hub, 40 + i * 4, Vector2(i * 5, 0), 900 + i * 15))
		clients[i].net.find_match("P%d" % i, Rules.Cfg.CLASS_KEYS[i % 5], "commander" if i in [4, 9] else "hero")
	var took := await _wait(90.0, func() -> bool: return _all_started(clients))
	check(_all_started(clients) and _agree(clients), "a full match starts without the long wait (%.0f s)" % took)
	check(took < 40.0, "in under 40 s")
	await _clear(clients)


func _scattered_lobbies_merge() -> void:
	print("== players who opened separate lobbies")
	var hub := FakeSteam.Hub.new()
	var clients := []
	for i in 4:
		clients.append(_client(hub, 50 + i, Vector2(i, 0)))
		clients[i].net.find_match("P%d" % i, "tank")
	await _wait(3.0, func() -> bool: return hub.lobbies.size() == 4)
	var apart := hub.lobbies.size()
	await _wait(40.0, func() -> bool: return hub.lobbies.size() == 1)
	check(apart > 1 and hub.lobbies.size() == 1, "%d lobbies became one" % apart)
	await _clear(clients)


func _rank_gap() -> void:
	print("== players of very different rank")
	var hub := FakeSteam.Hub.new()
	var clients := [_client(hub, 50, Vector2.ZERO, 1000), _client(hub, 50, Vector2.ZERO, 1500)]
	for c: Client in clients:
		c.net.find_match("P", "melee")
	await _wait(20.0, func() -> bool: return hub.lobbies.size() == 1)
	check(hub.lobbies.size() == 2, "they are kept apart at first")
	await _wait(80.0, func() -> bool: return _all_started(clients))
	check(_all_started(clients), "and play each other when nobody closer turns up")
	await _clear(clients)


func _host_out_of_reach() -> void:
	print("== the chosen host cannot be reached")
	Engine.time_scale = 4.0
	var hub := FakeSteam.Hub.new()
	var clients := [_client(hub, 50, Vector2.ZERO), _client(hub, 100, Vector2.ZERO), _client(hub, 60, Vector2.ZERO)]
	hub.unreachable = [clients[1].id]
	for c: Client in clients:
		c.net.find_match("P", "melee")
	await _wait(400.0, func() -> bool: return _all_started([clients[0], clients[2]]))
	check(_all_started([clients[0], clients[2]]), "the others go back to the pool and find a match")
	check(not clients[2].started.is_empty() and clients[2].started["host"], "with the next best host")
	await _clear(clients)
	Engine.time_scale = SPEED


func _third_commander() -> void:
	print("== three commanders and a hero")
	var hub := FakeSteam.Hub.new()
	var clients := []
	for i in 4:
		clients.append(_client(hub, 50, Vector2.ZERO))
		clients[i].net.find_match("P%d" % i, "melee", "hero" if i == 3 else "commander")
	await _wait(120.0, func() -> bool: return clients.filter(func(c: Client) -> bool: return not c.started.is_empty()).size() >= 3)
	await _wait(5.0, func() -> bool: return false)
	var left := clients.filter(func(c: Client) -> bool: return c.started.is_empty())
	check(left.size() == 1 and left[0].net.searching() and left[0].net.matchmaker.me["role"] == "commander", "one commander keeps searching, the rest play")
	await _clear(clients)


func _cancel() -> void:
	print("== cancelling")
	var hub := FakeSteam.Hub.new()
	var c := _client(hub, 50, Vector2.ZERO)
	c.net.find_match("P", "melee")
	await process_frame
	await process_frame
	c.net.cancel_search()
	await _wait(5.0, func() -> bool: return false)
	check(hub.lobbies.is_empty() and not c.net.searching() and not c.net.online, "leaves the pool and stays out")
	await _clear([c])
