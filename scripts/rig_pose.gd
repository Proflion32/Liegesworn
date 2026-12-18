extends RefCounted

const Cfg = preload("res://scripts/config.gd")

# Procedural poses for the Mixamo skeleton the rig factory produces. Rotations are written in the
# model's own frame (Y up, facing +Z) and converted to each bone's local space at its rest pose.
# Negative X raises a limb forward; on the spine and head, negative X leans forward.

const BONES := ["Hips", "LeftArm", "RightArm", "Spine1", "Head", "LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg", "RightHand"]
# Rigs whose rest pose leans further than this are stood upright at the hips.
const MAX_LEAN := 5.0
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const ATTACK_TIME := 0.5
const STRIKE := Cfg.ATTACK_POINT / ATTACK_TIME
# Attack moves per weapon; a list alternates as a combo and "*" mirrors a move to the other side.
const WEAPON_MOVES := {"sword": ["slash", "backslash"], "dagger": ["stab"], "axe": ["chop"], "pickaxe": ["chop"],
	"club": ["bonk"], "mallet": ["bonk"], "drumstick": ["bonk"], "hammer": ["smash"], "maul": ["smash"],
	"scythe": ["reap"], "spear": ["thrust"], "pike": ["pike"], "lance": ["lance"], "bow": ["bow"],
	"crossbow": ["crossbow"], "sling": ["sling"], "javelin": ["javelin"], "bomb": ["lob"], "boulder": ["heave"],
	"staff": ["cast"], "lantern": ["beacon"]}
const STANCES := {"bow": "shoot", "crossbow": "shoot", "staff": "cast", "lantern": "cast", "pike": "twohand",
	"maul": "twohand", "scythe": "twohand", "boulder": "twohand"}
