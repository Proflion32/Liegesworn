extends RefCounted

const Models = preload("res://scripts/models.gd")
const RigAnim = preload("res://scripts/rig_anim.gd")

# Poses a unit's skeleton for tools/bake_moves.gd: samples and blends the shared clips, puts hands on weapons, and
# turns weapons and shields out of the body. A pose is a dictionary of bone rotations plus "hips", the hip position;
# "hold" and "aim" ask for the hands to be placed on the weapon. All lengths are in the skeleton's own metres.

const SOURCES := ["res://anim/ual1.glb", "res://anim/ual2.glb"]
# Clips made by the motion factory; each GLB is a set of named animations.
const MOTION_DIR := "res://anim/motion/"
const FINGERS := {"IndexProximal": 1.0, "IndexIntermediate": 1.2, "IndexDistal": 0.85, "MiddleProximal": 1.0,
	"MiddleIntermediate": 1.2, "MiddleDistal": 0.85, "RingProximal": 1.0, "RingIntermediate": 1.2, "RingDistal": 0.85,
	"LittleProximal": 1.0, "LittleIntermediate": 1.2, "LittleDistal": 0.85, "ThumbMetacarpal": 0.35,
	"ThumbProximal": 0.5, "ThumbDistal": 0.45}
const HELD_CURL := 70.0
const LOOSE_CURL := 18.0

# Where the rear hand goes and where the weapon points, as right, up, forward from between the shoulders. Positions
# are in arm lengths. A third entry says where the elbow goes, as out, up, forward, in place of ELBOW.
const HOLDS := {
	"guard": [Vector3(0.32, -0.7, -0.15), Vector3(-0.12, 0.08, 1.0)],
	"hip": [Vector3(0.4, -1.02, -0.1), Vector3(0.06, 0.2, 1.0), Vector3(0.85, -0.85, 0.0)],
	"rising": [Vector3(0.4, -0.98, -0.08), Vector3(0.02, 0.5, 1.0), Vector3(0.85, -0.85, 0.0)],
	"high": [Vector3(0.42, 0.02, -0.1), Vector3(-0.12, -0.18, 1.0)],
	"ready": [Vector3(0.45, -0.85, 0.3), Vector3(0.35, 0.75, 0.55)],
	"port": [Vector3(0.3, -0.72, 0.3), Vector3(-0.55, 0.8, 0.2)],
	"upright": [Vector3(0.62, -0.3, 0.38), Vector3(0.0, 1.0, 0.04)],
	"aloft": [Vector3(0.42, 0.3, 0.42), Vector3(0.0, 1.0, 0.15)],
	"level": [Vector3(0.3, -0.25, 0.7), Vector3(-0.1, 0.25, 1.0)],
	"shoulder": [Vector3(0.3, -0.42, 0.42), Vector3(0.12, 0.8, -0.62)],
	"yoked": [Vector3(0.3, -0.35, 0.55), Vector3(0.43, 0.82, -0.11), Vector3(0.52, -0.82, -0.25)],
	"jogged": [Vector3(0.25, -0.15, 0.5), Vector3(0.6, 0.55, 0.02), Vector3(0.1, 0.0, -0.4)],
	"poised": [Vector3(0.42, -0.79, 0.43), Vector3(0.3, 0.83, 0.44), Vector3(0.79, -0.71, -0.12)],
	"hoisted": [Vector3(0.54, -0.06, 0.44), Vector3(0.6, 0.61, -0.47), Vector3(0.21, -0.31, -0.8)],
	"swept": [Vector3(-0.08, -0.87, 0.31), Vector3(0.22, 0.34, 0.7), Vector3(-0.47, 1.04, -0.45)],
	"rammed": [Vector3(0.37, -0.75, 0.23), Vector3(-0.08, 0.41, 0.42), Vector3(0.8, -0.83, -0.22)],
	"couched": [Vector3(0.36, -0.55, -0.15), Vector3(-0.08, 0.0, 1.0)],
	"low": [Vector3(0.28, -0.75, 0.2), Vector3(-0.5, -0.12, 0.85)],
	"drum": [Vector3(0.7, -0.35, 0.62), Vector3(-0.6, 0.62, 0.5)],
	"drumhigh": [Vector3(0.6, 0.2, 0.45), Vector3(-0.35, 0.85, 0.35)],
	"maulhigh": [Vector3(0.12, 0.42, 0.25), Vector3(0.15, 0.55, -0.8)],
	"mauldown": [Vector3(0.14, -0.56, 0.22), Vector3(-0.12, -0.38, 0.92)],
	"maulright": [Vector3(0.5, -0.3, 0.25), Vector3(0.9, 0.25, -0.3)],
	"maulleft": [Vector3(-0.05, -0.5, 0.45), Vector3(-0.75, -0.15, 0.65)],
	"drumhead": [Vector3(0.62, -0.42, 0.72), Vector3(-0.85, -0.1, 0.52)],
}
const ELBOW := Vector3(0.6, -1.0, -0.3)
# Rounds of turning the hand to follow the forearm and the forearm to follow the hand.
const GRASP_STEPS := 8
# Where a shield is carried, as right, up, forward from between the shoulders in arm lengths, the way it faces, where
# the elbow goes and how far the shield is shoved.
const COVERS := {
	"front": [Vector3(-0.62, -0.5, 0.62), Vector3(-0.3, 0.0, 1.0), Vector3(-0.7, -1.0, 0.0), 0.35],
	"wall": [Vector3(-0.5, -0.62, 0.7), Vector3(-0.15, 0.05, 1.0), Vector3(-0.7, -1.0, 0.0), 0.35],
	"high": [Vector3(-0.6, -0.3, 0.62), Vector3(-0.35, 0.15, 1.0), Vector3(-0.7, -1.0, 0.0), 0.35],
	"strapped": [Vector3(-0.12, -0.34, 0.66), Vector3(-0.35, 0.0, 1.0), Vector3(-1.0, -0.5, 0.0), 0.18],
}
const THRUST_REACH := 0.85
# How far apart two hands sit on a shaft, in arm lengths.
const SPREAD := 0.52

