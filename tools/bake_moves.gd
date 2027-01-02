extends SceneTree

# Bakes each unit's own idle, stance, run, attacks, abilities and death out of the shared clips, as tools/art/moves.json asks:
#   godot --headless --path . -s tools/bake_moves.gd -- <out dir> [faction/unit ...]
# Every frame is posed on the unit's rig and corrected before it is saved: hands close on what they hold, both hands
# hold a long weapon, and weapons and shields are turned until they clear the body and the ground.

const Cfg = preload("res://scripts/config.gd")
const Models = preload("res://scripts/models.gd")
const Rig = preload("res://tools/rig_pose.gd")

const RECIPES := "res://tools/art/moves.json"
const FPS := 30.0
const HEIGHT := 1.8
# The most of a wind-up kept before the blow, squeezed into Cfg.ATTACK_POINT so hits land on time.
const WINDUP := 0.24
const SETTLE := 0.3
# How long before the end of its clip a loosed weapon is ready again.
const RELOADED := 0.2
# How far a crossbow dips, in degrees, while it is spanned.
const RELOAD_DIP := 32.0
const UPPER := ["Spine", "Chest", "UpperChest", "Neck", "Head", "LeftShoulder", "LeftUpperArm", "LeftLowerArm",
	"LeftHand", "RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand"]

var recipes: Dictionary
var report := {}


func _init() -> void:
	await process_frame
	recipes = JSON.parse_string(FileAccess.get_file_as_string(RECIPES))
	var args := OS.get_cmdline_user_args()
	var units: Array = args.slice(1) if args.size() > 1 else recipes["units"].keys()
	for key in units:
		_bake(key, recipes["units"][key], args[0])
	quit()


func _bake(key: String, recipe: Dictionary, out: String) -> void:
	var made := Models.unit_model(key, HEIGHT)
	root.add_child(made[0])
	var rig := Rig.new(made[1], made[2])
	rig.two_handed = recipe.get("two_handed", false)
	rig.cover = recipe.get("cover", "")
	rig.padding = recipe.get("padding", 0.0)
	rig.long_robe = recipe.get("long_robe", false)
	rig.bulk = recipe.get("bulk", 0.0)
	rig.berth = recipe.get("berth", 0.0)
	rig.instead = recipe.get("instead", {})
	rig.stretch = recipe.get("stretch", 1.0)
	if recipe.has("elbow"):
		rig.elbow = Vector3(recipe["elbow"][0], recipe["elbow"][1], recipe["elbow"][2])
	rig.fists = recipe.get("fists", false)
	var lib := AnimationLibrary.new()
	var ready: Dictionary = recipe["ready"]
	_add(lib, rig, "Idle", _loop(rig, recipe["idle"]), true)
	_add(lib, rig, "Ready", _loop(rig, ready), true)
	_add(lib, rig, "Run", _loop(rig, recipe["run"]), true)
	lib.get_animation("Run").set_meta("stride", rig.stride(lib.get_animation("Run")) / HEIGHT)
	var rest := _sample(rig, ready, 0.0)
	for i in recipe["attacks"].size():
		_add(lib, rig, "Attack%d" % i, _strike(rig, recipe["attacks"][i], rest), false)
	for act in recipe.get("acts", {}):
		_add(lib, rig, act, _strike(rig, recipe["acts"][act], rest), false)
	_add(lib, rig, "Death", _strike(rig, recipe["death"], {}), false)
	if recipe["attacks"].any(func(a: String) -> bool: return recipes["strikes"][a].has("looses")):
		for name in lib.get_animation_list():
			if not name.ends_with("~"):
				var anim := lib.get_animation(name)
				rig.load_track(anim, Cfg.ATTACK_POINT if name.begins_with("Attack") else 0.0, anim.length - RELOADED)
	var path := "%s/%s.res" % [out, key]
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	ResourceSaver.save(lib, path, ResourceSaver.FLAG_COMPRESS)
	print("%s: %s" % [key, rig.report()])
	made[0].free()


# The poses of a looping clip. `spec` names its clip and may lay a second clip (or one frame of it, "arms_at") over
# the arms and torso, slow it, lean it or turn single bones.
func _loop(rig: Rig, spec: Dictionary) -> Array:
	var speed: float = spec.get("speed", 1.0)
	var length := rig.clip(spec["clip"]).length / speed
	var frames := []
	var count := int(round(length * FPS))
	for f in count + 1:
		frames.append(_sample(rig, spec, float(f % count) / count))
	return frames


