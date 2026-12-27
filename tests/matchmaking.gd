extends SceneTree

# Matchmaking from the start button to the first snapshot, with many players in one process over a pretend Steam.

const Sim = preload("res://scripts/sim.gd")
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


# Plays the match without drawing it.
class FakeGame extends Node:
	var last_snap := {}
	var commands := []
	var net: Net
	var sim: Sim
	var held := false

	func _init(owner_net: Net, params: Dictionary) -> void:
		net = owner_net
		if params["host"]:
			sim = Sim.new(params["seed"], params["slots"])
		net.snapshot_received.connect(func(snap: Dictionary): last_snap = snap)

	func apply_command(peer: int, cmd: Dictionary) -> void:
		commands.append([peer, cmd])
		sim.apply_command(peer, cmd)

	func on_peer_left(peer: int) -> void:
		var hero := sim.hero_for_peer(peer)
		if hero != null:
			hero.peer = 0
		sim.commander_left(peer)

	func save() -> PackedByteArray:
		return sim.save()

	func take_over(saved: PackedByteArray, was: int) -> void:
		sim = Sim.restore(saved)
		held = true
		on_peer_left(1)
		sim.change_peer(was, 1)

	func resume() -> void:
		held = false

	func _process(_delta: float) -> void:
		if sim != null and net.game == self:
			if not held:
				sim.step()
			last_snap = sim.snapshot()
			net.broadcast_snapshot(last_snap)


class Client:
	var net: Net
	var steam: FakeSteam
	var id := 0
	var started := {}
	var snaps := []
	var lost := ""
	var roll := {}
	var presses := true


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
	await _host_quits()
	await _host_vanishes()
	await _straggler()
	await _two_hosts_vanish()
	await _connection_lost()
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
	check(Rules.host_order(players, near)[0]["id"] == "2", "a strong machine far from everyone loses to a good one nearby")
	players[0]["x"] = 40.0
	check(Rules.host_order(players, near)[0]["id"] == "1", "the strongest machine hosts when it is close enough")
	players[2]["avoid"] = ["1"]
	check(Rules.host_order(players, near)[0]["id"] == "2", "a host someone could not reach is passed over")
	check(Rules.host_order([_player(1, {"hardware": 90.0}), _player(2)], func(_a, _b) -> float: return -1.0)[0]["id"] == "1", "hardware decides when pings are unknown")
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
		c.net.game = FakeGame.new(c.net, params)
		home.add_child(c.net.game))
	c.net.snapshot_received.connect(func(snap: Dictionary): c.snaps.append(snap))
	c.net.succession.waiting.connect(func(roll: Dictionary):
		c.roll = roll
		if roll["open"] and c.presses:
			c.net.succession.ready_up())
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
	await _wait(20.0, func() -> bool: return not clients[0].snaps.is_empty() and not clients[2].net.game.commands.is_empty())
	check(clients[2].net.game.commands == [[clients[0].started["me"], {"t": "stop"}]], "orders reach the host")
	check(not clients[0].snaps.is_empty() and clients[0].snaps[-1]["ents"].size() > 0, "snapshots reach the players")
	check(clients[2].net.game.sim.hero_for_peer(clients[0].started["me"]) != null, "the player's hero is theirs to command")
	check(clients[0].net.rank.rating("hero") < 1000.0, "a loss is held against the player until the match ends")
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


# Four players in a match, best host first.
func _match_of_four(hub: FakeSteam.Hub) -> Array:
	var clients := []
	for i in 4:
		clients.append(_client(hub, 100 - i * 15, Vector2.ZERO))
		clients[i].net.find_match("P%d" % i, "melee", "commander" if i == 1 else "hero")
	await _wait(90.0, func() -> bool: return _all_started(clients))
	await _wait(5.0, func() -> bool: return false)
	return clients


func _peer(c: Client) -> int:
	return c.net.my_id()


func _in_step(clients: Array, host: Client) -> bool:
	return host.net.is_host() and host.net.game.sim != null and not host.net.game.held and clients.all(func(c: Client) -> bool:
		return c.lost == "" and (c == host or (c.net.multiplayer.get_peers().size() > 0 and host.net.multiplayer.get_peers().has(_peer(c)))))


