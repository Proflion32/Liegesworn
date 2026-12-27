extends Node

# Keeps a match going when its host drops out. The host shares the order in which players would take over and sends
# the next two a full save every second. When the host goes, the first in line rebuilds the match from its save and the
# others connect to it, while a waiting screen names who disconnected and lets the rest continue once the match is ready. Steam games only: players joined by IP address have no way to reach each other.

const SteamPeer = preload("res://scripts/steam_peer.gd")

# What the waiting screen shows: "missing" players as [name, team, Status], whether Continue is "open", how many are
# "ready" "of" those here, and the seconds "left" until the match continues by itself.
signal waiting(roll: Dictionary)
signal resumed
signal failed(msg: String)

const SAVE_EVERY := 1.0
const HEIRS := 2
const MAX_SAVE := 1 << 22
# A connected host that sends nothing for this long is gone.
const SILENCE := 6.0
# How long to try the next host before moving on to the one after.
const ANSWER_TIME := 8.0
# Continue stays grey for at least this long, and until it works for everyone still in the match.
const LIGHT_AFTER := 5.0
# A player who has not reached the new host by now has disconnected too, and stops holding up the rest.
const GIVE_UP_AFTER := 20.0
# How long Continue stays lit before the match goes on by itself.
const CONTINUE_AFTER := 20.0
const ROLL_EVERY := 0.5

enum Status { CONNECTING, LEFT }

var net: Node
# Steam ids of everyone but the host, next to take over first.
var line := []
var _told := []
var _save := PackedByteArray()
var _save_size := 0
var _since_save := 0.0
var _quiet := 0.0
var _heard := false
var _cut_off := false
# The new host is holding the match on the waiting screen.
var _holding := false
var _held_for := 0.0
var _lit_for := -1.0
var _ready_ids := {}
var _since_roll := 0.0
# Rows for the players who are gone.
var _left := []


func _init(owner_net: Node) -> void:
	net = owner_net
	name = "Succession"
	net.snapshot_received.connect(func(_snap: Dictionary):
		_heard = true
		_quiet = 0.0)


func begin(order: Array) -> void:
	stop()
	line = order


func stop() -> void:
	line = []
	_told = []
	_save = PackedByteArray()
	_since_save = 0.0
	_heard = false
	_cut_off = false
	_holding = false
	_left = []


# Moves on to the next host in line. False if there is nobody left to carry on with.
func next_host() -> bool:
	_heard = false
	_quiet = 0.0
	if line.is_empty():
		return false
	if net.players.has(1):
		note_left(1)
		net.players.erase(1)
	var heir: int = line.pop_front()
	if heir != net.steam.my_id():
		var peer := SteamPeer.new(net.steam.api)
		peer.patience = ANSWER_TIME
		peer.create_client(heir)
		net.multiplayer.multiplayer_peer = peer
		var id := SteamPeer.peer_id_for(heir)
		waiting.emit({"missing": _left, "open": false, "ready": 0, "of": 0, "left": 0.0})
		# Should this one be gone as well, it joins the others who left.
		if net.players.has(id):
			net.players[1] = net.players[id]
			net.players.erase(id)
		return true
	if _save.is_empty():
		return false
	_take_over()
	return true


func _take_over() -> void:
	var peer := SteamPeer.new(net.steam.api)
	peer.guests = line.duplicate()
	peer.create_host()
	peer.refuse_new_connections = line.is_empty()
	net.multiplayer.multiplayer_peer = peer
	var was := SteamPeer.peer_id_for(net.steam.my_id())
	net.players[1] = net.players[was]
	net.players.erase(was)
	net.game.take_over(_save.decompress(_save_size, FileAccess.COMPRESSION_ZSTD), was)
	_save = PackedByteArray()
	_told = []
	_holding = true
	_held_for = 0.0
	_lit_for = -1.0
	_ready_ids = {}
	_send_roll()


func _process(delta: float) -> void:
	if not net.on_steam or net.game == null or int(net.game.last_snap.get("winner", -1)) >= 0:
		return
	if not net.is_host():
		_listen(delta)
	elif _holding:
		_gather(delta)
	else:
		_since_save += delta
		if _since_save >= SAVE_EVERY:
			_since_save = 0.0
			_share()


