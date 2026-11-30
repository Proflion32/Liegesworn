extends Node3D

const Cfg = preload("res://scripts/config.gd")
const MapData = preload("res://scripts/map_data.gd")
const Sim = preload("res://scripts/sim.gd")

var map: MapData
var visuals := {}
var proj_pool := []
var mats := {}
var terrain_image: Image
var my_hero_id := -1
var _fx := []


func build(m: MapData) -> void:
	map = m
	_make_materials()
	_build_environment()
	_build_terrain()
	_build_foliage()
	_build_base_decor()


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
	mats["steel"] = _mat(Color("#c9ced6"), 0.3, 0.8)
	mats["skin"] = _mat(Color("#e8c39a"), 0.7)
	mats["stone"] = _mat(Color("#8b8f98"), 0.9)
	mats["stone_dark"] = _mat(Color("#5d616b"), 0.95)
	mats["wood"] = _mat(Color("#6b4f2a"), 0.9)
	mats["gold"] = _mat(Color("#e0b546"), 0.35, 0.9)
	mats["proj_arrow"] = _mat(Color("#f5e6c4"), 0.5, 0.0, 1.0)
	mats["proj_bolt"] = _mat(Color("#a78bfa"), 0.2, 0.0, 4.0)
	mats["ring_me"] = _mat(Color("#facc15"), 0.4, 0.0, 1.5)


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
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color("#b9c7d6")
	env.fog_density = 0.0025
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
	for y in map.h:
		for x in map.w:
			var c: Color = base_cols[map.tile_at(x, y)]
			for sy in px:
				for sx in px:
					var n := rng.randf_range(-0.035, 0.035)
					img.set_pixel(x * px + sx, y * px + sy, Color(c.r + n, c.g + n * 1.3, c.b + n))
	terrain_image = img
	var tex := ImageTexture.create_from_image(img)
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(map.w, map.h)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.roughness = 1.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = Vector3(map.w / 2.0, 0.0, map.h / 2.0)
	add_child(mi)
	var under := MeshInstance3D.new()
	var um := PlaneMesh.new()
	um.size = Vector2(map.w * 4, map.h * 4)
	under.mesh = um
	under.material_override = _mat(Color("#2b3a24"), 1.0)
	under.position = Vector3(map.w / 2.0, -0.05, map.h / 2.0)
	add_child(under)


func _multimesh(mesh: Mesh, transforms: Array, colors: Array, mat: Material) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_color(i, colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)


func _build_foliage() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = map.seed_value + 99
	var crowns := []
	var crown_cols := []
	var trunks := []
	var trunk_cols := []
	var rocks := []
	var rock_cols := []
	var bushes := []
	var bush_cols := []
	for y in map.h:
		for x in map.w:
			var t := map.tile_at(x, y)
			var base := Vector3(x + 0.5 + rng.randf_range(-0.2, 0.2), 0.0, y + 0.5 + rng.randf_range(-0.2, 0.2))
			if t == MapData.T_TREE:
				var s := rng.randf_range(0.85, 1.35)
				var rot := Basis(Vector3.UP, rng.randf() * TAU)
				crowns.append(Transform3D(rot.scaled(Vector3(s, s * rng.randf_range(0.9, 1.25), s)), base + Vector3(0, 1.55 * s, 0)))
				crown_cols.append(Color("#2f5d2a").lerp(Color("#4a7a33"), rng.randf()))
				trunks.append(Transform3D(Basis().scaled(Vector3(s, s, s)), base + Vector3(0, 0.45 * s, 0)))
				trunk_cols.append(Color("#5a4126"))
			elif t == MapData.T_ROCK:
				var s2 := rng.randf_range(0.6, 1.0)
				var rb := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s2 * 1.1, s2 * 0.7, s2))
				rocks.append(Transform3D(rb, base + Vector3(0, 0.25 * s2, 0)))
				rock_cols.append(Color("#6f726b").lerp(Color("#8a8c84"), rng.randf()))
			elif t == MapData.T_BUSH:
				var s3 := rng.randf_range(0.55, 0.8)
				bushes.append(Transform3D(Basis().scaled(Vector3(s3, s3 * 0.75, s3)), base + Vector3(0, 0.3, 0)))
				bush_cols.append(Color("#3d6b2e").lerp(Color("#5a8a3a"), rng.randf()))
	var crown := CylinderMesh.new()
	crown.top_radius = 0.0
	crown.bottom_radius = 0.75
	crown.height = 2.4
	crown.radial_segments = 7
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.12
	trunk.bottom_radius = 0.16
	trunk.height = 0.9
	trunk.radial_segments = 5
	var rock := SphereMesh.new()
	rock.radial_segments = 7
	rock.rings = 4
	var bush := SphereMesh.new()
	bush.radial_segments = 8
	bush.rings = 5
	var vc := StandardMaterial3D.new()
	vc.vertex_color_use_as_albedo = true
	vc.roughness = 0.95
	_multimesh(crown, crowns, crown_cols, vc)
	_multimesh(trunk, trunks, trunk_cols, vc)
	_multimesh(rock, rocks, rock_cols, vc)
	_multimesh(bush, bushes, bush_cols, vc)


func _build_base_decor() -> void:
	for team in 2:
		var b: Vector2 = Cfg.BASE_POS[team]
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = Cfg.FOUNTAIN_RADIUS + 2.2
		tm.outer_radius = Cfg.FOUNTAIN_RADIUS + 2.5
		ring.mesh = tm
		ring.material_override = mats["glow%d" % team]
		ring.position = Vector3(b.x, 0.02, b.y)
		ring.scale = Vector3(1, 0.05, 1)
		add_child(ring)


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


