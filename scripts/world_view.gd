extends Node3D

const Cfg = preload("res://scripts/config.gd")
const MapData = preload("res://scripts/map_data.gd")
const Sim = preload("res://scripts/sim.gd")
const Models = preload("res://scripts/models.gd")
const Effects = preload("res://scripts/effects.gd")
const Graphics = preload("res://scripts/graphics.gd")
const Missiles = preload("res://scripts/missiles.gd")
const Sfx = preload("res://scripts/sfx.gd")
const Nature = preload("res://scripts/nature.gd")
const BaseDressing = preload("res://scripts/base_dressing.gd")
const Camps = preload("res://scripts/camps.gd")
const Spells = preload("res://scripts/spells.gd")
const BattleSound = preload("res://scripts/battle_sound.gd")
const Ambience = preload("res://scripts/ambience.gd")

const WATCHTOWER_HEIGHT := 5.5
const RING := preload("res://shaders/ring.gdshader")
const ORDER_MARKER = preload("res://shaders/order_marker.gdshader")
const MARKER_TIME := 0.7
# When a rigged unit's death clip reaches the ground, and when corpses start to sink.
const RIG_FALL := 1.2
const SINK_AFTER := 1.8
const OWN_RING := Color("#4ade80")
const ENEMY_RING := Color("#ef4444")
const NEUTRAL_RING := Color("#f59e0b")
const HERO_RING := Color("#ffd34d")
const SELECTED_RING := Color("#9dffb8")
const SEE_THROUGH := preload("res://shaders/see_through.gdshader")
# Kept in the stencil buffer wherever a unit is drawn, so that outlines only show through scenery (see SEE_THROUGH).
const UNIT_STENCIL := 1
const HURT_NUMBER := Color("#ff8a72")
const BLOW_NUMBER := Color("#ffe9a8")
const SPELL_NUMBER := Color("#cdb4ff")
# Metres in one frame that no legs could cover.
const BLINK := 2.6
const TURN := 11.0
const LEAN := 0.16
const FLINCH := 0.2
const THROWN := 3.0
# How long blade and target stop dead when your hero's blow lands, in seconds.
const HIT_STOP := 0.055
const REVEAL_EVERY := 0.05
signal hurt(id: int)
# A blow landed on a unit whose numbers are worth showing.
signal struck(id: int, amount: int, color: Color)
# The ground shook at a point, by up to about 1.
signal shook(at: Vector3, strength: float)

const STRUCTURES := [Sim.Kind.STRUCT, Sim.Kind.KEEP, Sim.Kind.MINE]
const MOBILE := [Sim.Kind.HERO, Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.CREEP, Sim.Kind.SUMMON]

var map: MapData
var visuals := {}
var missiles: Missiles
var effects: Effects
var spells: Spells
var mats := {}
var _env: Environment
var _sun: DirectionalLight3D
var nature: Nature
var _bases := {}
var my_hero_id := -1:
	set(id):
		my_hero_id = id
		if spells != null:
			spells.my_hero_id = id
var _markers := []
var _marker_mat: ShaderMaterial
var _hover: MeshInstance3D
var _hover_id := -1
var sfx: Sfx
var _reveal_in := 0.0
var sound: BattleSound
var ambience: Ambience
var my_team := 0
# The player leads the army rather than a hero.
var commanding := false
var factions: Array = Cfg.DEFAULT_FACTIONS
var selected := {}


func build(m: MapData) -> void:
	map = m
	sfx = Sfx.new()
	add_child(sfx)
	sound = BattleSound.new(self, sfx)
	add_child(sound)
	ambience = Ambience.new(sfx, m)
	add_child(ambience)
	_make_materials()
	effects = Effects.new()
	add_child(effects)
	spells = Spells.new(effects)
	spells.my_team = my_team
	spells.my_hero_id = my_hero_id
	spells.shook.connect(func(at: Vector3, strength: float): shook.emit(at, strength))
	add_child(spells)
	missiles = Missiles.new(mats, effects)
	missiles.landed.connect(_missile_landed)
	add_child(missiles)
	_build_environment()
	nature = Nature.new(m)
	add_child(nature)
	for team in 2:
		dress_base(team)
		for at: Vector3 in _bases[team].fires:
			ambience.add_fire(at)
	add_child(Camps.new(nature, effects))
	apply_graphics()


func _mat(color: Color, rough := 0.8) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	return m