# A shouldered crossbow: the chest turns side-on, the head turns back to the target and both arms reach the stock.
const AIM_TWIST := {"Spine": -20.0, "Chest": -38.0, "UpperChest": -57.0, "Neck": -28.0, "Head": 0.0}

# The body as capsules: bone, the bone at the far end, radius.
const BODY := [["LeftUpperLeg", "LeftLowerLeg", 0.085], ["RightUpperLeg", "RightLowerLeg", 0.085],
	["LeftLowerLeg", "LeftFoot", 0.075], ["RightLowerLeg", "RightFoot", 0.075], ["Hips", "Chest", 0.15],
	["Chest", "Neck", 0.16], ["Neck", "Head", 0.1]]
const HEAD_RADIUS := 0.14
const HEAD_RISE := 0.1
const ARM_RADIUS := 0.055
const SAMPLES := 28
# Room kept between a weapon and a shield.
const SHIELD_GAP := 0.02
# Points this close to the grip are inside the fist.
const FIST_RADIUS := 0.12
const TOLERANCE := 0.015
# The most, in radians, that a wrist bends to clear the body; anything left is shown in the report.
const WRIST := 0.9
# How much further out than the foot a long robe swings, in radians.
const LONG_ROBE_EASE := 0.15
const STEPS := [0.45, 0.22, 0.1, 0.05]

# No correction: turns of the hand, then of the upper arm.
static var none := PackedFloat32Array([0, 0, 0, 0, 0, 0])
static var _clips := {}

var skeleton: Skeleton3D
# Each held thing: side, points in the hand's frame, and its box as [hand to box centre, half size]. Left hand first.
var held := []
var two_handed := false
# One of COVERS for a unit with a shield.
var cover := ""
# Extra room kept around the thighs for a skirt.
var padding := 0.0
# Whether the robe reaches the shins, so that it must clear the feet as well as the knees.
var long_robe := false
# Extra room kept round the chest and head for furs, helmets and horns.
var bulk := 0.0
# How much further out wide armour makes the unit hold its weapon, in arm lengths.
var berth := 0.0
# How much of a full thrust the arm makes.
var stretch := 1.0
# The holds of HOLDS this unit uses in place of others.
var instead := {}
# Whether an empty hand is a fist.
var fists := false

var _root: String
var _grips := {}
var _bones := []
# The bones a robe or skirt hangs from, each with the way it faces out from the hips.
var _pleats := {}
# Strapped plates that make part of a limb's turn: each bone with the limb it follows and its share.
var _follows := {}
var _tally := []
# Where the elbows go in the pose at hand, for the second hand to follow.
var _elbow := ELBOW


func _init(skel: Skeleton3D, weapons: Array) -> void:
	skeleton = skel
	for side in ["Left", "Right"]:
		_grips[side] = RigAnim.palm(skeleton, side)
	var profile := SkeletonProfileHumanoid.new()
	for i in profile.bone_size:
		var bone := String(profile.get_bone_name(i))
		if skeleton.find_bone(bone) >= 0 and bone != "Root" and not FINGERS.has(bone.trim_prefix("Left").trim_prefix("Right")):
			_bones.append(bone)
	for b in skeleton.get_bone_count():
		var bone := skeleton.get_bone_name(b)
		if (bone.begins_with("Robe") or bone.begins_with("Skirt")) and bone.ends_with("_0"):
			var out := skeleton.get_bone_rest(b).origin
			_pleats[bone] = Vector3(out.x, 0, out.z).normalized()
		elif bone.begins_with("Follow"):
			var leader := bone.trim_prefix("Follow").trim_suffix("_0")
			_follows[bone] = [skeleton.find_bone(leader.left(-2)), float(leader.right(2)) / 100.0]
	for w in weapons:
		held.append([w[0], _spread_points(w[1], w[0]), _box(w[1])])
	held.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])


