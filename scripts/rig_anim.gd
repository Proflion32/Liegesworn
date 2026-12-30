extends RefCounted

const Cloth = preload("res://scripts/cloth.gd")

# Plays a unit's moves. People have theirs baked beside the model (tools/bake_moves.gd) and wear cloth; creatures bring
# theirs along (tools/art/build_creatures.py) and trot before they gallop.

const MOVES := "res://anim/units/%s.res"
const FADE := 0.15
const GESTURE_SHOWN := 0.65
const ATTACK_FADE := 0.06
# The share of its galloping pace above which a creature breaks into a gallop.
const BREAK_INTO := 0.55
const LOOPS := ["Idle", "Ready", "Walk", "Run"]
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
# The ability gesture to play in place of the next attack, if the unit has one: "Shout", "Guard" or "Leap".
var act := ""
# The file of the weapon in its right hand.
var weapon := ""
# Heights travelled per cycle, by clip, and in the gait now playing.
var strides := {}
var stride := 1.0
var _swung := -1


func _init(key: String, fit: Node3D, skel: Skeleton3D) -> void:
	skeleton = skel
	faction = key.get_slice("/", 0)
	body = skel.find_children("*", "MeshInstance3D", false, false)[0]
	var own := fit.find_children("*", "AnimationPlayer", true, false)
	if own.is_empty():
		_add_baked_moves(key, fit.get_child(0))
	else:
		_use_own_moves(own[0], fit.get_child(0))
	while player.has_animation("Attack%d" % attacks):
		attacks += 1
	player.play("Idle")
	player.seek(randf() * player.current_animation_length, true)
	Cloth.dress(skeleton)


func _add_baked_moves(key: String, model: Node) -> void:
	player = AnimationPlayer.new()
	model.add_child(player)
	player.root_node = NodePath("..")
	player.add_animation_library("", load(MOVES % key))
	strides = {"Run": player.get_animation("Run").get_meta("stride")}


func _use_own_moves(theirs: AnimationPlayer, model: Node) -> void:
	player = theirs
	for clip: String in LOOPS:
		player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	var marked := [model] + model.find_children("*", "Node3D", true, false)
	strides = marked.filter(func(n: Node) -> bool: return n.has_meta("extras"))[0].get_meta("extras")["strides"]


func _loop(clip: String) -> void:
	if player.current_animation != clip:
		player.play(clip, FADE)


func pose_idle() -> void:
	_loop("Idle")


func pose_ready() -> void:
	_loop("Ready")


# `travelled` is the distance run in body heights and `pace` the speed in heights a second, so the feet keep up with the ground.
func pose_run(travelled: float, pace := INF) -> void:
	var clip := "Run"
	if strides.has("Walk") and pace < BREAK_INTO * float(strides["Run"]) / player.get_animation("Run").length:
		clip = "Walk"
	stride = strides[clip]
	_loop(clip)
	player.seek(fposmod(travelled / stride, 1.0) * player.current_animation_length)


# Starts the next attack of the combo, or the gesture asked for, and sets attack_time to how long it takes.
func pose_attack() -> void:
	if _swung == combo:
		return
	_swung = combo
	var clip := act if player.has_animation(act) else "Attack%d" % (combo % attacks)
	act = ""
	player.play(clip + ("~" if player.current_animation == clip and clip.begins_with("Attack") else ""), ATTACK_FADE)
	attack_time = player.current_animation_length


# Whether a shout or a guard is still being shown, which the next blow should not cut short.
func gesturing() -> bool:
	var clip := act if act != "" else String(player.current_animation)
	if not clip in ["Shout", "Guard"] or not player.has_animation(clip):
		return false
	return act != "" or player.current_animation_position < player.current_animation_length * GESTURE_SHOWN


func pose_dead() -> void:
	if player.assigned_animation != "Death":
		player.play("Death", ATTACK_FADE)


# Where missiles leave from: the right hand, or a creature's brow.
func hand() -> Vector3:
	if not skeleton.has_node("RightHeld"):
		return skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone("Head")).origin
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