func _make_materials() -> void:
	mats["core"] = _mat(Color.WHITE)
	mats["core"].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mats["core"].albedo_color = Color(1.6, 1.6, 1.6)
	mats["halo"] = ShaderMaterial.new()
	mats["halo"].shader = preload("res://shaders/halo.gdshader")
	mats["ring"] = ShaderMaterial.new()
	mats["ring"].shader = RING
	var clear := {"streak": Color(1.0, 0.95, 0.8, 0.35), "ghost_ok": Color(0.3, 1.0, 0.4, 0.35), "ghost_bad": Color(1.0, 0.25, 0.2, 0.35)}
	for k in clear:
		mats[k] = _mat(clear[k], 1.0)
		mats[k].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mats[k].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED


func _build_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#4a7fc0")
	sky_mat.sky_horizon_color = Color("#c3d8ea")
	sky_mat.ground_horizon_color = Color("#9fb4bf")
	sky_mat.ground_bottom_color = Color("#2a2d22")
	_env = Environment.new()
	_env.background_mode = Environment.BG_SKY
	_env.sky = Sky.new()
	_env.sky.sky_material = sky_mat
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_color = Color("#b9c2cc")
	_env.ambient_light_sky_contribution = 0.25
	_env.ambient_light_energy = 0.95
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.tonemap_exposure = 1.0
	_env.tonemap_white = 4.0
	_env.adjustment_enabled = true
	_env.adjustment_contrast = 1.06
	_env.adjustment_saturation = 1.05
	_env.glow_enabled = true
	_env.glow_intensity = 0.55
	_env.glow_bloom = 0.03
	_env.glow_hdr_threshold = 1.15
	_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	_env.ssao_radius = 0.9
	_env.ssao_intensity = 2.4
	_env.ssao_power = 1.4
	_env.fog_enabled = true
	_env.fog_light_color = Color("#9db4cf")
	_env.fog_density = 0.0016
	_env.fog_sky_affect = 0.0
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-46, -38, 0)
	_sun.light_energy = 1.55
	_sun.light_color = Color("#ffe3b5")
	_sun.shadow_enabled = true
	_sun.shadow_blur = 1.3
	_sun.shadow_opacity = 0.88
	_sun.directional_shadow_blend_splits = true
	_sun.directional_shadow_split_1 = 0.22
	_sun.directional_shadow_split_2 = 0.4
	_sun.directional_shadow_split_3 = 0.65
	add_child(_sun)
	add_to_group("graphics")


func apply_graphics() -> void:
	var level := Graphics.level()
	_env.ssao_enabled = level > Graphics.Level.LOW
	_env.glow_enabled = level > Graphics.Level.LOW
	_sun.directional_shadow_mode = Graphics.SPLITS[level]
	_sun.directional_shadow_max_distance = Graphics.SHADOW_REACH[level]
	_sun.light_angular_distance = 0.7 if level == Graphics.Level.HIGH else 0.0
	nature.apply_graphics()


# Gives a team's base its faction's furnishings, in place of any it had.
func dress_base(team: int) -> void:
	if _bases.has(team):
		_bases[team].queue_free()
	_bases[team] = BaseDressing.new(team, factions[team], nature, effects)
	add_child(_bases[team])


# A plain shape for a model that has not been fetched.
func _placeholder(team: int, width: float, height: float, solid := false) -> Node3D:
	var root := Node3D.new()
	var body := MeshInstance3D.new()
	body.name = "Body"
	root.add_child(body)
	var mesh: PrimitiveMesh = BoxMesh.new() if solid else CapsuleMesh.new()
	if solid:
		mesh.size = Vector3(width, height, width)
	else:
		mesh.radius = width / 2.0
		mesh.height = height
	var shape := MeshInstance3D.new()
	shape.mesh = mesh
	shape.material_override = _mat(Cfg.TEAM_COLORS[team] if team in [0, 1] else NEUTRAL_RING)
	shape.position.y = height / 2.0
	body.add_child(shape)
	root.set_meta("height", height)
	return root


func _rigged(key: String, height: float) -> Node3D:
	var made := Models.rigged_unit(key, height)
	if made.is_empty():
		return null
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	body.add_child(made[0])
	root.set_meta("rig", made[1])
	root.set_meta("height", height)
	return root


# A flat ring on the ground around a unit; `strength` is how much it stands out.
func _ring(root: Node3D, radius: float, color: Color, strength: float, notches := 0.0) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * radius * 2.0
	quad.orientation = PlaneMesh.FACE_Y
	var ring := MeshInstance3D.new()
	ring.mesh = quad
	ring.material_override = mats["ring"]
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position.y = 0.05
	ring.set_instance_shader_parameter("tint", color)
	ring.set_instance_shader_parameter("strength", strength)
	ring.set_instance_shader_parameter("radius", radius)
	ring.set_instance_shader_parameter("notches", notches)
	root.add_child(ring)
	return ring


