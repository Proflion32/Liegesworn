extends RefCounted

const Cfg = preload("res://scripts/config.gd")

# Procedural poses for the Mixamo skeleton the rig factory produces. Rotations are written in the
# model's own frame (Y up, facing +Z) and converted to each bone's local space at its rest pose.

const BONES := ["LeftArm", "RightArm", "Spine1", "LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg", "RightHand"]
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const ATTACK_TIME := 0.5
const STRIKE := Cfg.ATTACK_POINT / ATTACK_TIME
const STYLES := {"sword": "swing", "axe": "swing", "hammer": "swing", "club": "swing", "maul": "swing",
	"scythe": "swing", "dagger": "swing", "drumstick": "swing", "spear": "thrust", "pike": "thrust",
	"javelin": "throw", "sling": "throw", "bow": "shoot", "crossbow": "shoot", "staff": "cast", "lantern": "cast", "pickaxe": "swing"}

var fit: Node3D
var skeleton: Skeleton3D
var height := 1.0
var style := "punch"
var blend := 1.0
var _pose := {}
var _bob := 0.0
var _to_skel: Basis
var _from_skel: Basis
var _idx := {}
var _rest_local := {}
var _rest_global := {}


func _init(fit_node: Node3D) -> void:
	fit = fit_node
	var found := fit.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return
	skeleton = found[0]
	var xf := Transform3D.IDENTITY
	var n: Node = skeleton
	while n != fit:
		xf = (n as Node3D).transform * xf
		n = n.get_parent()
	_from_skel = xf.basis.orthonormalized()
	_to_skel = _from_skel.inverse()
	for b in skeleton.get_bone_count():
		var full := skeleton.get_bone_name(b)
		for short in BONES + ["LeftHand"]:
			if full == short or full.ends_with("_" + short) or full.ends_with(":" + short):
				_idx[short] = b
	for short in _idx:
		var b: int = _idx[short]
		_rest_local[short] = skeleton.get_bone_rest(b).basis.orthonormalized()
		_rest_global[short] = skeleton.get_bone_global_rest(b).basis.orthonormalized()


func set_height(h: float) -> void:
	height = h


func _apply(rots: Dictionary, bob: float) -> void:
	for short in BONES:
		if not _idx.has(short):
			continue
		var r := Basis()
		for step in rots.get(short, []):
			r = Basis(step[0], deg_to_rad(step[1])) * r
		var g: Basis = _rest_global[short]
		var delta := g.inverse() * (_to_skel * r * _from_skel) * g
		var q: Quaternion = (_rest_local[short] * delta).get_rotation_quaternion()
		if _pose.has(short):
			q = (_pose[short] as Quaternion).slerp(q, blend)
		_pose[short] = q
		skeleton.set_bone_pose_rotation(_idx[short], q)
	_bob = lerpf(_bob, bob, blend)
	fit.position.y = _bob * height


func _arms_down() -> Dictionary:
	return {"LeftArm": [[Z, -68.0]], "RightArm": [[Z, 68.0]]}


func pose_idle(t: float) -> void:
	var r := _arms_down()
	var s := sin(t * 2.2)
	r["Spine1"] = [[X, 2.5 * s]]
	_apply(r, 0.008 * (1.0 + s))


func pose_walk(phase: float) -> void:
	var s := sin(phase)
	var c := cos(phase)
	var r := _arms_down()
	r["LeftArm"].append([X, 18.0 * s])
	r["RightArm"].append([X, -18.0 * s])
	r["LeftUpLeg"] = [[X, -26.0 * s]]
	r["RightUpLeg"] = [[X, 26.0 * s]]
	r["LeftLeg"] = [[X, 32.0 * maxf(0.0, c)]]
	r["RightLeg"] = [[X, 32.0 * maxf(0.0, -c)]]
	_apply(r, absf(s) * 0.035)


func pose_ready(t: float) -> void:
	var s := sin(t * 3.4)
	var r := _arms_down()
	match style:
		"shoot":
			r["LeftArm"].append([X, -45.0])
			r["RightArm"].append([X, -35.0])
		"cast":
			r["RightArm"].append([X, -40.0 - 4.0 * s])
			r["LeftArm"].append([X, -25.0])
		"punch":
			r["LeftArm"].append([X, -70.0 - 5.0 * s])
			r["RightArm"].append([X, -60.0 + 5.0 * s])
		_:
			r["RightArm"].append([X, -50.0 - 5.0 * s])
			r["LeftArm"].append([X, -30.0])
	r["Spine1"] = [[X, 6.0], [Y, 8.0]]
	r["LeftUpLeg"] = [[X, -14.0]]
	r["RightUpLeg"] = [[X, 10.0]]
	r["LeftLeg"] = [[X, 14.0]]
	r["RightLeg"] = [[X, 10.0]]
	_apply(r, -0.02 + 0.006 * s)


