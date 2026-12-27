extends Node

# Steam lobbies through the GodotSteam plug-in. Everything is reached through Engine.get_singleton so
# the game still runs, offline, when the plug-in or the Steam client is missing.

signal lobbies_found(list: Array)
signal pools_found(list: Array)
signal entered(lobby_id: int, ok: bool)
signal invite_accepted(lobby_id: int)
signal peer_lost(steam_id: int)

const APP_ID := 480
const GAME_KEY := "liegesworn"
# Custom games people browse, and pools the matchmaker fills.
const CUSTOM := "custom"
const POOL := "pool"
const LOBBY_PUBLIC := 2
const DISTANCE_WORLDWIDE := 3
const COMPARE_EQUAL := 0
const RESULT_OK := 1
const ENTER_SUCCESS := 1
# Room for a few more than a match holds, as members come and go.
const POOL_SIZE := 16

var api: Object
var ok := false
var reason := "The Steam plug-in is not installed."
var persona := ""
var lobby_id := 0
var _creating := {}
var _finding := ""
# Whether a lobby is still wanted by the time Steam lets us into it.
var _entering := false


func _ready() -> void:
	if not Engine.has_singleton("Steam"):
		return
	OS.set_environment("SteamAppId", str(APP_ID))
	OS.set_environment("SteamGameId", str(APP_ID))
	var steam := Engine.get_singleton("Steam")
	var init: Dictionary = steam.steamInitEx(APP_ID, false)
	if int(init.get("status", 1)) != 0:
		reason = "Steam is not running. Start Steam and restart the game to play online."
		return
	use(steam)
	var args := OS.get_cmdline_args()
	var at := args.find("+connect_lobby")
	if at >= 0 and at + 1 < args.size():
		invite_accepted.emit.call_deferred(int(args[at + 1]))


func use(steam: Object) -> void:
	api = steam
	ok = true
	persona = api.getPersonaName()
	api.initRelayNetworkAccess()
	api.lobby_created.connect(_on_created)
	api.lobby_joined.connect(_on_joined)
	api.lobby_match_list.connect(_on_list)
	api.join_requested.connect(func(id: int, _friend: int): invite_accepted.emit(id))
	api.network_messages_session_request.connect(func(remote: int): api.acceptSessionWithUser(remote))
	api.network_messages_session_failed.connect(func(_r, remote, _s, _m): peer_lost.emit(int(remote)))


func _process(_delta: float) -> void:
	if ok:
		api.run_callbacks()


func my_id() -> int:
	return api.getSteamID() if ok else 0


func owner() -> int:
	return api.getLobbyOwner(lobby_id) if ok and lobby_id != 0 else 0


func host(max_players: int) -> void:
	_create({"kind": CUSTOM, "name": "%s's war" % persona}, max_players)


# Opens a pool for the matchmaker with `values` as its first lobby data.
func open_pool(values: Dictionary) -> void:
	values.merge({"kind": POOL, "state": "open"})
	_create(values, POOL_SIZE)


func _create(values: Dictionary, size: int) -> void:
	_creating = values
	_entering = true
	api.createLobby(LOBBY_PUBLIC, size)


func join(id: int) -> void:
	_entering = true
	api.joinLobby(id)


func find() -> void:
	_request(CUSTOM)


func find_pools() -> void:
	api.addRequestLobbyListStringFilter("state", "open", COMPARE_EQUAL)
	_request(POOL)


func _request(kind: String) -> void:
	_finding = kind
	api.addRequestLobbyListStringFilter("game", GAME_KEY, COMPARE_EQUAL)
	api.addRequestLobbyListStringFilter("version", version(), COMPARE_EQUAL)
	api.addRequestLobbyListStringFilter("kind", kind, COMPARE_EQUAL)
	api.addRequestLobbyListDistanceFilter(DISTANCE_WORLDWIDE)
	api.requestLobbyList()


static func version() -> String:
	return ProjectSettings.get_setting("application/config/version")


func set_data(values: Dictionary) -> void:
	for key in values:
		api.setLobbyData(lobby_id, key, values[key])


func data(key: String) -> String:
	return api.getLobbyData(lobby_id, key)


func set_member(key: String, value: String) -> void:
	api.setLobbyMemberData(lobby_id, key, value)


func member(id: int, key: String) -> String:
	return api.getLobbyMemberData(lobby_id, id, key)


func members() -> Array:
	return range(api.getNumLobbyMembers(lobby_id)).map(func(i: int) -> int: return api.getLobbyMemberByIndex(lobby_id, i))


# Where this machine sits in Steam's network, as text other players can measure against; empty until Steam knows.
func place() -> String:
	var here: Dictionary = api.getLocalPingLocation()
	return api.convertPingLocationToString(here["location"]) if float(here.get("age", -1.0)) >= 0.0 else ""


# Milliseconds between two places, or less than zero when Steam cannot tell.
func ping_between(a: String, b: String) -> float:
	if a == "" or b == "":
		return -1.0
	return api.estimatePingTimeBetweenTwoLocations(_location(a), _location(b))


func _location(text: String) -> PackedByteArray:
	var parsed: Dictionary = api.parsePingLocationString(text)
	return parsed.get("ping_location", parsed.get("location", PackedByteArray()))


func invite_friends() -> void:
	if lobby_id != 0:
		api.activateGameOverlayInviteDialog(lobby_id)


func set_open(open: bool) -> void:
	if lobby_id != 0 and owner() == my_id():
		api.setLobbyJoinable(lobby_id, open)


func leave() -> void:
	_entering = false
	if ok and lobby_id != 0:
		api.leaveLobby(lobby_id)
	lobby_id = 0


func _on_created(result: int, id: int) -> void:
	if result != RESULT_OK:
		entered.emit(0, false)
		return
	_creating.merge({"game": GAME_KEY, "version": version()})
	for key in _creating:
		api.setLobbyData(id, key, _creating[key])
	api.setLobbyJoinable(id, true)


func _on_joined(id: int, _permissions: int, _locked: bool, response: int) -> void:
	if not _entering:
		api.leaveLobby(id)
		return
	_entering = false
	if response != ENTER_SUCCESS:
		entered.emit(0, false)
		return
	lobby_id = id
	entered.emit(id, true)


func _on_list(ids: Array) -> void:
	var out := []
	if _finding == POOL:
		for id in ids:
			out.append({"id": int(id), "heroes": int(api.getLobbyData(id, "heroes")), "commanders": int(api.getLobbyData(id, "commanders")),
				"rank": float(api.getLobbyData(id, "rank"))})
		pools_found.emit(out)
		return
	for id in ids:
		out.append({"id": id, "name": api.getLobbyData(id, "name"), "players": api.getNumLobbyMembers(id),
			"max": api.getLobbyMemberLimit(id)})
	lobbies_found.emit(out)
