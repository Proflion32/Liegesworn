extends SceneTree

# Renders animation states on a grid of units to numbered frames, for review:
#   godot --path . -s tools/render_anim.gd -- --out=/tmp/anim [--units=a/b,c/d] [--attacks] [--moves=clip,clip]
# --attacks plays three attacks in a row, the last one at melee range. --moves swaps in other attack clips.

const Models = preload("res://scripts/models.gd")

const FPS := 30.0
const CELL := 2.6
const FULL := [["idle", 0.8], ["ready", 0.5], ["attack", 1.0], ["attack", 1.0], ["ready", 0.4],
	["walk", 1.8], ["idle", 0.6], ["dead", 2.0]]
const ATTACKS := [["idle", 0.3], ["ready", 0.4], ["attack", 1.0], ["attack", 1.0], ["close attack", 1.0], ["ready", 0.5]]

var units := ["bastion/pikeman", "horde/brawler", "covenant/owlarcher", "covenant/mothmage", "horde/hurler",
	"horde/ravager", "bastion/lancer", "covenant/shadowblade", "monsters/pond-toad"]
var cols := 3
var moves := []
const WALK_SPEED := 2.6

var _rigs := []


func _init() -> void:
	var out := "/tmp/anim"
	var timeline := FULL
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--units="):
			units = Array(arg.trim_prefix("--units=").split(","))
		elif arg == "--attacks":
			timeline = ATTACKS
		elif arg.begins_with("--moves="):
			moves = Array(arg.trim_prefix("--moves=").split(","))
	cols = ceili(sqrt(units.size()))
	DirAccess.make_dir_recursive_absolute(out)
	var vp := _stage()
	await process_frame
	var caption := Label.new()
	caption.position = Vector2(16, 10)
	caption.add_theme_font_size_override("font_size", 26)
	vp.add_child(caption)
	var frame := 0
	var t := 0.0
	var dt := 1.0 / FPS
	for seg in timeline:
		var steps := int(round(seg[1] * FPS))
		if String(seg[0]).ends_with("attack"):
			for u in _rigs:
				u["rig"].combo += 1
				u["rig"].close = seg[0] == "close attack"
		for i in steps:
			caption.text = String(seg[0])
			_pose(String(seg[0]), dt)
			await RenderingServer.frame_post_draw
			vp.get_texture().get_image().save_png("%s/%04d.png" % [out, frame])
			frame += 1
			t += dt
	quit()


func _stage() -> SubViewport:
	var vp := SubViewport.new()
	vp.size = Vector2i(1440, 1440)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.own_world_3d = true
	root.add_child(vp)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color("#2a2d33")
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.75, 0.8)
	vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	vp.add_child(sun)
	var rows := ceili(units.size() / float(cols))
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = rows * CELL + 0.4
	cam.position = Vector3((cols - 1) * CELL * 0.5, 0.75 - (rows - 1) * CELL * 0.5, 8)
	vp.add_child(cam)
	for i in units.size():
		var made := Models.rigged_unit(units[i], 1.5)
		made[1].player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		if not moves.is_empty():
			made[1].moves = moves.duplicate()
		var holder := Node3D.new()
		holder.position = Vector3((i % cols) * CELL, -(i / cols) * CELL, 0)
		var turn := Node3D.new()
		turn.rotation_degrees.y = -115.0
		holder.add_child(turn)
		turn.add_child(made[0])
		var label := Label3D.new()
		label.text = "%s\n%s" % [units[i].get_file(), " / ".join(made[1].moves)]
		label.font_size = 34
		label.position = Vector3(0, -0.25, 0.5)
		holder.add_child(label)
		vp.add_child(holder)
		_rigs.append({"rig": made[1], "phase": 0.0})
	return vp


func _pose(state: String, dt: float) -> void:
	for u in _rigs:
		var rig = u["rig"]
		match state:
			"idle":
				rig.pose_idle()
			"ready":
				rig.pose_ready()
			"attack", "close attack":
				rig.pose_attack()
			"walk":
				u["phase"] += WALK_SPEED * dt / (1.5 * 0.32)
				rig.pose_walk(u["phase"])
			"dead":
				rig.pose_dead()
		rig.player.advance(dt)
