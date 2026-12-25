extends RefCounted

const Cfg = preload("res://scripts/config.gd")
const Grip = preload("res://scripts/grip.gd")

# Plays the Quaternius Universal Animation Library clips on rigged units. Every rig is imported with a
# bone map onto Godot's humanoid profile, so one set of clips drives all of them.

const LIBRARIES := ["res://anim/ual1.glb", "res://anim/ual2.glb"]
# Clips made by the motion factory; each GLB is a set of named animations on the SOMA skeleton.
const MOTION_DIR := "res://anim/motion/"
const BONE_MAP := "res://anim/mixamo_map.tres"
const FADE := 0.15
const ATTACK_FADE := 0.08
# Attacks per weapon; a list alternates as a combo.
const WEAPON_MOVES := {"sword": ["Sword_Regular_A", "Sword_Regular_B"], "dagger": ["Punch_Cross", "Melee_Hook"],
	"axe": ["TreeChopping"], "pickaxe": ["TreeChopping"], "club": ["Sword_Attack"], "mallet": ["Sword_Attack"],
	"drumstick": ["Sword_Attack"], "hammer": ["Sword_Regular_C"], "maul": ["Sword_Regular_C"],
	"scythe": ["Sword_Regular_B"], "spear": ["Punch_Cross"], "pike": ["Punch_Cross"], "lance": ["Punch_Cross"],
	"sling": ["OverhandThrow"], "javelin": ["OverhandThrow"],
	"bomb": ["OverhandThrow"], "boulder": ["OverhandThrow"], "staff": ["Spell_Simple_Shoot"],
	"lantern": ["Spell_Simple_Shoot"]}
const STANCES := {"staff": "Spell_Simple_Idle",
	"lantern": "Spell_Simple_Idle", "sword": "Sword_Idle", "axe": "Sword_Idle", "hammer": "Sword_Idle",
	"maul": "Sword_Idle", "club": "Sword_Idle", "scythe": "Sword_Idle"}
# The spell clips cast with the left hand, so casters keep their staff or lantern in the right and swing it up close.
const CASTERS := ["staff", "lantern"]
# Seconds into each attack clip at which the blow lands, measured as the striking hand's fastest frame.
const IMPACT := {"Sword_Regular_A": 0.25, "Sword_Regular_B": 0.27, "Sword_Regular_C": 0.65, "Sword_Attack": 0.4,
	"Sword_Dash": 0.33, "Punch_Jab": 0.15, "Punch_Cross": 0.18, "TreeChopping": 0.13, "Shield_OneShot": 0.08,
	"Shield_Dash": 0.07, "Melee_Hook": 0.27, "OverhandThrow": 0.28, "Spell_Simple_Shoot": 0.08,
	"Zombie_Scratch": 0.58, "rifle/Shoot": 0.06}
const RECOVERY := {"Sword_Regular_A": "Sword_Regular_A_Rec", "Sword_Regular_B": "Sword_Regular_B_Rec",
	"Melee_Hook": "Melee_Hook_Rec"}
const LOOPS := ["Idle", "Walk", "Zombie_Idle", "Zombie_Walk_Fwd", "Sword_Idle", "Idle_Shield", "Spell_Simple_Idle"]
const HEAVY_SPEED := 0.85
# A held handle runs along the hand bone's +Z, out past the thumb; a thrusting shaft runs along its +Y, out past
# the fingers, so a punch drives the point forward.
const GRIP_AXES := Basis(Vector3.RIGHT, PI / 2)
const THRUST_AXES := Basis()

# A shouldered crossbow, after KayKit's Shoot(2h): the chest turns side-on, the head turns back to the target and
# both arms reach the stock. Built per rig from its own arm lengths, on the legs of the pistol idle.
const AIM_BASE := "Pistol_Idle"
# How far each bone faces from the target, in degrees, the head looking straight at it.
const AIM_TWIST := {"Spine": -20.0, "Chest": -38.0, "UpperChest": -57.0, "Neck": -28.0, "Head": 0.0}
const AIM_BONES := ["Spine", "Chest", "UpperChest", "Neck", "Head", "LeftUpperArm", "LeftLowerArm", "LeftHand",
	"RightUpperArm", "RightLowerArm", "RightHand"]
const AIM_LOWERED := 25.0
const SHOT := [[0.0, 0.0, 0.0], [0.06, 0.0, 0.0], [0.12, -6.0, 1.0], [0.4, 0.0, 0.15], [0.77, 0.0, 0.0]]

static var _library: AnimationLibrary
static var _rifles := {}

