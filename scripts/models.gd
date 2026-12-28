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
	"bastion/lightcaller": 1.95, "horde/grunt": 2.55, "horde/warchief": 2.35, "horde/slinger": 1.85,
	"horde/bruiser": 2.75, "horde/bonemender": 1.9, "covenant/footsoldier": 2.0, "covenant/commander": 2.05,
	"covenant/archer": 1.8, "covenant/golem": 2.7, "covenant/healer": 1.85,
}
const LEVY_HEIGHT := {"bastion": 1.2, "horde": 1.3, "covenant": 1.25}
# Which hand holds each kind of weapon and how: a handle through the fist, a stock along the fingers, a shield on the
# back of the hand, a lump in the palm. Weapons are modelled in metres with the grip at the origin.
const WEAPONS := {
	"sword": ["Right", "handle"], "dagger": ["Right", "handle"], "axe": ["Right", "handle"], "club": ["Right", "handle"],
	"hammer": ["Right", "handle"], "maul": ["Right", "handle"], "pickaxe": ["Right", "handle"],
	"drumstick": ["Right", "handle"], "scythe": ["Right", "handle"], "spear": ["Right", "handle"],
	"pike": ["Right", "handle"], "lance": ["Right", "handle"], "javelin": ["Right", "handle"], "staff": ["Right", "handle"],
	"lantern": ["Right", "handle"], "sling": ["Right", "handle"], "mallet": ["Left", "handle"],
	"crossbow": ["Right", "stock"], "shield": ["Left", "shield"], "bomb": ["Right", "lump"], "boulder": ["Right", "lump"],
}
# The height the human bodies are modelled at, so that helmets and hair do not shrink their wearers.
const BODY_HEIGHT := 1.8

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
	var made := unit_model(key, height)
	if made.is_empty():
		return []
	var rig := RigAnim.new(key, made[3], made[1])
	for rel in weapons_of(key):
		if WEAPONS[kind_of(rel)][0] == "Right":
			rig.weapon = rel
	return [made[0], rig]


# Returns [root, skeleton, weapons, fit] for a unit with its weapons in hand; weapons are [side, model] pairs.
static func unit_model(key: String, height: float) -> Array:
	var inst := instance("rigged/%s.glb" % key)
	if inst == null:
		return []
	inst.scale = Vector3.ONE * height / BODY_HEIGHT
	var fit := Node3D.new()
	fit.name = "Fit"
	fit.add_child(inst)
	var facing := Node3D.new()
	facing.name = "Facing"
	facing.rotation.y = PI
	facing.add_child(fit)
	var skeleton: Skeleton3D = inst.find_children("*", "Skeleton3D", true, false)[0]
	var weapons := []
	for rel in weapons_of(key):
		weapons.append(_attach_weapon(skeleton, rel))
	return [facing, skeleton, weapons, fit]


# Weapon files are named `<unit>-<kind>.glb`. Exported builds list imported resources with an `.import`
# suffix, so the directory is read through ResourceLoader rather than DirAccess.
static func weapons_of(key: String) -> Array:
	var faction := key.get_slice("/", 0)
	var unit := key.get_slice("/", 1)
	var out := []
	for f in ResourceLoader.list_directory(ROOT + faction):
		if f.ends_with(".glb") and f.get_basename().rsplit("-", true, 1)[0] == unit and WEAPONS.has(kind_of(f)):
			out.append("%s/%s" % [faction, f])
	return out


static func kind_of(rel: String) -> String:
	return rel.get_file().get_basename().rsplit("-", true, 1)[1]


static func _attach_weapon(skeleton: Skeleton3D, rel: String) -> Array:
	var side: String = WEAPONS[kind_of(rel)][0]
	var thumb := Vector3.LEFT if side == "Left" else Vector3.RIGHT
	var held := Transform3D(Basis(), RigAnim.palm(skeleton, side))
	match WEAPONS[kind_of(rel)][1]:
		"handle":
			held.basis = Basis(Vector3.UP, thumb, Vector3.UP.cross(thumb))
		"shield":
			held.basis = Basis(thumb.cross(Vector3.FORWARD), thumb, Vector3.FORWARD)
			held.origin.z -= 0.1
	var model := instance(rel)
	if WEAPONS[kind_of(rel)][1] == "lump":
		held.origin.z += bounds(model).size.x * 0.4
	RigAnim.attach(skeleton, side, model, held)
	return [side, model]
