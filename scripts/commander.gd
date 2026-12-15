extends Node

const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Models = preload("res://scripts/models.gd")
const Keybinds = preload("res://scripts/keybinds.gd")

signal selection_changed
signal groups_changed

const DOUBLE_TAP := 0.35
const DRAG_PX := 6.0
const UNIT_KINDS := [Sim.Kind.WORKER, Sim.Kind.SOLDIER]
const BUILDING_KINDS := [Sim.Kind.KEEP, Sim.Kind.STRUCT]
const PICKABLE := [Sim.Kind.HERO, Sim.Kind.LEVY, Sim.Kind.TOWER, Sim.Kind.KEEP, Sim.Kind.WORKER, Sim.Kind.SOLDIER,
	Sim.Kind.STRUCT, Sim.Kind.MINE, Sim.Kind.CREEP]

var game
var selected: Array = []
var groups: Array = []
var placing := ""
var mode := ""
var drag_rect := Rect2()
var _ghost: Node3D
var _ghost_ok := false
var _drag_from := Vector2.INF
var _double := false
var _last_group := -1
var _last_group_t := 0.0
var _idle_cycle := 0
var rallies := {}
var _flag: Node3D


func _ready() -> void:
	for i in 10:
		groups.append([])


func team() -> int:
	return game.my_team


func vis(id: int) -> Dictionary:
	return game.world.visuals.get(id, {})


func stats() -> Array:
	var cmd: Array = game.last_snap.get("cmd", [])
	return cmd[team()] if cmd.size() > team() else [0.0, 0, Cfg.KEEP_SUPPLY, 0, 0, 0]


func gold() -> float:
	return float(stats()[0])


func queue_of(id: int) -> Array:
	return game.last_snap.get("queues", {}).get(id, [[], 0.0, "", 0.0])


func faction() -> String:
	return Cfg.TEAM_FACTIONS[team()]


func unit_name(role: String) -> String:
	return Cfg.UNIT_NAMES[faction()][role]


func icon_key(v: Dictionary) -> String:
	var fac: String = Cfg.TEAM_FACTIONS[v["team"]] if v["team"] in [0, 1] else ""
	match int(v["kind"]):
		Sim.Kind.WORKER, Sim.Kind.SOLDIER:
			return "%s/%s" % [fac, Cfg.FACTION_UNITS[fac][v["sub"]]]
		Sim.Kind.STRUCT:
			return "%s/%s" % [fac, v["sub"]]
		Sim.Kind.KEEP:
			return fac + "/keep"
		Sim.Kind.TOWER:
			return fac + "/watchtower"
		Sim.Kind.MINE:
			return "env/gold-mine"
		Sim.Kind.CREEP:
			return "monsters/" + v["sub"]
		Sim.Kind.HERO:
			return Models.hero_key(fac, v["cls"])
	return fac + "/levy"


func display_name(v: Dictionary) -> String:
	var fac: String = Cfg.TEAM_FACTIONS[v["team"]] if v["team"] in [0, 1] else ""
	match int(v["kind"]):
		Sim.Kind.WORKER, Sim.Kind.SOLDIER:
			return Cfg.UNIT_NAMES[fac][v["sub"]]
		Sim.Kind.STRUCT:
			return Cfg.STRUCTURES[v["sub"]]["name"]
		Sim.Kind.KEEP:
			return "Keep"
		Sim.Kind.TOWER:
			return "Watchtower"
		Sim.Kind.MINE:
			return "Gold Mine"
		Sim.Kind.CREEP:
			return Cfg.CREEPS[v["sub"]]["name"]
		Sim.Kind.HERO:
			var info: Array = game.hero_info.get(v["id"], [])
			return String(info[3]) if info.size() > 3 else "Hero"
	return "Levy"


func _own(v: Dictionary, kinds: Array) -> bool:
	return not v.is_empty() and v["alive"] and v["team"] == team() and int(v["kind"]) in kinds


func selected_of(kinds: Array, sub := "") -> Array:
	var out := []
	for id in selected:
		var v := vis(id)
		if _own(v, kinds) and (sub == "" or v["sub"] == sub):
			out.append(id)
	return out