var fit: Node3D
var skeleton: Skeleton3D
var player: AnimationPlayer
var moves: Array = ["Punch_Jab", "Punch_Cross"]
var stance := "Idle"
var idle := "Idle"
var walk := "Walk"
var combo := 0
var close := false
var swing := ""
var grip: Grip
var attack_time := 0.5
var _swung := -1


# `fit_node` wraps the imported model scene, which the player is added to.
func _init(fit_node: Node3D) -> void:
	fit = fit_node
	var found := fit.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return
	skeleton = found[0]
	player = AnimationPlayer.new()
	fit.get_child(0).add_child(player)
	player.root_node = NodePath("..")
	player.add_animation_library("", library())
	_apply_frame(library().get_animation(idle), 0.0)


# Every clip once, trimmed to the bones our rigs have and without finger tracks, since a fist that suits the
# clips' human hands tears our models' paws, plus a second name for each attack so a repeated attack can crossfade
# into itself.
static func library() -> AnimationLibrary:
	if _library != null:
		return _library
	_library = AnimationLibrary.new()
	var bone_map: BoneMap = load(BONE_MAP)
	var mapped := {}
	for i in bone_map.profile.bone_size:
		var name := bone_map.profile.get_bone_name(i)
		if bone_map.get_skeleton_bone_name(name) != &"" and bone_map.profile.get_group(i) != &"LeftHand" \
				and bone_map.profile.get_group(i) != &"RightHand":
			mapped[String(name)] = true
	var paths := LIBRARIES.duplicate()
	if DirAccess.dir_exists_absolute(MOTION_DIR):
		for file in ResourceLoader.list_directory(MOTION_DIR):
			if file.ends_with(".glb"):
				paths.append(MOTION_DIR + file)
	for path in paths:
		var scene: Node = (load(path) as PackedScene).instantiate()
		var source: AnimationPlayer = scene.find_children("*", "AnimationPlayer", true, false)[0]
		for clip in source.get_animation_list():
			var anim: Animation = source.get_animation(clip).duplicate()
			for i in range(anim.get_track_count() - 1, -1, -1):
				var bone := String(anim.track_get_path(i).get_subname(0))
				var kind := anim.track_get_type(i)
				var keep := kind == Animation.TYPE_ROTATION_3D or (kind == Animation.TYPE_POSITION_3D and bone == "Hips")
				if not keep or not mapped.has(bone):
					anim.remove_track(i)
			if clip in LOOPS:
				anim.loop_mode = Animation.LOOP_LINEAR
			elif not path.begins_with(MOTION_DIR):
				anim.loop_mode = Animation.LOOP_NONE
			_library.add_animation(clip, anim)
			if IMPACT.has(clip) or path.begins_with(MOTION_DIR):
				_library.add_animation(clip + "~", anim)
		scene.free()
	return _library


func set_speed(heavy: bool) -> void:
	player.speed_scale = HEAVY_SPEED if heavy else 1.0


# Takes its attacks and stance from the weapon in the main hand or a caster's focus; a shield adds a bash.
func arm(kind: String, main_hand: bool) -> void:
	if kind == "shield":
		moves.append("Shield_OneShot")
		if stance == "Idle":
			stance = "Idle_Shield"
		return
	if not main_hand:
		return
	if kind == "crossbow":
		player.add_animation_library("rifle", _rifle())
		moves = ["rifle/Shoot"]
		stance = "rifle/Idle"
		return
	var bash := moves.has("Shield_OneShot")
	moves = WEAPON_MOVES.get(kind, moves).duplicate()
	if bash:
		moves.append("Shield_OneShot")
	stance = STANCES.get(kind, "Idle_Shield" if bash else "Idle")
	swing = "Sword_Regular_B" if kind in CASTERS else ""


func _loop(clip: String) -> void:
	if player.current_animation != clip:
		player.play(clip, FADE)


func pose_idle() -> void:
	_loop(idle)


func pose_ready() -> void:
	_loop(stance)


# `phase` advances by a full turn every stride pair, so the feet keep pace with the ground.
func pose_walk(phase: float) -> void:
	_loop(walk)
	player.seek(fposmod(phase / TAU, 1.0) * player.current_animation_length)