static func clip(name: String) -> Animation:
	if _clips.is_empty():
		var paths := SOURCES.duplicate()
		if DirAccess.dir_exists_absolute(MOTION_DIR):
			for file in ResourceLoader.list_directory(MOTION_DIR):
				if file.ends_with(".glb"):
					paths.append(MOTION_DIR + file)
		for path in paths:
			var scene: Node = (load(path) as PackedScene).instantiate()
			var player: AnimationPlayer = scene.find_children("*", "AnimationPlayer", true, false)[0]
			for c in player.get_animation_list():
				_clips[String(c)] = player.get_animation(c)
			scene.free()
	return _clips[name]


func sample(anim: Animation, t: float) -> Dictionary:
	var pose := {"hips": skeleton.get_bone_rest(skeleton.find_bone("Hips")).origin}
	for bone in _bones:
		pose[bone] = skeleton.get_bone_rest(skeleton.find_bone(bone)).basis.get_rotation_quaternion()
	for i in anim.get_track_count():
		var bone := String(anim.track_get_path(i).get_subname(0))
		_root = String(anim.track_get_path(i).get_concatenated_names())
		if anim.track_get_type(i) == Animation.TYPE_ROTATION_3D:
			if pose.has(bone):
				pose[bone] = anim.rotation_track_interpolate(i, t)
		elif bone == "Hips" and anim.track_get_type(i) == Animation.TYPE_POSITION_3D:
			pose["hips"] = anim.position_track_interpolate(i, t) * skeleton.motion_scale
	return pose


func blend(a: Dictionary, b: Dictionary, weight: float, bones: Array) -> Dictionary:
	var out := a.duplicate()
	for bone in bones:
		if a.has(bone) and b.has(bone):
			out[bone] = (a[bone] as Quaternion).slerp(b[bone], weight)
	return out


# Turns a whole pose about the vertical, so that bodies fall different ways.
func twist(pose: Dictionary, degrees: float) -> void:
	var turn := Quaternion(Vector3.UP, deg_to_rad(degrees))
	pose["Hips"] = turn * pose["Hips"]
	pose["hips"] = turn * (pose["hips"] as Vector3)


func settle(a: Dictionary, rest: Dictionary, weight: float) -> Dictionary:
	var out := blend(a, rest, weight, a.keys().filter(func(k: String) -> bool: return a[k] is Quaternion))
	out["hips"] = (a["hips"] as Vector3).lerp(rest["hips"], weight)
	for key in ["hold", "aim", "cover", "free"]:
		if a.has(key) and rest.has(key):
			out[key] = range(a[key].size()).map(func(i: int): return lerp(a[key][i], rest[key][i], weight))
		elif weight > 0.5 and rest.has(key):
			out[key] = rest[key]
		elif weight > 0.5:
			out.erase(key)
	return out


# The entry of HOLDS this unit uses for `name`.
func hold(name: String) -> Array:
	return HOLDS[instead.get(name, name)]


# The hold `part` of the way from `from` to the one called `to`.
func swing(from: Array, to: String, part: float) -> Array:
	var h := hold(to)
	var elbow: Vector3 = h[2] if h.size() > 2 else ELBOW
	return [lerp(from[0], h[0], part), lerp(from[1], h[1], part), from[2], lerp(from[3], elbow, part)]


# Applies a recipe's posture: "lean" bends the back forward, "turn" adds degrees to single bones, "hold" places the
# weapon, "free" the empty hand, and "point" only turns the hand to aim it.
func adjust(pose: Dictionary, spec: Dictionary) -> Dictionary:
	var turns: Dictionary = spec.get("turn", {}).duplicate()
	if spec.has("lean"):
		for bone in ["Spine", "Chest", "UpperChest"]:
			turns[bone] = [float(spec["lean"]) / 3.0, 0, 0]
	for bone in turns:
		var e: Array = turns[bone]
		pose[bone] = pose[bone] * Quaternion.from_euler(Vector3(e[0], e[1], e[2]) * PI / 180.0)
	if spec.has("hold"):
		var h := hold(spec["hold"])
		pose["hold"] = [h[0] + Vector3.RIGHT * berth, h[1], 0.0, h[2] if h.size() > 2 else ELBOW]
	if spec.has("free"):
		pose["free"] = [Vector3(spec["free"][0], spec["free"][1], spec["free"][2])]
	if spec.has("point"):
		pose["point"] = Vector3(spec["point"][0], spec["point"][1], spec["point"][2]).normalized()
	if spec.has("aim"):
		pose["aim"] = [float(spec["aim"]), 0.0, 0.0]
	if cover != "" and not spec.has("limp"):
		pose["cover"] = [COVERS[cover][0], COVERS[cover][1], 0.0]
	return pose