func _host_quits() -> void:
	print("== the host quits mid-match")
	Engine.time_scale = 4.0
	var hub := FakeSteam.Hub.new()
	var clients := await _match_of_four(hub)
	check(clients[0].started["host"], "the best machine hosts first")
	var before: Dictionary = clients[0].net.game.last_snap
	var hero: int = clients[2].started["me"]
	var hero_id: int = clients[0].net.game.sim.hero_for_peer(hero).id
	clients[0].net.leave()
	var rest := clients.slice(1)
	for c: Client in rest:
		c.presses = false
	await _wait(3.0, func() -> bool: return false)
	check(rest.all(func(c: Client) -> bool: return c.roll["missing"].size() == 1 and c.roll["missing"][0][0] == "P0" and c.roll["missing"][0][2] == Net.Succession.Status.LEFT and not c.roll["open"]),
		"everyone sees only the name of the one who left, with Continue greyed out")
	var took := await _wait(10.0, func() -> bool: return rest.all(func(c: Client) -> bool: return c.roll["open"]))
	check(rest.all(func(c: Client) -> bool: return c.roll["open"]), "Continue lights up for everyone (%.1f s)" % (took + 3.0))
	var stood: float = clients[1].net.game.sim.time
	clients[1].net.succession.ready_up()
	clients[2].net.succession.ready_up()
	await _wait(3.0, func() -> bool: return false)
	check(clients[1].net.game.held and clients[1].net.game.sim.time == stood, "the match stands still until all have pressed it")
	clients[3].net.succession.ready_up()
	for c: Client in rest:
		c.presses = true
	await _wait(10.0, func() -> bool: return _in_step(rest, clients[1]))
	check(_in_step(rest, clients[1]), "the next best machine carries on and everyone follows")
	var sim: Sim = clients[1].net.game.sim
	check(float(before["time"]) - stood < 1.6, "at most about a second is lost (%.2f s)" % (float(before["time"]) - stood))
	check(sim.commander_peer.has(1), "the new host still commands")
	check(sim.hero_for_peer(hero) != null and sim.hero_for_peer(hero).id == hero_id, "players keep their heroes")
	var at := sim.time
	clients[2].net.send_command({"t": "stop"})
	await _wait(10.0, func() -> bool: return not clients[1].net.game.commands.is_empty())
	check(clients[1].net.game.commands == [[hero, {"t": "stop"}]], "orders reach the new host")
	check(sim.time > at and clients[3].snaps[-1]["time"] > at, "and the match goes on for the others")
	clients[1].net.leave()
	await _wait(40.0, func() -> bool: return _in_step(clients.slice(2), clients[2]))
	check(_in_step(clients.slice(2), clients[2]), "when that host quits too, the third takes over")
	clients[2].net.leave()
	await _wait(20.0, func() -> bool: return _in_step([clients[3]], clients[3]))
	check(_in_step([clients[3]], clients[3]), "the last one left plays on with bots")
	clients[3].net.finish_match(true)
	check(clients[3].net.rank.rating("hero") > 1000.0 and clients[0].net.rank.rating("hero") < 1000.0, "the match still counts, and quitting is a loss")
	await _clear(clients)


func _host_vanishes() -> void:
	print("== the host's machine dies without a word")
	var hub := FakeSteam.Hub.new()
	var clients := await _match_of_four(hub)
	clients[3].presses = false
	hub.unreachable = [clients[0].id]
	var rest := clients.slice(1)
	var took := await _wait(60.0, func() -> bool: return _in_step(rest, clients[1]))
	check(_in_step(rest, clients[1]), "the others notice and carry on, even if one never presses Continue (%.1f s)" % took)
	await _clear(clients)


func _straggler() -> void:
	print("== one player cannot reach the new host")
	var hub := FakeSteam.Hub.new()
	var clients := await _match_of_four(hub)
	hub.unreachable = [clients[3].id]
	clients[0].net.leave()
	await _wait(12.0, func() -> bool: return false)
	check(not clients[1].roll["open"] and not clients[2].roll["open"], "Continue stays grey for everyone")
	check(clients[2].roll["missing"].map(func(row: Array) -> String: return row[0]) == ["P0", "P3"], "and both missing names are shown")
	await _wait(20.0, func() -> bool: return _in_step([clients[1], clients[2]], clients[1]))
	check(_in_step([clients[1], clients[2]], clients[1]), "the rest continue once that player counts as disconnected")
	await _clear(clients)


func _two_hosts_vanish() -> void:
	print("== the host and the next in line die together")
	var hub := FakeSteam.Hub.new()
	var clients := await _match_of_four(hub)
	hub.unreachable = [clients[0].id, clients[1].id]
	var rest := clients.slice(2)
	var took := await _wait(90.0, func() -> bool: return _in_step(rest, clients[2]))
	check(_in_step(rest, clients[2]), "the third takes over (%.1f s)" % took)
	await _clear(clients)


func _connection_lost() -> void:
	print("== the next in line loses its own connection")
	var hub := FakeSteam.Hub.new()
	var clients := await _match_of_four(hub)
	hub.unreachable = [clients[1].id]
	await _wait(60.0, func() -> bool: return clients[1].lost != "")
	check(clients[1].lost != "" and not clients[1].net.online, "it gives up instead of playing a match of its own")
	check(_in_step([clients[0], clients[2], clients[3]], clients[0]), "and the real match is untouched")
	await _clear(clients)
	Engine.time_scale = SPEED
