extends Node3D

const Cfg = preload("res://scripts/config.gd")
const MapData = preload("res://scripts/map_data.gd")
const Sim = preload("res://scripts/sim.gd")
const Models = preload("res://scripts/models.gd")
const Effects = preload("res://scripts/effects.gd")
const Graphics = preload("res://scripts/graphics.gd")
const Missiles = preload("res://scripts/missiles.gd")
const Sfx = preload("res://scripts/sfx.gd")

const WATCHTOWER_HEIGHT := 5.5
const FOLIAGE = preload("res://shaders/foliage.gdshader")
const GRASS = preload("res://shaders/grass.gdshader")
# Plants are grouped in squares this many tiles wide, so the ones out of view are skipped.
const CHUNK := 13
const GRASS_PER_TILE := 7
const GRASS_REACH := 48.0
const FLOWERS := [Color("#f3e9c8"), Color("#e8c24a"), Color("#c9a0dc"), Color("#e27d6d")]
const ORDER_MARKER = preload("res://shaders/order_marker.gdshader")
const MARKER_TIME := 0.7
const DEATH_FALL := 0.45
const DEATH_STAGGER := 0.15
# When a rigged unit's death clip reaches the ground, and when corpses start to sink.
const RIG_FALL := 1.2
const SINK_AFTER := 1.8
const OWN_RING := Color("#4ade80")
const ENEMY_RING := Color("#ef4444")
const NEUTRAL_RING := Color("#f59e0b")
signal hurt(id: int)
# The ground shook at a point, by up to about 1.
signal shook(at: Vector3, strength: float)

const MOBILE := [Sim.Kind.HERO, Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.CREEP, Sim.Kind.SUMMON]

var map: MapData
var visuals := {}
var missiles: Missiles
var effects: Effects
var mats := {}
var _env: Environment
var _sun: DirectionalLight3D
var _grass := []
var terrain_image: Image
var my_hero_id := -1
var _markers := []
var _marker_mat: ShaderMaterial
var _hover: MeshInstance3D
var _hover_id := -1
var sfx: Sfx
var _my_gold := -1.0
var my_team := 0
var factions: Array = Cfg.DEFAULT_FACTIONS
var selected := {}