func make_hero(team: int, cls: String, radius: float, is_me: bool) -> Node3D:
	var key := Models.hero_key(factions[team], cls)
	var model := _rigged(key, Models.HERO_HEIGHT.get(key, 2.0))
	if model == null:
		model = _placeholder(team, radius * 2.0, 2.0)
	_ring(model, radius + 0.32, HERO_RING if is_me else Cfg.TEAM_COLORS[team].lightened(0.15), 1.0 if is_me else 0.8, 4.0 if is_me else 0.0)
	return model


func make_levy(team: int) -> Node3D:
	var faction: String = factions[team]
	var model := _rigged(faction + "/levy", Models.LEVY_HEIGHT[faction])
	if model == null:
		model = _placeholder(team, 0.5, 1.2)
	_ring(model, 0.42, Cfg.TEAM_COLORS[team], 0.4)
	return model


func _building(team: int, kind: String) -> Node3D:
	var rel := "%s/%s.glb" % [factions[team], kind]
	var fit := Models.fitted(rel, WATCHTOWER_HEIGHT) if kind == "watchtower" else Models.fitted(rel, 0.0, Cfg.STRUCT_SIZE[kind])
	if fit == null:
		return null
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	body.add_child(fit)
	nature.paint(fit)
	body.rotation.y = _face_centre(Cfg.BASE_POS[team])
	root.set_meta("height", Models.bounds(fit).size.y)
	return root


func _face_centre(at: Vector2) -> float:
	var d := Vector2(map.w / 2.0, map.h / 2.0) - at
	return atan2(d.x, d.y)


func make_tower(team: int) -> Node3D:
	var model := _building(team, "watchtower")
	return model if model != null else _placeholder(team, 1.7, WATCHTOWER_HEIGHT, true)


func make_keep(team: int) -> Node3D:
	var model := _building(team, "keep")
	return model if model != null else _placeholder(team, 4.6, 5.0, true)


func make_unit(team: int, role: String) -> Node3D:
	var faction: String = factions[team]
	var info: Dictionary = Cfg.WORKER if role == "worker" else Cfg.SOLDIERS[role]
	var model := _rigged("%s/%s" % [faction, Cfg.FACTION_UNITS[faction][role]], info["height"])
	if model == null:
		model = _placeholder(team, float(info["radius"]) * 2.0, info["height"])
	_ring(model, float(info["radius"]) + 0.2, Cfg.TEAM_COLORS[team], 0.5)
	if role == "worker":
		var sack := Models.fitted("env/gold-sack.glb", 0.42)
		if sack != null:
			sack.name = "Sack"
			sack.position = Vector3(0, float(info["height"]) * 0.45, 0.28)
			sack.visible = false
			model.get_node("Body").add_child(sack)
	return model


func make_struct(team: int, key: String) -> Node3D:
	var root := _building(team, key)
	if root == null:
		root = _placeholder(team, Cfg.STRUCT_SIZE[key] * 0.8, Cfg.STRUCT_SIZE[key] * 0.8, true)
	var scaffold := Models.fitted("env/construction-scaffold.glb", 0.0, Cfg.STRUCT_SIZE[key] * 1.05)
	if scaffold != null:
		scaffold.name = "Scaffold"
		root.add_child(scaffold)
	return root


func make_creep(key: String) -> Node3D:
	var info: Dictionary = Cfg.CREEPS[key]
	var model := _rigged(Models.CREATURES + key, info["height"])
	if model == null:
		model = _placeholder(Cfg.CREEP_TEAM, float(info["radius"]) * 2.0, info["height"])
	_ring(model, float(info["radius"]) + 0.2, NEUTRAL_RING, 0.5)
	return model


func make_summon(team: int, key: String) -> Node3D:
	var info := Cfg.summon(key)
	var model := _rigged(String(info["model"]).get_basename(), info["height"])
	if model == null:
		model = _placeholder(team, float(info["radius"]) * 2.0, info["height"])
	_ring(model, float(info["radius"]) + 0.2, Cfg.TEAM_COLORS[team], 0.5)
	return model


