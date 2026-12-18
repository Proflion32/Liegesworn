extends RefCounted

const RigAnim = preload("res://scripts/rig_anim.gd")

const ROOT := "res://assets/"
const HEROES := {
	"bastion": {"tank": "warden", "melee": "captain", "ranged": "archer", "bruiser": "knight", "mage": "lightcaller"},
	"horde": {"tank": "grunt", "melee": "warchief", "ranged": "slinger", "bruiser": "bruiser", "mage": "bonemender"},
	"covenant": {"tank": "golem", "melee": "commander", "ranged": "archer", "bruiser": "footsoldier", "mage": "healer"},
}
const HERO_HEIGHT := {
	"bastion/warden": 2.25, "bastion/captain": 2.0, "bastion/archer": 1.8, "bastion/knight": 2.45,
	"bastion/lightcaller": 1.95, "horde/grunt": 2.35, "horde/warchief": 2.3, "horde/slinger": 1.85,
	"horde/bruiser": 2.5, "horde/bonemender": 1.9, "covenant/footsoldier": 2.0, "covenant/commander": 2.05,
	"covenant/archer": 1.8, "covenant/golem": 2.7, "covenant/healer": 1.85,
}
const LEVY_HEIGHT := {"bastion": 1.2, "horde": 1.3, "covenant": 1.25}
# Weapon length as a fraction of the wielder's height, which hand holds it, how far up the grip sits,
# and, for those not held through the fist, the tilt from straight up towards the front and away from the body
# while the arm hangs (degrees).
const WEAPONS := {
	"sword": [0.4, "R", 0.12, 80.0, 10.0], "dagger": [0.22, "R", 0.15, 85.0, 10.0], "axe": [0.45, "R", 0.15, 75.0, 10.0],
	"club": [0.35, "R", 0.15, 75.0, 10.0], "hammer": [0.45, "R", 0.15, 75.0, 10.0], "maul": [0.5, "R", 0.2, 70.0, 10.0],
	"pickaxe": [0.4, "R", 0.15, 75.0, 10.0], "mallet": [0.3, "L", 0.15, 75.0, -10.0], "drumstick": [0.2, "R", 0.2, 70.0, 10.0],
	"scythe": [0.7, "R", 0.4, 70.0, 10.0], "spear": [0.75, "R", 0.4, 90.0, 5.0], "pike": [0.85, "R", 0.4, 90.0, 5.0],
	"lance": [0.95, "R", 0.35, 90.0, 5.0], "javelin": [0.6, "R", 0.4, 90.0, 5.0],
	"crossbow": [0.4, "R", 0.35, 0.0, 0.0], "staff": [0.65, "R", 0.4, 5.0, 12.0], "lantern": [0.55, "R", 0.45, 5.0, 15.0],
	"sling": [0.25, "R", 0.9, 0.0, 0.0], "shield": [0.3, "L", 0.5, 0.0, 0.0], "bomb": [0.16, "R", 0.5, 0.0, 0.0],
	"boulder": [0.24, "R", 0.5, 0.0, 0.0],
}

# Handles pass through the closed fist; shafts for thrusting, and the crossbow like a pistol, point along the
# fingers.
const FIST := ["sword", "dagger", "axe", "club", "hammer", "maul", "pickaxe", "mallet", "drumstick", "scythe", "javelin"]
const THRUST := ["spear", "pike", "lance", "crossbow"]
const HEAVY := ["shieldbearer", "charger", "catknight", "ravager", "hurler", "drummer", "knight", "bruiser",
	"golem", "pond-toad", "mossback", "stag-beetle-brute", "shellback-crab"]
# Attacks, idle and walk for units that fight without weapons.
const CREATURES := {"briar-wolf": [["Zombie_Scratch"], "Zombie_Idle", "Zombie_Walk_Fwd"],
	"thornling": [["Zombie_Scratch"], "Zombie_Idle", "Zombie_Walk_Fwd"], "pond-toad": [["Sword_Attack"], "Idle", "Walk"],
	"mossback": [["Sword_Attack"], "Idle", "Walk"], "golem": [["Sword_Attack"], "Idle", "Walk"],
	"shellback-crab": [["Melee_Hook"], "Idle", "Walk"], "stag-beetle-brute": [["Shield_Dash"], "Idle", "Walk"],
	"toadstool-sprout": [["Shield_Dash"], "Idle", "Walk"], "puffcap-caller": [["Spell_Simple_Shoot"], "Idle", "Walk"],
	"lantern-wisp": [["Spell_Simple_Shoot"], "Idle", "Walk"]}
const BORROWED := {"bastion/levy": "bastion/pikeman-pike.glb", "horde/levy": "horde/brawler-axe.glb",
	"covenant/levy": "covenant/ravenblade-dagger.glb", "bastion/shieldbearer": "bastion/captain-sword.glb",
	"covenant/shadowblade": "covenant/ravenblade-dagger.glb", "bastion/archer": "bastion/crossbow-crossbow.glb",
	"covenant/archer": "bastion/crossbow-crossbow.glb", "covenant/owlarcher": "bastion/crossbow-crossbow.glb"}