func select(ids: Array) -> void:
	selected = ids
	game.world.set_selection(selected)
	selection_changed.emit()
	_show_rally()


func _show_rally() -> void:
	if _flag == null:
		_flag = Models.fitted("%s/banner.glb" % faction(), 1.6)
		if _flag == null:
			return
		game.world.add_child(_flag)
	var b := selected_of(BUILDING_KINDS)
	_flag.visible = not b.is_empty() and rallies.has(b[0])
	if _flag.visible:
		_flag.position = rallies[b[0]]


func prune() -> void:
	var alive := func(id: int) -> bool: return not vis(id).is_empty() and vis(id)["alive"]
	var kept := selected.filter(alive)
	if kept.size() != selected.size():
		select(kept)
	var changed := false
	for i in groups.size():
		var g: Array = groups[i].filter(alive)
		if g.size() != groups[i].size():
			groups[i] = g
			changed = true
	if changed:
		groups_changed.emit()


func card() -> Array:
	var slots := []
	slots.resize(12)
	slots.fill({})
	var units := selected_of(UNIT_KINDS)
	if not units.is_empty():
		var workers := selected_of([Sim.Kind.WORKER])
		slots[0] = _act("Move", "ui/move", "Move to a point without fighting.", func(): _set_mode("move"))
		slots[1] = _act("Stop", "ui/stop", "Halt and hold position.", func(): _order(units, "stop", Vector2.ZERO, -1))
		slots[2] = _act("Attack", "ui/attack", "Attack-move: fight anything met on the way.", func(): _set_mode("amove"))
		if not workers.is_empty():
			slots[3] = _act("Gather", "env/gold-mine", "Send workers to mine gold.", func(): _gather(workers))
			for i in Cfg.STRUCT_KEYS.size():
				var key: String = Cfg.STRUCT_KEYS[i]
				var info: Dictionary = Cfg.STRUCTURES[key]
				var a := _act("Build " + info["name"], faction() + "/" + key, info["desc"], func(): start_placing(key))
				a["cost"] = info["cost"]
				a["time"] = info["time"]
				slots[4 + i] = a
		return slots
	var buildings := selected_of(BUILDING_KINDS)
	if buildings.is_empty():
		return slots
	var first := vis(buildings[0])
	var sub: String = "keep" if int(first["kind"]) == Sim.Kind.KEEP else first["sub"]
	if first["progress"] < 1.0:
		return slots
	match sub:
		"keep":
			slots[0] = _train_act(buildings, "worker")
		"barracks":
			for i in Cfg.ROLE_KEYS.size():
				slots[i] = _train_act(buildings, Cfg.ROLE_KEYS[i])
		"workshop":
			for i in Cfg.UPGRADES.size():
				slots[i] = _research_act(buildings, Cfg.UPGRADES.keys()[i])
	if sub in ["keep", "barracks"]:
		slots[11] = _act("Rally point", "ui/rally", "Where newly trained units gather. Right-click also sets it.", func(): _set_mode("rally"))
	for id in buildings:
		var q := queue_of(id)
		if not q[0].is_empty() or q[2] != "":
			slots[10] = _act("Cancel", "ui/cancel", "Cancel the last queued item and refund it.", func(): cancel_last(buildings))
			break
	return slots


func _act(title: String, icon: String, desc: String, run: Callable) -> Dictionary:
	return {"name": title, "icon": icon, "desc": desc, "run": run, "cost": 0.0, "time": 0.0, "supply": 0,
		"enabled": true, "reason": ""}