func build(m: MapData) -> void:
	map = m
	sfx = Sfx.new()
	add_child(sfx)
	_make_materials()
	effects = Effects.new()
	add_child(effects)
	missiles = Missiles.new(mats, effects)
	missiles.landed.connect(_missile_landed)
	add_child(missiles)
	_build_environment()
	_build_terrain()
	_build_foliage()
	_build_base_decor()
	_build_camps()
	_build_grass()
	apply_graphics()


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
	mats["core"] = _mat(Color.WHITE)
	mats["core"].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mats["core"].albedo_color = Color(1.6, 1.6, 1.6)
	mats["halo"] = ShaderMaterial.new()
	mats["halo"].shader = preload("res://shaders/halo.gdshader")
	mats["streak"] = _mat(Color(1.0, 0.95, 0.8, 0.35), 1.0, 0.0, 0.0)
	mats["streak"].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mats["streak"].shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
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
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#2f5590")
	sky_mat.sky_horizon_color = Color("#a9c1dc")
	sky_mat.ground_horizon_color = Color("#77775f")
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
	for tufts in _grass:
		tufts.multimesh.visible_instance_count = int(tufts.multimesh.instance_count * Graphics.GRASS[level])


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
	var leaves := ShaderMaterial.new()
	leaves.shader = FOLIAGE
	var stone := leaves.duplicate()
	stone.set_shader_parameter("sway", 0.0)
	stone.set_shader_parameter("gamma", 1.25)
	for key in spots:
		var variants := []
		for m in models[key]:
			var got := Models.mesh_of(m[0], m[1])
			if not got.is_empty():
				variants.append([got[0], got[1], m[2], (stone if key == "rock" else leaves) if m[0].begins_with("lod/vc-") else null])
		if variants.is_empty():
			_primitive_foliage("tree" if key == "forest" else key, spots[key], leaves)
			continue
		var buckets := []
		for v in variants:
			buckets.append({})
		for sp in spots[key]:
			var pick := 0
			while pick < variants.size() - 1 and sp[3] > variants[pick][2]:
				pick += 1
			var xf: Transform3D = Transform3D(Basis(Vector3.UP, sp[1]).scaled(Vector3.ONE * sp[2]), sp[0]) * variants[pick][1]
			var chunk := Vector2i(int(sp[0].x) / CHUNK, int(sp[0].z) / CHUNK)
			buckets[pick].get_or_add(chunk, []).append(xf)
		for i in variants.size():
			for chunk in buckets[i].values():
				var mmi := _multimesh(variants[i][0], chunk, [], variants[i][3])
				if key == "forest":
					mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_grass() -> void:
	if not ResourceLoader.exists("res://assets/textures/terrain/grass.png"):
		return
	var mat := ShaderMaterial.new()
	mat.shader = GRASS
	mat.set_shader_parameter("grass_tex", load("res://assets/textures/terrain/grass.png"))
	var tuft := _tuft_mesh()
	var rng := RandomNumberGenerator.new()
	rng.seed = map.seed_value + 7
	for cy in range(0, map.h, CHUNK):
		for cx in range(0, map.w, CHUNK):
			var spots := []
			var tints := []
			for y in range(cy, mini(cy + CHUNK, map.h)):
				for x in range(cx, mini(cx + CHUNK, map.w)):
					if map.tile_at(x, y) != MapData.T_GRASS:
						continue
					for i in GRASS_PER_TILE:
						var at := Vector3(x + rng.randf(), 0, y + rng.randf())
						var size := rng.randf_range(0.6, 1.25)
						spots.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(size, size * rng.randf_range(0.7, 1.2), size)), at))
						tints.append(FLOWERS[rng.randi() % FLOWERS.size()] if rng.randf() < 0.035 else Color(0, 0, 0, 0))
			if spots.is_empty():
				continue
			var order := range(spots.size())
			for i in range(order.size() - 1, 0, -1):
				var j := rng.randi_range(0, i)
				var kept: int = order[i]
				order[i] = order[j]
				order[j] = kept
			var mmi := _multimesh(tuft, order.map(func(i: int) -> Transform3D: return spots[i]), order.map(func(i: int) -> Color: return tints[i]), mat)
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = GRASS_REACH
			_grass.append(mmi)


