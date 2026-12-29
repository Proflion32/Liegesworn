extends Node3D

const Models = preload("res://scripts/models.gd")

# Everything that flashes, flies or drifts: bursts of sparks and dust, shockwaves, weapon trails, lights
# and the motes in the air.

const SHOCKWAVE := preload("res://shaders/shockwave.gdshader")
const FLAME := preload("res://shaders/flame.gdshader")
const EMBER := [Color("#fff0a8"), Color("#ff8f24"), Color("#b52a08")]
const LANTERN := [Color("#f0fff8"), Color("#5fe8d2"), Color("#157a78")]
const TRAIL := preload("res://shaders/trail.gdshader")
const SPARKS := 48
const LIGHTS := 8
# How long a swing leaves a trail, and how long one point of it lasts.
const SWING := 0.34
const TRAIL_LIFE := 0.17
const TRAIL_STEPS := 6
# Where the ribbon starts, as a share of the way from grip to tip.
const TRAIL_ROOT := 0.4
const TRAILING := ["sword", "dagger", "axe", "hammer", "maul", "club", "scythe", "spear", "pike", "lance", "pickaxe"]
const TRAIL_TINT := {"bastion": Color("#cfe3ff"), "horde": Color("#ffc48a"), "covenant": Color("#cdb0ff")}
const FLASH_TIME := 0.09

var _soft: Texture2D
var _dust_mat: StandardMaterial3D
var _spark_mat: StandardMaterial3D
var _shock_mat: ShaderMaterial
var _trail_mat: ShaderMaterial
var _flash_mat: StandardMaterial3D
var _glow_mat: StandardMaterial3D
var _star_mat: StandardMaterial3D
var _shard_mat: StandardMaterial3D
var _flame_mat: ShaderMaterial
var _waves := []
var _trails := []
var _flashes := []
var _glints := []
var _lights := []
var _fires := []
var _glint_i := 0
var _light_i := 0
var _motes: CPUParticles3D


func _init() -> void:
	_soft = _soft_texture()
	_dust_mat = _particle_material(BaseMaterial3D.BLEND_MODE_MIX)
	_spark_mat = _particle_material(BaseMaterial3D.BLEND_MODE_MIX)
	_spark_mat.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED
	_spark_mat.albedo_texture = null
	_shock_mat = ShaderMaterial.new()
	_shock_mat.shader = SHOCKWAVE
	_trail_mat = ShaderMaterial.new()
	_trail_mat.shader = TRAIL
	_glow_mat = _particle_material(BaseMaterial3D.BLEND_MODE_ADD)
	_star_mat = _particle_material(BaseMaterial3D.BLEND_MODE_MIX)
	_star_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_star_mat.albedo_texture = _star_texture()
	_shard_mat = StandardMaterial3D.new()
	_shard_mat.vertex_color_use_as_albedo = true
	_shard_mat.roughness = 1.0
	_flame_mat = ShaderMaterial.new()
	_flame_mat.shader = FLAME
	_flash_mat = StandardMaterial3D.new()
	_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_flash_mat.albedo_color = Color(1.0, 0.85, 0.7, 0.4)
	for i in LIGHTS:
		var light := OmniLight3D.new()
		light.visible = false
		light.shadow_enabled = false
		add_child(light)
		_lights.append({"node": light, "t": 1.0, "life": 1.0, "energy": 0.0})
	_build_motes()


func _soft_texture() -> Texture2D:
	var g := Gradient.new()
	g.set_color(0, Color.WHITE)
	g.set_color(1, Color(1, 1, 1, 0))
	g.add_point(0.45, Color(1, 1, 1, 0.55))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(0.5, 0.0)
	t.width = 64
	t.height = 64
	return t


func _particle_material(blend: BaseMaterial3D.BlendMode) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = blend
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _soft
	return m


func _quad(size: Vector2) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = size
	return q


