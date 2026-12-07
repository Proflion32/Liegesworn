extends Node

# Steam lobbies through the GodotSteam plug-in. Everything is reached through Engine.get_singleton so
# the game still runs, offline, when the plug-in or the Steam client is missing.

signal lobbies_found(list: Array)
signal entered(lobby_id: int, ok: bool)
signal invite_accepted(lobby_id: int)
signal peer_lost(steam_id: int)

const APP_ID := 480
const GAME_KEY := "liegesworn"
const LOBBY_PUBLIC := 2
const DISTANCE_WORLDWIDE := 3
const COMPARE_EQUAL := 0
const RESULT_OK := 1
const ENTER_SUCCESS := 1

var api: Object
var ok := false
var reason := "The Steam plug-in is not installed."
var persona := ""
var lobby_id := 0


func _ready() -> void:
	if not Engine.has_singleton("Steam"):
		return
	api = Engine.get_singleton("Steam")
	OS.set_environment("SteamAppId", str(APP_ID))
	OS.set_environment("SteamGameId", str(APP_ID))
	var init: Dictionary = api.steamInitEx(APP_ID, false)
	ok = int(init.get("status", 1)) == 0
	if not ok:
		reason = "Steam is not running. Start Steam and restart the game to play online."
		return
	persona = api.getPersonaName()
	api.lobby_created.connect(_on_created)
	api.lobby_joined.connect(_on_joined)
	api.lobby_match_list.connect(_on_list)
	api.join_requested.connect(func(id: int, _friend: int): invite_accepted.emit(id))
	api.network_messages_session_request.connect(func(remote: int): api.acceptSessionWithUser(remote))
	api.network_messages_session_failed.connect(func(_r, remote, _s, _m): peer_lost.emit(int(remote)))
	var args := OS.get_cmdline_args()
	var at := args.find("+connect_lobby")
	if at >= 0 and at + 1 < args.size():
		invite_accepted.emit.call_deferred(int(args[at + 1]))


func _process(_delta: float) -> void:
	if ok:
		api.run_callbacks()


func my_id() -> int:
	return api.getSteamID() if ok else 0


func owner() -> int:
	return api.getLobbyOwner(lobby_id) if ok and lobby_id != 0 else 0


func host(max_players: int) -> void:
	api.createLobby(LOBBY_PUBLIC, max_players)


func join(id: int) -> void:
	api.joinLobby(id)


func find() -> void:
	api.addRequestLobbyListStringFilter("game", GAME_KEY, COMPARE_EQUAL)
	api.addRequestLobbyListDistanceFilter(DISTANCE_WORLDWIDE)
	api.requestLobbyList()


func invite_friends() -> void:
	if lobby_id != 0:
		api.activateGameOverlayInviteDialog(lobby_id)


func set_open(open: bool) -> void:
	if lobby_id != 0 and owner() == my_id():
		api.setLobbyJoinable(lobby_id, open)


func leave() -> void:
	if ok and lobby_id != 0:
		api.leaveLobby(lobby_id)
	lobby_id = 0


func _on_created(result: int, id: int) -> void:
	if result != RESULT_OK:
		entered.emit(0, false)
		return
	api.setLobbyData(id, "game", GAME_KEY)
	api.setLobbyData(id, "name", "%s's war" % persona)
	api.setLobbyJoinable(id, true)


func _on_joined(id: int, _permissions: int, _locked: bool, response: int) -> void:
	if response != ENTER_SUCCESS:
		entered.emit(0, false)
		return
	lobby_id = id
	entered.emit(id, true)


func _on_list(ids: Array) -> void:
	var out := []
	for id in ids:
		out.append({"id": id, "name": api.getLobbyData(id, "name"), "players": api.getNumLobbyMembers(id),
			"max": api.getLobbyMemberLimit(id)})
	lobbies_found.emit(out)