# Five curved blades. UV.y runs from root to tip.
func _tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 5:
		var out := Vector3.RIGHT.rotated(Vector3.UP, i * TAU / 5.0 + 0.4)
		var side := out.cross(Vector3.UP) * 0.021
		var tall := 0.2 + 0.05 * (i % 3)
		var root := out * 0.035
		var bend := out * 0.055 + Vector3(0, tall * 0.55, 0)
		var tip := out * 0.13 + Vector3(0, tall, 0)
		for corner in [[root - side, 0.0], [root + side, 0.0], [bend - side * 0.8, 0.55], [root + side, 0.0], [bend + side * 0.8, 0.55],
				[bend - side * 0.8, 0.55], [bend - side * 0.8, 0.55], [bend + side * 0.8, 0.55], [tip, 1.0]]:
			st.set_uv(Vector2(0, corner[1]))
			st.set_normal(Vector3.UP)
			st.add_vertex(corner[0])
	return st.commit()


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
				effects.fire(brazier.position + Vector3(0, 1.05, 0), 1.0)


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
	var key := Models.hero_key(factions[team], cls)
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
	var faction: String = factions[team]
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
	var rel := "%s/%s.glb" % [factions[team], kind]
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
	var faction: String = factions[team]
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
			v["dust"] = 0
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
			var rig = visuals[ev[1]]["rig"]
			if rig != null:
				rig.combo += 1
			visuals[ev[1]]["lunge"] = 1.0
			visuals[ev[1]]["fight_t"] = Time.get_ticks_msec() / 1000.0
			_attack_sound(visuals[ev[1]], visuals.get(ev[2], {}))
			if rig != null:
				effects.swing(rig)
		elif ev[0] == "cast" and visuals.has(ev[1]):
			_cast_fx(visuals[ev[1]], Cfg.ability(ev[2]))
			sfx.play("magic_cast", visuals[ev[1]]["target"])
		elif ev[0] == "lvl" and visuals.has(ev[1]):
			effects.shockwave(visuals[ev[1]]["target"], Color("#ffd65a"), 3.4, 0.8)
			effects.motes(visuals[ev[1]]["target"] + Vector3(0, 0.5, 0), Color("#ffd65a"), 26, 0.6, 1.3)
			if ev[1] == my_hero_id:
				sfx.play("level_up", visuals[ev[1]]["target"])
		elif ev[0] == "built" and visuals.has(ev[1]):
			effects.shockwave(visuals[ev[1]]["target"], Color("#ffd65a"), Cfg.STRUCT_SIZE[visuals[ev[1]]["sub"]] * 2.2, 0.9)
			if visuals[ev[1]]["team"] == my_team:
				sfx.play("level_up", visuals[ev[1]]["target"])
		elif ev[0] == "hit" and visuals.has(ev[1]):
			_hit_fx(visuals[ev[1]], int(ev[2]))
			if visuals[ev[1]]["team"] == my_team:
				hurt.emit(ev[1])
		elif ev[0] == "splash":
			var at := Vector3(ev[1], 0.0, ev[2])
			_blast(at, float(ev[3]), ev[4])
			sfx.play("magic_hit" if ev[4] else "slam", at, -6.0)
		elif ev[0] == "heal" and visuals.has(ev[1]):
			effects.motes(visuals[ev[1]]["target"] + Vector3(0, 0.5, 0), Color("#8df5a8"), 14, 0.45)
			effects.shockwave(visuals[ev[1]]["target"], Color("#8df5a8"), 2.0, 0.5)
	var me: Array = hero_info.get(my_hero_id, [])
	if me.size() > 8:
		if _my_gold >= 0.0 and float(me[8]) - _my_gold >= 10.0 and visuals.has(my_hero_id):
			sfx.play("gold", visuals[my_hero_id]["target"])
		_my_gold = float(me[8])
	missiles.update(snap["projs"], visuals)


func _missile_landed(at: Vector3, magic: bool, tint: Color) -> void:
	if magic:
		effects.sparks(at, tint, 12, 4.0)
		effects.light(at, tint, 3.0, 4.0, 0.25)
		return
	sfx.play("arrow_hit", at, -6.0)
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
			else:
				sfx.play("swing", v["target"])
				sfx.play("hit_heavy" if cls in ["tank", "bruiser"] else "hit_melee", at)
				effects.sparks(at + Vector3(0, 1.0, 0), Color("#ffd27a"), 9, 5.0)


