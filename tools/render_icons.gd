extends SceneTree

const Cfg = preload("res://scripts/config.gd")
const Models = preload("res://scripts/models.gd")

const SIZE := 256
const OUT_SIZE := 128
const OUT := "res://ui/icons/"
const PROPS := {"ui/weapons": "horde/brawler-axe.glb",
	"ui/armor": "bastion/warden-shield.glb", "env/gold-mine": "env/gold-mine.glb",
	"env/gold-sack": "env/gold-sack.glb"}
const BUILDINGS := ["keep", "watchtower", "barracks", "supply", "workshop", "tower", "shrine"]

var _vp: SubViewport
var _cam: Camera3D
var _stage: Node3D


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_vp = SubViewport.new()
	_vp.size = Vector2i(SIZE, SIZE)
	_vp.transparent_bg = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_4X
	root.add_child(_vp)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.72, 0.68)
	env.environment.ambient_light_energy = 0.7
	env.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -35, 0)
	sun.light_energy = 1.6
	_vp.add_child(sun)
	_cam = Camera3D.new()
	_cam.fov = 30.0
	_vp.add_child(_cam)
	_render_all.call_deferred()


func _render_all() -> void:
	for faction in Cfg.FACTIONS:
		var units: Dictionary = Cfg.FACTION_UNITS[faction]
		var names: Array = units.values() + Models.HEROES[faction].values() + ["levy"]
		for unit in names:
			var made := Models.rigged_unit("%s/%s" % [faction, unit], 2.0)
			if not made.is_empty():
				await _shoot("%s/%s" % [faction, unit], made[0], true, made[1])
		for b in BUILDINGS:
			var fit := Models.fitted("%s/%s.glb" % [faction, b], 0.0, 4.0)
			if fit != null:
				await _shoot("%s/%s" % [faction, b], fit, false)
	for c in Cfg.CREEPS:
		var made := Models.rigged_unit(Models.CREATURES + c, 2.0)
		if not made.is_empty():
			await _shoot(Models.CREATURES + c, made[0], true, made[1])
	for key in PROPS:
		var fit := Models.fitted(PROPS[key], 2.0)
		if fit != null:
			await _shoot(key, fit, false)
	quit()


func _head(skel: Skeleton3D) -> Vector3:
	for b in skel.get_bone_count():
		if skel.get_bone_name(b).ends_with("Head"):
			return skel.global_transform * skel.get_bone_global_pose(b).origin
	return Vector3(0, 1.6, 0)


func _shoot(key: String, node: Node3D, portrait: bool, rig = null) -> void:
	var wanted := Array(OS.get_cmdline_user_args())
	if not wanted.is_empty() and not wanted.any(func(start: String) -> bool: return key.begins_with(start)):
		node.free()
		return
	if _stage != null:
		_stage.queue_free()
	_stage = Node3D.new()
	_stage.add_child(node)
	_stage.rotation_degrees.y = 180.0 if portrait else 30.0
	_vp.add_child(_stage)
	await process_frame
	if portrait:
		rig.pose_idle()
		rig.player.advance(0.6)
		var head := _head(rig.skeleton)
		var focus := head + Vector3(0, 0.02, 0)
		var dir := Vector3(sin(deg_to_rad(18.0)), 0.12, cos(deg_to_rad(18.0))).normalized()
		_cam.position = focus + dir * 2.7
		_cam.look_at(focus)
	else:
		var box := Models.bounds(node)
		var h := maxf(box.size.y, 0.01)
		var w := maxf(box.size.x, box.size.z)
		var span := maxf(h, w) * 1.1
		var focus := Vector3(0, h * 0.45, 0)
		_cam.position = focus + Vector3(0, span * 0.7, span * 1.9)
		_cam.look_at(focus)
	for i in 4:
		await process_frame
	var img := _vp.get_texture().get_image()
	img.resize(OUT_SIZE, OUT_SIZE, Image.INTERPOLATE_LANCZOS)
	img.save_png(ProjectSettings.globalize_path(OUT + key.replace("/", "_") + ".png"))
	print("icon ", key)
