extends RefCounted

# Procedural poses for the Mixamo skeleton the rig factory produces. Rotations are written in the
# model's own frame (Y up, facing +Z) and converted to each bone's local space at its rest pose.

const BONES := ["LeftArm", "RightArm", "Spine1", "LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg"]
const X := Vector3.RIGHT
const Z := Vector3.BACK

var fit: Node3D
var skeleton: Skeleton3D
var height := 1.0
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
		for short in BONES + ["LeftHand", "RightHand"]:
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
		skeleton.set_bone_pose_rotation(_idx[short], (_rest_local[short] * delta).get_rotation_quaternion())
	fit.position.y = bob * height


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


func pose_attack(a: float) -> void:
	var windup := sin(PI * minf(a / 0.55, 1.0))
	var r := _arms_down()
	r["RightArm"].append([X, -110.0 * windup])
	r["Spine1"] = [[X, 10.0 * windup]]
	_apply(r, 0.0)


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
