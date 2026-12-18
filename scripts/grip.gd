extends SkeletonModifier3D

# Closes the fingers of the hands that hold something, after the animation has posed the arm.

const FINGERS := ["Index", "Middle", "Ring", "Little"]
const JOINTS := ["Proximal", "Intermediate", "Distal"]
const CURL := [70.0, 85.0, 60.0]
const THUMB := [["ThumbMetacarpal", 25.0], ["ThumbProximal", 35.0], ["ThumbDistal", 30.0]]
const AXIS := Vector3.RIGHT

var _bones: Array[Array] = []


func hold(skeleton: Skeleton3D, side: String) -> void:
	for f in FINGERS:
		for j in JOINTS.size():
			_add(skeleton, side + f + JOINTS[j], CURL[j])
	for t in THUMB:
		_add(skeleton, side + t[0], t[1])


func _add(skeleton: Skeleton3D, bone: String, degrees: float) -> void:
	var b := skeleton.find_bone(bone)
	if b >= 0:
		_bones.append([b, Quaternion(AXIS, deg_to_rad(degrees))])


func _process_modification() -> void:
	var skeleton := get_skeleton()
	for entry in _bones:
		skeleton.set_bone_pose_rotation(entry[0], skeleton.get_bone_rest(entry[0]).basis.get_rotation_quaternion() * entry[1])