# Starts the next attack of the combo so the blow lands Cfg.ATTACK_POINT after the swing begins, and
# sets attack_time to how long the swing and its recovery take.
func pose_attack() -> void:
	if _swung == combo:
		return
	_swung = combo
	var clip: String = moves[combo % moves.size()]
	if close and swing != "":
		clip = swing
	var speed := player.speed_scale
	var start := maxf(0.0, float(IMPACT.get(clip, 0.0)) - Cfg.ATTACK_POINT * speed)
	var name := clip + ("~" if player.current_animation == clip else "")
	player.play(name, ATTACK_FADE)
	player.seek(start)
	attack_time = (player.get_animation(clip).length - start) / speed
	if RECOVERY.has(clip):
		player.queue(RECOVERY[clip])
		attack_time += player.get_animation(RECOVERY[clip]).length / speed


func pose_dead() -> void:
	if player.assigned_animation != "Death01":
		player.play("Death01", ATTACK_FADE)


func _rifle() -> AnimationLibrary:
	var key: String = fit.get_child(0).scene_file_path
	if _rifles.has(key):
		return _rifles[key]
	var saved := []
	for b in skeleton.get_bone_count():
		saved.append([skeleton.get_bone_pose_position(b), skeleton.get_bone_pose_rotation(b)])
	var base: Animation = library().get_animation(AIM_BASE)
	var hold := _aim_clip(base, [[0.0, AIM_LOWERED, 0.0], [base.length * 0.5, AIM_LOWERED - 2.0, 0.0],
		[base.length, AIM_LOWERED, 0.0]], base.length)
	hold.loop_mode = Animation.LOOP_LINEAR
	var shot := _aim_clip(base, SHOT, SHOT[-1][0])
	for b in saved.size():
		skeleton.set_bone_pose_position(b, saved[b][0])
		skeleton.set_bone_pose_rotation(b, saved[b][1])
	var lib := AnimationLibrary.new()
	lib.add_animation("Idle", hold)
	lib.add_animation("Shoot", shot)
	lib.add_animation("Shoot~", shot)
	_rifles[key] = lib
	return lib


# `keys` are [time, degrees the aim drops, recoil from 0 to 1].
func _aim_clip(base: Animation, keys: Array, length: float) -> Animation:
	var anim: Animation = base.duplicate()
	anim.length = length
	anim.loop_mode = Animation.LOOP_NONE
	var root := String(anim.track_get_path(0).get_concatenated_names())
	for i in range(anim.get_track_count() - 1, -1, -1):
		if String(anim.track_get_path(i).get_subname(0)) in AIM_BONES:
			anim.remove_track(i)
	var tracks := {}
	for bone in AIM_BONES:
		if skeleton.find_bone(bone) >= 0:
			tracks[bone] = anim.add_track(Animation.TYPE_ROTATION_3D)
			anim.track_set_path(tracks[bone], NodePath(root + ":" + bone))
	for k in keys:
		var pose := _aim_pose(base, k[1], k[2])
		for bone in tracks:
			anim.rotation_track_insert_key(tracks[bone], k[0], pose[bone])
	return anim


func _aim_pose(base: Animation, lowered: float, kick: float) -> Dictionary:
	_apply_frame(base, 0.0)
	var to_skel := _model_xf().basis.inverse()
	var up := (to_skel * Vector3.UP).normalized()
	var fwd := (to_skel * Vector3.BACK).normalized()
	var right := fwd.cross(up)
	for bone in AIM_TWIST:
		var b := skeleton.find_bone(bone)
		if b < 0:
			continue
		var facing := _global_pose(b).basis.z
		var turn := deg_to_rad(AIM_TWIST[bone]) - fwd.signed_angle_to(facing - up * facing.dot(up), up)
		var lean := deg_to_rad(-4.0 * kick) if bone != "Head" else 0.0
		_turn(b, Basis(up, turn) * Basis(right, lean))
	var aim := Basis(right, deg_to_rad(-lowered)) * fwd
	var reach := _arm_length("Right")
	var shoulder := _global_pose(skeleton.find_bone("RightUpperArm")).origin
	var back := aim * reach * 0.12 * kick
	var rear := shoulder + aim * reach * 0.45 - right * reach * 0.15 + up * reach * (0.05 + 0.05 * kick) - back
	_reach("Right", rear, -up + right * 0.5, Basis(aim.cross(up).normalized(), aim, aim.cross(up).cross(aim).normalized()))
	var fore := rear + aim * reach * 0.5 - up * reach * 0.06
	var cup := (aim + right * 0.8).normalized()
	_reach("Left", fore, -up - right * 0.5, Basis(cup.cross(up).normalized(), cup, cup.cross(up).cross(cup).normalized()))
	var pose := {}
	for bone in AIM_BONES:
		var b := skeleton.find_bone(bone)
		if b >= 0:
			pose[bone] = skeleton.get_bone_pose_rotation(b)
	return pose


