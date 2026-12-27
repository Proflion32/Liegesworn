extends MultiplayerPeerExtension

# Godot multiplayer over Steam Networking Messages: Steam relays the traffic, so nobody forwards
# ports or shares an IP. The host is peer 1; everyone else derives their peer id from their Steam ID.

const SEND_UNRELIABLE := 0
const SEND_RELIABLE := 8
const MAX_PACKET := 512 * 1024
const HELLO_EVERY := 0.5
const CONNECT_TIMEOUT := 15.0

enum Msg { HELLO, DATA, BYE }

var steam: Object
var _server := false
var _uid := 0
var _host_steam := 0
var _status := CONNECTION_DISCONNECTED
var _peers := {}
var _ids := {}
var _inbox: Array = []
var _target := 0
var _channel := 0
var _mode := TRANSFER_MODE_RELIABLE
var _refuse := false
# Steam ids allowed to join, or empty to let anyone in.
var guests := []
var _hello_at := 0.0
var _started_at := 0.0
# Seconds to wait for the host to answer.
var patience := CONNECT_TIMEOUT


func _init(api: Object) -> void:
	steam = api


static func peer_id_for(steam_id: int) -> int:
	return (steam_id & 0x3FFFFFFF) + 2


func create_host() -> void:
	_server = true
	_uid = 1
	_status = CONNECTION_CONNECTED


func create_client(host_steam_id: int) -> void:
	_server = false
	_host_steam = host_steam_id
	_uid = peer_id_for(steam.getSteamID())
	_status = CONNECTION_CONNECTING
	_started_at = _now()
	_hello_at = 0.0


func is_connecting_timed_out() -> bool:
	return _status == CONNECTION_CONNECTING and _now() - _started_at > patience


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _send(steam_id: int, kind: int, payload := PackedByteArray(), reliable := true) -> void:
	var data := PackedByteArray([kind, _channel])
	data.append_array(payload)
	steam.sendMessageToUser(steam_id, data, SEND_RELIABLE if reliable else SEND_UNRELIABLE, 0)


func _add_peer(steam_id: int, peer_id: int) -> void:
	_peers[peer_id] = steam_id
	_ids[steam_id] = peer_id
	peer_connected.emit(peer_id)


func _drop_peer(steam_id: int) -> void:
	if not _ids.has(steam_id):
		return
	var peer_id: int = _ids[steam_id]
	_ids.erase(steam_id)
	_peers.erase(peer_id)
	peer_disconnected.emit(peer_id)
	if not _server and peer_id == 1:
		_status = CONNECTION_DISCONNECTED


func steam_ids() -> Array:
	return _ids.keys()


func session_failed(steam_id: int) -> void:
	_drop_peer(steam_id)


func _poll() -> void:
	if _status == CONNECTION_DISCONNECTED:
		return
	if _status == CONNECTION_CONNECTING and _now() - _hello_at > HELLO_EVERY:
		_hello_at = _now()
		_send(_host_steam, Msg.HELLO)
	for msg in steam.receiveMessagesOnChannel(0, 256):
		var from := int(msg["identity"])
		var data: PackedByteArray = msg["payload"]
		if data.size() < 2:
			continue
		match int(data[0]):
			Msg.HELLO:
				if _server and not _ids.has(from) and not _refuse and (guests.is_empty() or from in guests):
					_add_peer(from, peer_id_for(from))
					_send(from, Msg.HELLO)
				elif not _server and from == _host_steam and _status == CONNECTION_CONNECTING:
					_status = CONNECTION_CONNECTED
					_add_peer(from, 1)
			Msg.DATA:
				if _ids.has(from):
					var reliable := (int(msg.get("flags", SEND_RELIABLE)) & SEND_RELIABLE) != 0
					_inbox.append([data.slice(2), _ids[from], int(data[1]),
						TRANSFER_MODE_RELIABLE if reliable else TRANSFER_MODE_UNRELIABLE])
			Msg.BYE:
				_drop_peer(from)


func _put_packet_script(buffer: PackedByteArray) -> Error:
	if _status != CONNECTION_CONNECTED:
		return ERR_UNCONFIGURED
	var reliable := _mode != TRANSFER_MODE_UNRELIABLE
	if _target > 0:
		if not _peers.has(_target):
			return ERR_INVALID_PARAMETER
		_send(_peers[_target], Msg.DATA, buffer, reliable)
		return OK
	for peer_id in _peers:
		if _target < 0 and peer_id == -_target:
			continue
		_send(_peers[peer_id], Msg.DATA, buffer, reliable)
	return OK


func _get_packet_script() -> PackedByteArray:
	return _inbox.pop_front()[0] if not _inbox.is_empty() else PackedByteArray()


func _get_available_packet_count() -> int:
	return _inbox.size()


func _get_max_packet_size() -> int:
	return MAX_PACKET


func _get_packet_peer() -> int:
	return _inbox[0][1] if not _inbox.is_empty() else 0


func _get_packet_channel() -> int:
	return _inbox[0][2] if not _inbox.is_empty() else 0


func _get_packet_mode() -> TransferMode:
	return _inbox[0][3] if not _inbox.is_empty() else TRANSFER_MODE_RELIABLE


func _set_transfer_channel(channel: int) -> void:
	_channel = channel


func _get_transfer_channel() -> int:
	return _channel


func _set_transfer_mode(mode: TransferMode) -> void:
	_mode = mode


func _get_transfer_mode() -> TransferMode:
	return _mode


func _set_target_peer(peer: int) -> void:
	_target = peer


func _is_server() -> bool:
	return _server


func _is_server_relay_supported() -> bool:
	return true


func _get_unique_id() -> int:
	return _uid


func _get_connection_status() -> ConnectionStatus:
	return _status


func _set_refuse_new_connections(enable: bool) -> void:
	_refuse = enable


func _is_refusing_new_connections() -> bool:
	return _refuse


func _disconnect_peer(peer: int, _force: bool) -> void:
	if _peers.has(peer):
		var steam_id: int = _peers[peer]
		_send(steam_id, Msg.BYE)
		steam.closeSessionWithUser(steam_id)
		_drop_peer(steam_id)


func _close() -> void:
	for steam_id in _ids.keys():
		_send(steam_id, Msg.BYE)
		steam.closeSessionWithUser(steam_id)
	_peers.clear()
	_ids.clear()
	_inbox.clear()
	_status = CONNECTION_DISCONNECTED
