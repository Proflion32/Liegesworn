extends Node

const Cfg = preload("res://scripts/config.gd")

signal lobby_changed
signal match_started(params: Dictionary)
signal snapshot_received(snap: Dictionary)
signal status(msg: String)

const PORT := 7777
const MAX_PLAYERS := 12

var online := false
var players := {}
var game: Node = null


func my_id() -> int:
	return multiplayer.get_unique_id() if online else 1


func is_host() -> bool:
	return not online or multiplayer.is_server()


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func(): _fail("Could not connect to the host."))
	multiplayer.server_disconnected.connect(func(): _fail("The host left the game."))


func start_solo(pname: String, cls: String, role := "hero") -> void:
	leave()
	online = false
	players = {1: {"name": pname, "cls": cls, "slot": Cfg.COMMANDER_SLOTS[0] if role == "commander" else 0, "team": 0, "role": role}}
	begin_match(randi() % 1000000 + 1, players)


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
	status.emit("Hosting on port %d. Friends join with your IP address." % PORT)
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


func leave() -> void:
	if multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	online = false
	players = {}
	game = null


func _on_connected() -> void:
	status.emit("Connected. Waiting for the host to start...")
	register_player.rpc_id(1, _pending_join.get("name", "Player"), _pending_join.get("cls", "melee"), _pending_join.get("role", "hero"))


func _on_peer_connected(_id: int) -> void:
	pass


func _on_peer_disconnected(id: int) -> void:
	if multiplayer.is_server() and players.has(id):
		players.erase(id)
		sync_lobby.rpc(players)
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
	sync_lobby.rpc(players)
	lobby_changed.emit()


@rpc("authority", "reliable")
func sync_lobby(p: Dictionary) -> void:
	players = p
	lobby_changed.emit()


func host_start() -> void:
	if not multiplayer.is_server():
		return
	begin_match.rpc(randi() % 1000000 + 1, players)


@rpc("authority", "call_local", "reliable")
func begin_match(map_seed: int, p: Dictionary) -> void:
	players = p
	var slots := []
	for id in players:
		var info: Dictionary = players[id]
		slots.append({"slot": info["slot"], "team": info["team"], "cls": info["cls"], "name": info["name"], "peer": int(id)})
	match_started.emit({"seed": map_seed, "slots": slots, "me": my_id(), "host": is_host()})


func send_command(cmd: Dictionary) -> void:
	if is_host():
		if game != null:
			game.apply_command(my_id(), cmd)
	else:
		recv_command.rpc_id(1, cmd)


@rpc("any_peer", "reliable")
func recv_command(cmd: Dictionary) -> void:
	if multiplayer.is_server() and game != null:
		game.apply_command(multiplayer.get_remote_sender_id(), cmd)


func broadcast_snapshot(snap: Dictionary) -> void:
	if online and multiplayer.is_server():
		recv_snapshot.rpc(snap)


@rpc("authority", "unreliable_ordered")
func recv_snapshot(snap: Dictionary) -> void:
	snapshot_received.emit(snap)