# Turns poses into an animation, correcting each frame. Corrections are smoothed over time so nothing jitters.
func solve(name: String, frames: Array, fps: float, looping: bool) -> Animation:
	var fixes := {}
	var before := 0.0
	var after := 0.0
	var clipped := [0, 0]
	for entry in held:
		var list := []
		var last := none
		for frame in frames:
			_pose(frame)
			_apply(fixes, list.size())
			last = _clear(entry, last) if not frame.has("aim") else none
			list.append(last)
		list = _smooth(_smooth(list, looping), looping)
		for f in frames.size():
			_pose(frames[f])
			_apply(fixes, f)
			if not frames[f].has("aim"):
				list[f] = _clear(entry, list[f])
		fixes[entry[0]] = list
	var anim := Animation.new()
	anim.length = (frames.size() - 1) / fps
	var tracks := {}
	for f in frames.size():
		_pose(frames[f])
		for entry in held:
			var deep := _depth(entry)
			before = maxf(before, deep)
			clipped[0] += int(deep > TOLERANCE)
			_turn_arm(entry[0], fixes[entry[0]][f])
		if frames[f].has("aim"):
			_fore_hand(frames[f]["aim"][2])
		elif two_handed:
			_second_hand()
		for entry in held:
			var deep := _depth(entry)
			after = maxf(after, deep)
			clipped[1] += int(deep > TOLERANCE)
		for bone in frames[f]:
			if frames[f][bone] is Quaternion:
				_key_turn(anim, tracks, bone, f / fps, skeleton.get_bone_pose_rotation(skeleton.find_bone(bone)))
		for bone in _pleats:
			_key_turn(anim, tracks, bone, f / fps, _pleat(bone))
		for bone in _follows:
			_key_turn(anim, tracks, bone, f / fps, _follow(bone))
		if not tracks.has("hips"):
			tracks["hips"] = _track(anim, Animation.TYPE_POSITION_3D, "Hips")
		anim.position_track_insert_key(tracks["hips"], f / fps, frames[f]["hips"] / skeleton.motion_scale)
	_close_hands(anim)
	_tally.append([name, frames.size() * held.size(), clipped, before, after])
	return anim


func _key_turn(anim: Animation, tracks: Dictionary, bone: String, at: float, turn: Quaternion) -> void:
	if not tracks.has(bone):
		tracks[bone] = _track(anim, Animation.TYPE_ROTATION_3D, bone)
	anim.rotation_track_insert_key(tracks[bone], at, turn)


# Poses an arm with `pose`, then goes only as far towards it as `weight` says.
func _ease_arm(side: String, weight: float, pose: Callable) -> void:
	var arm := ["UpperArm", "LowerArm", "Hand"].map(func(part: String) -> int: return skeleton.find_bone(side + part))
	var was := arm.map(func(b: int) -> Quaternion: return skeleton.get_bone_pose_rotation(b))
	pose.call()
	for i in 3:
		skeleton.set_bone_pose_rotation(arm[i], was[i].slerp(skeleton.get_bone_pose_rotation(arm[i]), weight))


func report() -> String:
	var frames := 0
	var clipped := [0, 0]
	var deepest := [0.0, 0.0]
	var worst := ""
	for t in _tally:
		frames += t[1]
		for i in 2:
			clipped[i] += t[2][i]
		if t[4] > deepest[1]:
			worst = t[0]
		deepest = [maxf(deepest[0], t[3]), maxf(deepest[1], t[4])]
	return "clipping frames %d%% -> %d%%, deepest %.0f -> %.0f cm %s" % [100 * clipped[0] / maxi(frames, 1),
		100 * clipped[1] / maxi(frames, 1), deepest[0] * 100, deepest[1] * 100, worst]


# How far the ground moves under the planted foot over one cycle of a run.
func stride(anim: Animation) -> float:
	var travelled := 0.0
	var last := {}
	for f in int(anim.length * 60.0) + 1:
		_pose(sample(anim, f / 60.0))
		var feet := {}
		for side in ["Left", "Right"]:
			feet[side] = _at(side + "Toes")
		var planted: String = "Left" if feet["Left"].y < feet["Right"].y else "Right"
		if not last.is_empty():
			travelled += last[planted].z - feet[planted].z
		last = feet
	return absf(travelled)


func _pose(pose: Dictionary) -> void:
	_elbow = ELBOW
	skeleton.set_bone_pose_position(skeleton.find_bone("Hips"), pose["hips"])
	for bone in pose:
		if pose[bone] is Quaternion:
			skeleton.set_bone_pose_rotation(skeleton.find_bone(bone), pose[bone])
	if pose.has("aim"):
		_aim(pose["aim"][0], pose["aim"][1])
	elif pose.has("point"):
		var forearm := (_at("RightHand") - _at("RightLowerArm")).normalized()
		_set_basis(skeleton.find_bone("RightHand"), _hand_basis(forearm, _axes() * (pose["point"] as Vector3)))
	elif pose.has("hold"):
		_hold(pose["hold"][0], pose["hold"][1], pose["hold"][2], pose["hold"][3])
	if pose.has("heft"):
		_heft(pose["heft"][0], pose["heft"][1])
	if pose.has("free"):
		_free(pose["free"][0])
	if pose.has("cover"):
		_cover(pose["cover"][0], pose["cover"][1], pose["cover"][2])
	if pose.has("slack"):
		_let_lie(pose["slack"])