func _train_act(buildings: Array, role: String) -> Dictionary:
	var info: Dictionary = Sim.unit_cost(role)
	var desc: String = Cfg.WORKER["desc"] if role == "worker" else (Cfg.SUPPORT_ROLE[faction()]["desc"] if role == "support" else Cfg.ROLE_DESC[role])
	var a := _act(unit_name(role), "%s/%s" % [faction(), Cfg.FACTION_UNITS[faction()][role]], desc,
		func(): _train(buildings, role))
	a["cost"] = info["cost"]
	a["time"] = info["time"]
	a["supply"] = info["supply"]
	var st := stats()
	if gold() < info["cost"]:
		a["enabled"] = false
		a["reason"] = "Not enough gold"
	elif _shortest_queue(buildings) < 0:
		a["enabled"] = false
		a["reason"] = "Queue full"
	elif int(st[1]) + int(info["supply"]) > int(st[2]):
		a["enabled"] = false
		a["reason"] = "Supply limit reached (%d/%d). Build a Supply Post." % [st[1], st[2]] if int(st[2]) < Cfg.MAX_SUPPLY else "Army at the maximum supply of %d." % Cfg.MAX_SUPPLY
	return a


func _research_act(buildings: Array, key: String) -> Dictionary:
	var up: Dictionary = Cfg.UPGRADES[key]
	var lvl := int(stats()[3 if key == "weapons" else 4])
	var a := _act("%s %s" % [up["name"], ["I", "II", "III", "max"][mini(lvl, 3)]], "ui/" + key, up["desc"],
		func(): _research(buildings, key))
	a["time"] = up["time"]
	if lvl >= up["costs"].size():
		a["enabled"] = false
		a["reason"] = "Fully upgraded"
		return a
	a["cost"] = up["costs"][lvl]
	var busy := false
	var idle := false
	for v in game.world.visuals.values():
		if _own(v, [Sim.Kind.STRUCT]) and v["sub"] == "workshop":
			var q := queue_of(v["id"])
			busy = busy or q[2] == key
			idle = idle or (q[2] == "" and v["id"] in buildings)
	if busy:
		a["enabled"] = false
		a["reason"] = "Already researching"
	elif not idle:
		a["enabled"] = false
		a["reason"] = "Workshop busy"
	elif gold() < a["cost"]:
		a["enabled"] = false
		a["reason"] = "Not enough gold"
	return a


func _shortest_queue(buildings: Array) -> int:
	var best := -1
	var best_n := Cfg.QUEUE_MAX
	for id in buildings:
		var n: int = queue_of(id)[0].size()
		if n < best_n and vis(id)["progress"] >= 1.0:
			best_n = n
			best = id
	return best


func _train(buildings: Array, role: String) -> void:
	var b := _shortest_queue(buildings)
	if b >= 0:
		Net.send_command({"t": "train", "b": b, "u": role})


func _research(buildings: Array, key: String) -> void:
	for id in buildings:
		if queue_of(id)[2] == "":
			Net.send_command({"t": "research", "b": id, "k": key})
			return


func cancel_last(buildings: Array) -> void:
	for id in buildings:
		var q := queue_of(id)
		if not q[0].is_empty() or q[2] != "":
			Net.send_command({"t": "cancel", "b": id})
			return


func _gather(workers: Array) -> void:
	for v in game.world.visuals.values():
		if int(v["kind"]) == Sim.Kind.MINE and Vector2(v["target"].x, v["target"].z).distance_to(Cfg.mine_pos(team())) < 1.0:
			_order(workers, "mine", Vector2(v["target"].x, v["target"].z), v["id"])
			game.ping(v["target"], Color("#facc15"))


func _order(ids: Array, o: String, at: Vector2, target: int) -> void:
	if not ids.is_empty():
		Net.send_command({"t": "order", "ids": ids, "o": o, "x": at.x, "y": at.y, "target": target, "q": Input.is_key_pressed(KEY_SHIFT)})


func _set_mode(m: String) -> void:
	cancel_placing()
	mode = m
	Input.set_default_cursor_shape(Input.CURSOR_CROSS)


func cancel_mode() -> void:
	mode = ""
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func start_placing(key: String) -> void:
	cancel_placing()
	cancel_mode()
	placing = key
	var model := Models.fitted("%s/%s.glb" % [faction(), key], 0.0, Cfg.STRUCT_SIZE[key])
	_ghost = model if model != null else Node3D.new()
	var disc := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = Cfg.STRUCT_SIZE[key] * 0.5
	cm.bottom_radius = cm.top_radius
	cm.height = 0.04
	disc.mesh = cm
	_ghost.add_child(disc)
	game.world.add_child(_ghost)
	_ghost_ok = false
	_paint_ghost()


