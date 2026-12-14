extends Node3D

const Cfg = preload("res://scripts/config.gd")
const MapData = preload("res://scripts/map_data.gd")
const Sim = preload("res://scripts/sim.gd")
const Models = preload("res://scripts/models.gd")
const Sfx = preload("res://scripts/sfx.gd")

const WATCHTOWER_HEIGHT := 5.5
const HP_BAR = preload("res://shaders/hp_bar.gdshader")
const ORDER_MARKER = preload("res://shaders/order_marker.gdshader")
const MARKER_TIME := 0.7
const OWN_BAR := Color("#4ade80")
const ENEMY_BAR := Color("#ef4444")
const NEUTRAL_BAR := Color("#f59e0b")
const MOBILE := [Sim.Kind.HERO, Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.CREEP]

var map: MapData
var visuals := {}
var proj_pool := []
var mats := {}
var terrain_image: Image
var my_hero_id := -1
var _fx := []
var _markers := []
var _bar_mat: ShaderMaterial
var _marker_mat: ShaderMaterial
var _hover: MeshInstance3D
var _hover_id := -1
var _sparks := []
var _numbers := []
var _spark_i := 0
var _number_i := 0
var _arrow := []
var _orb: Mesh
var sfx: Sfx
var _my_gold := -1.0
var my_team := 0
var selected := {}


func build(m: MapData) -> void:
	map = m
	sfx = Sfx.new()
	add_child(sfx)
	_make_materials()
	_build_environment()
	_build_terrain()
	_build_foliage()
	_build_base_decor()
	_build_camps()


func _mat(color: Color, rough := 0.8, metal := 0.0, emit := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if emit > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = emit
	return m


func _make_materials() -> void:
	for team in 2:
		mats["team%d" % team] = _mat(Cfg.TEAM_COLORS[team], 0.55)
		mats["dark%d" % team] = _mat(Cfg.TEAM_DARK[team], 0.6)
		mats["glow%d" % team] = _mat(Cfg.TEAM_COLORS[team], 0.3, 0.0, 2.2)
		var ring := _mat(Cfg.TEAM_COLORS[team], 0.6, 0.0, 0.6)
		ring.albedo_color.a = 0.7
		ring.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mats["ring%d" % team] = ring
	mats["steel"] = _mat(Color("#c9ced6"), 0.3, 0.8)
	mats["skin"] = _mat(Color("#e8c39a"), 0.7)
	mats["stone"] = _mat(Color("#8b8f98"), 0.9)
	mats["stone_dark"] = _mat(Color("#5d616b"), 0.95)
	mats["wood"] = _mat(Color("#6b4f2a"), 0.9)
	mats["gold"] = _mat(Color("#e0b546"), 0.35, 0.9)
	mats["proj_arrow"] = _mat(Color("#f5e6c4"), 0.5, 0.0, 1.0)
	mats["proj_bolt"] = _mat(Color("#a78bfa"), 0.2, 0.0, 4.0)
	mats["proj_shell"] = _mat(Color("#3f3a36"), 0.7, 0.2, 0.0)
	mats["ring_me"] = _mat(Color("#facc15"), 0.4, 0.0, 1.5)
	var sel := _mat(Color("#86efac"), 0.5, 0.0, 1.2)
	sel.albedo_color.a = 0.85
	sel.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mats["ring_sel"] = sel
	var creep_ring := _mat(Color("#f59e0b"), 0.6, 0.0, 0.5)
	creep_ring.albedo_color.a = 0.6
	creep_ring.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mats["ring_creep"] = creep_ring
	mats["moss"] = _mat(Color("#5b7d3a"), 0.85)
	var ghosts := {"ghost_ok": Color(0.3, 1.0, 0.4, 0.35), "ghost_bad": Color(1.0, 0.25, 0.2, 0.35)}
	for k in ghosts:
		var m := _mat(ghosts[k], 0.5, 0.0, 0.8)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mats[k] = m


func _build_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#3b5d8f")
	sky_mat.sky_horizon_color = Color("#b9c7d6")
	sky_mat.ground_horizon_color = Color("#6a6f5a")
	sky_mat.ground_bottom_color = Color("#2a2d22")
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = Color("#d9cdb4")
	env.ambient_light_sky_contribution = 0.45
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color("#b9c7d6")
	env.fog_density = 0.0008
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -35, 0)
	sun.light_energy = 1.25
	sun.light_color = Color("#fff1dc")
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	add_child(sun)