func _curve(points: Array) -> Curve:
	var c := Curve.new()
	for p in points:
		c.add_point(p)
	return c


func _ramp(from: Color, to: Color) -> Gradient:
	var g := Gradient.new()
	g.set_color(0, from)
	g.set_color(1, to)
	return g


func _particles(amount: int, life: float, mesh: Mesh, mat: Material) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.mesh = mesh
	p.material_override = mat
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


func _fire_once(p: CPUParticles3D, at: Vector3) -> void:
	p.one_shot = true
	p.explosiveness = 0.95
	p.position = at
	add_child(p)
	p.emitting = true
	p.finished.connect(p.queue_free)


# Soft puffs that swell and thin out; `flat` keeps them hugging the ground.
func dust(at: Vector3, color: Color, amount: int, speed: float, size: float, life: float, flat := false) -> void:
	var p := _particles(amount, life, _quad(Vector2.ONE * size * 2.6), _dust_mat)
	p.direction = Vector3.UP
	p.spread = 180.0
	p.flatness = 0.85 if flat else 0.2
	p.initial_velocity_min = speed * 0.35
	p.initial_velocity_max = speed
	p.gravity = Vector3(0, 0.5, 0)
	p.damping_min = speed * 0.9
	p.damping_max = speed * 1.6
	p.angle_max = 360.0
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.3
	p.scale_amount_curve = _curve([Vector2(0, 0.35), Vector2(0.3, 0.8), Vector2(1, 1)])
	p.color_ramp = _ramp(Color(color, 0.8), Color(color, 0.0))
	_fire_once(p, at)


# Bright streaks that fly out and drop.
func sparks(at: Vector3, color: Color, amount: int, speed: float, life := 0.35) -> void:
	var streak := BoxMesh.new()
	streak.size = Vector3(0.028, 0.3, 0.028)
	var p := _particles(amount, life, streak, _spark_mat)
	p.direction = Vector3.UP
	p.spread = 95.0
	p.initial_velocity_min = speed * 0.5
	p.initial_velocity_max = speed
	p.gravity = Vector3(0, -11.0, 0)
	p.particle_flag_align_y = true
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.1
	p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(1, 0.2)])
	p.color_ramp = _ramp(Color(color * 1.5, 1.0), Color(color, 0.0))
	_fire_once(p, at)


# Slow glowing flecks that rise, for healing and magic.
func motes(at: Vector3, color: Color, amount: int, spread: float, life := 1.0) -> void:
	var p := _particles(amount, life, _quad(Vector2.ONE * 0.16), _glow_mat)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = spread
	p.direction = Vector3.UP
	p.spread = 25.0
	p.initial_velocity_min = 0.6
	p.initial_velocity_max = 1.8
	p.gravity = Vector3.ZERO
	p.scale_amount_min = 0.5
	p.scale_amount_curve = _curve([Vector2(0, 0.2), Vector2(0.25, 1), Vector2(1, 0)])
	p.color_ramp = _ramp(Color(color * 1.5, 1.0), Color(color, 0.0))
	_fire_once(p, at)


# A ring running outwards over the ground, with glowing cracks for heavy blows.
func shockwave(at: Vector3, color: Color, size: float, life: float, cracks := 0.0) -> void:
	var quad := _quad(Vector2.ONE * size)
	quad.orientation = PlaneMesh.FACE_Y
	var mi := MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = _shock_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at + Vector3(0, 0.07, 0)
	mi.rotation.y = randf() * TAU
	mi.set_instance_shader_parameter("tint", color)
	mi.set_instance_shader_parameter("cracks", cracks)
	add_child(mi)
	_waves.append({"node": mi, "t": 0.0, "life": life})


