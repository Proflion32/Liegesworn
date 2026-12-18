extends RefCounted

const Cfg = preload("res://scripts/config.gd")

# Procedural poses for the Mixamo skeleton the rig factory produces. Rotations are written in the
# model's own frame (Y up, facing +Z) and converted to each bone's local space at its rest pose.

const BONES := ["LeftArm", "RightArm", "Spine1", "Head", "LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg", "RightHand"]
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const ATTACK_TIME := 0.5
const STRIKE := Cfg.ATTACK_POINT / ATTACK_TIME
const STYLES := {"sword": "swing", "axe": "swing", "hammer": "swing", "club": "swing", "maul": "swing",
	"scythe": "swing", "dagger": "swing", "drumstick": "swing", "spear": "thrust", "pike": "thrust",
	"javelin": "throw", "sling": "throw", "bow": "shoot", "crossbow": "shoot", "staff": "cast", "lantern": "cast", "pickaxe": "swing",
	"lance": "thrust", "bomb": "throw", "boulder": "throw"}

var fit: Node3D
var skeleton: Skeleton3D
var height := 1.0
var style := "punch"
var weight := 0.0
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


# Squash and stretch about the feet; `k` > 0 stretches up, < 0 squashes.
func _squash(k: float) -> void:
	fit.scale = Vector3(1.0 - k * 0.5, 1.0 + k, 1.0 - k * 0.5)


func _arms_down() -> Dictionary:
	return {"LeftArm": [[Z, -68.0]], "RightArm": [[Z, 68.0]]}


func pose_idle(t: float) -> void:
	var r := _arms_down()
	var s := sin(t * 2.2)
	r["Spine1"] = [[X, 2.5 * s], [Z, 1.5 * sin(t * 0.9)]]
	r["Head"] = [[X, -1.5 * s]]
	_squash(0.006 * s)
	_apply(r, 0.008 * (1.0 + s))


# `t` is the time since death: a stagger back, then a limp body for the fall.
func pose_dead(t := 1.0) -> void:
	var r := _arms_down()
	var jolt := _keys(t, [[0.0, 0.0], [0.1, 1.0], [0.3, 0.0]])
	r["LeftArm"].append([X, -40.0 - 50.0 * jolt])
	r["RightArm"].append([X, -55.0 - 50.0 * jolt])
	r["Spine1"] = [[X, 18.0 - 38.0 * jolt]]
	r["Head"] = [[X, -25.0 * jolt]]
	r["LeftUpLeg"] = [[X, -25.0]]
	r["RightUpLeg"] = [[X, -10.0]]
	r["LeftLeg"] = [[X, 30.0]]
	r["RightLeg"] = [[X, 15.0]]
	_squash(0.0)
	_apply(r, 0.0)


func pose_walk(phase: float) -> void:
	var s := sin(phase)
	var c := cos(phase)
	var swing := 22.0 - 6.0 * weight
	var r := _arms_down()
	r["LeftArm"].append([X, swing * s])
	r["RightArm"].append([X, -swing * s])
	r["Spine1"] = [[X, 4.0 + 2.0 * weight], [Y, -6.0 * s], [Z, 3.0 * weight * s]]
	r["Head"] = [[Y, 4.0 * s]]
	r["LeftUpLeg"] = [[X, -26.0 * s]]
	r["RightUpLeg"] = [[X, 26.0 * s]]
	r["LeftLeg"] = [[X, 32.0 * maxf(0.0, c)]]
	r["RightLeg"] = [[X, 32.0 * maxf(0.0, -c)]]
	_squash(-(0.012 + 0.02 * weight) * absf(c))
	_apply(r, absf(s) * (0.035 + 0.015 * weight))


# The combat stance, which attacks start from and return to.
func _stance(t: float) -> Dictionary:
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
	r["Spine1"] = [[X, 6.0 + 2.0 * weight], [Y, 8.0]]
	r["Head"] = [[Y, -8.0]]
	r["LeftUpLeg"] = [[X, -14.0]]
	r["RightUpLeg"] = [[X, 10.0]]
	r["LeftLeg"] = [[X, 14.0]]
	r["RightLeg"] = [[X, 10.0]]
	return r


func pose_ready(t: float) -> void:
	_squash(0.0)
	_apply(_stance(t), -0.02 + 0.006 * sin(t * 3.4))


