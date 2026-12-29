extends Node3D

const Cfg = preload("res://scripts/config.gd")
const MapData = preload("res://scripts/map_data.gd")
const Models = preload("res://scripts/models.gd")
const Graphics = preload("res://scripts/graphics.gd")
const PAINTED := preload("res://shaders/painted.gdshader")
const SHADE := preload("res://shaders/shade.gdshader")
const GRASS := preload("res://shaders/grass.gdshader")

# The ground and everything that grows or lies on it.

# Plants are grouped in squares this many tiles wide, so the ones out of view are skipped.
const CHUNK := 13
const GRASS_PER_TILE := 7
const GRASS_REACH := 48.0
const FLOWERS := [Color("#f3e9c8"), Color("#e8c24a"), Color("#c9a0dc"), Color("#e27d6d")]
# Model, sway in the wind, relief of its paint.
const PLANTS := {
	"oak": ["lod/oak.glb", 0.09, 1.0], "pine": ["lod/pine.glb", 0.08, 1.0], "bush": ["lod/bush.glb", 0.03, 1.0],
	"rocks": ["lod/rocks.glb", 0.0, 2.5], "boulder": ["lod/boulder.glb", 0.0, 2.5], "stump": ["lod/stump.glb", 0.0, 1.5],
	"mushrooms": ["lod/mushrooms.glb", 0.0, 1.0],
}
const LEAF_TINTS := {
	"oak": [Color(1.0, 1.0, 1.0), Color(0.86, 0.96, 0.84), Color(1.1, 1.02, 0.78), Color(0.78, 0.92, 0.9), Color(1.22, 0.94, 0.6)],
	"pine": [Color(1.0, 1.0, 1.0), Color(0.82, 0.95, 0.95), Color(1.12, 1.08, 0.82), Color(0.9, 1.05, 0.8)],
	"bush": [Color(1.0, 1.0, 1.0), Color(1.15, 1.05, 0.75), Color(0.85, 0.95, 0.9)],
}
# How far apart trunks stand, by kind.
const SPACING := {"oak": 2.15, "pine": 1.55}
const REVEALED := 24
const CLEARED := 2.6
# How many tiles of forest go on past the edge of the map.
const BORDER := 12
# Where grass starts to creep in from the side of a lane.
const LANE_EDGE := 1.65
const LANDMARKS := [["oak", Vector2(36, 48)], ["ruin", Vector2(30, 68)]]
# Samples a metre of the picture that tells how far each point is from the middle of a lane, and the most it can tell.
const LANE_SAMPLES := 2
const LANE_REACH := 4.0
const HORIZON := preload("res://shaders/horizon.gdshader")

var map: MapData
var terrain_image: Image
var _grass := []
var _near := []
var _far := []
# Every scenery material, by the model's own one. Shared, as the menu shows the map too.
static var _painted_as := {}


func _init(m: MapData) -> void:
	map = m
	_build_terrain()
	_build_plants()
	_build_grass()
	_build_horizon()


func apply_graphics() -> void:
	var level := Graphics.level()
	for tufts in _grass:
		tufts.multimesh.visible_instance_count = int(tufts.multimesh.instance_count * Graphics.GRASS[level])
	for plants in _near:
		plants.visibility_range_end = Graphics.PLANT_REACH[level]
		plants.visible = Graphics.PLANT_REACH[level] > 0.0
	for plants in _far:
		plants.visibility_range_begin = Graphics.PLANT_REACH[level]


# Thins the scenery out in front of these units; each spot is a unit's middle and its size.
func reveal(spots: PackedVector4Array) -> void:
	var count := mini(spots.size(), REVEALED)
	spots.resize(REVEALED)
	for mat: ShaderMaterial in _painted_as.values():
		mat.set_shader_parameter("revealed", spots)
		mat.set_shader_parameter("revealed_count", count)


# Whether trees or rocks stand between a spot on the map and a camera looking north.
func covered(at: Vector3) -> bool:
	for step in range(1, 4):
		if MapData.blocks(map.tile_at(int(at.x), int(at.z) + step)):
			return true
	return false