func make_mine() -> Node3D:
	var fit := Models.fitted("env/gold-mine.glb", 0.0, 4.2)
	if fit == null:
		return _placeholder(Cfg.CREEP_TEAM, 2.6, 1.2, true)
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	body.add_child(fit)
	nature.paint(fit)
	root.set_meta("height", 2.4)
	return root


func set_selection(ids: Array) -> void:
	selected.clear()
	for id in ids:
		selected[id] = true
	for v in visuals.values():
		var ring: Node3D = v["node"].get_node_or_null("Sel")
		if ring == null and selected.has(v["id"]):
			var r := Sim.footprint(v["kind"], v["sub"], v["radius"]) if int(v["kind"]) in STRUCTURES else float(v["radius"])
			ring = _ring(v["node"], r + 0.38, SELECTED_RING, 1.0, 4.0)
			ring.name = "Sel"
		if ring != null:
			ring.visible = selected.has(v["id"])


func apply_snapshot(snap: Dictionary, hero_info: Dictionary) -> void:
	sound.hear(snap, hero_info)
	var seen := {}
	var arr: PackedFloat32Array = snap["ents"]
	var stride := Sim.ENT_STRIDE
	for i in range(0, arr.size(), stride):
		var id := int(arr[i])
		var kind := int(arr[i + 1])
		var team := int(arr[i + 2])
		seen[id] = true
		var v: Dictionary = visuals.get(id, {})
		if v.is_empty():
			v = _create_visual(id, kind, team, arr[i + 10], hero_info.get(id, []), Sim.SUB_KEYS[int(arr[i + 11])])
			v["node"].position = Vector3(arr[i + 3], 0, arr[i + 4])
			if kind == Sim.Kind.STRUCT:
				_bases[team].make_way(v["node"].position, Cfg.STRUCT_SIZE[v["sub"]] / 2.0)
			if kind == Sim.Kind.MINE:
				v["node"].get_node("Body").rotation.y = _face_centre(Vector2(arr[i + 3], arr[i + 4])) + PI
		v["target"] = Vector3(arr[i + 3], 0, arr[i + 4])
		v["facing"] = arr[i + 5]
		v["hp"] = arr[i + 6]
		v["max_hp"] = arr[i + 7]
		var was_alive: bool = v["alive"]
		v["alive"] = arr[i + 8] > 0.5
		v["stun"] = arr[i + 9] > 0.5
		v["progress"] = arr[i + 12]
		v["flags"] = int(arr[i + 13])
		v["shield"] = arr[i + 14]
		if was_alive and not v["alive"]:
			v["death_t"] = 0.0
			v["dust"] = 0
			_death_fx(v)
		if not was_alive and v["alive"]:
			v["node"].position = v["target"]
			v["node"].visible = true
			v["node"].get_node("Body").position = Vector3.ZERO
			v["node"].get_node("Body").rotation = Vector3.ZERO
	for id in visuals.keys():
		if not seen.has(id):
			visuals[id]["node"].queue_free()
			visuals.erase(id)
	for ev in snap["events"]:
		if ev[0] == "atk" and visuals.has(ev[1]):
			var rig = visuals[ev[1]]["rig"]
			if rig != null and not rig.gesturing():
				rig.combo += 1
				visuals[ev[1]]["lunge"] = 1.0
			visuals[ev[1]]["fight_t"] = Time.get_ticks_msec() / 1000.0
			_attack_fx(visuals[ev[1]], visuals.get(ev[2], {}))
			if rig != null:
				effects.swing(rig)
		elif ev[0] == "cast" and visuals.has(ev[1]):
			_strike_pose(visuals[ev[1]], Cfg.ability(ev[2]).get("look", {}).get("anim", "attack"), ev[5])
		elif ev[0] == "lvl" and visuals.has(ev[1]):
			effects.shockwave(visuals[ev[1]]["target"], Color("#ffd65a"), 3.4, 0.8)
			effects.motes(visuals[ev[1]]["target"] + Vector3(0, 0.5, 0), Color("#ffd65a"), 26, 0.6, 1.3)
		elif ev[0] == "built" and visuals.has(ev[1]):
			effects.shockwave(visuals[ev[1]]["target"], Color("#ffd65a"), Cfg.STRUCT_SIZE[visuals[ev[1]]["sub"]] * 1.5, 0.9)
		elif ev[0] == "hit" and visuals.has(ev[1]):
			_hit_fx(visuals[ev[1]], int(ev[2]), visuals.get(ev[3], {}), ev[4] == "magic", ev[5] == Sim.Hit.ATTACK)
			if visuals[ev[1]]["team"] == my_team:
				hurt.emit(ev[1])
		elif ev[0] == "splash":
			var at := Vector3(ev[1], 0.0, ev[2])
			_blast(at, float(ev[3]), ev[4])
		elif ev[0] == "heal" and visuals.has(ev[1]):
			effects.motes(visuals[ev[1]]["target"] + Vector3(0, 0.5, 0), Color("#8df5a8"), 14, 0.45)
			effects.shockwave(visuals[ev[1]]["target"], Color("#8df5a8"), 2.0, 0.5)
		spells.show_event(ev, visuals)
	spells.show_zones(snap["zones"])
	missiles.update(snap["projs"], visuals)