func _arm_length(side: String) -> float:
	var s := _global_pose(skeleton.find_bone(side + "UpperArm")).origin
	var e := _global_pose(skeleton.find_bone(side + "LowerArm")).origin
	return s.distance_to(e) + e.distance_to(_global_pose(skeleton.find_bone(side + "Hand")).origin)


# Two-bone reach: puts the wrist at `target` with the elbow bending toward `pole`, then sets the hand's axes.
func _reach(side: String, target: Vector3, pole: Vector3, hand: Basis) -> void:
	var upper := skeleton.find_bone(side + "UpperArm")
	var lower := skeleton.find_bone(side + "LowerArm")
	var wrist := skeleton.find_bone(side + "Hand")
	var s := _global_pose(upper).origin
	var e := _global_pose(lower).origin
	var a := s.distance_to(e)
	var b := e.distance_to(_global_pose(wrist).origin)
	var dir := (target - s).normalized()
	var dist := clampf(s.distance_to(target), absf(a - b) + 0.001, (a + b) * 0.999)
	var bend := acos(clampf((a * a + dist * dist - b * b) / (2.0 * a * dist), -1.0, 1.0))
	var side_dir := (pole - dir * pole.dot(dir)).normalized()
	var elbow := s + dir * a * cos(bend) + side_dir * a * sin(bend)
	_point(upper, e - s, elbow - s)
	e = _global_pose(lower).origin
	_point(lower, _global_pose(wrist).origin - e, s + dir * dist - e)
	_set_global_basis(wrist, hand)


func _point(b: int, from: Vector3, to: Vector3) -> void:
	_turn(b, Basis(Quaternion(from.normalized(), to.normalized())))


# Turns bone `b` by `by`, given in skeleton space.
func _turn(b: int, by: Basis) -> void:
	_set_global_basis(b, by * _global_pose(b).basis.orthonormalized())


func _set_global_basis(b: int, basis: Basis) -> void:
	var p := skeleton.get_bone_parent(b)
	var parent := _global_pose(p).basis.orthonormalized() if p >= 0 else Basis()
	skeleton.set_bone_pose_rotation(b, (parent.inverse() * basis).get_rotation_quaternion())


# Sets the skeleton to a frame of `anim` directly, so weapons can be fitted before the player runs.
func _apply_frame(anim: Animation, t: float) -> void:
	for i in anim.get_track_count():
		var b := skeleton.find_bone(String(anim.track_get_path(i).get_subname(0)))
		if b < 0:
			continue
		if anim.track_get_type(i) == Animation.TYPE_ROTATION_3D:
			skeleton.set_bone_pose_rotation(b, anim.rotation_track_interpolate(i, t))
		else:
			skeleton.set_bone_pose_position(b, anim.position_track_interpolate(i, t) * skeleton.motion_scale)


# Where a hand closes, in the fit frame, with the arms hanging at the start of the idle clip: at the middle
# finger's knuckle, or at the wrist without finger bones. Retargeting gives every hand the same bone axes, so the
# grip turns with the wrist the way the clips expect, with +Y through the fist or, for a thrust, along the fingers.
func fist(side: String, thrust := false) -> Transform3D:
	var hand := _model_xf() * _global_pose(skeleton.find_bone(side + "Hand"))
	var axes := hand.basis.orthonormalized() * (THRUST_AXES if thrust else GRIP_AXES)
	var middle := skeleton.find_bone(side + "MiddleProximal")
	if middle < 0:
		return Transform3D(axes, hand.origin)
	return Transform3D(axes, (_model_xf() * _global_pose(middle)).origin)


# Fixes `model` to `bone` and closes that side's hand around it; `held` places it in the fit frame, measured with
# the arms hanging at the start of the idle clip.
func attach(bone: String, side: String, model: Node3D, held: Transform3D) -> void:
	var b := skeleton.find_bone(bone)
	if b < 0:
		model.free()
		return
	if grip == null:
		grip = Grip.new()
		skeleton.add_child(grip)
	grip.hold(skeleton, side)
	var att := BoneAttachment3D.new()
	att.bone_name = bone
	skeleton.add_child(att)
	att.add_child(model)
	model.transform = (_model_xf() * _global_pose(b)).affine_inverse() * held


func _model_xf() -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node = skeleton
	while n != fit:
		xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf


func _global_pose(b: int) -> Transform3D:
	var xf := skeleton.get_bone_pose(b)
	var p := skeleton.get_bone_parent(b)
	while p >= 0:
		xf = skeleton.get_bone_pose(p) * xf
		p = skeleton.get_bone_parent(p)
	return xf