# Gives a model the scenery shader in place of its own materials.
func paint(model: Node3D) -> void:
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var own := mi.mesh.surface_get_material(i) as BaseMaterial3D
			if own != null and own.albedo_texture != null:
				mi.set_surface_override_material(i, _painted(own))


func _painted(own: BaseMaterial3D, sway := 0.0, relief := 2.0, planted := 0.0, height := 4.0) -> ShaderMaterial:
	if _painted_as.has(own):
		return _painted_as[own]
	var mat := ShaderMaterial.new()
	mat.shader = PAINTED
	mat.set_shader_parameter("paint", own.albedo_texture)
	mat.set_shader_parameter("relief", relief)
	mat.set_shader_parameter("sway", sway)
	mat.set_shader_parameter("height", height)
	mat.set_shader_parameter("planted", planted)
	_painted_as[own] = mat
	return mat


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
	var edge := StandardMaterial3D.new()
	edge.albedo_color = Color("#2b3a24")
	edge.roughness = 1.0
	var under := MeshInstance3D.new()
	var um := PlaneMesh.new()
	um.size = Vector2(map.w * 4, map.h * 4)
	under.mesh = um
	under.material_override = edge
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
	sm.set_shader_parameter("lanes", ImageTexture.create_from_image(_lane_picture()))
	sm.set_shader_parameter("lane_reach", LANE_REACH)
	sm.set_shader_parameter("map_size", Vector2(map.w, map.h))
	return sm


func _lane_picture() -> Image:
	var img := Image.create(map.w * LANE_SAMPLES, map.h * LANE_SAMPLES, false, Image.FORMAT_L8)
	for y in img.get_height():
		for x in img.get_width():
			var off := _lane_distance(Vector2(x + 0.5, y + 0.5) / LANE_SAMPLES)
			img.set_pixel(x, y, Color(off / LANE_REACH, 0, 0))
	return img


func _build_horizon() -> void:
	var ring := CylinderMesh.new()
	ring.top_radius = 190.0
	ring.bottom_radius = 190.0
	ring.height = 62.0
	ring.cap_top = false
	ring.cap_bottom = false
	ring.radial_segments = 64
	var mat := ShaderMaterial.new()
	mat.shader = HORIZON
	var hills := MeshInstance3D.new()
	hills.mesh = ring
	hills.material_override = mat
	hills.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hills.position = Vector3(map.w / 2.0, 24.0, map.h / 2.0)
	add_child(hills)