func cancel_placing() -> void:
	placing = ""
	if _ghost != null:
		_ghost.queue_free()
		_ghost = null


func _paint_ghost() -> void:
	var m: Material = game.world.mats["ghost_ok" if _ghost_ok else "ghost_bad"]
	for mi in _ghost.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_override = m


func blockers() -> Array:
	var out := [[Sim.hero_spawn(0), Cfg.HERO_SPAWN_CLEAR], [Sim.hero_spawn(1), Cfg.HERO_SPAWN_CLEAR]]
	for v in game.world.visuals.values():
		if v["alive"] and int(v["kind"]) in [Sim.Kind.STRUCT, Sim.Kind.KEEP, Sim.Kind.TOWER, Sim.Kind.MINE]:
			out.append([Vector2(v["target"].x, v["target"].z), Sim.footprint(v["kind"], v["sub"], v["radius"])])
	return out


func _place_spot() -> Vector2:
	var g: Vector3 = game.rig.ground_point(get_viewport().get_mouse_position())
	return Vector2(snappedf(g.x, 0.5), snappedf(g.z, 0.5))


func _process(_delta: float) -> void:
	if _ghost == null:
		return
	var at := _place_spot()
	_ghost.position = Vector3(at.x, 0.02, at.y)
	var ok: bool = gold() >= Cfg.STRUCTURES[placing]["cost"] and Sim.can_place(game.world.map, team(), placing, at, blockers())
	if ok != _ghost_ok:
		_ghost_ok = ok
		_paint_ghost()


func _try_place(keep_going: bool) -> void:
	if not _ghost_ok:
		game.hud.alert("Not enough gold" if gold() < Cfg.STRUCTURES[placing]["cost"] else "Can't build there")
		return
	var at := _place_spot()
	var workers := selected_of([Sim.Kind.WORKER])
	workers.sort_custom(func(a: int, b: int) -> bool:
		return _dist(a, at) < _dist(b, at))
	Net.send_command({"t": "build", "s": placing, "x": at.x, "y": at.y, "ids": workers.slice(0, 1)})
	game.ping(Vector3(at.x, 0, at.y), Color("#facc15"))
	if not keep_going or gold() - Cfg.STRUCTURES[placing]["cost"] < Cfg.STRUCTURES[placing]["cost"]:
		cancel_placing()


func _dist(id: int, at: Vector2) -> float:
	var p: Vector3 = vis(id)["target"]
	return Vector2(p.x, p.z).distance_to(at)


