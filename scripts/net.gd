extends Node

const Cfg = preload("res://scripts/config.gd")
const SteamPeer = preload("res://scripts/steam_peer.gd")
const Matchmaker = preload("res://scripts/matchmaker.gd")
const Rank = preload("res://scripts/rank.gd")
const Succession = preload("res://scripts/succession.gd")
const Hardware = preload("res://scripts/hardware.gd")
const SteamLobby = preload("res://scripts/steam_lobby.gd")

signal lobby_changed
signal match_started(params: Dictionary)
signal snapshot_received(snap: Dictionary)
signal status(msg: String)
signal steam_lobbies(list: Array)
signal match_lost(msg: String)

const PORT := 7777
const MAX_SNAPSHOT := 1 << 20
const MAX_PLAYERS := 12
# How long a matched host waits for everyone before starting with whoever came.
const GATHER_TIME := 12.0

var online := false
var players := {}
var game: Node = null
var steam: SteamLobby
var on_steam := false
var matchmaker: Matchmaker
var succession: Succession
var rank := Rank.new()
var hardware := Hardware.new()
# The ranked match being gathered or played.
var plan := {}
var _gathering := 0.0
var _queued := false
var profile := {"name": "Player", "cls": "melee", "role": "hero", "faction": "bastion"}
# The faction each team plays, in the lobby and the match.
var factions := Cfg.DEFAULT_FACTIONS.duplicate()


func my_id() -> int:
	return multiplayer.get_unique_id() if online else 1


func is_host() -> bool:
	return not online or multiplayer.is_server()


func _ready() -> void:
	steam = SteamLobby.new()
	add_child(steam)
	matchmaker = Matchmaker.new(steam)
	add_child(matchmaker)
	matchmaker.found.connect(_on_match_found)
	matchmaker.progress.connect(func(text: String): status.emit(text))
	succession = Succession.new(self)
	add_child(succession)
	succession.failed.connect(_end_match)
	steam.entered.connect(_on_steam_entered)
	steam.lobbies_found.connect(func(list: Array): steam_lobbies.emit(list))
	steam.invite_accepted.connect(func(id: int): steam_join(id, profile["name"], profile["cls"], profile["role"]))
	steam.peer_lost.connect(func(steam_id: int):
		if multiplayer.multiplayer_peer is SteamPeer:
			multiplayer.multiplayer_peer.session_failed(steam_id))
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func(): _fail("Could not connect to the game."))
	multiplayer.server_disconnected.connect(func(): host_lost.call_deferred())


# Joins the pool of players looking for a ranked match.
func find_match(pname: String, cls: String, role := "hero") -> void:
	leave()
	_queued = true
	_pending_join = {"name": pname, "cls": cls, "role": role}
	hardware.measure()
	status.emit("Checking your connection...")


func cancel_search() -> void:
	leave()
	status.emit("")


func searching() -> bool:
	return _queued or matchmaker.searching() or _gathering > 0.0


# Enters the pool once this machine has been measured.
func _join_pool() -> void:
	_queued = false
	matchmaker.start({"name": _pending_join["name"], "cls": _pending_join["cls"], "role": _pending_join["role"],
		"faction": profile["faction"], "rank": rank.rating(_pending_join["role"]), "hardware": hardware.score(), "place": steam.place(), "avoid": []})


func _on_match_found(new_plan: Dictionary) -> void:
	plan = new_plan
	_gathering = GATHER_TIME
	on_steam = true
	online = true
	var peer := SteamPeer.new(steam.api)
	if plan["host"] == str(steam.my_id()):
		peer.guests = plan["seats"].map(func(s: Dictionary) -> int: return int(s["id"]))
		peer.create_host()
	else:
		peer.create_client(int(plan["host"]))
	multiplayer.multiplayer_peer = peer
	status.emit("Match found. Connecting...")


# Starts the match once everyone is here, or with bots for those who never came.
func _gather(delta: float) -> void:
	_gathering -= delta
	var seats: Array = plan["seats"]
	if multiplayer.get_peers().size() + 1 < seats.size() and _gathering > 0.0:
		return
	_gathering = 0.0
	if multiplayer.get_peers().is_empty():
		_requeue("")
		return
	players = {}
	factions = plan["factions"]
	for s in seats:
		var id := 1 if s["id"] == plan["host"] else SteamPeer.peer_id_for(int(s["id"]))
		if id == 1 or id in multiplayer.get_peers():
			players[id] = {"name": s["name"], "cls": s["cls"], "role": s["role"], "team": int(s["team"]), "slot": int(s["slot"])}
	host_start()