func _build_terrain() -> void:
	var px := 4
	var img := Image.create(map.w * px, map.h * px, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = map.seed_value
	var base_cols := {
		MapData.T_GRASS: Color("#4f7a3a"), MapData.T_PATH: Color("#9c8562"), MapData.T_TREE: Color("#3c5e2c"),
		MapData.T_ROCK: Color("#5b5e57"), MapData.T_PLAZA: Color("#8d8a80"), MapData.T_BUSH: Color("#46703a"),
	}
	var splat := Image.create(map.w, map.h, false, Image.FORMAT_RGBA8)
	for y in map.h:
		for x in map.w:
			var t := map.tile_at(x, y)
			var c: Color = base_cols[t]
			splat.set_pixel(x, y, Color(1.0 if t == MapData.T_PATH else 0.0, 1.0 if t == MapData.T_PLAZA else 0.0,
				1.0 if t == MapData.T_TREE else (0.4 if t == MapData.T_BUSH else 0.0), 1.0))
			for sy in px:
				for sx in px:
					var n := rng.randf_range(-0.035, 0.035)
					img.set_pixel(x * px + sx, y * px + sy, Color(c.r + n, c.g + n * 1.3, c.b + n))
	terrain_image = img
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(map.w, map.h)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _terrain_material(splat, img)
	mi.position = Vector3(map.w / 2.0, 0.0, map.h / 2.0)
	add_child(mi)
	var under := MeshInstance3D.new()
	var um := PlaneMesh.new()
	um.size = Vector2(map.w * 4, map.h * 4)
	under.mesh = um
	under.material_override = _mat(Color("#2b3a24"), 1.0)
	under.position = Vector3(map.w / 2.0, -0.05, map.h / 2.0)
	add_child(under)


func _terrain_material(splat: Image, fallback: Image) -> Material:
	var tex := {}
	for name in ["grass", "sand", "cobble"]:
		var path := "res://assets/textures/terrain/%s.png" % name
		if not ResourceLoader.exists(path):
			var mat := StandardMaterial3D.new()
			mat.albedo_texture = ImageTexture.create_from_image(fallback)
			mat.roughness = 1.0
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			return mat
		tex[name] = load(path)
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://shaders/terrain.gdshader")
	sm.set_shader_parameter("splat", ImageTexture.create_from_image(splat))
	sm.set_shader_parameter("grass_tex", tex["grass"])
	sm.set_shader_parameter("sand_tex", tex["sand"])
	sm.set_shader_parameter("cobble_tex", tex["cobble"])
	sm.set_shader_parameter("map_size", Vector2(map.w, map.h))
	return sm


func _multimesh(mesh: Mesh, transforms: Array, colors: Array, mat: Material) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = not colors.is_empty()
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
		if mm.use_colors:
			mm.set_instance_color(i, colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)
	return mmi


func _build_foliage() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = map.seed_value + 99
	var spots := {"tree": [], "forest": [], "rock": [], "bush": []}
	for y in map.h:
		for x in map.w:
			var t := map.tile_at(x, y)
			var base := Vector3(x + 0.5 + rng.randf_range(-0.2, 0.2), 0.0, y + 0.5 + rng.randf_range(-0.2, 0.2))
			var key := ""
			if t == MapData.T_TREE:
				key = "tree" if _forest_edge(x, y) else "forest"
			elif t == MapData.T_ROCK:
				key = "rock"
			elif t == MapData.T_BUSH:
				key = "bush"
			if key != "":
				spots[key].append([base, rng.randf() * TAU, rng.randf_range(0.8, 1.25), rng.randf()])
	var models := {"tree": [["lod/vc-pine-tree.glb", 3.4, 0.7], ["lod/vc-oak-tree.glb", 3.6, 1.0]],
		"forest": [["lod/vc-pine-tree-far.glb", 3.6, 1.0]],
		"rock": [["lod/vc-rock-cluster.glb", 0.9, 0.6], ["lod/vc-boulder.glb", 1.2, 1.0]],
		"bush": [["lod/bush.glb", 1.0, 1.0]]}
	var vc := StandardMaterial3D.new()
	vc.vertex_color_use_as_albedo = true
	vc.roughness = 0.95
	for key in spots:
		var variants := []
		for m in models[key]:
			var got := Models.mesh_of(m[0], m[1])
			if not got.is_empty():
				variants.append([got[0], got[1], m[2], vc if m[0].begins_with("lod/vc-") else null])
		if variants.is_empty():
			_primitive_foliage("tree" if key == "forest" else key, spots[key], vc)
			continue
		var buckets := []
		for v in variants:
			buckets.append([])
		for sp in spots[key]:
			var pick := 0
			while pick < variants.size() - 1 and sp[3] > variants[pick][2]:
				pick += 1
			var xf: Transform3D = Transform3D(Basis(Vector3.UP, sp[1]).scaled(Vector3.ONE * sp[2]), sp[0]) * variants[pick][1]
			buckets[pick].append(xf)
		for i in variants.size():
			var mmi := _multimesh(variants[i][0], buckets[i], [], variants[i][3])
			if key == "forest":
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _forest_edge(x: int, y: int) -> bool:
	for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var nx := x + d.x
		var ny := y + d.y
		if nx >= 0 and ny >= 0 and nx < map.w and ny < map.h and map.tile_at(nx, ny) != MapData.T_TREE:
			return true
	return false


func _primitive_foliage(key: String, spots: Array, mat: Material) -> void:
	var trs := []
	var cols := []
	var tops := []
	var top_cols := []
	for sp in spots:
		var base: Vector3 = sp[0]
		var s: float = sp[2]
		if key == "tree":
			tops.append(Transform3D(Basis(Vector3.UP, sp[1]).scaled(Vector3(s, s * 1.1, s)), base + Vector3(0, 1.55 * s, 0)))
			top_cols.append(Color("#2f5d2a").lerp(Color("#4a7a33"), sp[3]))
			trs.append(Transform3D(Basis().scaled(Vector3(s, s, s)), base + Vector3(0, 0.45 * s, 0)))
			cols.append(Color("#5a4126"))
		elif key == "rock":
			trs.append(Transform3D(Basis(Vector3.UP, sp[1]).scaled(Vector3(s * 0.9, s * 0.55, s * 0.8)), base + Vector3(0, 0.2 * s, 0)))
			cols.append(Color("#6f726b").lerp(Color("#8a8c84"), sp[3]))
		else:
			trs.append(Transform3D(Basis().scaled(Vector3(s * 0.7, s * 0.5, s * 0.7)), base + Vector3(0, 0.3, 0)))
			cols.append(Color("#3d6b2e").lerp(Color("#5a8a3a"), sp[3]))
	if key == "tree":
		_multimesh(_cyl(0.0, 0.75, 2.4, 7), tops, top_cols, mat)
		_multimesh(_cyl(0.12, 0.16, 0.9, 5), trs, cols, mat)
	else:
		_multimesh(_sphere(0.5), trs, cols, mat)


func _build_base_decor() -> void:
	for team in 2:
		var b: Vector2 = Cfg.BASE_POS[team]
		var away := (b - Vector2(map.w / 2.0, map.h / 2.0)).normalized()
		for side in [-1.0, 1.0]:
			var brazier := Models.fitted("env/brazier.glb", 1.2)
			if brazier != null:
				var bpos: Vector2 = b - away * 4.2 + away.orthogonal() * side * 3.6
				brazier.position = Vector3(bpos.x, 0, bpos.y)
				add_child(brazier)


func _part(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _capsule(r: float, h: float) -> CapsuleMesh:
	var m := CapsuleMesh.new()
	m.radius = r
	m.height = h
	m.radial_segments = 12
	m.rings = 4
	return m


func _box(x: float, y: float, z: float) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = Vector3(x, y, z)
	return m


func _sphere(r: float) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = r
	m.height = r * 2.0
	m.radial_segments = 12
	m.rings = 6
	return m


func _cyl(top: float, bottom: float, h: float, seg := 12) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = top
	m.bottom_radius = bottom
	m.height = h
	m.radial_segments = seg
	return m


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


func _team_ring(root: Node3D, team: int, radius: float, is_me: bool) -> void:
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = radius + 0.12
	tm.outer_radius = radius + 0.2
	ring.mesh = tm
	ring.material_override = mats["ring_me"] if is_me else mats["ring%d" % team]
	ring.position = Vector3(0, 0.03, 0)
	ring.scale = Vector3(1, 0.1, 1)
	root.add_child(ring)


func make_hero(team: int, cls: String, radius: float, is_me: bool) -> Node3D:
	var key := Models.hero_key(Cfg.TEAM_FACTIONS[team], cls)
	var model := _rigged(key, Models.HERO_HEIGHT.get(key, 2.0))
	if model != null:
		_team_ring(model, team, radius, is_me)
		return model
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	var bulk := 1.25 if cls in ["tank", "bruiser"] else 1.0
	_part(body, _capsule(radius * bulk, 1.5), mats["team%d" % team], Vector3(0, 0.95, 0))
	_part(body, _sphere(0.24), mats["skin"], Vector3(0, 1.85, 0))
	_part(body, _cyl(0.26, 0.28, 0.18), mats["steel"], Vector3(0, 1.98, 0))
	_part(body, _box(0.62 * bulk, 0.22, 0.38), mats["dark%d" % team], Vector3(0, 1.48, 0))
	match cls:
		"tank":
			_part(body, _cyl(0.5, 0.5, 0.08, 16), mats["steel"], Vector3(-0.55, 1.0, -0.1), Vector3(0, 0, PI / 2))
			_part(body, _box(0.12, 0.12, 1.1), mats["steel"], Vector3(0.5, 1.0, -0.45))
		"melee":
			_part(body, _box(0.08, 0.08, 1.3), mats["steel"], Vector3(0.45, 1.05, -0.55))
			_part(body, _box(0.08, 0.08, 1.1), mats["steel"], Vector3(-0.45, 1.05, -0.45))
		"bruiser":
			_part(body, _cyl(0.06, 0.06, 1.3), mats["wood"], Vector3(0.5, 1.0, -0.4), Vector3(PI / 2, 0, 0))
			_part(body, _box(0.5, 0.35, 0.3), mats["steel"], Vector3(0.5, 1.0, -1.05))
		"ranged":
			_part(body, _cyl(0.03, 0.03, 1.5), mats["wood"], Vector3(-0.45, 1.1, -0.2))
			_part(body, _cyl(0.12, 0.12, 0.6), mats["wood"], Vector3(0.15, 1.3, 0.3), Vector3(0.3, 0, 0))
		"mage":
			_part(body, _cyl(0.04, 0.05, 2.0), mats["wood"], Vector3(0.45, 1.0, -0.15))
			_part(body, _sphere(0.16), mats["glow%d" % team], Vector3(0.45, 2.05, -0.15))
			_part(body, _cyl(0.0, 0.32, 0.55), mats["dark%d" % team], Vector3(0, 2.3, 0))
	_team_ring(root, team, radius, is_me)
	return root


func make_levy(team: int) -> Node3D:
	var faction: String = Cfg.TEAM_FACTIONS[team]
	var model := _rigged(faction + "/levy", Models.LEVY_HEIGHT[faction])
	if model != null:
		_team_ring(model, team, 0.3, false)
		return model
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	_part(body, _capsule(0.24, 0.95), mats["dark%d" % team], Vector3(0, 0.55, 0))
	_part(body, _sphere(0.15), mats["skin"], Vector3(0, 1.15, 0))
	_part(body, _cyl(0.16, 0.17, 0.1), mats["steel"], Vector3(0, 1.24, 0))
	_part(body, _cyl(0.025, 0.025, 1.4), mats["wood"], Vector3(0.28, 0.75, -0.2), Vector3(0.35, 0, 0))
	_part(body, _cyl(0.0, 0.05, 0.18), mats["steel"], Vector3(0.28, 1.43, -0.45), Vector3(0.35, 0, 0))
	return root


func _building(team: int, kind: String) -> Node3D:
	var rel := "%s/%s.glb" % [Cfg.TEAM_FACTIONS[team], kind]
	var fit := Models.fitted(rel, WATCHTOWER_HEIGHT) if kind == "watchtower" else Models.fitted(rel, 0.0, Cfg.STRUCT_SIZE[kind])
	if fit == null:
		return null
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	body.add_child(fit)
	body.rotation.y = _face_centre(Cfg.BASE_POS[team])
	root.set_meta("height", Models.bounds(fit).size.y)
	return root


func _face_centre(at: Vector2) -> float:
	var d := Vector2(map.w / 2.0, map.h / 2.0) - at
	return atan2(d.x, d.y)


func make_tower(team: int) -> Node3D:
	var model := _building(team, "watchtower")
	if model != null:
		return model
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	_part(body, _cyl(0.95, 1.15, 0.6, 8), mats["stone_dark"], Vector3(0, 0.3, 0))
	_part(body, _cyl(0.7, 0.85, 3.6, 8), mats["stone"], Vector3(0, 2.3, 0))
	_part(body, _cyl(0.95, 0.85, 0.5, 8), mats["stone_dark"], Vector3(0, 4.3, 0))
	_part(body, _cyl(0.72, 0.72, 0.25, 8), mats["team%d" % team], Vector3(0, 3.0, 0))
	var crystal := _part(body, _sphere(0.38), mats["glow%d" % team], Vector3(0, 5.1, 0))
	crystal.scale = Vector3(0.8, 1.4, 0.8)
	crystal.name = "Crystal"
	return root


func make_keep(team: int) -> Node3D:
	var model := _building(team, "keep")
	if model != null:
		return model
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	_part(body, _box(4.6, 0.5, 4.6), mats["stone_dark"], Vector3(0, 0.25, 0))
	_part(body, _box(3.8, 3.2, 3.8), mats["stone"], Vector3(0, 2.1, 0))
	for c in [Vector3(-1.9, 0, -1.9), Vector3(1.9, 0, -1.9), Vector3(-1.9, 0, 1.9), Vector3(1.9, 0, 1.9)]:
		_part(body, _cyl(0.55, 0.6, 4.6, 10), mats["stone"], c + Vector3(0, 2.3, 0))
		_part(body, _cyl(0.0, 0.7, 1.2, 10), mats["team%d" % team], c + Vector3(0, 5.2, 0))
	var roof := PrismMesh.new()
	roof.size = Vector3(4.0, 1.6, 4.0)
	_part(body, roof, mats["team%d" % team], Vector3(0, 4.5, 0))
	_part(body, _box(1.0, 1.6, 0.1), mats["dark%d" % team], Vector3(0, 2.6, 1.95))
	_part(body, _sphere(0.35), mats["gold"], Vector3(0, 5.6, 0))
	return root


func make_unit(team: int, role: String) -> Node3D:
	var faction: String = Cfg.TEAM_FACTIONS[team]
	var info: Dictionary = Cfg.WORKER if role == "worker" else Cfg.SOLDIERS[role]
	var model := _rigged("%s/%s" % [faction, Cfg.FACTION_UNITS[faction][role]], info["height"])
	if model == null:
		model = make_levy(team)
	_team_ring(model, team, info["radius"], false)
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
		root = Node3D.new()
		var body := Node3D.new()
		body.name = "Body"
		root.add_child(body)
		var w: float = Cfg.STRUCT_SIZE[key]
		_part(body, _box(w * 0.8, w * 0.6, w * 0.8), mats["stone"], Vector3(0, w * 0.3, 0))
		_part(body, _box(w * 0.85, 0.3, w * 0.85), mats["team%d" % team], Vector3(0, w * 0.65, 0))
		root.set_meta("height", w * 0.8)
	var scaffold := Models.fitted("env/construction-scaffold.glb", 0.0, Cfg.STRUCT_SIZE[key] * 1.05)
	if scaffold != null:
		scaffold.name = "Scaffold"
		root.add_child(scaffold)
	return root


func _build_camps() -> void:
	for camp in Cfg.CREEP_CAMPS:
		var marker := Models.fitted("env/creep-camp.glb", 0.0, 2.2)
		if marker == null:
			return
		var at: Vector2 = camp[0]
		marker.position = Vector3(at.x, 0, at.y)
		marker.rotation.y = _face_centre(at)
		add_child(marker)


func make_creep(key: String) -> Node3D:
	var info: Dictionary = Cfg.CREEPS[key]
	var model := _rigged("monsters/" + key, info["height"])
	if model == null:
		model = Node3D.new()
		var body := Node3D.new()
		body.name = "Body"
		model.add_child(body)
		_part(body, _sphere(float(info["radius"]) + 0.1), mats["moss"], Vector3(0, float(info["height"]) * 0.45, 0))
		model.set_meta("height", info["height"])
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = float(info["radius"]) + 0.12
	tm.outer_radius = float(info["radius"]) + 0.2
	ring.mesh = tm
	ring.material_override = mats["ring_creep"]
	ring.position = Vector3(0, 0.03, 0)
	ring.scale = Vector3(1, 0.1, 1)
	model.add_child(ring)
	return model


func make_mine() -> Node3D:
	var root := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	root.add_child(body)
	var fit := Models.fitted("env/gold-mine.glb", 0.0, 4.2)
	if fit != null:
		body.add_child(fit)
	else:
		_part(body, _sphere(1.3), mats["gold"], Vector3(0, 0.6, 0))
	root.set_meta("height", 2.4)
	return root


func set_selection(ids: Array) -> void:
	selected.clear()
	for id in ids:
		selected[id] = true
	for v in visuals.values():
		var ring: Node3D = v["node"].get_node_or_null("Sel")
		if ring == null and selected.has(v["id"]):
			var mi := MeshInstance3D.new()
			var tm := TorusMesh.new()
			var r := Sim.footprint(v["kind"], v["sub"], v["radius"]) if int(v["kind"]) in [Sim.Kind.STRUCT, Sim.Kind.KEEP, Sim.Kind.MINE] else float(v["radius"])
			tm.inner_radius = r + 0.3
			tm.outer_radius = r + 0.42
			mi.mesh = tm
			mi.material_override = mats["ring_sel"]
			mi.position = Vector3(0, 0.05, 0)
			mi.scale = Vector3(1, 0.1, 1)
			mi.name = "Sel"
			v["node"].add_child(mi)
			ring = mi
		if ring != null:
			ring.visible = selected.has(v["id"])


func apply_snapshot(snap: Dictionary, hero_info: Dictionary) -> void:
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
		if was_alive and not v["alive"]:
			v["death_t"] = 0.0
			_death_sound(v)
		if not was_alive and v["alive"]:
			if id == my_hero_id:
				sfx.play("respawn", v["target"])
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
			visuals[ev[1]]["lunge"] = 1.0
			visuals[ev[1]]["fight_t"] = Time.get_ticks_msec() / 1000.0
			_attack_sound(visuals[ev[1]], visuals.get(ev[2], {}))
		elif ev[0] == "cast" and visuals.has(ev[1]):
			_spawn_cast_fx(visuals[ev[1]], ev[2])
			if ev[2] == "slam":
				_burst(visuals[ev[1]]["target"] + Vector3(0, 0.2, 0), Color("#d6c7a1"), 40, 5.0, 0.35, 0.9)
			else:
				_burst(visuals[ev[1]]["target"] + Vector3(0, 1.4, 0), Color("#c4b5fd"), 16, 2.5, 0.1, 0.6)
			sfx.play("slam" if ev[2] == "slam" else "magic_cast", visuals[ev[1]]["target"])
		elif ev[0] == "lvl" and visuals.has(ev[1]):
			_spawn_ring_fx(visuals[ev[1]]["target"], Color("#facc15"), 1.6, 0.8)
			if ev[1] == my_hero_id:
				sfx.play("level_up", visuals[ev[1]]["target"])
		elif ev[0] == "built" and visuals.has(ev[1]):
			_spawn_ring_fx(visuals[ev[1]]["target"], Color("#facc15"), Cfg.STRUCT_SIZE[visuals[ev[1]]["sub"]], 0.8)
			if visuals[ev[1]]["team"] == my_team:
				sfx.play("level_up", visuals[ev[1]]["target"])
		elif ev[0] == "hit" and visuals.has(ev[1]):
			_hit_fx(visuals[ev[1]], int(ev[2]))
		elif ev[0] == "splash":
			var at := Vector3(ev[1], 0.0, ev[2])
			var col := Color("#a78bfa") if ev[4] else Color("#f59e0b")
			_spawn_ring_fx(at, col, float(ev[3]) * 2.0, 0.4)
			_burst(at + Vector3(0, 0.3, 0), col if ev[4] else Color("#8a7a66"), 24, 3.5, 0.18, 0.6)
			sfx.play("magic_hit" if ev[4] else "slam", at, -6.0)
		elif ev[0] == "heal" and visuals.has(ev[1]):
			_spawn_ring_fx(visuals[ev[1]]["target"], Color("#86efac"), 1.0, 0.4)
	var me: Array = hero_info.get(my_hero_id, [])
	if me.size() > 8:
		if _my_gold >= 0.0 and float(me[8]) - _my_gold >= 10.0 and visuals.has(my_hero_id):
			sfx.play("gold", visuals[my_hero_id]["target"])
		_my_gold = float(me[8])
	_update_projectiles(snap["projs"])


func _attack_sound(v: Dictionary, target: Dictionary) -> void:
	var at: Vector3 = target.get("target", v["target"])
	match v["kind"]:
		Sim.Kind.TOWER, Sim.Kind.STRUCT:
			sfx.play("tower_shot", v["target"])
		Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.CREEP:
			sfx.play("hit_melee", at, -6.0)
		Sim.Kind.SOLDIER:
			if Cfg.SOLDIERS[v["sub"]].get("ranged", false):
				sfx.play("magic_hit" if v["sub"] == "support" else "bow_shot", v["target"], -3.0)
			else:
				sfx.play("swing", v["target"], -3.0)
				sfx.play("hit_heavy" if v["sub"] == "tank" else "hit_melee", at, -3.0)
		Sim.Kind.HERO:
			var cls: String = v.get("cls", "melee")
			if Cfg.HERO_CLASSES[cls]["ranged"]:
				sfx.play("magic_hit" if cls == "mage" else "bow_shot", v["target"])
				if cls != "mage":
					sfx.play("arrow_hit", at, -4.0)
			else:
				sfx.play("swing", v["target"])
				sfx.play("hit_heavy" if cls in ["tank", "bruiser"] else "hit_melee", at)
				_burst(at + Vector3(0, 1.0, 0), Color("#fde68a"), 8, 3.0, 0.08, 0.3)


func _death_sound(v: Dictionary) -> void:
	match v["kind"]:
		Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.CREEP:
			sfx.play("poof", v["target"])
			_burst(v["target"] + Vector3(0, 0.6, 0), Color("#e5e7eb"), 14, 1.6, 0.18, 0.7)
		Sim.Kind.HERO:
			sfx.play("hero_death", v["target"])
			_burst(v["target"] + Vector3(0, 0.8, 0), Color("#e5e7eb"), 22, 2.0, 0.24, 0.9)
		_:
			sfx.play("crumble", v["target"], 3.0)
			_burst(v["target"] + Vector3(0, 1.0, 0), Color("#a8a29e"), 60, 5.0, 0.5, 2.2)


func _burst(at: Vector3, color: Color, amount: int, speed: float, size: float, life: float) -> void:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 0.95
	p.amount = amount
	p.lifetime = life
	p.mesh = _sphere(size * 0.5)
	p.direction = Vector3.UP
	p.spread = 180.0
	p.initial_velocity_min = speed * 0.4
	p.initial_velocity_max = speed
	p.gravity = Vector3(0, -2.5, 0)
	p.damping_min = 2.0
	p.damping_max = 4.0
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.2
	var fade := Curve.new()
	fade.add_point(Vector2(0, 1))
	fade.add_point(Vector2(1, 0))
	p.scale_amount_curve = fade
	var m := _mat(color, 0.9, 0.0, 0.6)
	p.material_override = m
	p.position = at
	add_child(p)
	get_tree().create_timer(life + 0.5).timeout.connect(p.queue_free)
	p.emitting = true
	get_tree().create_timer(life + 0.2).timeout.connect(p.queue_free)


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
		_:
			node = make_keep(team)
			height = 6.4
	if node.has_meta("height"):
		height = float(node.get_meta("height")) + 0.4
	add_child(node)
	var v := {"node": node, "rig": node.get_meta("rig") if node.has_meta("rig") else null, "kind": kind, "team": team, "target": Vector3.ZERO, "facing": 0.0,
		"alive": true, "radius": radius, "height": height, "hp": 1.0, "max_hp": 1.0, "stun": false,
		"lunge": 0.0, "death_t": -1.0, "id": id, "cls": cls, "sub": sub, "progress": 1.0}
	visuals[id] = v
	return v


func _process(delta: float) -> void:
	var k := 1.0 - exp(-14.0 * delta)
	for v in visuals.values():
		var node: Node3D = v["node"]
		var body: Node3D = node.get_node("Body")
		if v["alive"]:
			var to: Vector3 = v["target"]
			var before := node.position
			node.position = node.position.lerp(to, k)
			var moved := before.distance_to(node.position)
			v["speed"] = lerpf(v.get("speed", 0.0), moved / maxf(delta, 0.001), 1.0 - exp(-10.0 * delta))
			var moving: bool = v["speed"] > 0.35
			if v["kind"] in MOBILE:
				var f: float = v["facing"]
				var yaw := atan2(-cos(f), -sin(f))
				node.rotation.y = lerp_angle(node.rotation.y, yaw, k)
				var t := Time.get_ticks_msec() / 1000.0
				if v["rig"] != null:
					_animate_rig(v, moving, moved, t, delta)
				else:
					var bob := (absf(sin(t * 9.0 + float(v["id"]))) * 0.08) if moving else 0.0
					v["lunge"] = maxf(0.0, v["lunge"] - delta * 5.0)
					var l: float = sin(v["lunge"] * PI) * 0.35
					body.position = Vector3(0, bob, -l)
					body.rotation.x = -l * 0.6
				body.rotation.z = (sin(t * 30.0) * 0.08) if v["stun"] else 0.0
				if v.get("hit_t", 0.0) > 0.0:
					v["hit_t"] = maxf(0.0, v["hit_t"] - delta * 6.0)
					var ht: float = v["hit_t"]
					body.scale = Vector3(1.0 + 0.06 * ht, 1.0 - 0.09 * ht, 1.0 + 0.06 * ht)
				var sack: Node3D = body.get_node_or_null("Sack")
				if sack != null:
					sack.visible = v["progress"] > 0.5
			elif v["kind"] == Sim.Kind.STRUCT:
				var built: float = clampf(v["progress"], 0.0, 1.0)
				body.position.y = -(1.0 - built) * float(v["height"]) * 0.7
				var scaffold: Node3D = node.get_node_or_null("Scaffold")
				if scaffold != null:
					scaffold.visible = built < 1.0
			elif v["kind"] == Sim.Kind.TOWER:
				var crystal := body.get_node_or_null("Crystal") as Node3D
				if crystal != null:
					crystal.rotation.y += delta * 1.2
					crystal.position.y = 5.1 + sin(Time.get_ticks_msec() / 600.0) * 0.12
		else:
			v["death_t"] = v["death_t"] + delta
			var dt2: float = v["death_t"]
			if v["kind"] in [Sim.Kind.TOWER, Sim.Kind.KEEP, Sim.Kind.STRUCT]:
				body.position.y = -minf(dt2 * 1.5, body.position.y + 6.0)
				body.rotation.z = minf(dt2 * 0.2, 0.25)
			else:
				body.rotation.x = minf(dt2 * 4.0, PI / 2)
				body.position.y = -maxf(0.0, dt2 - 0.6) * 0.8
				if dt2 > 2.5:
					node.visible = false
	_update_bars()
	_update_fx(delta)


func _bar_color(v: Dictionary) -> Color:
	if int(v["team"]) == my_team:
		return OWN_BAR
	return ENEMY_BAR if int(v["team"]) in [0, 1] else NEUTRAL_BAR


func _update_bars() -> void:
	for v in visuals.values():
		var hurt: bool = v["hp"] < v["max_hp"] - 0.5
		var show: bool = v["alive"] and not int(v["kind"]) in [Sim.Kind.MINE, Sim.Kind.HERO] and (hurt or selected.has(v["id"]))
		var bar: MeshInstance3D = v.get("bar")
		if bar == null:
			if not show:
				continue
			bar = _make_bar(v)
		bar.visible = show
		if show:
			bar.set_instance_shader_parameter("fill", clampf(v["hp"] / maxf(v["max_hp"], 1.0), 0.0, 1.0))


func _make_bar(v: Dictionary) -> MeshInstance3D:
	if _bar_mat == null:
		_bar_mat = ShaderMaterial.new()
		_bar_mat.shader = HP_BAR
	var big := int(v["kind"]) in [Sim.Kind.STRUCT, Sim.Kind.KEEP, Sim.Kind.TOWER]
	var quad := QuadMesh.new()
	quad.size = Vector2(clampf(float(v["radius"]) * 2.4, 0.9, 1.6) * (2.0 if big else 1.0), 0.14 if big else 0.11)
	var bar := MeshInstance3D.new()
	bar.mesh = quad
	bar.material_override = _bar_mat
	bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bar.position = Vector3(0, float(v["height"]) + 0.25, 0)
	bar.set_instance_shader_parameter("tint", _bar_color(v))
	v["node"].add_child(bar)
	v["bar"] = bar
	return bar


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
	_hover = _marker(v["node"], Vector3(0, 0.06, 0), _ring_size(v), _bar_color(v), 0.0)
	_hover.set_instance_shader_parameter("age", 0.4)


func _ring_size(v: Dictionary) -> float:
	var r := Sim.footprint(v["kind"], v["sub"], v["radius"]) if int(v["kind"]) in [Sim.Kind.STRUCT, Sim.Kind.KEEP, Sim.Kind.MINE] else float(v["radius"])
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


func _animate_rig(v: Dictionary, moving: bool, moved: float, t: float, delta: float) -> void:
	var rig = v["rig"]
	var body: Node3D = v["node"].get_node("Body")
	v["lunge"] = maxf(0.0, v["lunge"] - delta / rig.ATTACK_TIME)
	rig.blend = 1.0 - exp(-(40.0 if v["lunge"] > 0.0 else 14.0) * delta)
	var step := 0.0
	if v["lunge"] > 0.0:
		step = rig.pose_attack(1.0 - v["lunge"])
	elif moving:
		v["phase"] = v.get("phase", float(v["id"])) + moved / maxf(float(v["height"]) * 0.32, 0.2)
		rig.pose_walk(v["phase"])
	elif t - v.get("fight_t", -99.0) < 2.5:
		rig.pose_ready(t + float(v["id"]))
	else:
		rig.pose_idle(t + float(v["id"]))
	body.position.z = lerpf(body.position.z, -step, rig.blend)


func _update_projectiles(projs: PackedFloat32Array) -> void:
	var n := projs.size() / 4
	if _orb == null:
		_orb = _sphere(0.12)
	if _arrow.is_empty():
		_arrow = Models.mesh_of("projectiles/arrow.glb", 0.9)
		if _arrow.is_empty():
			_arrow = [null]
	while proj_pool.size() < n:
		var mi := MeshInstance3D.new()
		add_child(mi)
		proj_pool.append(mi)
	for i in proj_pool.size():
		var mi: MeshInstance3D = proj_pool[i]
		if i >= n:
			mi.visible = false
			continue
		var kind := int(projs[i * 4 + 2])
		var pos := Vector3(projs[i * 4], [1.2, 4.2, 1.2, 2.4][kind], projs[i * 4 + 1])
		var travel := pos - mi.position
		mi.visible = true
		if kind == 0 and _arrow[0] != null:
			mi.mesh = _arrow[0]
			mi.material_override = null
			var basis := Basis()
			if travel.length() > 0.01 and travel.length() < 3.0:
				basis = Basis.looking_at(travel.normalized(), Vector3.UP) * Basis(Vector3.RIGHT, -PI / 2)
			mi.transform = Transform3D(basis, pos) * Transform3D(Basis(), -Vector3(0, 0.45, 0)) * _arrow[1]
			continue
		mi.mesh = _orb
		mi.transform = Transform3D(Basis(), pos)
		if kind == 3:
			mi.material_override = mats["proj_shell"]
			mi.scale = Vector3.ONE * 2.4
		elif kind == 2:
			mi.material_override = mats["proj_bolt"]
			mi.scale = Vector3.ONE * 2.2
		elif kind == 1:
			mi.material_override = mats["glow%d" % int(projs[i * 4 + 3])]
			mi.scale = Vector3.ONE * 2.0
		else:
			mi.material_override = mats["proj_arrow"]


func _spawn_cast_fx(v: Dictionary, ability: String) -> void:
	if ability == "slam":
		_spawn_ring_fx(v["target"], Color("#fbbf24"), Cfg.ABILITIES["slam"]["radius"] * 2.0, 0.45)
	else:
		_spawn_ring_fx(v["target"], Color("#a78bfa"), 1.4, 0.35)


func _spawn_ring_fx(at: Vector3, color: Color, size: float, dur: float) -> void:
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.42
	tm.outer_radius = 0.5
	mi.mesh = tm
	var m := _mat(color, 0.2, 0.0, 3.0)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mi.material_override = m
	mi.position = at + Vector3(0, 0.1, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_fx.append({"node": mi, "t": 0.0, "dur": dur, "size": size, "mat": m})


func _hit_fx(v: Dictionary, amount: int) -> void:
	v["hit_t"] = 1.0
	if _sparks.is_empty():
		var quad := QuadMesh.new()
		quad.size = Vector2(0.7, 0.7)
		for i in 48:
			var mi := MeshInstance3D.new()
			mi.mesh = quad
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
			m.albedo_texture = _spark_texture()
			mi.material_override = m
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.visible = false
			add_child(mi)
			_sparks.append({"node": mi, "mat": m, "t": 1.0})
		for i in 32:
			var l := Label3D.new()
			l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			l.no_depth_test = true
			l.font = preload("res://ui/fonts/AlegreyaSans-Bold.ttf")
			l.font_size = 64
			l.pixel_size = 0.006
			l.outline_size = 14
			l.visible = false
			add_child(l)
			_numbers.append({"node": l, "t": 1.0, "base": Vector3.ZERO})
	var at: Vector3 = v["node"].position + Vector3(0, float(v["height"]) * 0.55, 0)
	var sp: Dictionary = _sparks[_spark_i]
	_spark_i = (_spark_i + 1) % _sparks.size()
	sp["t"] = 0.0
	sp["node"].position = at + Vector3(randf_range(-0.2, 0.2), randf_range(-0.2, 0.2), randf_range(-0.2, 0.2))
	sp["node"].rotation.z = randf() * TAU
	sp["node"].visible = true
	var structure: bool = int(v["kind"]) in [Sim.Kind.TOWER, Sim.Kind.KEEP, Sim.Kind.STRUCT]
	sp["mat"].albedo_color = Color("#d6c7a1") if structure else Color("#fff1c1")
	if amount <= 0 or not (int(v["kind"]) == Sim.Kind.HERO or v["id"] == my_hero_id or selected.has(v["id"])):
		return
	var num: Dictionary = _numbers[_number_i]
	_number_i = (_number_i + 1) % _numbers.size()
	num["t"] = 0.0
	num["base"] = at + Vector3(randf_range(-0.3, 0.3), 0.5, 0)
	var l: Label3D = num["node"]
	l.text = str(amount)
	l.modulate = Color("#f87171") if v["team"] == my_team else Color("#fde68a")
	l.outline_modulate = Color(0, 0, 0, 0.9)
	l.visible = true


func _spark_texture() -> Texture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(0.5, 0.0)
	t.width = 64
	t.height = 64
	return t


func _update_fx(delta: float) -> void:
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
	for sp in _sparks:
		if sp["t"] < 1.0:
			sp["t"] = minf(1.0, sp["t"] + delta / 0.18)
			var k: float = sp["t"]
			sp["node"].scale = Vector3.ONE * (0.4 + k * 0.9)
			var c: Color = sp["mat"].albedo_color
			c.a = 1.0 - k
			sp["mat"].albedo_color = c
			sp["node"].visible = k < 1.0
	for num in _numbers:
		if num["t"] < 1.0:
			num["t"] = minf(1.0, num["t"] + delta / 0.9)
			var k: float = num["t"]
			var l: Label3D = num["node"]
			l.position = num["base"] + Vector3(0, k * 0.9, 0)
			l.modulate.a = 1.0 - k * k
			l.outline_modulate.a = l.modulate.a * 0.9
			l.visible = k < 1.0
	var keep := []
	for f in _fx:
		f["t"] += delta
		var p: float = f["t"] / f["dur"]
		if p >= 1.0:
			f["node"].queue_free()
			continue
		var s: float = lerpf(0.3, f["size"], p)
		f["node"].scale = Vector3(s, 0.3, s)
		var m: StandardMaterial3D = f["mat"]
		var col := m.albedo_color
		col.a = 1.0 - p
		m.albedo_color = col
		keep.append(f)
	_fx = keep