# Turns a loose hand until what it holds lies flat, its thinnest side up.
func _let_lie(weight: float) -> void:
	var model := skeleton.get_node_or_null("RightHeld/Model") as Node3D
	if model == null:
		return
	var hand := skeleton.find_bone("RightHand")
	var side := (skeleton.get_bone_global_pose(hand).basis * model.basis[Models.bounds(model).size.min_axis_index()]).normalized()
	var up := Vector3.UP if side.y >= 0.0 else Vector3.DOWN
	_turn(hand, Basis(Quaternion.IDENTITY.slerp(Quaternion(side, up), weight)))


# Applies the corrections already found, so a weapon is cleared of the shield where it ends up.
func _apply(fixes: Dictionary, frame: int) -> void:
	for side in fixes:
		_turn_arm(side, fixes[side][frame])


# Carries the shield in front of the body: its face along `facing`, its top up and the forearm across its back.
func _cover(at: Vector3, facing: Vector3, shove: float) -> void:
	var between := _chest()
	var out := (_axes() * facing).normalized()
	var up := (Vector3.UP - out * out.y).normalized()
	var hand := Basis(-up, out.cross(up), -out)
	var centre: Vector3 = between + (_axes() * at + out * shove * COVERS[cover][3]) * _arm_length("Left")
	_reach("Left", centre - hand * (_grips["Left"] as Vector3), _axes() * (COVERS[cover][2] as Vector3), hand)


# Holds the load of the right hand between both palms, as far as `weight` asks.
func _heft(at: Vector3, weight: float) -> void:
	var between := _chest()
	var centre := between + _axes() * at * _arm_length("Right")
	var reach := 0.17
	for entry in held:
		if entry[0] == "Right":
			reach = entry[2][1].x * 0.8
	for side in ["Left", "Right"]:
		var out := _axes().x * (1.0 if side == "Right" else -1.0)
		var fingers := (_axes() * Vector3(0, 0.75, 0.65)).normalized()
		var hand := Basis(fingers.cross(-out), fingers, -out)
		_ease_arm(side, weight, func() -> void:
			_reach(side, centre + out * reach - hand * (_grips[side] as Vector3), out - _axes().y * 0.6, hand))


# Puts the empty left hand at `at`, from between the shoulders in arm lengths, the elbow out and the thumb up.
func _free(at: Vector3) -> void:
	var between := _chest()
	var target := between + _axes() * at * _arm_length("Left")
	var pole := _axes() * Vector3(-1.0, -0.35, -0.5)
	for i in 2:
		_reach("Left", target, pole, _hand_basis((_at("LeftHand") - _at("LeftLowerArm")).normalized(), Vector3.DOWN))


# The middle between the shoulders.
func _chest() -> Vector3:
	return (_at("LeftUpperArm") + _at("RightUpperArm")) / 2.0


func _hold(rear: Vector3, dir: Vector3, thrust: float, elbow: Vector3) -> void:
	_elbow = elbow
	var reach := _arm_length("Right")
	var between := _chest()
	var shaft := (_axes() * dir).normalized()
	var at := between + _axes() * rear * reach + shaft * thrust * stretch * reach * THRUST_REACH
	_grasp("Right", at, shaft, elbow)


# Puts the left hand on the shaft beside the right one, unless the swing has carried it out of reach.
func _second_hand() -> void:
	var hand := _global("RightHand")
	var shaft := hand.basis.x.normalized()
	var reach := _arm_length("Left")
	var shoulder := _at("LeftUpperArm")
	var right := hand * (_grips["Right"] as Vector3)
	var ahead := shaft.dot(_axes().z) > 0.35 or shoulder.distance_to(right + shaft) < shoulder.distance_to(right - shaft)
	var best := right
	for spread in [SPREAD, SPREAD * 0.8, SPREAD * 0.6, SPREAD * 0.4, SPREAD * 0.25]:
		best = right + shaft * spread * reach * (1.0 if ahead else -0.4)
		if shoulder.distance_to(best) < reach:
			break
	var weight := 1.0 - smoothstep(1.02, 1.3, shoulder.distance_to(best) / reach)
	if weight <= 0.0:
		return
	_ease_arm("Left", weight, func() -> void: _grasp("Left", best, shaft, _elbow))


# Closes `side`'s fist on a shaft at `point`, the thumb towards the weapon's head and the wrist as straight as it goes.
func _grasp(side: String, point: Vector3, shaft: Vector3, elbow: Vector3) -> void:
	var out := 1.0 if side == "Right" else -1.0
	var pole := _axes() * Vector3(out * elbow.x, elbow.y, elbow.z)
	var fingers := (point - _at(side + "UpperArm")).normalized()
	for i in GRASP_STEPS:
		var hand := _hand_basis(fingers, shaft * out)
		_reach(side, point - hand * (_grips[side] as Vector3), pole, hand)
		var forearm := (_at(side + "Hand") - _at(side + "LowerArm")).normalized()
		fingers = fingers.lerp(forearm, 0.5).normalized()


