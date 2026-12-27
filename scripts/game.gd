extends Node3D

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const MapData = preload("res://scripts/map_data.gd")
const WorldView = preload("res://scripts/world_view.gd")
const CameraRig = preload("res://scripts/camera_rig.gd")
const Hud = preload("res://scripts/hud.gd")
const Commander = preload("res://scripts/commander.gd")
const Keybinds = preload("res://scripts/keybinds.gd")
const Items = preload("res://scripts/items.gd")

const INTRO_SECONDS := 45.0
const MOVE_COLOR := Color("#4ade80")
const ATTACK_COLOR := Color("#f87171")
const ALERT_AREA := 16.0
# Seconds between updates while the match is held, to show the others their host is there.
const HELD_SNAPSHOT := 0.5
const ALERT_COOLDOWN := 20.0
const COMMANDED := [Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.STRUCT, Sim.Kind.KEEP]
const FIGHTERS := [Sim.Kind.HERO, Sim.Kind.LEVY, Sim.Kind.SOLDIER]

const ABILITY_ACTIONS := ["ability_q", "ability_w", "ability_e", "ability_r"]
const ITEM_ACTIONS := ["item_1", "item_2", "item_3", "item_4", "item_5", "item_6"]

signal exit_to_menu

var sim: Sim = null
var world: WorldView
var rig: CameraRig
var hud: Hud
var commander: Commander
var _alerted := {}
var my_peer := 1
var my_team := 0
var my_hero_id := -1
var hero_info := {}
var authority := true
var _acc := 0.0
# The match is standing still while players find their new host.
var _held := false
var _attack_mode := false
var last_snap := {}
# How far a finished ranked match moved the player's rating.
var rank_change := 0.0
var factions: Array = Cfg.DEFAULT_FACTIONS
var _fight_at := -100.0
var _intro_over := false


func setup(params: Dictionary) -> void:
	my_peer = int(params["me"])
	authority = bool(params["host"])
	factions = params["factions"]
	var map_seed := int(params["seed"])
	for s in params["slots"]:
		if int(s["peer"]) == my_peer:
			my_team = int(s["team"])
			if int(s["slot"]) in Cfg.COMMANDER_SLOTS:
				commander = Commander.new()
				commander.game = self
	var map := MapData.new(map_seed)
	if authority:
		sim = Sim.new(map_seed, params["slots"], factions)
		map = sim.map
	world = WorldView.new()
	world.my_team = my_team
	world.factions = factions
	add_child(world)
	world.build(map)
	rig = CameraRig.new()
	add_child(rig)
	var base: Vector2 = Cfg.BASE_POS[my_team]
	rig.center_on(Vector3(base.x, 0, base.y))
	rig.follow_target = Vector3(base.x, 0, base.y)
	if commander != null:
		rig.follow = false
		rig.hero_keys = false
		rig.blocked_keys = _commander_keys()
		add_child(commander)
	hud = Hud.new()
	hud.game = self
	hud.commander = commander
	add_child(hud)
	hud.ability_pressed.connect(func(): cast_at_cursor(0))
	hud.minimap_clicked.connect(_on_minimap)
	world.shook.connect(rig.shake)
	if commander != null:
		world.hurt.connect(_on_hurt)
	hud.leave_pressed.connect(func(): exit_to_menu.emit())
	Net.succession.waiting.connect(hud.show_waiting)
	Net.succession.resumed.connect(hud.hide_waiting)
	Net.game = self
	if not authority:
		Net.snapshot_received.connect(_on_snapshot)
	if authority:
		_publish(sim.snapshot())


func save() -> PackedByteArray:
	return sim.save()


# Becomes the host, carrying on from a save made by the one who left. `was` is the peer id this player had until now.
func take_over(saved: PackedByteArray, was: int) -> void:
	Net.snapshot_received.disconnect(_on_snapshot)
	sim = Sim.restore(saved)
	sim.skip_ids()
	authority = true
	_held = true
	on_peer_left(1)
	sim.change_peer(was, 1)
	my_peer = 1


func resume() -> void:
	_held = false
	_acc = 0.0


func apply_command(peer: int, cmd: Dictionary) -> void:
	if sim != null:
		sim.apply_command(peer, cmd)


func on_peer_left(peer: int) -> void:
	if sim != null:
		var h := sim.hero_for_peer(peer)
		if h != null:
			h.peer = 0
		sim.commander_left(peer)


func _process(_delta: float) -> void:
	if world == null:
		return
	var vp := get_viewport()
	var mouse := vp.get_mouse_position()
	if vp.gui_get_hovered_control() != null:
		world.set_hover(-1)
	elif commander != null:
		world.set_hover(commander.pick(mouse, func(_v: Dictionary) -> bool: return true))
	else:
		world.set_hover(_enemy_under(mouse))