func _requeue(host: String) -> void:
	leave()
	status.emit("That match fell through. Looking again...")
	matchmaker.retry(host)


# Records the end of a ranked match and returns how far the rating moved.
func finish_match(won: bool) -> float:
	return rank.finish(won)


func host_lost() -> void:
	if _gathering > 0.0:
		_requeue(plan["host"])
		return
	var in_match := game != null
	if in_match and int(game.last_snap.get("winner", -1)) >= 0:
		return
	if in_match and succession.next_host():
		return
	var msg := "The match could not go on." if plan.is_empty() else "The match could not go on, so it does not count."
	if in_match:
		_end_match(msg)
	else:
		_fail(msg)


# Leaves a match that nobody can carry on with. It does not count.
func _end_match(msg: String) -> void:
	rank.cancel()
	_fail(msg)
	match_lost.emit(msg)


func _begin_ranked() -> void:
	var sums := [0.0, 0.0]
	var counts := [0, 0]
	var mine := {}
	for s in plan["seats"]:
		sums[int(s["team"])] += float(s["rank"])
		counts[int(s["team"])] += 1
		if s["id"] == str(steam.my_id()):
			mine = s
	var means := range(2).map(func(t: int) -> float: return sums[t] / counts[t] if counts[t] > 0 else Matchmaker.Rules.BOT_RANK)
	rank.begin(mine["role"], means[int(mine["team"])], means[1 - int(mine["team"])])


func start_solo(pname: String, cls: String, role := "hero") -> void:
	leave()
	online = false
	players = {1: {"name": pname, "cls": cls, "slot": Cfg.COMMANDER_SLOTS[0] if role == "commander" else 0, "team": 0, "role": role}}
	begin_match(randi() % 1000000 + 1, players, factions)


func host(pname: String, cls: String, role := "hero") -> Error:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_PLAYERS)
	if err != OK:
		status.emit("Could not open port %d (%s)." % [PORT, error_string(err)])
		return err
	multiplayer.multiplayer_peer = peer
	online = true
	players = {1: {"name": pname, "cls": cls, "slot": Cfg.COMMANDER_SLOTS[0] if role == "commander" else 0, "team": 0, "role": role}}
	status.emit("Game open on port %d. Friends join with your IP address." % PORT)
	lobby_changed.emit()
	return OK


func join(address: String, pname: String, cls: String, role := "hero") -> Error:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, PORT)
	if err != OK:
		status.emit("Could not start connecting (%s)." % error_string(err))
		return err
	multiplayer.multiplayer_peer = peer
	online = true
	_pending_join = {"name": pname, "cls": cls, "role": role}
	status.emit("Connecting to %s..." % address)
	return OK


var _pending_join := {}


func steam_host(pname: String, cls: String, role := "hero") -> void:
	leave()
	_pending_join = {"name": pname, "cls": cls, "role": role}
	status.emit("Creating a Steam lobby...")
	steam.host(MAX_PLAYERS)


func steam_join(lobby_id: int, pname: String, cls: String, role := "hero") -> void:
	leave()
	_pending_join = {"name": pname, "cls": cls, "role": role}
	status.emit("Joining the Steam lobby...")
	steam.join(lobby_id)


func _on_steam_entered(_lobby_id: int, ok: bool) -> void:
	if matchmaker.state != Matchmaker.State.IDLE:
		matchmaker.entered(ok)
		return
	if not ok:
		_fail("Could not enter the Steam lobby.")
		return
	var peer := SteamPeer.new(steam.api)
	on_steam = true
	online = true
	if steam.owner() == steam.my_id():
		peer.create_host()
		multiplayer.multiplayer_peer = peer
		var role: String = _pending_join["role"]
		players = {1: {"name": _pending_join["name"], "cls": _pending_join["cls"], "team": 0, "role": role,
			"slot": Cfg.COMMANDER_SLOTS[0] if role == "commander" else 0}}
		status.emit("Game open on Steam. Friends can find the game in Steam games or join from your invite.")
		lobby_changed.emit()
	else:
		peer.create_client(steam.owner())
		multiplayer.multiplayer_peer = peer
		status.emit("Connecting through Steam...")


func _process(delta: float) -> void:
	if _queued and hardware.score() >= 0.0:
		_join_pool()
	if _gathering > 0.0 and is_host():
		_gather(delta)
	var peer := multiplayer.multiplayer_peer
	if peer is SteamPeer and peer.is_connecting_timed_out():
		if _gathering > 0.0:
			_requeue(plan["host"])
		elif game != null:
			host_lost()
		else:
			_fail("The game did not answer through Steam.")