func _sample(rig: Rig, spec: Dictionary, phase: float) -> Dictionary:
	var clip := rig.clip(spec["clip"])
	var pose := rig.sample(clip, phase * clip.length)
	if spec.has("arms"):
		var over := rig.clip(spec["arms"])
		var turns := maxf(1.0, round(clip.length / over.length))
		var at: float = spec.get("arms_at", fposmod(phase * turns, 1.0))
		pose = rig.blend(pose, rig.sample(over, at * over.length), spec.get("arms_weight", 1.0), UPPER)
	return rig.adjust(pose, spec)


# An attack: the wind-up squeezed so the blow lands at Cfg.ATTACK_POINT, the follow-through, then back to `rest`.
func _strike(rig: Rig, name: String, rest: Dictionary) -> Array:
	var s: Dictionary = recipes["strikes"][name]
	var clip := rig.clip(s["clip"])
	var hit: float = s["hit"]
	var from := maxf(s.get("from", 0.0), hit - WINDUP)
	var follow: float = s.get("follow", 0.6)
	var speed: float = s.get("speed", 1.0)
	var length := follow / speed + (Cfg.ATTACK_POINT if hit > 0.0 else 0.0)
	var frames := []
	for f in int(round(length * FPS)) + 1:
		var t := f / FPS
		var at := t * speed
		if hit > 0.0:
			at = lerpf(from, hit, pow(t / Cfg.ATTACK_POINT, 1.2)) if t < Cfg.ATTACK_POINT else hit + (t - Cfg.ATTACK_POINT) * speed
		var pose := rig.sample(clip, maxf(0.0, clip.length - at) if s.get("backwards", false) else minf(at, clip.length))
		if s.has("arms"):
			var over := rig.clip(s["arms"])
			pose = rig.blend(pose, rig.sample(over, clampf(at - hit + float(s["arms_hit"]), 0.0, over.length)), 1.0, UPPER)
		if s.has("then") and at > clip.length:
			pose = rig.sample(rig.clip(s["then"]), at - clip.length)
		pose = rig.adjust(pose, s)
		if s.has("limp"):
			pose["slack"] = smoothstep(0.5, 1.2, t)
		if s.has("twist"):
			rig.twist(pose, float(s["twist"]) * smoothstep(0.0, 0.9, t))
		if s.has("heaves"):
			pose["heft"] = [_heave(t), 1.0 - smoothstep(Cfg.ATTACK_POINT + 0.15, Cfg.ATTACK_POINT + 0.5, t)]
		if s.has("thrust"):
			pose["hold"][2] = float(s["thrust"]) * _jab(t)
		if s.has("to"):
			for i in 2:
				pose["hold"][i] = lerp(pose["hold"][i], Rig.HOLDS[s["to"]][i], maxf(0.0, _jab(t)))
		if s.has("shove") and pose.has("cover"):
			pose["cover"][2] = maxf(0.0, _jab(t))
		if pose.has("aim"):
			var reload := smoothstep(Cfg.ATTACK_POINT + 0.2, length - RELOADED, t)
			pose["aim"] = [RELOAD_DIP * smoothstep(0.0, 0.4, reload), _kick(t), reload]
		if not rest.is_empty():
			pose = rig.settle(pose, rest, smoothstep(length - SETTLE, length, t))
		frames.append(pose)
	return frames


# Where a heaved load is, from between the shoulders in arm lengths: from the belly, up behind the head, away forwards.
func _heave(t: float) -> Vector3:
	var u := clampf(t / Cfg.ATTACK_POINT, 0.0, 1.0)
	var thrown := Vector3(0, 0.55, 0.8)
	var at := Vector3(0, -0.35, 0.75).bezier_interpolate(Vector3(0, 0.7, 0.9), Vector3(0, 1.3, -0.3), thrown, u)
	return at.lerp(Vector3(0, -0.45, 0.75), smoothstep(Cfg.ATTACK_POINT, Cfg.ATTACK_POINT + 0.4, t))


# How far a thrust is out: drawn back, driven home at the blow, held, then recovered.
func _jab(t: float) -> float:
	if t < Cfg.ATTACK_POINT:
		return lerpf(-0.35, 1.0, pow(t / Cfg.ATTACK_POINT, 2.0))
	return 1.0 - smoothstep(Cfg.ATTACK_POINT + 0.12, Cfg.ATTACK_POINT + 0.5, t)


# How hard a shot recoils: at once, then easing off.
func _kick(t: float) -> float:
	return 0.0 if t < Cfg.ATTACK_POINT else 1.0 - smoothstep(Cfg.ATTACK_POINT + 0.06, Cfg.ATTACK_POINT + 0.35, t)


func _add(lib: AnimationLibrary, rig: Rig, name: String, frames: Array, looping: bool) -> void:
	var anim := rig.solve(name, frames, FPS, looping)
	anim.loop_mode = Animation.LOOP_LINEAR if looping else Animation.LOOP_NONE
	lib.add_animation(name, anim)
	if name.begins_with("Attack"):
		lib.add_animation(name + "~", anim)