func _physics_process(delta: float) -> void:
	if not authority or sim == null or (hud != null and hud.paused and not Net.online):
		return
	_acc += delta
	if _held:
		if _acc >= HELD_SNAPSHOT:
			_acc = 0.0
			_publish(sim.snapshot())
		return
	var steps := 0
	while _acc >= Cfg.TICK_DT and steps < 4:
		_acc -= Cfg.TICK_DT
		steps += 1
		sim.step()
		if sim.tick % Cfg.SNAPSHOT_EVERY == 0:
			_publish(sim.snapshot())


func fast_forward(seconds: float) -> void:
	if sim == null:
		return
	for i in int(seconds * Cfg.TICK_RATE):
		sim.step()
		if sim.tick % Cfg.SNAPSHOT_EVERY == 0:
			var snap := sim.snapshot()
			if i > int(seconds * Cfg.TICK_RATE) - 10:
				_publish(snap)


func _publish(snap: Dictionary) -> void:
	Net.broadcast_snapshot(snap)
	_on_snapshot(snap)


func _on_snapshot(snap: Dictionary) -> void:
	if int(snap["winner"]) >= 0 and int(last_snap.get("winner", -1)) < 0:
		rank_change = Net.finish_match(int(snap["winner"]) == my_team)
	last_snap = snap
	for row in snap["heroes"]:
		hero_info[int(row[0])] = row
		if int(row[2]) == my_peer:
			my_hero_id = int(row[0])
	world.my_hero_id = my_hero_id
	world.apply_snapshot(snap, hero_info)
	if world.visuals.has(my_hero_id):
		rig.set_follow_target(world.visuals[my_hero_id]["target"])
	if commander != null:
		commander.prune()
	hud.refresh(snap)
	_update_music(snap)


func _commander_keys() -> Array:
	var out := []
	for a in Keybinds.ACTIONS:
		if a[0].begins_with("card_") or a[0].begins_with("select_"):
			out.append_array(Keybinds.keys(a[0]))
	return out


func ping(at: Vector3, col: Color) -> void:
	world.order_marker(at, col)
	UiSound.play("order_attack" if col == ATTACK_COLOR else "order")


func flash(id: int, col: Color) -> void:
	world.flash_unit(id, col)
	UiSound.play("order_attack" if col == ATTACK_COLOR else "order")


func _update_music(snap: Dictionary) -> void:
	var winner := int(snap["winner"])
	if winner >= 0:
		Music.play("victory" if winner == my_team else "defeat")
		return
	var ents: PackedFloat32Array = snap["ents"]
	var towers := 0
	var mine := []
	var enemies := []
	for i in range(0, ents.size(), Sim.ENT_STRIDE):
		if ents[i + 8] < 0.5:
			continue
		var kind := int(ents[i + 1])
		var team := int(ents[i + 2])
		if kind == Sim.Kind.TOWER:
			towers += 1
		var at := Vector2(ents[i + 3], ents[i + 4])
		if team == my_team:
			if int(ents[i]) == my_hero_id or (commander != null and kind in COMMANDED):
				mine.append(at)
		elif team in [0, 1] and kind in FIGHTERS:
			enemies.append(at)
	var now := float(snap["time"])
	var near_enemy := false
	for e: Vector2 in enemies:
		for m: Vector2 in mine:
			if e.distance_to(m) < 14.0:
				near_enemy = true
				break
		if near_enemy:
			break
	if near_enemy:
		_intro_over = true
		_fight_at = now
	var calm := now - _fight_at > 8.0
	if commander != null:
		if calm:
			Music.play(_theme() if now < INTRO_SECONDS else "commander")
		else:
			Music.play("battle_intense" if now > 900.0 else "commander_war")
		return
	var me: Vector2 = mine[0] if not mine.is_empty() else Vector2.INF
	var off_lane := me != Vector2.INF and not world.map.tile_at(int(me.x), int(me.y)) in [MapData.T_PATH, MapData.T_PLAZA]
	if now < INTRO_SECONDS and not _intro_over:
		Music.play(_theme())
	elif calm and off_lane:
		Music.play("jungle")
	else:
		Music.play("battle_intense" if towers < 10 or now > 900.0 else "battle")