# What a ranged move becomes when the target is within reach.
const CLOSE_MOVES := {"cast": "staff_swing", "beacon": "bonk"}
# Each channel is [coil, strike, past] offsets from the stance, or explicit [time, value] keys.
const MOVES := {
	"slash": {"RightArm:Z": [40.0, -10.0, -25.0], "RightArm:X": [-120.0, 20.0, 55.0], "RightArm:Y": [-30.0, 30.0, 50.0],
		"LeftArm:X": [-15.0, 15.0, 20.0], "Spine1:X": [12.0, -14.0, -18.0], "Spine1:Y": [28.0, -26.0, -34.0],
		"step": [-0.05, 0.2, 0.24], "squash": [-0.03, 0.06, -0.07]},
	"backslash": {"RightArm:Y": [45.0, -40.0, -55.0], "RightArm:X": [-40.0, -70.0, -60.0], "RightArm:Z": [-20.0, 20.0, 30.0],
		"Spine1:Y": [-30.0, 28.0, 34.0], "Spine1:X": [4.0, -8.0, -10.0], "step": [-0.03, 0.18, 0.2], "squash": [-0.02, 0.05, -0.05]},
	"chop": {"RightArm:X": [-150.0, 30.0, 60.0], "RightArm:Z": [20.0, 0.0, -5.0], "RightArm:Y": [-10.0, 15.0, 20.0],
		"LeftArm:X": [-60.0, 10.0, 20.0], "Spine1:X": [20.0, -22.0, -26.0], "Spine1:Y": [15.0, -12.0, -15.0],
		"step": [-0.06, 0.2, 0.22], "squash": [0.03, -0.1, -0.06]},
	"bonk": {"RightArm:X": [-130.0, 15.0, 25.0], "RightArm:Z": [15.0, 0.0, -5.0], "Spine1:X": [12.0, -18.0, -16.0],
		"step": [-0.03, 0.15, 0.15], "squash": [0.03, -0.08, -0.04]},
	"smash": {"RightArm:X": [-160.0, 40.0, 45.0], "LeftArm:X": [-160.0, 40.0, 45.0], "Spine1:X": [22.0, -28.0, -30.0],
		"step": [-0.08, 0.22, 0.24], "squash": [0.06, -0.14, -0.08]},
	"reap": {"RightArm:Y": [60.0, -50.0, -75.0], "RightArm:X": [-60.0, -70.0, -60.0], "LeftArm:Y": [40.0, -40.0, -60.0],
		"LeftArm:X": [-50.0, -60.0, -50.0], "Spine1:Y": [40.0, -40.0, -55.0], "Spine1:X": [0.0, -6.0, -8.0],
		"step": [-0.02, 0.12, 0.14], "squash": [-0.02, 0.04, -0.04]},
	"stab": {"RightArm:X": [[0.0, 0.0], [0.1, 20.0], [0.17, -60.0], [0.23, -10.0], [0.3, -70.0], [0.45, -55.0], [1.0, 0.0]],
		"Spine1:Y": [[0.0, 0.0], [0.1, 15.0], [0.17, -12.0], [0.23, 6.0], [0.3, -15.0], [1.0, 0.0]],
		"step": [[0.0, 0.0], [0.17, 0.12], [0.23, 0.05], [0.3, 0.2], [1.0, 0.0]],
		"squash": [[0.0, 0.0], [0.17, 0.03], [0.23, -0.02], [0.3, 0.04], [1.0, 0.0]]},
	"thrust": {"RightArm:X": [30.0, -60.0, -70.0], "RightHand:X": [20.0, 110.0, 120.0], "LeftArm:X": [20.0, -55.0, -60.0],
		"Spine1:X": [8.0, -14.0, -18.0], "Spine1:Y": [30.0, -24.0, -28.0], "step": [-0.1, 0.34, 0.4],
		"squash": [-0.05, 0.08, -0.06]},
	"pike": {"RightArm:X": [35.0, -50.0, -55.0], "LeftArm:X": [35.0, -50.0, -55.0], "RightHand:X": [20.0, 105.0, 110.0],
		"Spine1:X": [10.0, -16.0, -20.0], "Spine1:Y": [20.0, -10.0, -12.0], "step": [-0.12, 0.4, 0.46],
		"squash": [-0.05, 0.08, -0.05]},
	"lance": {"RightArm:X": [-20.0, -50.0, -55.0], "RightHand:X": [60.0, 95.0, 100.0], "Spine1:X": [-10.0, -22.0, -24.0], "Spine1:Y": [20.0, -10.0, -12.0],
		"step": [-0.1, 0.5, 0.55], "squash": [-0.05, 0.08, -0.04]},
	"shield_bash": {"LeftArm:X": [-20.0, -95.0, -90.0], "LeftArm:Y": [25.0, -5.0, -10.0], "Spine1:Y": [-30.0, 25.0, 30.0],
		"Spine1:X": [6.0, -10.0, -12.0], "step": [-0.06, 0.3, 0.3], "squash": [-0.04, 0.07, -0.05]},
	"staff_swing": {"RightArm:Y": [40.0, -40.0, -50.0], "RightArm:X": [-70.0, -70.0, -60.0], "LeftArm:Y": [40.0, -40.0, -50.0],
		"LeftArm:X": [-70.0, -70.0, -60.0], "Spine1:Y": [30.0, -30.0, -35.0], "step": [-0.03, 0.15, 0.16],
		"squash": [-0.02, 0.05, -0.04]},
	"cast": {"RightArm:X": [-120.0, -60.0, -55.0], "LeftArm:X": [-30.0, -85.0, -80.0], "Spine1:X": [14.0, -10.0, -8.0],
		"Head:X": [10.0, -6.0, -4.0], "step": [-0.03, 0.1, 0.08], "squash": [0.04, 0.06, -0.02]},
	"beacon": {"RightArm:X": [-120.0, -160.0, -150.0], "LeftArm:X": [-20.0, -70.0, -60.0], "Spine1:X": [12.0, 16.0, 10.0],
		"squash": [0.03, 0.08, 0.0]},
	"bow": {"LeftArm:X": [[0.0, 0.0], [0.12, -43.0], [0.8, -43.0], [1.0, 0.0]],
		"RightArm:X": [[0.0, 0.0], [0.12, -45.0], [0.8, -45.0], [1.0, 0.0]],
		"RightArm:Y": [[0.0, 0.0], [0.28, -60.0], [0.34, 20.0], [0.6, 0.0]],
		"Spine1:X": [[0.0, 0.0], [0.3, 0.0], [0.36, 13.0], [0.7, 0.0]], "Spine1:Y": [[0.0, 0.0], [0.12, 10.0], [0.8, 10.0], [1.0, 0.0]],
		"step": [[0.0, 0.0], [0.3, 0.0], [0.36, -0.08], [0.8, 0.0]], "squash": [[0.0, 0.0], [0.28, -0.02], [0.34, 0.03], [0.6, 0.0]]},
	"crossbow": {"LeftArm:X": [[0.0, 0.0], [0.15, -45.0], [0.3, -45.0], [0.36, -60.0], [0.8, -45.0], [1.0, 0.0]],
		"RightArm:X": [[0.0, 0.0], [0.15, -50.0], [0.3, -50.0], [0.36, -65.0], [0.8, -50.0], [1.0, 0.0]],
		"Spine1:X": [[0.0, 0.0], [0.3, 0.0], [0.36, 10.0], [0.7, 0.0]], "Head:X": [[0.0, 0.0], [0.15, -8.0], [0.8, -8.0], [1.0, 0.0]],
		"step": [[0.0, 0.0], [0.3, 0.0], [0.36, -0.1], [0.8, 0.0]], "squash": [[0.0, 0.0], [0.3, 0.0], [0.36, -0.03], [0.6, 0.0]]},
	"sling": {"RightArm:X": [[0.0, 0.0], [0.06, -150.0], [0.12, -130.0], [0.18, -165.0], [0.24, -135.0], [0.3, -60.0], [0.42, -40.0], [1.0, 0.0]],
		"RightArm:Z": [[0.0, 0.0], [0.06, 15.0], [0.12, -15.0], [0.18, 15.0], [0.24, -15.0], [0.3, 0.0], [1.0, 0.0]],
		"Spine1:Y": [[0.0, 0.0], [0.24, 25.0], [0.3, -20.0], [0.5, -25.0], [1.0, 0.0]],
		"step": [[0.0, 0.0], [0.24, -0.03], [0.3, 0.12], [1.0, 0.0]], "squash": [[0.0, 0.0], [0.3, 0.04], [0.42, -0.03], [1.0, 0.0]]},
	"javelin": {"RightArm:X": [-170.0, -30.0, 40.0], "RightArm:Z": [15.0, 0.0, -10.0], "LeftArm:X": [-70.0, 20.0, 30.0],
		"Spine1:Y": [40.0, -30.0, -38.0], "Spine1:X": [15.0, -16.0, -22.0], "step": [-0.12, 0.25, 0.3],
		"squash": [-0.04, 0.07, -0.06]},
	"lob": {"RightArm:X": [50.0, -110.0, -120.0], "Spine1:X": [-12.0, 8.0, 10.0], "step": [-0.04, 0.1, 0.1],
		"squash": [-0.05, 0.05, 0.0]},
	"heave": {"RightArm:X": [-175.0, -60.0, -20.0], "LeftArm:X": [-175.0, -60.0, -20.0], "Spine1:X": [24.0, -24.0, -28.0],
		"step": [-0.06, 0.18, 0.2], "squash": [0.06, -0.06, -0.08]},
	"punch": {"RightArm:Z": [35.0, -5.0, -15.0], "RightArm:X": [25.0, -45.0, -50.0], "RightArm:Y": [15.0, -30.0, -40.0],
		"Spine1:Y": [30.0, -30.0, -36.0], "step": [-0.05, 0.2, 0.24], "squash": [-0.04, 0.06, -0.06]},
	"slam": {"RightArm:X": [-110.0, 40.0, 45.0], "LeftArm:X": [-110.0, 40.0, 45.0], "Spine1:X": [18.0, -24.0, -26.0],
		"step": [-0.05, 0.18, 0.2], "squash": [0.06, -0.12, -0.08]},
	"claw": {"RightArm:X": [-90.0, -40.0, -20.0], "RightArm:Y": [-40.0, 45.0, 55.0], "RightArm:Z": [20.0, -20.0, -30.0],
		"Spine1:Y": [25.0, -25.0, -30.0], "Spine1:X": [-6.0, -14.0, -16.0], "step": [-0.05, 0.28, 0.3],
		"squash": [-0.04, 0.06, -0.05]},
	"pinch": {"RightArm:Y": [-60.0, 50.0, 55.0], "LeftArm:Y": [60.0, -50.0, -55.0], "RightArm:X": [-90.0, -85.0, -80.0],
		"LeftArm:X": [-90.0, -85.0, -80.0], "Spine1:X": [10.0, -14.0, -12.0], "step": [-0.04, 0.2, 0.2],
		"squash": [0.05, -0.08, -0.04]},
	"gore": {"Spine1:X": [-45.0, 30.0, 35.0], "Head:X": [-30.0, 35.0, 35.0], "RightArm:X": [40.0, 25.0, 25.0],
		"LeftArm:X": [40.0, 25.0, 25.0], "step": [-0.1, 0.42, 0.46], "squash": [-0.1, 0.12, -0.06]},
	"headbutt": {"Spine1:X": [-20.0, 10.0, 8.0], "Head:X": [-15.0, 15.0, 10.0], "step": [-0.04, 0.3, 0.25],
		"squash": [-0.12, 0.12, -0.08]},
	"spores": {"RightArm:Z": [-30.0, 50.0, 40.0], "LeftArm:Z": [30.0, -50.0, -40.0], "RightArm:X": [-20.0, -80.0, -70.0],
		"LeftArm:X": [-20.0, -80.0, -70.0], "Spine1:X": [-16.0, 20.0, 14.0], "squash": [-0.16, 0.18, -0.06]},
	"wisp": {"RightArm:X": [-120.0, -95.0, -90.0], "LeftArm:X": [-120.0, -95.0, -90.0], "Spine1:X": [16.0, -14.0, -10.0],
		"step": [-0.04, 0.16, 0.14], "squash": [0.08, 0.1, -0.02]},
}
const AXES := {"X": X, "Y": Y, "Z": Z}