func _missile_landed(at: Vector3, missile: Dictionary) -> void:
	sound.landed(at, missile)
	if missile["magic"]:
		var tint: Color = missile["tint"]
		effects.sparks(at, tint, 12, 4.0)
		effects.light(at, tint, 3.0, 4.0, 0.25)
		return
	effects.sparks(at, Color("#ffd9a0"), 5, 3.0, 0.25)


# A shell or spell bursting over an area.
func _blast(at: Vector3, reach: float, magic: bool) -> void:
	var tint := Color("#a987ff") if magic else Color("#ffa040")
	effects.shockwave(at, tint, reach * 3.0, 0.5, 0.0 if magic else 0.8)
	effects.sparks(at + Vector3(0, 0.3, 0), tint, 26, 7.0, 0.5)
	effects.light(at + Vector3(0, 0.8, 0), tint, 6.0, reach * 3.5, 0.35)
	if not magic:
		effects.dust(at + Vector3(0, 0.3, 0), Color("#6b5a48"), 14, 3.5, 0.5, 1.1)
	shook.emit(at, 0.35)


func _attack_fx(v: Dictionary, target: Dictionary) -> void:
	if v["kind"] == Sim.Kind.HERO and not Cfg.HERO_CLASSES[v.get("cls", "melee")]["ranged"]:
		effects.sparks(target.get("target", v["target"]) + Vector3(0, 1.0, 0), Color("#ffd27a"), 9, 5.0)


func _death_fx(v: Dictionary) -> void:
	match v["kind"]:
		Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.CREEP:
			effects.dust(v["target"] + Vector3(0, 0.5, 0), Color("#cfc4ae"), 7, 1.4, 0.3, 0.8)
		Sim.Kind.HERO:
			effects.motes(v["target"] + Vector3(0, 0.6, 0), Color("#dfe8ff"), 30, 0.5, 1.6)
			effects.dust(v["target"] + Vector3(0, 0.5, 0), Color("#cfc4ae"), 10, 1.8, 0.4, 1.0)
		_:
			effects.dust(v["target"] + Vector3(0, 1.0, 0), Color("#8d857a"), 40, 4.5, 1.1, 2.6)
			effects.sparks(v["target"] + Vector3(0, 1.5, 0), Color("#ffb060"), 30, 8.0, 0.8)
			shook.emit(v["target"], 0.8)


func _create_visual(id: int, kind: int, team: int, radius: float, hinfo: Array, sub: String) -> Dictionary:
	var node: Node3D
	var height := 2.0
	var cls := ""
	match kind:
		Sim.Kind.HERO:
			cls = hinfo[4] if hinfo.size() > 4 else "melee"
			node = make_hero(team, cls, radius, id == my_hero_id)
			height = 2.5
		Sim.Kind.LEVY:
			node = make_levy(team)
			height = 1.5
		Sim.Kind.TOWER:
			node = make_tower(team)
			height = 5.8
		Sim.Kind.WORKER, Sim.Kind.SOLDIER:
			node = make_unit(team, sub)
		Sim.Kind.STRUCT:
			node = make_struct(team, sub)
		Sim.Kind.MINE:
			node = make_mine()
		Sim.Kind.CREEP:
			node = make_creep(sub)
		Sim.Kind.SUMMON:
			node = make_summon(team, sub)
		_:
			node = make_keep(team)
			height = 6.4
	if node.has_meta("height"):
		height = float(node.get_meta("height")) + 0.4
	add_child(node)
	var v := {"node": node, "rig": node.get_meta("rig") if node.has_meta("rig") else null, "kind": kind, "team": team, "target": Vector3.ZERO, "facing": 0.0,
		"alive": true, "radius": radius, "height": height, "hp": 1.0, "max_hp": 1.0, "stun": false, "flags": 0,
		"lunge": 0.0, "death_t": -1.0, "id": id, "cls": cls, "sub": sub, "progress": 1.0}
	if v["rig"] != null:
		_outline(node.get_node("Body"), team == my_team, HERO_RING if id == my_hero_id else Cfg.TEAM_COLORS[my_team].lightened(0.25))
	visuals[id] = v
	return v