func _multimesh(mesh: Mesh, transforms: Array, colors: Array, mat: Material, custom := false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = not colors.is_empty() and not custom
	mm.use_custom_data = custom
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
		if mm.use_colors:
			mm.set_instance_color(i, colors[i])
		elif custom:
			mm.set_instance_custom_data(i, colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)
	return mmi


# Chooses what stands where: trunks keep their distance, and the forest floor between them fills up with undergrowth.
func _plant_spots() -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = map.seed_value + 99
	var spots := {}
	for key in PLANTS:
		spots[key] = []
	var trunks := []
	var landmarks := _landmarks(spots)
	for y in range(-BORDER, map.h + BORDER):
		for x in range(-BORDER, map.w + BORDER):
			if Vector2i(x, y) in landmarks:
				continue
			var within := x >= 0 and y >= 0 and x < map.w and y < map.h
			if not within and (x + y) % 2 != 0:
				continue
			var t := map.tile_at(x, y) if within else MapData.T_TREE
			var at := Vector3(x + 0.5 + rng.randf_range(-0.25, 0.25), 0.0, y + 0.5 + rng.randf_range(-0.25, 0.25))
			match t:
				MapData.T_TREE:
					var grove := sin(x * 0.19 + 1.7) + sin(y * 0.23 - 0.6) + sin((x + y) * 0.11)
					var key := "oak" if grove + rng.randf_range(-0.7, 0.7) > 0.25 else "pine"
					var gap := INF
					for trunk: Vector3 in trunks:
						gap = minf(gap, trunk.distance_to(at))
					if gap > SPACING[key]:
						trunks.append(at)
						_plant(spots, key, at, rng, rng.randf_range(0.78, 1.18))
					elif gap > 0.9 and within:
						var roll := rng.randf()
						_plant(spots, "bush" if roll < 0.72 else "stump" if roll < 0.8 else "mushrooms" if roll < 0.9 else "rocks", at, rng,
							rng.randf_range(0.7, 1.15) * (0.55 if roll >= 0.9 else 1.0))
				MapData.T_ROCK:
					_plant(spots, "rocks" if rng.randf() < 0.6 else "boulder", at, rng, rng.randf_range(0.75, 1.25))
				MapData.T_PATH:
					var off := _lane_distance(Vector2(at.x, at.z))
					if off > 1.5 and rng.randf() < 0.32:
						_plant(spots, "boulder" if rng.randf() < 0.7 else "rocks", at, rng, rng.randf_range(0.08, 0.2))
				MapData.T_BUSH when not _in_camp(at):
					_plant(spots, "bush", at, rng, rng.randf_range(1.0, 1.35))
	return spots


static func _lane_distance(at: Vector2) -> float:
	var off := INF
	for lane in Cfg.LANES:
		off = minf(off, MapData.distance_to_line(at, Cfg.LANE_PATHS[lane]))
	return off


# Two ancient oaks and two fallen towers, deep in the woods where nobody walks. Returns the tiles they take up.
func _landmarks(spots: Dictionary) -> Array:
	var taken := []
	for wish in LANDMARKS:
		for far in [false, true]:
			var about: Vector2 = Vector2(map.w, map.h) - wish[1] if far else wish[1]
			var tile := _deepest_wood(about)
			var at := Vector3(tile.x + 0.5, 0, tile.y + 0.5)
			var reach := 2
			if wish[0] == "oak":
				spots["oak"].append([Transform3D(Basis(Vector3.UP, 2.0).scaled(Vector3.ONE * 2.1), at), Color(1.05, 1.0, 0.82)])
			else:
				_ruin(at)
				reach = 1
			for dy in range(-reach, reach + 1):
				for dx in range(-reach, reach + 1):
					if MapData.blocks(map.tile_at(tile.x + dx, tile.y + dy)):
						taken.append(tile + Vector2i(dx, dy))
	return taken


# The blocked tile near a spot with the most blocked ones round it.
func _deepest_wood(about: Vector2) -> Vector2i:
	var best := Vector2i(about)
	var most := -1
	for y in range(int(about.y) - 7, int(about.y) + 8):
		for x in range(int(about.x) - 7, int(about.x) + 8):
			if not MapData.blocks(map.tile_at(x, y)):
				continue
			var round := 0
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					round += int(MapData.blocks(map.tile_at(x + dx, y + dy)))
			if round > most:
				most = round
				best = Vector2i(x, y)
	return best


# An old watchtower sunk to one side, with its stones about it.
func _ruin(at: Vector3) -> void:
	var tower := Models.fitted("bastion/watchtower.glb", 5.0)
	if tower == null:
		return
	paint(tower)
	tower.position = at - Vector3(0, 1.3, 0)
	tower.rotation = Vector3(0.2, 0.7, 0.24)
	add_child(tower)
	for i in 5:
		var way := Vector3.RIGHT.rotated(Vector3.UP, i * 1.3)
		place(self, "rocks" if i % 2 else "boulder", Transform3D(Basis(Vector3.UP, i).scaled(Vector3.ONE * (0.45 + 0.1 * (i % 3))), at + way * 1.6))


# Nothing grows where a camp's creatures stand.
func _in_camp(at: Vector3) -> bool:
	return Cfg.CREEP_CAMPS.any(func(camp: Array) -> bool: return Vector2(at.x, at.z).distance_to(camp[0]) < CLEARED)


func _plant(spots: Dictionary, key: String, at: Vector3, rng: RandomNumberGenerator, size: float) -> void:
	var tall := size * rng.randf_range(0.9, 1.16)
	var lean := Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)) * (0.07 if SPACING.has(key) else 0.0)
	var basis := Basis(Quaternion(Vector3.UP, (Vector3.UP + lean).normalized())) * Basis(Vector3.UP, rng.randf() * TAU)
	var tints: Array = LEAF_TINTS.get(key, [Color.WHITE])
	var tint: Color = tints[mini(int(pow(rng.randf(), 1.6) * tints.size()), tints.size() - 1)]
	spots[key].append([Transform3D(basis.scaled_local(Vector3(size, tall, size)), at), tint * rng.randf_range(0.9, 1.08)])


