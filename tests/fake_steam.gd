extends RefCounted

# Stands in for the GodotSteam singleton: every instance is one signed-in player, and all of them share a Hub.

signal lobby_created(result: int, id: int)
signal lobby_joined(id: int, permissions: int, locked: bool, response: int)
signal lobby_match_list(ids: Array)
signal join_requested(id: int, friend: int)
signal network_messages_session_request(remote: int)
signal network_messages_session_failed(reason: int, remote: int, state: int, message: String)


class Hub:
	var lobbies := {}
	var inbox := {}
	var next_lobby := 9000
	# Players whose messages go nowhere.
	var unreachable := []


var hub: Hub
var id := 0
var at := Vector2.ZERO
var _filters := {}


func _init(shared: Hub, steam_id: int, place: Vector2) -> void:
	hub = shared
	id = steam_id
	at = place
	hub.inbox[id] = []


func getPersonaName() -> String:
	return "P%d" % id


func getSteamID() -> int:
	return id


func initRelayNetworkAccess() -> void:
	pass


func run_callbacks() -> void:
	pass


func createLobby(_type: int, size: int) -> void:
	hub.next_lobby += 1
	hub.lobbies[hub.next_lobby] = {"members": [id], "data": {}, "member_data": {}, "size": size, "open": true}
	_created.call_deferred(hub.next_lobby)


func _created(lobby: int) -> void:
	lobby_created.emit(1, lobby)
	lobby_joined.emit(lobby, 0, false, 1)


func joinLobby(lobby: int) -> void:
	var l: Dictionary = hub.lobbies.get(lobby, {})
	var ok: bool = not l.is_empty() and l["open"] and l["members"].size() < l["size"]
	if ok:
		l["members"].append(id)
	(func(): lobby_joined.emit(lobby, 0, false, 1 if ok else 2)).call_deferred()


func leaveLobby(lobby: int) -> void:
	if hub.lobbies.has(lobby):
		hub.lobbies[lobby]["members"].erase(id)
		if hub.lobbies[lobby]["members"].is_empty():
			hub.lobbies.erase(lobby)


func setLobbyJoinable(lobby: int, open: bool) -> void:
	hub.lobbies[lobby]["open"] = open


func setLobbyData(lobby: int, key: String, value: String) -> bool:
	if hub.lobbies[lobby]["members"][0] != id:
		return false
	hub.lobbies[lobby]["data"][key] = value
	return true


func getLobbyData(lobby: int, key: String) -> String:
	return hub.lobbies[lobby]["data"].get(key, "") if hub.lobbies.has(lobby) else ""


func setLobbyMemberData(lobby: int, key: String, value: String) -> void:
	hub.lobbies[lobby]["member_data"]["%d/%s" % [id, key]] = value


func getLobbyMemberData(lobby: int, member: int, key: String) -> String:
	return hub.lobbies[lobby]["member_data"].get("%d/%s" % [member, key], "")


func getLobbyOwner(lobby: int) -> int:
	return hub.lobbies[lobby]["members"][0] if hub.lobbies.has(lobby) else 0


func getNumLobbyMembers(lobby: int) -> int:
	return hub.lobbies[lobby]["members"].size() if hub.lobbies.has(lobby) else 0


func getLobbyMemberByIndex(lobby: int, i: int) -> int:
	return hub.lobbies[lobby]["members"][i]


func getLobbyMemberLimit(lobby: int) -> int:
	return hub.lobbies[lobby]["size"]


func addRequestLobbyListStringFilter(key: String, value: String, _compare: int) -> void:
	_filters[key] = value


func addRequestLobbyListDistanceFilter(_distance: int) -> void:
	pass


func requestLobbyList() -> void:
	var out := []
	for lobby in hub.lobbies:
		var l: Dictionary = hub.lobbies[lobby]
		if l["open"] and _filters.keys().all(func(k: String) -> bool: return l["data"].get(k, "") == _filters[k]):
			out.append(lobby)
	_filters = {}
	(func(): lobby_match_list.emit(out)).call_deferred()


func getLocalPingLocation() -> Dictionary:
	return {"location": var_to_bytes(at), "age": 1.0}


func convertPingLocationToString(location: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(location)


func parsePingLocationString(text: String) -> Dictionary:
	return {"success": true, "ping_location": Marshalls.base64_to_raw(text)}


func estimatePingTimeBetweenTwoLocations(a: PackedByteArray, b: PackedByteArray) -> int:
	return int((bytes_to_var(a) as Vector2).distance_to(bytes_to_var(b)))


func sendMessageToUser(to: int, data: PackedByteArray, flags: int, _channel: int) -> int:
	if not id in hub.unreachable and not to in hub.unreachable:
		hub.inbox[to].append({"identity": id, "payload": data, "flags": flags})
	return 1


func receiveMessagesOnChannel(_channel: int, _count: int) -> Array:
	var out: Array = hub.inbox[id]
	hub.inbox[id] = []
	return out


func acceptSessionWithUser(_remote: int) -> bool:
	return true


func closeSessionWithUser(_remote: int) -> bool:
	return true