func _listen(delta: float) -> void:
	if not _heard:
		return
	_quiet += minf(delta, 0.25)
	if _quiet > SILENCE:
		_cut_off = true
		net.host_lost()


func _gather(delta: float) -> void:
	_held_for += delta
	_since_roll += delta
	var here := multiplayer.get_peers()
	var absent := _absent()
	if _lit_for >= 0.0:
		_lit_for += delta
	elif _held_for >= GIVE_UP_AFTER or (absent.is_empty() and _held_for >= LIGHT_AFTER):
		if here.is_empty() and not absent.is_empty() and _cut_off:
			failed.emit("You lost your connection to the match.")
			return
		_lit_for = 0.0
	if _lit_for >= CONTINUE_AFTER or (_ready_ids.has(1) and Array(here).all(func(id: int) -> bool: return _ready_ids.has(id))):
		_resume()
	elif _since_roll >= ROLL_EVERY:
		_send_roll()


func _resume() -> void:
	_holding = false
	_cut_off = false
	_left = []
	multiplayer.multiplayer_peer.refuse_new_connections = true
	for id in _absent():
		net.players.erase(id)
		net.game.on_peer_left(id)
	net.sync_lobby.rpc(net.players, net.factions)
	_share()
	net.game.resume()
	_recv_resumed.rpc()


# This player has pressed Continue.
func ready_up() -> void:
	if net.is_host():
		_mark_ready(1)
	else:
		_recv_ready.rpc_id(1)


func _mark_ready(id: int) -> void:
	if _holding and _lit_for >= 0.0 and not _ready_ids.has(id):
		_ready_ids[id] = true
		_send_roll()


func _send_roll() -> void:
	_since_roll = 0.0
	var missing := _left.duplicate()
	if _held_for >= LIGHT_AFTER:
		for id in _absent():
			missing.append([net.players[id]["name"], net.players[id]["team"], Status.LEFT if _lit_for >= 0.0 else Status.CONNECTING])
	_recv_roll.rpc({"missing": missing, "open": _lit_for >= 0.0, "ready": _ready_ids.size(), "of": multiplayer.get_peers().size() + 1,
		"left": CONTINUE_AFTER - maxf(_lit_for, 0.0)})


# Peer ids of the players who have yet to reach the new host.
func _absent() -> Array:
	return net.players.keys().filter(func(id: int) -> bool: return id != 1 and not id in multiplayer.get_peers())


# Adds a player who dropped out, while the match is held, to those named on the waiting screen.
func note_left(id: int) -> void:
	_left.append([net.players[id]["name"], net.players[id]["team"], Status.LEFT])
	_ready_ids.erase(id)


func is_holding() -> bool:
	return _holding


func _share() -> void:
	var here: Array = multiplayer.multiplayer_peer.steam_ids()
	line = line.filter(func(id: int) -> bool: return id in here)
	line.append_array(here.filter(func(id: int) -> bool: return not id in line))
	if line.is_empty():
		return
	if line != _told:
		_told = line.duplicate()
		_recv_line.rpc(line)
	var save: PackedByteArray = net.game.save()
	var packed := save.compress(FileAccess.COMPRESSION_ZSTD)
	for heir in line.slice(0, HEIRS):
		_recv_save.rpc_id(SteamPeer.peer_id_for(heir), save.size(), packed)


@rpc("authority", "reliable")
func _recv_line(order: Array) -> void:
	line = order
	_cut_off = false


@rpc("authority", "reliable")
func _recv_save(size: int, packed: PackedByteArray) -> void:
	if size <= MAX_SAVE:
		_save_size = size
		_save = packed


@rpc("authority", "call_local", "reliable")
func _recv_roll(roll: Dictionary) -> void:
	waiting.emit(roll)


@rpc("any_peer", "reliable")
func _recv_ready() -> void:
	if multiplayer.is_server():
		_mark_ready(multiplayer.get_remote_sender_id())


@rpc("authority", "call_local", "reliable")
func _recv_resumed() -> void:
	_left = []
	resumed.emit()