static var _scenes := {}


static func has(rel: String) -> bool:
	return ResourceLoader.exists(ROOT + rel)


static func instance(rel: String) -> Node3D:
	if not _scenes.has(rel):
		_scenes[rel] = load(ROOT + rel) if has(rel) else null
	var ps: PackedScene = _scenes[rel]
	return ps.instantiate() as Node3D if ps != null else null


static func bounds(node: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != node and n is Node3D and not (mi.get_parent() is Skeleton3D):
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var box: AABB = xf * (mi as MeshInstance3D).get_aabb()
		out = box if first else out.merge(box)
		first = false
	return out


# Wraps a model so its base sits on y=0, centred, scaled to a height or a footprint width.
static func fitted(rel: String, height := 0.0, width := 0.0, longest := 0.0) -> Node3D:
	var inst := instance(rel)
	if inst == null:
		return null
	var box := bounds(inst)
	var k := width / maxf(box.size.x, box.size.z)
	if height > 0.0:
		k = height / box.size.y
	elif longest > 0.0:
		k = longest / box.get_longest_axis_size()
	var fit := Node3D.new()
	fit.name = "Fit"
	fit.add_child(inst)
	inst.scale = Vector3.ONE * k
	inst.position = -Vector3(box.get_center().x, box.position.y, box.get_center().z) * k
	return fit


static func mesh_of(rel: String, height: float) -> Array:
	var inst := instance(rel)
	if inst == null:
		return []
	var mi: MeshInstance3D = inst.find_children("*", "MeshInstance3D", true, false)[0]
	var box := mi.get_aabb()
	var k := height / box.size.y
	var xf := Transform3D(Basis().scaled(Vector3.ONE * k), -Vector3(box.get_center().x, box.position.y, box.get_center().z) * k)
	var mesh := mi.mesh
	inst.free()
	return [mesh, xf]


static func hero_key(faction: String, cls: String) -> String:
	return "%s/%s" % [faction, HEROES[faction][cls]]


# Returns [root, RigAnim] for a rigged unit facing -Z, or [] when the model is missing.
static func rigged_unit(key: String, height: float) -> Array:
	var fit := fitted("rigged/%s.glb" % key, height)
	if fit == null:
		return []
	var facing := Node3D.new()
	facing.name = "Facing"
	facing.rotation.y = PI
	facing.add_child(fit)
	var rig := RigAnim.new(fit)
	if rig.skeleton == null:
		return []
	rig.set_speed(key.get_file() in HEAVY)
	if CREATURES.has(key.get_file()):
		var c: Array = CREATURES[key.get_file()]
		rig.moves = c[0].duplicate()
		rig.idle = c[1]
		rig.walk = c[2]
	for rel in weapons_of(key):
		_attach_weapon(rig, rel, height)
	return [facing, rig]


# Weapon files are named `<unit>-<kind>.glb`. Exported builds list imported resources with an `.import`
# suffix, so the directory is read through ResourceLoader rather than DirAccess.
static func weapons_of(key: String) -> Array:
	var faction := key.get_slice("/", 0)
	var unit := key.get_slice("/", 1)
	var out := []
	for f in ResourceLoader.list_directory(ROOT + faction):
		if f.begins_with(unit + "-") and f.ends_with(".glb") and WEAPONS.has(f.get_basename().get_slice("-", 1)):
			out.append("%s/%s" % [faction, f])
	var armed := out.any(func(rel: String) -> bool: return WEAPONS[rel.get_file().get_basename().get_slice("-", 1)][1] == "R")
	if not armed and BORROWED.has(key) and has(BORROWED[key]):
		out.append(BORROWED[key])
	return out


static func _attach_weapon(rig: RigAnim, rel: String, height: float) -> void:
	var kind := rel.get_file().get_basename().get_slice("-", 1)
	var spec: Array = WEAPONS[kind]
	rig.arm(kind, spec[1] == "R")
	var model := fitted(rel, 0.0, 0.0, height * float(spec[0]))
	if model == null:
		return
	var side := "Left" if spec[1] == "L" else "Right"
	var fist: Transform3D = rig.fist(side, kind in THRUST)
	var held: Transform3D
	if kind in FIST or kind in THRUST:
		held = fist
	else:
		var outward := deg_to_rad(float(spec[4])) * (-1.0 if spec[1] == "L" else 1.0)
		held = Transform3D(Basis(Vector3.BACK, outward) * Basis(Vector3.RIGHT, deg_to_rad(float(spec[3]))), fist.origin)
	rig.attach(side + "Hand", side, model, held * Transform3D(Basis(), Vector3(0, -height * float(spec[0]) * float(spec[2]), 0)))