# Lets a unit's own side see its shape through whatever hides it.
func _outline(body: Node3D, seen_through: bool, color: Color) -> void:
	for mi: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var own := mi.get_active_material(i) as BaseMaterial3D
			if own == null:
				continue
			var key := "outline_%s" % (color.to_html(false) if seen_through else "none")
			if not own.has_meta(key):
				var mat: BaseMaterial3D = own.duplicate()
				mat.stencil_mode = BaseMaterial3D.STENCIL_MODE_CUSTOM
				mat.stencil_reference = UNIT_STENCIL
				mat.stencil_flags = BaseMaterial3D.STENCIL_FLAG_WRITE
				mat.stencil_compare = BaseMaterial3D.STENCIL_COMPARE_ALWAYS
				if seen_through:
					var ghost := ShaderMaterial.new()
					ghost.shader = SEE_THROUGH
					ghost.set_shader_parameter("tint", color)
					ghost.set_shader_parameter("painting", own.albedo_texture)
					mat.next_pass = ghost
				own.set_meta(key, mat)
			mi.set_surface_override_material(i, own.get_meta(key))


# Whether a building hides a spot on the map from a camera looking north. Only strangers get an opening: your own side
# shows through as an outline.
func _stands_before(building: Dictionary, at: Vector3) -> bool:
	var off: Vector3 = building["node"].position - at
	return off.z > float(building["radius"]) * 0.6 and off.z < float(building["radius"]) + float(building["height"]) * 0.7 and absf(off.x) < float(building["radius"]) * 0.9


# Tells the scenery which units are standing behind it, nearest to the middle of the screen first.
func _reveal(delta: float) -> void:
	_reveal_in -= delta
	var cam := get_viewport().get_camera_3d()
	if _reveal_in > 0.0 or cam == null:
		return
	_reveal_in = REVEAL_EVERY
	var buildings := visuals.values().filter(func(v: Dictionary) -> bool: return v["alive"] and not v["kind"] in MOBILE)
	var found := []
	for v in visuals.values():
		if not v["alive"] or not v["kind"] in MOBILE:
			continue
		var at: Vector3 = v["node"].position
		if nature.covered(at) or v["team"] != my_team and buildings.any(func(b: Dictionary) -> bool: return _stands_before(b, at)):
			var off := cam.unproject_position(at).distance_to(get_viewport().get_visible_rect().size / 2.0)
			found.append([off - (2000.0 if v["id"] == my_hero_id or selected.has(v["id"]) else 0.0), at, float(v["height"])])
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var spots := PackedVector4Array()
	for f in found.slice(0, Nature.REVEALED):
		var middle: Vector3 = f[1] + Vector3(0, f[2] * 0.42, 0)
		spots.append(Vector4(middle.x, middle.y, middle.z, f[2] * 0.56))
	nature.reveal(spots)


func _process(delta: float) -> void:
	for v in visuals.values():
		if not v["alive"]:
			_fall(v, delta)
		elif v["kind"] in MOBILE:
			_move(v, delta)
			spells.dress(v)
		elif v["kind"] == Sim.Kind.STRUCT:
			var built: float = clampf(v["progress"], 0.0, 1.0)
			v["node"].get_node("Body").position.y = -(1.0 - built) * float(v["height"]) * 0.7
			var scaffold: Node3D = v["node"].get_node_or_null("Scaffold")
			if scaffold != null:
				scaffold.visible = built < 1.0
	_update_markers(delta)
	_reveal(delta)