# The near, far and shadow meshes of a plant, or nothing when its model has not been fetched.
func _meshes(key: String) -> Dictionary:
	var out := {}
	var model := Models.instance(PLANTS[key][0])
	if model != null:
		for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
			out[String(mi.name)] = mi.mesh
		model.free()
	return out


func _plant_material(key: String, mesh: Mesh) -> ShaderMaterial:
	return _painted(mesh.surface_get_material(0), PLANTS[key][1], PLANTS[key][2], 1.0, mesh.get_aabb().end.y)


# Stands a single plant or rock somewhere under `parent`.
func place(parent: Node3D, key: String, where: Transform3D) -> void:
	var meshes := _meshes(key)
	if meshes.is_empty():
		return
	for kind in ["near", "shadow"]:
		var mi := MeshInstance3D.new()
		mi.mesh = meshes[kind]
		mi.transform = where
		if kind == "near":
			mi.material_override = _plant_material(key, meshes[kind])
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		parent.add_child(mi)


func _build_plants() -> void:
	var spots := _plant_spots()
	for key in PLANTS:
		var meshes := _meshes(key)
		if meshes.is_empty():
			_primitive_plants(key, spots[key])
			continue
		var height: float = meshes["near"].get_aabb().end.y
		var mat := _plant_material(key, meshes["near"])
		var shade := ShaderMaterial.new()
		shade.shader = SHADE
		shade.set_shader_parameter("sway", PLANTS[key][1])
		shade.set_shader_parameter("height", height)
		var chunks := {}
		for spot in spots[key]:
			var at: Vector3 = spot[0].origin
			chunks.get_or_add(Vector2i(int(at.x) / CHUNK, int(at.z) / CHUNK), []).append(spot)
		for chunk: Array in chunks.values():
			var where := chunk.map(func(s: Array) -> Transform3D: return s[0])
			var tints := chunk.map(func(s: Array) -> Color: return s[1])
			for kind in ["near", "far", "shadow"]:
				var mmi := _multimesh(meshes[kind], where, tints, shade if kind == "shadow" else mat, true)
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if kind == "shadow" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				if kind != "shadow":
					(_near if kind == "near" else _far).append(mmi)


# Stand-ins for when the models have not been fetched.
func _primitive_plants(key: String, spots: Array) -> void:
	var tree := SPACING.has(key)
	var mesh: PrimitiveMesh = CylinderMesh.new() if tree else SphereMesh.new()
	if tree:
		mesh.top_radius = 0.0
		mesh.bottom_radius = 0.9
		mesh.height = 3.4
	else:
		mesh.height = 0.8
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#6f726b") if key in ["rocks", "boulder"] else Color("#3d6b2e")
	_multimesh(mesh, spots.map(func(s: Array) -> Transform3D: return s[0].translated(Vector3(0, mesh.height / 2.0, 0))), [], mat)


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
					var ground := map.tile_at(x, y)
					if not ground in [MapData.T_GRASS, MapData.T_PATH]:
						continue
					for i in GRASS_PER_TILE:
						var at := Vector3(x + rng.randf(), 0, y + rng.randf())
						if ground == MapData.T_PATH and _lane_distance(Vector2(at.x, at.z)) < LANE_EDGE + rng.randf() * 0.5:
							continue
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