var fit: Node3D
var skeleton: Skeleton3D
var height := 1.0
var moves: Array = ["punch", "punch*"]
var stance := "punch"
var combo := 0
var close := false
var weight := 0.0
var blend := 1.0
var _pose := {}
var _bob := 0.0
var _to_skel: Basis
var _from_skel: Basis
var _idx := {}
var _rest_local := {}
var _rest_global := {}
var _upright := 0.0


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


# Turns the hips so the head sits over them, for rigs whose rest pose leans.
func stand_upright() -> void:
	if not (_idx.has("Hips") and _idx.has("Head")):
		return
	var hips := skeleton.get_bone_global_rest(_idx["Hips"]).origin
	var head := skeleton.get_bone_global_rest(_idx["Head"]).origin
	var v := _from_skel * (head - hips)
	var lean := rad_to_deg(atan2(v.z, v.y))
	if absf(lean) >= MAX_LEAN:
		_upright = -lean
		_apply({}, 0.0)


func set_height(h: float) -> void:
	height = h


# Takes its attacks from the weapon in the main hand; a shield adds a bash to the combo.
func arm(kind: String, main_hand: bool) -> void:
	if kind == "shield":
		moves.append("shield_bash")
		if stance == "melee" or stance == "punch":
			stance = "shield"
		return
	if not main_hand and stance != "punch":
		return
	var bash := moves.has("shield_bash")
	moves = WEAPON_MOVES.get(kind, ["punch"]).duplicate()
	if bash:
		moves.append("shield_bash")
	stance = STANCES.get(kind, "shield" if bash else "melee")