# A hand's X runs along its thumb on the right and away from it on the left, its Y along the fingers.
func _hand_basis(fingers: Vector3, shaft: Vector3) -> Basis:
	var y := fingers - shaft * fingers.dot(shaft)
	if y.length() < 0.35:
		y += _axes() * Vector3.DOWN * 0.35
		y -= shaft * y.dot(shaft)
	y = y.normalized()
	return Basis(shaft, y, shaft.cross(y))


func _aim(lowered: float, kick: float) -> void:
	var axes := _axes()
	var right := axes.x
	var up := axes.y
	var fwd := axes.z
	for bone in AIM_TWIST:
		var b := skeleton.find_bone(bone)
		var facing := skeleton.get_bone_global_pose(b).basis.z
		var turn := deg_to_rad(AIM_TWIST[bone]) - fwd.signed_angle_to(facing - up * facing.dot(up), up)
		_turn(b, Basis(up, turn) * Basis(right, deg_to_rad(3.0 * kick) if bone != "Head" else 0.0))
	var aim := Basis(right, deg_to_rad(6.0 * kick - lowered)) * fwd
	var reach := _arm_length("Right")
	var rear := _at("RightUpperArm") + aim * reach * (0.62 - 0.2 * kick) + right * reach * (lowered / 90.0 + 0.02) + up * reach * (0.05 * kick - 0.06)
	_reach("Right", rear, -up + right * 0.5, Basis(aim.cross(up).normalized(), aim, aim.cross(up).cross(aim).normalized()))


# Cups the left hand under a crossbow's stock. `draw` runs from 0 to 1 as it comes over the top, catches the string and
# hauls it back to the nut.
func _fore_hand(draw: float) -> void:
	var hand := _global("RightHand")
	var stock := hand.basis.y.normalized()
	var top := hand.basis.z.normalized()
	var fingers := (stock.cross(top) + stock * 0.8).normalized()
	var over := smoothstep(0.0, 0.35, draw)
	var palm := top.rotated(fingers, -PI * over)
	var along := lerpf(lerpf(0.2, 0.27, over), 0.07, smoothstep(0.4, 1.0, draw))
	var basis := Basis(fingers.cross(palm), fingers, palm)
	var at := hand * (_grips["Right"] as Vector3) + stock * along + top * lerpf(-0.03, 0.06, over)
	_reach("Left", at - basis * (_grips["Left"] as Vector3), _axes() * Vector3(-0.5, -1.0, 0.0), basis)


# A held thing's own box, to keep the other hand's weapon out of it.
func _box(model: Node3D) -> Array:
	var bounds := Models.bounds(model)
	return [model.transform * Transform3D(Basis(), bounds.get_center()), bounds.size / 2.0]


# Finds the smallest turn of the hand and upper arm that takes a held thing out of the body, starting from `last`.
func _clear(entry: Array, last: PackedFloat32Array) -> PackedFloat32Array:
	var side: String = entry[0]
	var arm := skeleton.find_bone(side + "UpperArm")
	var hand := skeleton.find_bone(side + "Hand")
	var was := [skeleton.get_bone_pose_rotation(arm), skeleton.get_bone_pose_rotation(hand)]
	var capsules := _capsules(side)
	var cost := func(fix: PackedFloat32Array) -> float:
		skeleton.set_bone_pose_rotation(arm, was[0])
		skeleton.set_bone_pose_rotation(hand, was[1])
		_turn_arm(side, fix)
		var total := _overlap(entry, capsules) * 6000.0
		for i in 6:
			total += fix[i] * fix[i] * (0.35 if i < 3 else 1.2) + pow(fix[i] - last[i], 2) * 1.5
		total += pow(maxf(0.0, Vector3(fix[0], fix[1], fix[2]).length() - WRIST), 2) * 400.0
		return total
	var best := none
	var least: float = cost.call(none)
	if last != none:
		var kept: float = cost.call(last)
		if kept < least:
			best = last
			least = kept
	if least > 0.0005:
		for step in STEPS:
			for sweep in 3:
				var improved := false
				for i in 6:
					for way in [step, -step]:
						var tried := best.duplicate()
						tried[i] += way
						var c: float = cost.call(tried)
						if c < least:
							best = tried
							least = c
							improved = true
				if not improved:
					break
	skeleton.set_bone_pose_rotation(arm, was[0])
	skeleton.set_bone_pose_rotation(hand, was[1])
	return best


func _turn_arm(side: String, fix: PackedFloat32Array) -> void:
	var hand := Vector3(fix[0], fix[1], fix[2])
	var arm := Vector3(fix[3], fix[4], fix[5])
	if arm.length() > 1e-4:
		_turn(skeleton.find_bone(side + "UpperArm"), Basis(arm.normalized(), arm.length()))
	if hand.length() > 1e-4:
		_turn(skeleton.find_bone(side + "Hand"), Basis(hand.normalized(), hand.length()))


