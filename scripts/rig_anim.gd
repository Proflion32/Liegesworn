extends RefCounted

const Cloth = preload("res://scripts/cloth.gd")

# Plays a unit's own baked moves (tools/bake_moves.gd) and hangs its cloth.

const MOVES := "res://anim/units/%s.res"
const FADE := 0.15
const ATTACK_FADE := 0.06
# How deep into the palm a handle sits, in metres.
const PALM := 0.03

var skeleton: Skeleton3D
var player: AnimationPlayer
# The unit's one skinned mesh.
var body: MeshInstance3D
var faction := ""
var combo := 0
var attacks := 0
var attack_time := 0.5
# The file of the weapon in its right hand.
var weapon := ""
# Heights travelled per run cycle.
var stride := 1.0
var _swung := -1


func _init(key: String, fit: Node3D, skel: Skeleton3D) -> void:
	skeleton = skel
	faction = key.get_slice("/", 0)
	body = skel.find_children("*", "MeshInstance3D", false, false)[0]
	player = AnimationPlayer.new()
	fit.get_child(0).add_child(player)
	player.root_node = NodePath("..")
	var moves: AnimationLibrary = load(MOVES % key)
	player.add_animation_library("", moves)
	while moves.has_animation("Attack%d" % attacks):
		attacks += 1
	stride = moves.get_animation("Run").get_meta("stride")
	player.play("Idle")
	player.seek(randf() * player.current_animation_length, true)
	Cloth.dress(skeleton)


func _loop(clip: String) -> void:
	if player.current_animation != clip:
		player.play(clip, FADE)


func pose_idle() -> void:
	_loop("Idle")


func pose_ready() -> void:
	_loop("Ready")


# `travelled` is the distance run in body heights, so the feet keep pace with the ground.
func pose_run(travelled: float) -> void:
	_loop("Run")
	player.seek(fposmod(travelled / stride, 1.0) * player.current_animation_length)


# Starts the next attack of the combo and sets attack_time to how long it takes.
func pose_attack() -> void:
	if _swung == combo:
		return
	_swung = combo
	var clip := "Attack%d" % (combo % attacks)
	player.play(clip + ("~" if player.current_animation == clip else ""), ATTACK_FADE)
	attack_time = player.current_animation_length


func pose_dead() -> void:
	if player.assigned_animation != "Death":
		player.play("Death", ATTACK_FADE)


# Where the right hand is, for missiles to leave from.
func hand() -> Vector3:
	return (skeleton.get_node("RightHeld") as Node3D).global_position


# Where a handle sits in a hand, in the hand bone's frame.
static func palm(skel: Skeleton3D, side: String) -> Vector3:
	return skel.get_bone_rest(skel.find_bone(side + "MiddleProximal")).origin + Vector3(0, 0, PALM)


# Fixes `model` to a hand. With the arm hanging, a hand's Y runs down the fingers, its Z out of the palm, and its X
# along the right thumb or away from the left one.
static func attach(skel: Skeleton3D, side: String, model: Node3D, held: Transform3D) -> void:
	var att := BoneAttachment3D.new()
	att.name = side + "Held"
	att.bone_name = side + "Hand"
	skel.add_child(att)
	model.name = "Model"
	att.add_child(model)
	model.transform = held