func steam_find() -> void:
	status.emit("Looking for Steam games...")
	steam.find()


func leave() -> void:
	matchmaker.stop()
	succession.stop()
	plan = {}
	_queued = false
	_gathering = 0.0
	if multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	if on_steam:
		steam.leave()
		on_steam = false
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	online = false
	players = {}
	game = null


func _on_connected() -> void:
	if game != null:
		return
	status.emit("Connected. Waiting for the match to start...")
	if not plan.is_empty():
		return
	register_player.rpc_id(1, _pending_join.get("name", "Player"), _pending_join.get("cls", "melee"), _pending_join.get("role", "hero"))


func _on_peer_connected(_id: int) -> void:
	pass


func _on_peer_disconnected(id: int) -> void:
	if multiplayer.is_server() and players.has(id):
		if succession.is_holding():
			succession.note_left(id)
		players.erase(id)
		sync_lobby.rpc(players, factions)
		lobby_changed.emit()
		if game != null and game.has_method("on_peer_left"):
			game.on_peer_left(id)


func _fail(msg: String) -> void:
	leave()
	status.emit(msg)
	lobby_changed.emit()


@rpc("any_peer", "reliable")
func register_player(pname: String, cls: String, role: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if players.size() >= MAX_PLAYERS:
		return
	var counts := [0, 0]
	var used := {}
	for p in players.values():
		counts[p["team"]] += 1
		used[p["slot"]] = true
	var team := 0 if counts[0] <= counts[1] else 1
	var slot := -1
	if role == "commander":
		for t in [team, 1 - team]:
			if not used.has(Cfg.COMMANDER_SLOTS[t]):
				team = t
				slot = Cfg.COMMANDER_SLOTS[t]
				break
	if slot < 0:
		role = "hero"
		slot = team
		while used.has(slot):
			slot += 2
	players[id] = {"name": pname.substr(0, 16), "cls": cls, "slot": slot, "team": team, "role": role}
	sync_lobby.rpc(players, factions)
	lobby_changed.emit()


@rpc("authority", "reliable")
func sync_lobby(p: Dictionary, teams: Array) -> void:
	players = p
	factions = teams
	lobby_changed.emit()


# Gives a team its faction for practice or the custom game being gathered. If the other team has it, the two swap.
func set_faction(team: int, key: String) -> void:
	if not is_host() or not Cfg.FACTIONS.has(key):
		return
	if factions[1 - team] == key:
		factions[1 - team] = factions[team]
	factions[team] = key
	if online:
		sync_lobby.rpc(players, factions)
	lobby_changed.emit()


func host_start() -> void:
	if not multiplayer.is_server():
		return
	if on_steam:
		steam.set_open(false)
	multiplayer.multiplayer_peer.refuse_new_connections = true
	succession.begin(plan.get("heirs", []).map(func(id: String) -> int: return int(id)))
	begin_match.rpc(randi() % 1000000 + 1, players, factions)


@rpc("authority", "call_local", "reliable")
func begin_match(map_seed: int, p: Dictionary, teams: Array) -> void:
	players = p
	factions = teams
	_gathering = 0.0
	if not plan.is_empty():
		_begin_ranked()
	var slots := []
	for id in players:
		var info: Dictionary = players[id]
		slots.append({"slot": info["slot"], "team": info["team"], "cls": info["cls"], "name": info["name"], "peer": int(id)})
	match_started.emit({"seed": map_seed, "slots": slots, "factions": factions, "me": my_id(), "host": is_host()})


func send_command(cmd: Dictionary) -> void:
	if is_host():
		if game != null:
			game.apply_command(my_id(), cmd)
	elif multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		recv_command.rpc_id(1, cmd)


@rpc("any_peer", "reliable")
func recv_command(cmd: Dictionary) -> void:
	if multiplayer.is_server() and game != null:
		game.apply_command(multiplayer.get_remote_sender_id(), cmd)


func broadcast_snapshot(snap: Dictionary) -> void:
	if online and multiplayer.is_server():
		var raw := var_to_bytes(snap)
		recv_snapshot.rpc(raw.size(), raw.compress(FileAccess.COMPRESSION_ZSTD))


@rpc("authority", "unreliable_ordered")
func recv_snapshot(size: int, packed: PackedByteArray) -> void:
	if size <= MAX_SNAPSHOT:
		snapshot_received.emit(bytes_to_var(packed.decompress(size, FileAccess.COMPRESSION_ZSTD)))


func _exit_tree() -> void:
	hardware.stop()