# `a` runs 0..1 over ATTACK_TIME and the blow lands at STRIKE. Every channel starts and ends at the
# stance: anticipation before the strike, overshoot after it, then a settle that heavy units take
# longer over. Returns how far the body steps in.
func pose_attack(a: float) -> float:
	var r := _stance(0.0)
	var w := weight
	var coil := 0.24 - 0.04 * w
	var past := 0.46 + 0.1 * w
	var k := func(at_coil: float, at_strike: float, at_past: float) -> float:
		return _keys(a, [[0.0, 0.0], [coil, at_coil], [STRIKE, at_strike], [past, at_past], [1.0, 0.0]])
	var step := 0.0
	var squash := 0.0
	match style:
		"swing":
			r["RightArm"].append([Z, k.call(30.0, 10.0, -10.0)])
			r["RightArm"].append([X, k.call(-120.0, 25.0, 60.0)])
			r["RightArm"].append([Y, k.call(-25.0, 25.0, 40.0)])
			r["LeftArm"].append([X, k.call(-20.0, 20.0, 25.0)])
			r["Spine1"].append([X, k.call(-16.0, 12.0, 18.0)])
			r["Spine1"].append([Y, k.call(26.0, -26.0, -34.0)])
			step = k.call(-0.06, 0.22, 0.26)
			squash = k.call(-0.04, 0.07, -0.08)
		"thrust":
			var reach: float = k.call(30.0, -60.0, -70.0)
			r["RightArm"].append([X, reach])
			r["RightHand"] = [[X, -reach]]
			r["LeftArm"].append([X, k.call(20.0, -55.0, -60.0)])
			r["Spine1"].append([X, k.call(-8.0, 14.0, 18.0)])
			r["Spine1"].append([Y, k.call(30.0, -24.0, -28.0)])
			step = k.call(-0.1, 0.34, 0.4)
			squash = k.call(-0.05, 0.08, -0.06)
		"throw":
			r["RightArm"].append([Z, k.call(25.0, 0.0, -10.0)])
			r["RightArm"].append([X, k.call(-150.0, -10.0, 60.0)])
			r["LeftArm"].append([X, k.call(-40.0, 10.0, 20.0)])
			r["Spine1"].append([X, k.call(-18.0, 14.0, 20.0)])
			r["Spine1"].append([Y, k.call(32.0, -26.0, -32.0)])
			step = k.call(-0.06, 0.12, 0.16)
			squash = k.call(-0.05, 0.07, -0.06)
		"shoot":
			var aim := _keys(a, [[0.0, 0.0], [0.12, 1.0], [0.8, 1.0], [1.0, 0.0]])
			r["LeftArm"].append([X, -43.0 * aim])
			r["RightArm"].append([X, -45.0 * aim])
			r["RightArm"].append([Y, _keys(a, [[0.0, 0.0], [STRIKE - 0.02, -60.0], [STRIKE + 0.04, 20.0], [0.6, 0.0]])])
			r["Spine1"].append([X, _keys(a, [[0.0, 0.0], [STRIKE, 0.0], [STRIKE + 0.06, -13.0], [0.7, 0.0]])])
			r["Spine1"].append([Y, 10.0 * aim])
			step = _keys(a, [[0.0, 0.0], [STRIKE, 0.0], [STRIKE + 0.06, -0.08], [0.8, 0.0]])
			squash = _keys(a, [[0.0, 0.0], [STRIKE - 0.02, -0.02], [STRIKE + 0.04, 0.03], [0.6, 0.0]])
		"cast":
			r["RightArm"].append([X, k.call(-110.0, -55.0, -50.0)])
			r["LeftArm"].append([X, k.call(-40.0, -75.0, -70.0)])
			r["Spine1"].append([X, k.call(-16.0, 12.0, 10.0)])
			r["Head"].append([X, k.call(-10.0, 6.0, 4.0)])
			step = k.call(-0.04, 0.12, 0.1)
			squash = k.call(-0.03, 0.08, -0.03)
		_:
			if w >= 0.5:
				for arm in ["LeftArm", "RightArm"]:
					r[arm].append([X, k.call(-110.0, 40.0, 45.0)])
				r["Spine1"].append([X, k.call(-18.0, 24.0, 26.0)])
				step = k.call(-0.05, 0.18, 0.2)
				squash = k.call(0.06, -0.12, -0.08)
			else:
				r["RightArm"].append([Z, k.call(35.0, -5.0, -15.0)])
				r["RightArm"].append([X, k.call(25.0, -45.0, -50.0)])
				r["RightArm"].append([Y, k.call(15.0, -30.0, -40.0)])
				r["Spine1"].append([Y, k.call(30.0, -30.0, -36.0)])
				step = k.call(-0.05, 0.2, 0.24)
				squash = k.call(-0.04, 0.06, -0.06)
	var amp := 1.0 + 0.4 * w
	var lunge := maxf(0.0, step) / 0.4
	var twist := 0.0
	for turn in r["Spine1"]:
		if turn[0] == Y:
			twist += turn[1]
	r["Head"].append([Y, -0.5 * twist])
	r["LeftUpLeg"] = [[X, -14.0 - 26.0 * lunge]]
	r["RightUpLeg"] = [[X, 10.0 + 18.0 * lunge]]
	r["LeftLeg"] = [[X, 14.0 + 14.0 * lunge + 10.0 * maxf(0.0, -squash) / 0.1]]
	r["RightLeg"] = [[X, 10.0 + 10.0 * maxf(0.0, -squash) / 0.1]]
	_squash(squash * amp)
	_apply(r, -0.02 - 0.03 * lunge + 0.15 * minf(0.0, squash))
	return step * height


# Eases between [time, value] keys.
func _keys(a: float, keys: Array) -> float:
	for i in range(1, keys.size()):
		if a <= keys[i][0]:
			return lerpf(keys[i - 1][1], keys[i][1], smoothstep(keys[i - 1][0], keys[i][0], a))
	return keys[-1][1]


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