func _theme() -> String:
	return Cfg.FACTIONS[factions[my_team]]["theme"]


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("game_menu") and (commander != null or not _attack_mode):
		hud.toggle_pause()
		get_viewport().set_input_as_handled()
		return
	if commander != null:
		return
	for k in ABILITY_ACTIONS.size():
		if event.is_action_pressed(ABILITY_ACTIONS[k]):
			if event is InputEventWithModifiers and event.ctrl_pressed:
				Net.send_command({"t": "learn", "k": k})
			else:
				cast_at_cursor(k)
			return
	for i in ITEM_ACTIONS.size():
		if event.is_action_pressed(ITEM_ACTIONS[i]):
			use_item_at_cursor(i)
			return
	if event.is_action_pressed("recall"):
		Net.send_command({"t": "recall"})
	elif event.is_action_pressed("order_stop"):
		Net.send_command({"t": "stop"})
		_attack_mode = false
	elif event.is_action_pressed("order_attack_move"):
		_attack_mode = true
		Input.set_default_cursor_shape(Input.CURSOR_CROSS)
	elif event.is_action_pressed("game_menu"):
		_cancel_attack_mode()
	elif event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_cancel_attack_mode()
			_order_at(mb.position, false)
		elif mb.button_index == MOUSE_BUTTON_LEFT and _attack_mode:
			_cancel_attack_mode()
			_order_at(mb.position, true)


func _cancel_attack_mode() -> void:
	_attack_mode = false
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func _order_at(screen: Vector2, attack_move: bool) -> void:
	var enemy := _enemy_under(screen)
	if enemy >= 0:
		Net.send_command({"t": "attack", "target": enemy})
		flash(enemy, ATTACK_COLOR)
		return
	var g := rig.ground_point(screen)
	Net.send_command({"t": "amove" if attack_move else "move", "x": g.x, "y": g.z})
	ping(g, ATTACK_COLOR if attack_move else MOVE_COLOR)


# Casts ability 0 to 3 at whatever is under the cursor.
func cast_at_cursor(k: int) -> void:
	_send_aimed({"t": "cast", "k": k}, Cfg.hero(factions[my_team], hero_info[my_hero_id][Sim.Hero.CLS])["abilities"][k])


func use_item_at_cursor(i: int) -> void:
	var items: Array = hero_info[my_hero_id][Sim.Hero.ITEMS]
	if i < items.size() and items[i] != "" and Items.ALL[items[i]].has("active"):
		_send_aimed({"t": "use", "i": i}, Items.ALL[items[i]]["active"])


func _send_aimed(cmd: Dictionary, ability: Dictionary) -> void:
	var mouse := get_viewport().get_mouse_position()
	var ground := rig.ground_point(mouse)
	cmd.merge({"x": ground.x, "y": ground.z, "target": -1})
	if ability["aim"] == "ally":
		cmd["target"] = _unit_under(mouse, 70.0, true)
	elif ability["aim"] == "enemy":
		cmd["target"] = _enemy_under(mouse, 70.0)
	Net.send_command(cmd)


func _enemy_under(screen: Vector2, max_px := 42.0) -> int:
	return _unit_under(screen, max_px, false)


func _unit_under(screen: Vector2, max_px: float, friendly: bool) -> int:
	var best := -1
	var best_d := max_px
	for v in world.visuals.values():
		if not v["alive"] or (v["team"] == my_team) != friendly or int(v["kind"]) == Sim.Kind.MINE:
			continue
		var node: Node3D = v["node"]
		var c: Vector3 = node.position + Vector3(0, float(v["height"]) * 0.5, 0)
		if rig.cam.is_position_behind(c):
			continue
		var d := rig.cam.unproject_position(c).distance_to(screen)
		var allowance := 18.0 if v["kind"] == Sim.Kind.LEVY else 0.0
		if v["kind"] == Sim.Kind.TOWER or v["kind"] == Sim.Kind.KEEP:
			allowance = -40.0
		if d + allowance < best_d:
			best_d = d + allowance
			best = int(v["id"])
	return best


func _on_hurt(id: int) -> void:
	var v: Dictionary = world.visuals[id]
	var at: Vector3 = v["target"]
	var screen := get_viewport().get_visible_rect()
	if not rig.cam.is_position_behind(at) and screen.has_point(rig.cam.unproject_position(at)):
		return
	var area := Vector2i(int(at.x / ALERT_AREA), int(at.z / ALERT_AREA))
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_alerted.get(area, -ALERT_COOLDOWN)) < ALERT_COOLDOWN:
		return
	_alerted[area] = now
	var base := int(v["kind"]) in [Sim.Kind.STRUCT, Sim.Kind.KEEP, Sim.Kind.TOWER, Sim.Kind.WORKER]
	hud.notice("Your base is under attack" if base else "Your army is under attack")
	hud.minimap.ping(Vector2(at.x, at.z))


func _on_minimap(tile: Vector2, right: bool) -> void:
	if right and commander != null:
		commander.minimap_order(tile)
	elif right:
		Net.send_command({"t": "move", "x": tile.x, "y": tile.y})
	else:
		rig.follow = false
		rig.center_on(Vector3(tile.x, 0, tile.y))