func _input(event: InputEvent) -> void:
	if _drag_from == Vector2.INF:
		return
	if event is InputEventMouseMotion:
		drag_rect = Rect2(_drag_from, Vector2.ZERO).expand(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		if drag_rect.size.length() > DRAG_PX:
			_box_select(drag_rect.abs(), event.shift_pressed)
		else:
			_click_select(event.position, event.shift_pressed, _double)
		_drag_from = Vector2.INF
		drag_rect = Rect2()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		_mouse(event as InputEventMouseButton)
	elif event is InputEventKey and event.pressed and not event.echo:
		_key(event)


func _mouse(mb: InputEventMouseButton) -> void:
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			if placing != "":
				_try_place(mb.shift_pressed)
			elif mode != "":
				_target_order(mb.position, mode)
				if not mb.shift_pressed:
					cancel_mode()
			else:
				_drag_from = mb.position
				_double = mb.double_click
		get_viewport().set_input_as_handled()
	elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		if placing != "" or mode != "":
			cancel_placing()
			cancel_mode()
		else:
			_smart_order(mb.position)
		get_viewport().set_input_as_handled()


func _key(event: InputEventKey) -> void:
	for i in 12:
		if event.is_action_pressed("card_%d" % (i + 1)):
			var slot: Dictionary = card()[i]
			if not slot.is_empty() and slot["enabled"]:
				slot["run"].call()
			elif not slot.is_empty():
				game.hud.alert(slot["reason"])
			get_viewport().set_input_as_handled()
			return
	for i in 10:
		if event.is_action_pressed("group_%d" % ((i + 1) % 10)):
			use_group(i, event.ctrl_pressed or event.meta_pressed, event.shift_pressed)
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("select_idle_worker"):
		select_idle_worker()
	elif event.is_action_pressed("select_army"):
		select(_own_where(func(v: Dictionary) -> bool: return int(v["kind"]) == Sim.Kind.SOLDIER))
	elif event.is_action_pressed("select_keep"):
		var keep := _own_where(func(v: Dictionary) -> bool: return int(v["kind"]) == Sim.Kind.KEEP)
		select(keep)
		centre_on(keep)
	elif event.is_action_pressed("cam_center"):
		centre_on(selected)
	elif event.is_action_pressed("game_menu") and (placing != "" or mode != "" or not selected.is_empty()):
		if placing == "" and mode == "":
			select([])
		cancel_placing()
		cancel_mode()
	else:
		return
	get_viewport().set_input_as_handled()


func use_group(i: int, assign: bool, add: bool) -> void:
	if assign:
		var g: Array = groups[i].duplicate() if add else []
		for id in selected:
			if _own(vis(id), PICKABLE) and not id in g:
				g.append(id)
		groups[i] = g
		groups_changed.emit()
		return
	var g: Array = groups[i]
	if g.is_empty():
		return
	var now := Time.get_ticks_msec() / 1000.0
	if add:
		var merged := selected.duplicate()
		for id in g:
			if not id in merged:
				merged.append(id)
		select(merged)
	else:
		select(g.duplicate())
	if i == _last_group and now - _last_group_t < DOUBLE_TAP:
		centre_on(g)
	_last_group = i
	_last_group_t = now


func centre_on(ids: Array) -> void:
	var sum := Vector3.ZERO
	var n := 0
	for id in ids:
		if not vis(id).is_empty():
			sum += vis(id)["target"]
			n += 1
	if n > 0:
		game.rig.follow = false
		game.rig.center_on(sum / n)


func _own_where(pred: Callable) -> Array:
	var out := []
	for v in game.world.visuals.values():
		if v["alive"] and v["team"] == team() and pred.call(v):
			out.append(v["id"])
	return out


func idle_workers() -> Array:
	return _own_where(func(v: Dictionary) -> bool: return int(v["kind"]) == Sim.Kind.WORKER and v["progress"] < -0.5)


func select_idle_worker() -> void:
	var idle := idle_workers()
	if idle.is_empty():
		return
	_idle_cycle = (_idle_cycle + 1) % idle.size()
	select([idle[_idle_cycle]])
	centre_on(selected)


func _screen_of(v: Dictionary) -> Vector3:
	var cam: Camera3D = game.rig.cam
	var c: Vector3 = v["node"].position + Vector3(0, float(v["height"]) * 0.45, 0)
	if cam.is_position_behind(c):
		return Vector3(-1e6, -1e6, 0)
	var size: float = float(v["radius"]) + 0.25
	if int(v["kind"]) in [Sim.Kind.STRUCT, Sim.Kind.KEEP, Sim.Kind.MINE, Sim.Kind.TOWER]:
		size = maxf(size, float(v["height"]) * 0.45)
	var sp := cam.unproject_position(c)
	var edge := cam.unproject_position(c + cam.global_transform.basis.x * size)
	return Vector3(sp.x, sp.y, maxf(14.0, sp.distance_to(edge)))


func pick(screen: Vector2, pred: Callable) -> int:
	var best := -1
	var best_d := 1.15
	for v in game.world.visuals.values():
		if not v["alive"] or not int(v["kind"]) in PICKABLE or not pred.call(v):
			continue
		var s := _screen_of(v)
		var d := Vector2(s.x, s.y).distance_to(screen) / s.z
		if d < best_d:
			best_d = d
			best = v["id"]
	return best


func _box_select(rect: Rect2, add: bool) -> void:
	var units := []
	var buildings := []
	for v in game.world.visuals.values():
		if not v["alive"] or v["team"] != team():
			continue
		var s := _screen_of(v)
		if not rect.has_point(Vector2(s.x, s.y)):
			continue
		if int(v["kind"]) in UNIT_KINDS:
			units.append(v["id"])
		elif int(v["kind"]) in BUILDING_KINDS:
			buildings.append(v["id"])
	var picked := units if not units.is_empty() else buildings
	if add:
		for id in selected:
			if not id in picked:
				picked.append(id)
	if not picked.is_empty() or not add:
		select(picked)


func _click_select(screen: Vector2, add: bool, same_type: bool) -> void:
	var id := pick(screen, func(_v: Dictionary) -> bool: return true)
	if id < 0:
		if not add:
			select([])
		return
	var v := vis(id)
	if v["team"] != team():
		select([id])
		return
	if same_type:
		var vs := get_viewport().get_visible_rect()
		var same := _own_where(func(o: Dictionary) -> bool:
			var s := _screen_of(o)
			return int(o["kind"]) == int(v["kind"]) and o["sub"] == v["sub"] and vs.has_point(Vector2(s.x, s.y)))
		select(same)
	elif add:
		var next := selected_of(PICKABLE)
		if id in next:
			next.erase(id)
		else:
			next.append(id)
		select(next)
	else:
		select([id])


func _target_order(screen: Vector2, m: String) -> void:
	var g: Vector3 = game.rig.ground_point(screen)
	var at := Vector2(g.x, g.z)
	if m == "rally":
		for id in selected_of(BUILDING_KINDS):
			Net.send_command({"t": "rally", "b": id, "x": at.x, "y": at.y})
			rallies[id] = g
		game.ping(g, Color("#60a5fa"))
		_show_rally()
		return
	var units := selected_of(UNIT_KINDS)
	if m == "amove":
		var enemy := pick(screen, func(v: Dictionary) -> bool: return v["team"] != team() and int(v["kind"]) != Sim.Kind.MINE)
		if enemy >= 0:
			_order(units, "attack", at, enemy)
			game.flash(enemy, game.ATTACK_COLOR)
			return
	_order(units, m, at, -1)
	game.ping(g, game.ATTACK_COLOR if m == "amove" else game.MOVE_COLOR)


func minimap_order(tile: Vector2) -> void:
	var units := selected_of(UNIT_KINDS)
	if units.is_empty():
		for id in selected_of(BUILDING_KINDS):
			Net.send_command({"t": "rally", "b": id, "x": tile.x, "y": tile.y})
			rallies[id] = Vector3(tile.x, 0, tile.y)
		_show_rally()
	else:
		_order(units, "amove" if mode == "amove" else "move", tile, -1)
		game.ping(Vector3(tile.x, 0, tile.y), game.ATTACK_COLOR if mode == "amove" else game.MOVE_COLOR)
	cancel_mode()


func _smart_order(screen: Vector2) -> void:
	var g: Vector3 = game.rig.ground_point(screen)
	var at := Vector2(g.x, g.z)
	var units := selected_of(UNIT_KINDS)
	if units.is_empty():
		if not selected_of(BUILDING_KINDS).is_empty():
			_target_order(screen, "rally")
		return
	var workers := selected_of([Sim.Kind.WORKER])
	var soldiers := selected_of([Sim.Kind.SOLDIER])
	var target := pick(screen, func(v: Dictionary) -> bool:
		return v["team"] != team() or (int(v["kind"]) == Sim.Kind.STRUCT and v["progress"] < 1.0))
	var t := vis(target)
	if t.is_empty():
		_order(units, "move", at, -1)
		game.ping(g, game.MOVE_COLOR)
	elif int(t["kind"]) == Sim.Kind.MINE:
		_order(workers, "mine", at, target)
		_order(soldiers, "move", at, -1)
		game.flash(target, Color("#facc15"))
	elif t["team"] == team():
		_order(workers, "build", at, target)
		_order(soldiers, "move", at, -1)
		game.flash(target, Color("#facc15"))
	else:
		_order(units, "attack", at, target)
		game.flash(target, game.ATTACK_COLOR)