# The body as [from, to, radius], leaving out the arm that holds.
func _capsules(side: String) -> Array:
	var out := []
	for limb in BODY:
		out.append([_at(limb[0]), _at(limb[1]), limb[2] + (padding if "UpperLeg" in limb[0] or limb[0] == "Hips" else bulk if limb[0] in ["Chest", "Neck"] else 0.0)])
	var head := _global("Head")
	var crown := head.origin + head.basis.y * HEAD_RISE
	out.append([crown, crown, HEAD_RADIUS + bulk])
	var other := "Left" if side == "Right" else "Right"
	if not two_handed:
		out.append([_at(other + "UpperArm"), _at(other + "LowerArm"), ARM_RADIUS])
		out.append([_at(other + "LowerArm"), _at(other + "Hand"), ARM_RADIUS])
	return out


# The left hand's thing as [skeleton to box, half size].
func _shield() -> Array:
	for entry in held:
		if entry[0] == "Left":
			return [(_global("LeftHand") * (entry[2][0] as Transform3D)).affine_inverse(), entry[2][1]]
	return []


# How deep `at` is inside a plate with rounded corners.
func _inside(at: Vector3, half: Vector3) -> float:
	var rim := pow(pow(absf(at.x) / half.x, 4.0) + pow(absf(at.y) / half.y, 4.0), 0.25)
	return minf(half.z + SHIELD_GAP - absf(at.z), (1.0 - rim) * minf(half.x, half.y) + SHIELD_GAP)


func _depths(entry: Array, capsules: Array) -> PackedFloat32Array:
	var hand := _global(entry[0] + "Hand")
	var out := PackedFloat32Array()
	var shield := _shield() if entry[0] == "Right" else []
	for p in entry[1]:
		var at: Vector3 = hand * p
		var deep := maxf(0.0, 0.01 - at.y)
		if not shield.is_empty():
			deep = maxf(deep, _inside(shield[0] * at, shield[1]))
		for c in capsules:
			deep = maxf(deep, c[2] - at.distance_to(Geometry3D.get_closest_point_to_segment(at, c[0], c[1])))
		out.append(deep)
	return out


func _overlap(entry: Array, capsules: Array) -> float:
	var total := 0.0
	for d in _depths(entry, capsules):
		total += d * d
	return total


func _depth(entry: Array) -> float:
	var deepest := 0.0
	for d in _depths(entry, _capsules(entry[0])):
		deepest = maxf(deepest, d)
	return deepest


func _smooth(list: Array, looping: bool) -> Array:
	var out := []
	var n := list.size()
	for f in n:
		var a: PackedFloat32Array = list[(f - 1 + n) % n] if looping else list[maxi(f - 1, 0)]
		var b: PackedFloat32Array = list[(f + 1) % n] if looping else list[mini(f + 1, n - 1)]
		var mean := PackedFloat32Array()
		for i in 6:
			mean.append(list[f][i] * 0.5 + (a[i] + b[i]) * 0.25)
		out.append(mean)
	if looping:
		out[n - 1] = out[0]
	return out


# Points spread over a held model, in the hand's frame, leaving out those inside the fist.
func _spread_points(model: Node3D, side: String) -> Array:
	var points := PackedVector3Array()
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while not n is BoneAttachment3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		for v in mi.mesh.get_faces():
			var at := xf * v
			if at.distance_to(_grips[side]) > FIST_RADIUS:
				points.append(at)
	var chosen := []
	if points.is_empty():
		return chosen
	var gaps := PackedFloat32Array()
	gaps.resize(points.size())
	gaps.fill(INF)
	var pick := 0
	for i in SAMPLES:
		chosen.append(points[pick])
		var next := 0
		for j in points.size():
			gaps[j] = minf(gaps[j], points[j].distance_squared_to(points[pick]))
			if gaps[j] > gaps[next]:
				next = j
		pick = next
	return chosen


# How a robe bone hangs: lifted ahead of whichever thigh swings its way, so the cloth never starts behind the leg.
func _pleat(bone: String) -> Quaternion:
	var out: Vector3 = _pleats[bone]
	var hips := _global("Hips").affine_inverse()
	var lift := 0.0
	for side in ["Left", "Right"]:
		var thigh := (hips * _at(side + "LowerLeg") - hips * _at(side + "UpperLeg")).normalized()
		var near := clampf(0.75 + out.x * (1.0 if side == "Left" else -1.0), 0.0, 1.0)
		lift = maxf(lift, atan2(thigh.dot(out), maxf(-thigh.y, 0.05)) * near)
		if long_robe:
			var leg := (hips * _at(side + "Foot") - hips * _at(side + "UpperLeg")).normalized()
			lift = maxf(lift, atan2(leg.dot(out), maxf(-leg.y, 0.05)) * near + LONG_ROBE_EASE)
	var rest := skeleton.get_bone_rest(skeleton.find_bone(bone)).basis.get_rotation_quaternion()
	return Quaternion(Vector3.DOWN.cross(out).normalized(), lift) * rest


