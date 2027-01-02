extends SpringBoneSimulator3D

# Swings the bone chains of capes, robes and long hair, and keeps them outside the body. Chains are named
# <part><column>_<link>, so Cape1_0 heads the second column of a cape.

# Stiffness, drag, gravity and thickness of each part.
const PARTS := {"Cape": [1.2, 0.6, 0.5, 0.03], "CapePlate": [2.0, 0.75, 1.0, 0.13], "Robe": [2.2, 0.55, 0.6, 0.025], "RobeLong": [7.0, 0.6, 0.6, 0.04],
	"Skirt": [2.2, 0.55, 0.6, 0.065], "SkirtPlate": [2.2, 0.6, 0.8, 0.11], "Hair": [1.2, 0.4, 0.5, 0.02]}
# Capsules that follow the body: bone, the bone at the far end, radius.
const LIMBS := [["LeftUpperLeg", "LeftLowerLeg", 0.105], ["RightUpperLeg", "RightLowerLeg", 0.105],
	["LeftLowerLeg", "LeftFoot", 0.085], ["RightLowerLeg", "RightFoot", 0.085], ["Hips", "Chest", 0.13],
	["Chest", "Neck", 0.15], ["LeftUpperArm", "LeftLowerArm", 0.06], ["RightUpperArm", "RightLowerArm", 0.06]]
# A cape never swings past the wearer's shoulder blades to the front.
const BACK := ["UpperChest", -0.1]
const WIND := Vector3(0.12, 0.0, 0.05)

var _seed := randf() * 100.0


# Adds the simulator to `skeleton`, if it wears anything loose.
static func dress(skeleton: Skeleton3D) -> void:
	var chains := []
	for b in skeleton.get_bone_count():
		var part := skeleton.get_bone_name(b).rstrip("0123456789").trim_suffix("_").rstrip("0123456789")
		if PARTS.has(part) and skeleton.get_bone_name(b).ends_with("_0"):
			chains.append([b, part])
	if chains.is_empty():
		return
	var cloth: SpringBoneSimulator3D = new()
	skeleton.add_child(cloth)
	cloth._hang(skeleton, chains)


func _hang(skeleton: Skeleton3D, chains: Array) -> void:
	setting_count = chains.size()
	for i in chains.size():
		var end: int = chains[i][0]
		while not skeleton.get_bone_children(end).is_empty():
			end = skeleton.get_bone_children(end)[0]
		var feel: Array = PARTS[chains[i][1]]
		set_root_bone(i, chains[i][0])
		set_end_bone(i, end)
		set_stiffness(i, feel[0])
		set_drag(i, feel[1])
		set_gravity(i, feel[2])
		set_radius(i, feel[3])
		set_enable_all_child_collisions(i, true)
	var back := SpringBoneCollisionPlane3D.new()
	add_child(back)
	back.bone_name = BACK[0]
	back.position_offset = Vector3(0, 0, BACK[1])
	back.rotation_offset = Quaternion(Vector3.UP, Vector3.FORWARD)
	for i in chains.size():
		if not chains[i][1].begins_with("Cape"):
			set_exclude_collision_count(i, 1)
			set_exclude_collision_path(i, 0, get_path_to(back))
	var ground := SpringBoneCollisionPlane3D.new()
	add_child(ground)
	for limb in LIMBS:
		var from := skeleton.find_bone(limb[0])
		var to := skeleton.get_bone_global_rest(from).affine_inverse() * skeleton.get_bone_global_rest(skeleton.find_bone(limb[1])).origin
		var capsule := SpringBoneCollisionCapsule3D.new()
		add_child(capsule)
		capsule.bone = from
		capsule.radius = limb[2]
		capsule.height = to.length() + 2.0 * float(limb[2])
		capsule.position_offset = to / 2.0
		capsule.rotation_offset = Quaternion(Vector3.UP, to.normalized())


func _process(_delta: float) -> void:
	var t := Time.get_ticks_msec() / 1000.0 + _seed
	external_force = WIND * (0.6 + 0.6 * sin(t * 1.3) + 0.3 * sin(t * 3.7))