# `a` runs 0..1 over ATTACK_TIME: wind up, strike at STRIKE, recover. Returns how far the body steps in.
func pose_attack(a: float) -> float:
	var up := smoothstep(0.0, STRIKE, a) * (1.0 - smoothstep(STRIKE, STRIKE + 0.12, a))
	var hit := smoothstep(STRIKE - 0.05, STRIKE + 0.06, a) * (1.0 - smoothstep(0.55, 1.0, a))
	var r := _arms_down()
	var step := 0.0
	match style:
		"swing":
			r["RightArm"].append([X, -160.0 * up - 75.0 * hit])
			r["RightArm"].append([Y, -25.0 * up + 35.0 * hit])
			r["LeftArm"].append([X, -35.0 * up - 15.0 * hit])
			r["Spine1"] = [[X, -12.0 * up + 20.0 * hit], [Y, 28.0 * up - 26.0 * hit]]
			step = 0.22 * hit
		"thrust":
			var reach := 55.0 * up + 85.0 * hit
			r["RightArm"].append([X, -reach])
			r["RightHand"] = [[X, 2.0 * minf(reach, 90.0)]]
			r["LeftArm"].append([X, -40.0 * up - 50.0 * hit])
			r["Spine1"] = [[X, -6.0 * up + 14.0 * hit], [Y, 28.0 * up - 20.0 * hit]]
			step = 0.32 * hit
		"throw":
			r["RightArm"].append([X, -170.0 * up - 30.0 * hit])
			r["Spine1"] = [[X, -12.0 * up + 18.0 * hit], [Y, 30.0 * up - 25.0 * hit]]
			step = 0.12 * hit
		"shoot":
			var aim := smoothstep(0.0, 0.2, a) * (1.0 - smoothstep(0.7, 1.0, a))
			r["LeftArm"].append([X, -88.0 * aim])
			r["RightArm"].append([X, -80.0 * aim])
			r["RightArm"].append([Y, -35.0 * aim * (1.0 - hit)])
			r["Spine1"] = [[X, -7.0 * hit], [Y, 12.0 * aim]]
			step = -0.08 * hit
		"cast":
			r["RightArm"].append([X, -150.0 * up - 20.0 * hit])
			r["LeftArm"].append([X, -60.0 * up - 40.0 * hit])
			r["Spine1"] = [[X, -12.0 * up + 12.0 * hit]]
			step = 0.1 * hit
		_:
			var left := int(a * 3.0) % 2 == 1
			var jab := sin(PI * fmod(a * 3.0, 1.0))
			r["LeftArm" if left else "RightArm"].append([X, -95.0 * jab])
			r["Spine1"] = [[Y, (14.0 if left else -14.0) * jab], [X, 8.0 * jab]]
			step = 0.15 * jab
	var lunge := maxf(0.0, step) / 0.32
	r["LeftUpLeg"] = [[X, -14.0 - 22.0 * lunge]]
	r["RightUpLeg"] = [[X, 10.0 + 14.0 * lunge]]
	r["LeftLeg"] = [[X, 14.0 + 10.0 * lunge]]
	r["RightLeg"] = [[X, 10.0]]
	_apply(r, -0.02 - 0.03 * lunge)
	return step * height


# Holds `model` in a hand. `held` places the model relative to the hand in the model frame,
# measured with the arms hanging down in the idle pose.
func attach(hand: String, model: Node3D, held: Transform3D) -> void:
	if not _idx.has(hand):
		model.free()
		return
	var b: int = _idx[hand]
	var bone_xf := _global_pose(b)
	var skel_xf := Transform3D.IDENTITY
	var n: Node = skeleton
	while n != fit:
		skel_xf = (n as Node3D).transform * skel_xf
		n = n.get_parent()
	var hand_xf := skel_xf * bone_xf
	var att := BoneAttachment3D.new()
	att.bone_name = skeleton.get_bone_name(b)
	skeleton.add_child(att)
	att.add_child(model)
	model.transform = hand_xf.affine_inverse() * Transform3D(Basis(), hand_xf.origin) * held


func _global_pose(b: int) -> Transform3D:
	var xf := skeleton.get_bone_pose(b)
	var p := skeleton.get_bone_parent(b)
	while p >= 0:
		xf = skeleton.get_bone_pose(p) * xf
		p = skeleton.get_bone_parent(p)
	return xf