func _move(v: Dictionary, delta: float) -> void:
	var node: Node3D = v["node"]
	var body: Node3D = node.get_node("Body")
	var k := 1.0 - exp(-14.0 * delta)
	var before := node.position
	var leap: Dictionary = v.get("leap", {})
	if leap.is_empty() and before.distance_to(v["target"]) > BLINK:
		node.position = v["target"]
	else:
		node.position = before.lerp(v["target"], k)
	var moved := before.distance_to(node.position)
	v["speed"] = lerpf(v.get("speed", 0.0), minf(moved, BLINK) / maxf(delta, 0.001), 1.0 - exp(-10.0 * delta))
	var yaw := atan2(-cos(v["facing"]), -sin(v["facing"]))
	var turn := angle_difference(node.rotation.y, yaw)
	node.rotation.y += turn * (1.0 - exp(-TURN * delta))
	var moving: bool = v["speed"] > 0.35
	var tilt := Vector3.ZERO
	if moving:
		tilt.z = clampf(turn * 0.35, -LEAN, LEAN)
	if v["stun"]:
		tilt.z += sin(Time.get_ticks_msec() / 1000.0 * 9.0) * 0.05
		tilt.x += 0.1
	v["hit_t"] = maxf(0.0, v.get("hit_t", 0.0) - delta * 5.0)
	var push: Vector3 = v.get("push", Vector3.ZERO) * sin(float(v["hit_t"]) * PI) * FLINCH
	tilt += Vector3(-push.z, 0, push.x)
	body.rotation = body.rotation.lerp(tilt, 1.0 - exp(-18.0 * delta))
	body.position.y = 0.0
	if not leap.is_empty():
		leap["t"] = minf(1.0, leap["t"] + delta / float(leap["secs"]))
		body.position.y = 4.0 * float(leap["t"]) * (1.0 - float(leap["t"])) * float(leap["high"])
		if leap["t"] >= 1.0:
			v.erase("leap")
	if v["rig"] != null:
		_animate_rig(v, moving, moved, delta)
	_veil(v, v["flags"] & Sim.Flag.HIDDEN)
	var sack: Node3D = body.get_node_or_null("Sack")
	if sack != null:
		sack.visible = v["progress"] > 0.5


# Hidden friends turn to mist, hidden enemies vanish.
func _veil(v: Dictionary, hidden: bool) -> void:
	if v.get("hidden", false) == hidden:
		return
	v["hidden"] = hidden
	v["node"].visible = not hidden or v["team"] == my_team
	for mi: MeshInstance3D in v["node"].get_node("Body").find_children("*", "MeshInstance3D", true, false):
		mi.transparency = 0.6 if hidden else 0.0
	v["hidden"] = hidden and v["team"] != my_team


# What a unit or building does once it is dead: it drops where the blow sent it, or crumbles.
func _fall(v: Dictionary, delta: float) -> void:
	var node: Node3D = v["node"]
	var body: Node3D = node.get_node("Body")
	v["death_t"] = v["death_t"] + delta
	var since: float = v["death_t"]
	var dust_was: int = v.get("dust", 0)
	if not v["kind"] in MOBILE:
		body.position.y = -minf(since * 1.5, body.position.y + 6.0)
		body.rotation.z = minf(since * 0.2, 0.25)
		if since < 1.6 and int(since / 0.3) > dust_was:
			v["dust"] = int(since / 0.3)
			var spread := Vector3(randf_range(-1.0, 1.0), 0.2, randf_range(-1.0, 1.0)) * float(v["radius"])
			effects.dust(node.position + spread, Color("#8d857a"), 12, 3.0, 0.9, 1.5)
		return
	var fallen := clampf(since / RIG_FALL, 0.0, 1.0)
	if v["rig"] != null:
		v["rig"].pose_dead()
	else:
		body.rotation.x = PI / 2 * fallen * fallen
	node.position += node.global_basis * (v.get("push", Vector3.ZERO) as Vector3) * THROWN * maxf(0.0, 1.0 - since / 0.4) * delta
	body.position.y = -maxf(0.0, since - SINK_AFTER) * 0.6
	if fallen >= 1.0 and dust_was == 0:
		v["dust"] = 1
		effects.dust(node.position + Vector3(0, 0.12, 0), Color("#b8a888"), 8, 1.7, 0.35, 0.8, true)
	if since > 3.0:
		node.visible = false


func _relation_color(v: Dictionary) -> Color:
	if int(v["team"]) == my_team:
		return OWN_RING
	return ENEMY_RING if int(v["team"]) in [0, 1] else NEUTRAL_RING


func order_marker(at: Vector3, color: Color) -> void:
	_markers.append({"node": _marker(self, at + Vector3(0, 0.08, 0), 2.6, color, 1.0), "t": 0.0})


func set_hover(id: int) -> void:
	if id == _hover_id and is_instance_valid(_hover):
		return
	if is_instance_valid(_hover):
		_hover.queue_free()
	_hover = null
	_hover_id = id
	var v: Dictionary = visuals.get(id, {})
	if v.is_empty():
		return
	_hover = _ring(v["node"], _ring_size(v) * 0.4, _relation_color(v), 0.9)