func _death_sound(v: Dictionary) -> void:
	match v["kind"]:
		Sim.Kind.LEVY, Sim.Kind.WORKER, Sim.Kind.SOLDIER, Sim.Kind.CREEP:
			sfx.play("poof", v["target"])
			effects.dust(v["target"] + Vector3(0, 0.5, 0), Color("#cfc4ae"), 7, 1.4, 0.3, 0.8)
		Sim.Kind.HERO:
			sfx.play("hero_death", v["target"])
			effects.motes(v["target"] + Vector3(0, 0.6, 0), Color("#dfe8ff"), 30, 0.5, 1.6)
			effects.dust(v["target"] + Vector3(0, 0.5, 0), Color("#cfc4ae"), 10, 1.8, 0.4, 1.0)
		_:
			sfx.play("crumble", v["target"], 3.0)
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
			var dust_was: int = v.get("dust", 0)
			if v["kind"] in [Sim.Kind.TOWER, Sim.Kind.KEEP, Sim.Kind.STRUCT]:
				body.position.y = -minf(dt2 * 1.5, body.position.y + 6.0)
				body.rotation.z = minf(dt2 * 0.2, 0.25)
				if dt2 < 1.6 and int(dt2 / 0.3) > dust_was:
					v["dust"] = int(dt2 / 0.3)
					var spread := Vector3(randf_range(-1.0, 1.0), 0.2, randf_range(-1.0, 1.0)) * float(v["radius"])
					effects.dust(node.position + spread, Color("#8d857a"), 12, 3.0, 0.9, 1.5)
			else:
				var fall := clampf((dt2 - DEATH_STAGGER) / DEATH_FALL, 0.0, 1.0)
				if v["rig"] != null:
					v["rig"].pose_dead()
					fall = clampf(dt2 / RIG_FALL, 0.0, 1.0)
				else:
					body.rotation.x = PI / 2 * fall * fall
				body.position.y = -maxf(0.0, dt2 - SINK_AFTER) * 0.6
				if fall >= 1.0 and dust_was == 0:
					v["dust"] = 1
					effects.dust(node.position + Vector3(0, 0.12, 0), Color("#b8a888"), 8, 1.7, 0.35, 0.8, true)
				if dt2 > 3.0:
					node.visible = false
	_update_markers(delta)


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
	_hover = _marker(v["node"], Vector3(0, 0.06, 0), _ring_size(v), _relation_color(v), 0.0)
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
	v["lunge"] = maxf(0.0, v["lunge"] - delta / rig.attack_time)
	if v["lunge"] > 0.0:
		rig.pose_attack()
	elif moving:
		v["ran"] = v.get("ran", float(v["id"])) + moved / float(v["height"])
		rig.pose_run(v["ran"])
	elif t - v.get("fight_t", -99.0) < 2.5:
		rig.pose_ready()
	else:
		rig.pose_idle()


func _cast_fx(v: Dictionary, ability: Dictionary) -> void:
	var at: Vector3 = v["target"]
	if ability.get("look", {}).get("shape", "") == "quake":
		var reach := 2.6
		effects.shockwave(at, Color("#ffb14a"), reach * 2.6, 0.75, 1.0)
		effects.dust(at + Vector3(0, 0.15, 0), Color("#b8a27c"), 26, reach * 2.2, 0.55, 1.1, true)
		effects.sparks(at + Vector3(0, 0.3, 0), Color("#ffc066"), 30, 8.0, 0.55)
		effects.light(at + Vector3(0, 1.0, 0), Color("#ffb14a"), 6.0, reach * 2.5, 0.4)
		shook.emit(at, 0.7)
	else:
		effects.shockwave(at, Color("#a987ff"), 2.8, 0.45)
		effects.motes(at + Vector3(0, 1.0, 0), Color("#b79bff"), 18, 0.5, 0.7)
		effects.light(at + Vector3(0, 1.4, 0), Color("#a987ff"), 3.5, 5.0, 0.35)


func _hit_fx(v: Dictionary, amount: int) -> void:
	v["hit_t"] = 1.0
	var at: Vector3 = v["node"].position + Vector3(0, float(v["height"]) * 0.55, 0)
	var structure: bool = int(v["kind"]) in [Sim.Kind.TOWER, Sim.Kind.KEEP, Sim.Kind.STRUCT]
	var shown: bool = int(v["kind"]) == Sim.Kind.HERO or v["id"] == my_hero_id or selected.has(v["id"])
	effects.hit(at, Color("#d6c7a1") if structure else Color("#ffe2a6"), amount if shown else 0,
		Color("#f87171") if v["team"] == my_team else Color("#fde68a"))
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