# Glowing flecks to hang about a place for good.
func haze(color: Color, reach: float) -> CPUParticles3D:
	var p := _particles(14, 4.0, _quad(Vector2.ONE * 0.1), _glow_mat)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(reach, 0.7, reach)
	p.direction = Vector3.UP
	p.spread = 60.0
	p.initial_velocity_min = 0.1
	p.initial_velocity_max = 0.35
	p.gravity = Vector3.ZERO
	p.scale_amount_curve = _curve([Vector2(0, 0), Vector2(0.3, 1), Vector2(0.7, 1), Vector2(1, 0)])
	p.color = Color(color * 1.4, 0.9)
	return p


# Sparks for a spell to leave behind it in flight.
func wake(tint: Color) -> CPUParticles3D:
	var p := _particles(16, 0.35, _quad(Vector2.ONE * 0.2), _glow_mat)
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.08
	p.spread = 180.0
	p.initial_velocity_max = 0.6
	p.gravity = Vector3.ZERO
	p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(1, 0)])
	p.color_ramp = _ramp(Color(tint * 1.6, 1.0), Color(tint, 0.0))
	return p


func light(at: Vector3, color: Color, energy: float, reach: float, life: float) -> void:
	var l: Dictionary = _lights[_light_i]
	_light_i = (_light_i + 1) % LIGHTS
	l["t"] = 0.0
	l["life"] = life
	l["energy"] = energy
	l["node"].position = at
	l["node"].light_color = color
	l["node"].omni_range = reach
	l["node"].visible = true


# A lasting fire to put somewhere: painted flames, embers and a light that flickers. `colors` are its heart, body and tips.
func fire(size: float, colors := EMBER) -> Node3D:
	var hearth := Node3D.new()
	for i in 3:
		var card := MeshInstance3D.new()
		card.mesh = _quad(Vector2(0.95, 1.5) * size * [1.0, 0.72, 0.62][i])
		card.material_override = _flame_mat
		card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		card.position = Vector3([0.0, -0.2, 0.22][i], [0.55, 0.36, 0.3][i], [0.0, 0.08, 0.12][i]) * size
		card.set_instance_shader_parameter("heart", colors[0])
		card.set_instance_shader_parameter("body", colors[1])
		card.set_instance_shader_parameter("tip", colors[2])
		card.set_instance_shader_parameter("seed", randf() * 40.0)
		card.set_instance_shader_parameter("pace", 1.0 + 0.2 * i)
		hearth.add_child(card)
	var embers := _particles(6, 1.6, _quad(Vector2.ONE * 0.05), _glow_mat)
	embers.direction = Vector3.UP
	embers.spread = 25.0
	embers.initial_velocity_min = 0.8
	embers.initial_velocity_max = 1.8
	embers.gravity = Vector3(0.4, 0.3, 0.2)
	embers.color_ramp = _ramp(Color(colors[1] * 1.6, 1.0), Color(colors[2], 0.0))
	hearth.add_child(embers)
	var glow := OmniLight3D.new()
	glow.light_color = colors[1].lerp(Color.WHITE, 0.25)
	glow.omni_range = 6.0 * size
	glow.position.y = 0.7
	hearth.add_child(glow)
	_fires.append(glow)
	return hearth


# Chips of stone or root thrown up from the ground.
func shards(at: Vector3, color: Color, amount: int, speed: float) -> void:
	var chip := PrismMesh.new()
	chip.size = Vector3(0.14, 0.22, 0.12)
	var p := _particles(amount, 0.8, chip, _shard_mat)
	p.direction = Vector3.UP
	p.spread = 55.0
	p.initial_velocity_min = speed * 0.5
	p.initial_velocity_max = speed
	p.gravity = Vector3(0, -14.0, 0)
	p.angular_velocity_min = -500.0
	p.angular_velocity_max = 500.0
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.5
	p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(0.7, 1), Vector2(1, 0)])
	p.color = color
	_fire_once(p, at + Vector3(0, 0.1, 0))