func _follow(bone: String) -> Quaternion:
	var b := skeleton.find_bone(bone)
	var parent := skeleton.get_bone_parent(b)
	var limb: int = _follows[bone][0]
	var now := skeleton.get_bone_global_pose(parent).affine_inverse() * skeleton.get_bone_global_pose(limb)
	var at_rest := skeleton.get_bone_global_rest(parent).affine_inverse() * skeleton.get_bone_global_rest(limb)
	var swing := now.basis.get_rotation_quaternion() * at_rest.basis.get_rotation_quaternion().inverse()
	return Quaternion.IDENTITY.slerp(swing, _follows[bone][1]) * skeleton.get_bone_rest(b).basis.get_rotation_quaternion()


# Shows the weapon, or just the part of it named "Loaded", until it is loosed at `gone` and again from `back`.
func load_track(anim: Animation, gone: float, back: float) -> void:
	var path := _root + "/RightHeld/Model"
	var model := skeleton.get_node("RightHeld/Model")
	var parts := {path: true}
	if model.has_node("Loaded"):
		parts = {path + "/Loaded": true}
		if model.has_node("Loosed"):
			parts[path + "/Loosed"] = false
	for part in parts:
		var track := anim.add_track(Animation.TYPE_VALUE)
		anim.track_set_path(track, NodePath(part + ":visible"))
		anim.value_track_set_update_mode(track, Animation.UPDATE_DISCRETE)
		anim.track_insert_key(track, 0.0, parts[part])
		if gone > 0.0:
			anim.track_insert_key(track, gone, not parts[part])
			anim.track_insert_key(track, back, parts[part])


func _close_hands(anim: Animation) -> void:
	for side in ["Left", "Right"]:
		var full: bool = held.any(func(e: Array) -> bool: return e[0] == side) or two_handed or fists or held.is_empty()
		for finger in FINGERS:
			var b := skeleton.find_bone(side + finger)
			var curl := Quaternion(Vector3.RIGHT, deg_to_rad((HELD_CURL if full else LOOSE_CURL) * FINGERS[finger]))
			var track := _track(anim, Animation.TYPE_ROTATION_3D, side + finger)
			anim.rotation_track_insert_key(track, 0.0, skeleton.get_bone_rest(b).basis.get_rotation_quaternion() * curl)


func _track(anim: Animation, type: Animation.TrackType, bone: String) -> int:
	var track := anim.add_track(type)
	anim.track_set_path(track, NodePath(_root + ":" + bone))
	return track


# The unit's own right, up and forward; it faces +Z.
func _axes() -> Basis:
	return Basis(Vector3.LEFT, Vector3.UP, Vector3.BACK)


func _global(bone: String) -> Transform3D:
	return skeleton.get_bone_global_pose(skeleton.find_bone(bone))


func _at(bone: String) -> Vector3:
	return _global(bone).origin


func _arm_length(side: String) -> float:
	var elbow := _at(side + "LowerArm")
	return _at(side + "UpperArm").distance_to(elbow) + elbow.distance_to(_at(side + "Hand"))


# Two-bone reach: puts the wrist at `target` with the elbow bending toward `pole`, then sets the hand's axes.
func _reach(side: String, target: Vector3, pole: Vector3, hand: Basis) -> void:
	var s := _at(side + "UpperArm")
	var e := _at(side + "LowerArm")
	var a := s.distance_to(e)
	var b := e.distance_to(_at(side + "Hand"))
	var dir := (target - s).normalized()
	var dist := clampf(s.distance_to(target), absf(a - b) + 0.001, (a + b) * 0.995)
	var bend := acos(clampf((a * a + dist * dist - b * b) / (2.0 * a * dist), -1.0, 1.0))
	var elbow := s + dir * a * cos(bend) + (pole - dir * pole.dot(dir)).normalized() * a * sin(bend)
	_point(side + "UpperArm", e - s, elbow - s)
	e = _at(side + "LowerArm")
	_point(side + "LowerArm", _at(side + "Hand") - e, s + dir * dist - e)
	_set_basis(skeleton.find_bone(side + "Hand"), hand)


func _point(bone: String, from: Vector3, to: Vector3) -> void:
	_turn(skeleton.find_bone(bone), Basis(Quaternion(from.normalized(), to.normalized())))


# Turns bone `b` by `by`, given in the skeleton's frame.
func _turn(b: int, by: Basis) -> void:
	_set_basis(b, by * skeleton.get_bone_global_pose(b).basis.orthonormalized())


func _set_basis(b: int, basis: Basis) -> void:
	var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(b)).basis.orthonormalized()
	skeleton.set_bone_pose_rotation(b, (parent.inverse() * basis).get_rotation_quaternion())