func _ring_size(v: Dictionary) -> float:
	var r := Sim.footprint(v["kind"], v["sub"], v["radius"]) if int(v["kind"]) in STRUCTURES else float(v["radius"])
	return r * 3.4 + 0.8


func flash_unit(id: int, color: Color) -> void:
	var v: Dictionary = visuals.get(id, {})
	if v.is_empty():
		return
	_markers.append({"node": _marker(v["node"], Vector3(0, 0.08, 0), _ring_size(v), color, 0.0), "t": 0.0})


func _marker(parent: Node3D, pos: Vector3, size: float, color: Color, arrows: float) -> MeshInstance3D:
	if _marker_mat == null:
		_marker_mat = ShaderMaterial.new()
		_marker_mat.shader = ORDER_MARKER
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.orientation = PlaneMesh.FACE_Y
	var mi := MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = _marker_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = pos
	mi.set_instance_shader_parameter("tint", color)
	mi.set_instance_shader_parameter("arrows", arrows)
	mi.set_instance_shader_parameter("width", clampf(0.16 / size, 0.012, 0.06))
	parent.add_child(mi)
	return mi


func _animate_rig(v: Dictionary, moving: bool, moved: float, delta: float) -> void:
	var rig = v["rig"]
	v["held"] = maxf(0.0, v.get("held", 0.0) - delta)
	v["wind_up"] = maxf(0.0, v.get("wind_up", 0.0) - delta)
	rig.player.speed_scale = 0.05 if v["held"] > 0.0 else v["wind_up_speed"] if v["wind_up"] > 0.0 else 1.0
	v["lunge"] = maxf(0.0, v["lunge"] - delta * rig.player.speed_scale / rig.attack_time)
	if v["lunge"] > 0.0:
		rig.pose_attack()
	elif moving:
		v["ran"] = v.get("ran", float(v["id"])) + moved / float(v["height"])
		rig.pose_run(v["ran"], float(v["speed"]) / float(v["height"]))
	elif Time.get_ticks_msec() / 1000.0 - v.get("fight_t", -99.0) < 2.5:
		rig.pose_ready()
	else:
		rig.pose_idle()


# Starts a unit's next strike, or its own gesture for an ability that is shouted, braced or leapt. A blow is drawn back for
# as long as the ability takes to cast.
func _strike_pose(v: Dictionary, manner: String, wind_up: float) -> void:
	v["fight_t"] = Time.get_ticks_msec() / 1000.0
	var rig = v["rig"]
	if rig == null:
		return
	rig.act = manner.capitalize()
	if manner in ["shout", "guard"] and not rig.player.has_animation(rig.act):
		return
	rig.combo += 1
	v["lunge"] = 1.0
	v["wind_up"] = wind_up
	v["wind_up_speed"] = minf(1.0, Cfg.ATTACK_POINT / maxf(wind_up, 0.01))
	if manner in ["attack", "slam"]:
		effects.swing(rig)


func _hit_fx(v: Dictionary, amount: int, by: Dictionary, magic: bool, attack: bool) -> void:
	var at: Vector3 = v["node"].position + Vector3(0, float(v["height"]) * 0.55, 0)
	var structure: bool = not v["kind"] in MOBILE
	effects.hit(at, Color("#d6c7a1") if structure else Color("#c9b0ff") if magic else Color("#ffe2a6"))
	if v["id"] == my_hero_id or by.get("id", -1) == my_hero_id or selected.has(by.get("id", -1)):
		struck.emit(v["id"], amount, HURT_NUMBER if v["team"] == my_team else SPELL_NUMBER if magic else BLOW_NUMBER)
	if structure:
		return
	v["hit_t"] = 1.0
	if not by.is_empty() and by["id"] != v["id"]:
		v["push"] = v["node"].global_basis.inverse() * (v["node"].position - by["node"].position).normalized()
		if attack and (by["id"] == my_hero_id or v["id"] == my_hero_id) and by["node"].position.distance_to(v["node"].position) < 3.0:
			by["held"] = HIT_STOP
			v["held"] = HIT_STOP
	if v["rig"] != null:
		effects.flash(v["rig"])


func _update_markers(delta: float) -> void:
	var live := []
	for mk in _markers:
		mk["t"] += delta / MARKER_TIME
		if mk["t"] >= 1.0 or not is_instance_valid(mk["node"]):
			if is_instance_valid(mk["node"]):
				mk["node"].queue_free()
			continue
		mk["node"].set_instance_shader_parameter("age", mk["t"])
		live.append(mk)
	_markers = live