# Flecks that keep rising from a patch of ground.
func rising(color: Color, reach: float) -> CPUParticles3D:
	var p := _particles(18, 1.4, _quad(Vector2.ONE * 0.14), _glow_mat)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(reach, 0.1, reach)
	p.direction = Vector3.UP
	p.spread = 12.0
	p.initial_velocity_min = 0.5
	p.initial_velocity_max = 1.3
	p.gravity = Vector3.ZERO
	p.scale_amount_curve = _curve([Vector2(0, 0.2), Vector2(0.3, 1), Vector2(1, 0)])
	p.color_ramp = _ramp(Color(color * 1.4, 1.0), Color(color, 0.0))
	return p


# Little stars that circle a stunned head.
func stars(radius: float) -> Node3D:
	var ring := Node3D.new()
	for i in 4:
		var star := MeshInstance3D.new()
		star.mesh = _quad(Vector2.ONE * 0.3)
		star.material_override = _star_mat
		star.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		star.position = Vector3.RIGHT.rotated(Vector3.UP, i * TAU / 4.0) * radius
		ring.add_child(star)
	var turn := ring.create_tween().set_loops()
	turn.tween_property(ring, "rotation:y", TAU, 1.1).from(0.0)
	return ring


static func _star_texture() -> Texture2D:
	var side := 48
	var img := Image.create(side, side, true, Image.FORMAT_RGBA8)
	for y in side:
		for x in side:
			var p := (Vector2(x, y) + Vector2.ONE * 0.5) / side * 2.0 - Vector2.ONE
			var a := absf(fposmod(p.angle() + PI / 2.0 + TAU / 10.0, TAU / 5.0) - TAU / 10.0)
			var edge := lerpf(0.9, 0.4, a / (TAU / 10.0))
			var solid := clampf((edge - p.length()) * side * 0.4, 0.0, 1.0)
			var rim := clampf((edge - 0.16 - p.length()) * side * 0.4, 0.0, 1.0)
			img.set_pixel(x, y, Color(0.45, 0.25, 0.05).lerp(Color(1.0, 0.86, 0.36), rim) * Color(1, 1, 1, 0) + Color(0, 0, 0, solid))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# The glint of a blow.
func hit(at: Vector3, tint: Color) -> void:
	if _glints.is_empty():
		_build_glints()
	var glint: Dictionary = _glints[_glint_i]
	_glint_i = (_glint_i + 1) % SPARKS
	glint["t"] = 0.0
	glint["node"].position = at + Vector3(randf_range(-0.2, 0.2), randf_range(-0.2, 0.2), randf_range(-0.2, 0.2))
	glint["node"].visible = true
	glint["mat"].albedo_color = tint


func _build_glints() -> void:
	for i in SPARKS:
		var mi := MeshInstance3D.new()
		mi.mesh = _quad(Vector2(0.7, 0.7))
		var m: StandardMaterial3D = _particle_material(BaseMaterial3D.BLEND_MODE_ADD)
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		_glints.append({"node": mi, "mat": m, "t": 1.0})


# Lights a unit up for a moment as it is struck.
func flash(rig: RefCounted) -> void:
	if rig.body.material_overlay == null:
		rig.body.material_overlay = _flash_mat
		_flashes.append([rig.body, FLASH_TIME])


# Leaves a ribbon behind the unit's weapon while it swings.
func swing(rig: RefCounted) -> void:
	if rig.weapon == "" or not Models.kind_of(rig.weapon) in TRAILING:
		return
	var model: Node3D = rig.skeleton.get_node("RightHeld/Model")
	var mi := MeshInstance3D.new()
	mi.mesh = ImmediateMesh.new()
	mi.material_override = _trail_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_instance_shader_parameter("tint", TRAIL_TINT.get(rig.faction, Color.WHITE))
	add_child(mi)
	var tip := Models.bounds(model).end.y
	_trails.append({"node": mi, "model": model, "tip": tip, "t": 0.0, "points": []})