func make_hero(team: int, cls: String, radius: float, is_me: bool) -> Node3D:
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
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = radius + 0.18
	tm.outer_radius = radius + 0.3
	ring.mesh = tm
	ring.material_override = mats["ring_me"] if is_me else mats["glow%d" % team]
	ring.position = Vector3(0, 0.03, 0)
	ring.scale = Vector3(1, 0.1, 1)
	root.add_child(ring)
	return root


func make_levy(team: int) -> Node3D:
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


func make_tower(team: int) -> Node3D:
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
			v = _create_visual(id, kind, team, arr[i + 10], hero_info.get(id, []))
			v["node"].position = Vector3(arr[i + 3], 0, arr[i + 4])
		v["target"] = Vector3(arr[i + 3], 0, arr[i + 4])
		v["facing"] = arr[i + 5]
		v["hp"] = arr[i + 6]
		v["max_hp"] = arr[i + 7]
		var was_alive: bool = v["alive"]
		v["alive"] = arr[i + 8] > 0.5
		v["stun"] = arr[i + 9] > 0.5
		if was_alive and not v["alive"]:
			v["death_t"] = 0.0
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
			visuals[ev[1]]["lunge"] = 1.0
		elif ev[0] == "cast" and visuals.has(ev[1]):
			_spawn_cast_fx(visuals[ev[1]], ev[2])
		elif ev[0] == "lvl" and visuals.has(ev[1]):
			_spawn_ring_fx(visuals[ev[1]]["target"], Color("#facc15"), 1.6, 0.8)
	_update_projectiles(snap["projs"])


func _create_visual(id: int, kind: int, team: int, radius: float, hinfo: Array) -> Dictionary:
	var node: Node3D
	var height := 2.0
	match kind:
		Sim.Kind.HERO:
			var cls: String = hinfo[4] if hinfo.size() > 4 else "melee"
			node = make_hero(team, cls, radius, id == my_hero_id)
			height = 2.5
		Sim.Kind.LEVY:
			node = make_levy(team)
			height = 1.5
		Sim.Kind.TOWER:
			node = make_tower(team)
			height = 5.8
		_:
			node = make_keep(team)
			height = 6.4
	add_child(node)
	var v := {"node": node, "kind": kind, "team": team, "target": Vector3.ZERO, "facing": 0.0,
		"alive": true, "radius": radius, "height": height, "hp": 1.0, "max_hp": 1.0, "stun": false,
		"lunge": 0.0, "death_t": -1.0, "id": id}
	visuals[id] = v
	return v


func _process(delta: float) -> void:
	var k := 1.0 - exp(-14.0 * delta)
	for v in visuals.values():
		var node: Node3D = v["node"]
		var body: Node3D = node.get_node("Body")
		if v["alive"]:
			var to: Vector3 = v["target"]
			var moving: bool = node.position.distance_to(to) > 0.02
			node.position = node.position.lerp(to, k)
			if v["kind"] == Sim.Kind.HERO or v["kind"] == Sim.Kind.LEVY:
				var f: float = v["facing"]
				var yaw := atan2(-cos(f), -sin(f))
				node.rotation.y = lerp_angle(node.rotation.y, yaw, k)
				var t := Time.get_ticks_msec() / 1000.0
				var bob := (absf(sin(t * 9.0 + float(v["id"]))) * 0.08) if moving else 0.0
				v["lunge"] = maxf(0.0, v["lunge"] - delta * 5.0)
				var l: float = sin(v["lunge"] * PI) * 0.35
				body.position = Vector3(0, bob, -l)
				body.rotation.x = -l * 0.6
				body.rotation.z = (sin(t * 30.0) * 0.08) if v["stun"] else 0.0
			elif v["kind"] == Sim.Kind.TOWER:
				var crystal := body.get_node_or_null("Crystal") as Node3D
				if crystal != null:
					crystal.rotation.y += delta * 1.2
					crystal.position.y = 5.1 + sin(Time.get_ticks_msec() / 600.0) * 0.12
		else:
			v["death_t"] = v["death_t"] + delta
			var dt2: float = v["death_t"]
			if v["kind"] == Sim.Kind.TOWER or v["kind"] == Sim.Kind.KEEP:
				body.position.y = -minf(dt2 * 1.5, body.position.y + 6.0)
				body.rotation.z = minf(dt2 * 0.2, 0.25)
			else:
				body.rotation.x = minf(dt2 * 4.0, PI / 2)
				body.position.y = -maxf(0.0, dt2 - 0.6) * 0.8
				if dt2 > 2.5:
					node.visible = false
	_update_fx(delta)


func _update_projectiles(projs: PackedFloat32Array) -> void:
	var n := projs.size() / 4
	while proj_pool.size() < n:
		var mi := MeshInstance3D.new()
		mi.mesh = _sphere(0.12)
		add_child(mi)
		proj_pool.append(mi)
	for i in proj_pool.size():
		var mi: MeshInstance3D = proj_pool[i]
		if i < n:
			var kind := int(projs[i * 4 + 2])
			mi.visible = true
			mi.position = Vector3(projs[i * 4], 1.2 if kind != 1 else 4.2, projs[i * 4 + 1])
			if kind == 2:
				mi.material_override = mats["proj_bolt"]
				mi.scale = Vector3.ONE * 2.2
			elif kind == 1:
				mi.material_override = mats["glow%d" % int(projs[i * 4 + 3])]
				mi.scale = Vector3.ONE * 2.0
			else:
				mi.material_override = mats["proj_arrow"]
				mi.scale = Vector3.ONE
		else:
			mi.visible = false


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
	add_child(mi)
	_fx.append({"node": mi, "t": 0.0, "dur": dur, "size": size, "mat": m})


func _update_fx(delta: float) -> void:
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