func is_ranged_move() -> bool:
	return CLOSE_MOVES.has(moves[0])


func _apply(rots: Dictionary, bob: float) -> void:
	for short in BONES:
		if not _idx.has(short):
			continue
		var r := Basis(X, deg_to_rad(_upright)) if short == "Hips" else Basis()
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
	r["Spine1"] = [[X, -2.5 * s], [Z, 1.5 * sin(t * 0.9)]]
	r["Head"] = [[X, 1.5 * s]]
	_squash(0.006 * s)
	_apply(r, 0.008 * (1.0 + s))


# `t` is the time since death: a stagger back, then a limp body for the fall.
func pose_dead(t := 1.0) -> void:
	var r := _arms_down()
	var jolt := _keys(t, [[0.0, 0.0], [0.1, 1.0], [0.3, 0.0]])
	r["LeftArm"].append([X, -40.0 - 50.0 * jolt])
	r["RightArm"].append([X, -55.0 - 50.0 * jolt])
	r["Spine1"] = [[X, -18.0 + 38.0 * jolt]]
	r["Head"] = [[X, 25.0 * jolt]]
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
	r["Spine1"] = [[X, -4.0 - 2.0 * weight], [Y, -6.0 * s], [Z, 3.0 * weight * s]]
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
	match stance:
		"shoot":
			r["LeftArm"].append([X, -45.0])
			r["RightArm"].append([X, -35.0])
		"twohand":
			r["RightArm"].append([X, -55.0 - 4.0 * s])
			r["LeftArm"].append([X, -55.0 - 4.0 * s])
			r["LeftArm"].append([Y, 25.0])
		"shield":
			r["RightArm"].append([X, -50.0 - 5.0 * s])
			r["LeftArm"].append([X, -65.0])
			r["LeftArm"].append([Y, 15.0])
		"cast":
			r["RightArm"].append([X, -40.0 - 4.0 * s])
			r["LeftArm"].append([X, -25.0])
		"punch":
			r["LeftArm"].append([X, -70.0 - 5.0 * s])
			r["RightArm"].append([X, -60.0 + 5.0 * s])
		_:
			r["RightArm"].append([X, -50.0 - 5.0 * s])
			r["LeftArm"].append([X, -30.0])
	r["Spine1"] = [[X, -6.0 - 2.0 * weight], [Y, 8.0]]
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
	var name: String = moves[combo % moves.size()]
	var mirror := name.ends_with("*")
	name = name.trim_suffix("*")
	if close:
		name = CLOSE_MOVES.get(name, name)
	var step := 0.0
	var squash := 0.0
	var move: Dictionary = MOVES[name]
	for channel in move:
		var spec: Array = move[channel]
		var keys: Array = spec if spec[0] is Array else [[0.0, 0.0], [coil, spec[0]], [STRIKE, spec[1]], [past, spec[2]], [1.0, 0.0]]
		var value := _keys(a, keys)
		match channel:
			"step":
				step = value
			"squash":
				squash = value
			_:
				var bone: String = channel.get_slice(":", 0)
				var axis: String = channel.get_slice(":", 1)
				if mirror:
					bone = bone.replace("Right", "#").replace("Left", "Right").replace("#", "Left")
					if axis != "X":
						value = -value
				if not r.has(bone):
					r[bone] = []
				r[bone].append([AXES[axis], value])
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