func _build_motes() -> void:
	_motes = _particles(36, 7.0, _quad(Vector2.ONE * 0.05), _glow_mat)
	_motes.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_motes.emission_box_extents = Vector3(16, 2.2, 12)
	_motes.direction = Vector3(0.8, 0.1, 0.5)
	_motes.spread = 40.0
	_motes.initial_velocity_min = 0.2
	_motes.initial_velocity_max = 0.7
	_motes.gravity = Vector3.ZERO
	_motes.scale_amount_curve = _curve([Vector2(0, 0), Vector2(0.2, 1), Vector2(0.8, 1), Vector2(1, 0)])
	_motes.color = Color(1.0, 0.92, 0.65, 0.5)
	add_child(_motes)


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		var look := -cam.global_basis.z
		if look.y < -0.1:
			_motes.position = cam.global_position + look * (cam.global_position.y / -look.y) + Vector3(0, 2.0, 0)
	_update_trails(delta)
	_waves = _waves.filter(func(w: Dictionary) -> bool:
		w["t"] += delta / float(w["life"])
		if w["t"] >= 1.0:
			w["node"].queue_free()
			return false
		w["node"].set_instance_shader_parameter("age", w["t"])
		return true)
	_flashes = _flashes.filter(func(f: Array) -> bool:
		f[1] -= delta
		if not is_instance_valid(f[0]):
			return false
		if f[1] <= 0.0:
			f[0].material_overlay = null
		return f[1] > 0.0)
	for l in _lights:
		if l["t"] < 1.0:
			l["t"] = minf(1.0, l["t"] + delta / float(l["life"]))
			l["node"].light_energy = float(l["energy"]) * pow(1.0 - float(l["t"]), 2.0)
			l["node"].visible = l["t"] < 1.0
	var now := Time.get_ticks_msec() / 1000.0
	_fires = _fires.filter(func(glow) -> bool: return is_instance_valid(glow))
	for i in _fires.size():
		_fires[i].light_energy = 2.2 + sin(now * 11.0 + i * 2.0) * 0.25 + sin(now * 23.0 + i) * 0.2
	for g in _glints:
		if g["t"] < 1.0:
			g["t"] = minf(1.0, g["t"] + delta / 0.16)
			g["node"].scale = Vector3.ONE * (0.5 + float(g["t"]))
			g["mat"].albedo_color.a = 1.0 - float(g["t"])
			g["node"].visible = g["t"] < 1.0


func _update_trails(delta: float) -> void:
	_trails = _trails.filter(func(trail: Dictionary) -> bool:
		trail["t"] += delta
		var points: Array = trail["points"]
		if not is_instance_valid(trail["model"]) or float(trail["t"]) > SWING + TRAIL_LIFE:
			trail["node"].queue_free()
			return false
		if trail["t"] < SWING:
			var at: Transform3D = trail["model"].global_transform
			var tip: float = trail["tip"]
			points.append([at * Vector3(0, tip * TRAIL_ROOT, 0), at * Vector3(0, tip, 0), trail["t"]])
		while not points.is_empty() and float(trail["t"]) - float(points[0][2]) > TRAIL_LIFE:
			points.pop_front()
		_draw_ribbon(trail["node"].mesh, points)
		return true)


# Fills in between the few samples a fast swing gives with a smooth curve.
func _draw_ribbon(mesh: ImmediateMesh, points: Array) -> void:
	mesh.clear_surfaces()
	if points.size() < 3:
		return
	var last := points.size() - 1
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in last:
		for step in TRAIL_STEPS + int(i == last - 1):
			var t := float(step) / TRAIL_STEPS
			var u := (i + t) / last
			for end in 2:
				mesh.surface_set_uv(Vector2(u, end))
				mesh.surface_add_vertex((points[i][end] as Vector3).cubic_interpolate(points[i + 1][end],
					points[maxi(i - 1, 0)][end], points[mini(i + 2, last)][end], t))
	mesh.surface_end()
