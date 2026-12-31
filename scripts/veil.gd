extends Node3D

# Fades whatever stands between the camera and somebody worth seeing: whole trees, rocks and buildings, never a part of one.

const Graphics = preload("res://scripts/graphics.gd")
const Shapes = preload("res://scripts/shapes.gd")
const VEILED := preload("res://shaders/veiled.gdshader")
const DEPTH := preload("res://shaders/veil_depth.gdshader")

const FADE_OUT := 0.2
const FADE_IN := 0.45
# How long something stays faded after it last hid anyone, so that it does not flicker as they walk by.
const LINGER := 0.5
# What is left of a stem and of leaves, by what they belong to.
const LEFT := {"tree": [0.55, 0.26], "rock": [0.42, 0.34], "building": [0.42, 0.42]}
const CELL := 4.0
# The furthest the branches of any plant reach from its trunk, but for the two ancient oaks where nobody walks.
const WIDEST := 2.6
# Nothing is tall enough to hide a unit from further off than this, with the camera to the south of it.
const LOOK := 7.0
# How far from the camera anything can be and still be on screen.
const IN_VIEW := 45.0
const LEAST_COVER := 0.8
# Leans and gusts carry the top of a tree a little past its own height.
const TIP := 1.12
# Faded scenery is drawn after every spell and ring, first its depth and then its colour.
const LAST := 100


# Something that can hide a unit. `narrows` tells how it loses width with height: a pine is a cone, an oak has a bare trunk.
class Cover:
	var at: Vector3
	var reach: float
	var tall: float
	var narrows := ""
	var faded := 0.0
	var wanted := 0.0

	func hides(who: Vector3, height: float, room: float, eye: Vector3) -> bool:
		var beside := absf(at.x - who.x)
		if beside > LOOK + reach or at.z < who.z - reach or at.z > who.z + LOOK + reach:
			return false
		for part: float in [0.0, 0.5, 1.0]:
			var from := who + Vector3(0, height * part, 0)
			var line := eye - from
			var ground := Vector2(line.x, line.z)
			var off := Vector2(at.x - from.x, at.z - from.z)
			var along := clampf(off.dot(ground) / ground.length_squared(), 0.0, 1.0)
			if along <= 0.0 or off.dot(ground) < 0.0:
				continue
			var up := (from.y + line.y * along) / tall
			if up < TIP and off.distance_to(ground * along) < _width(up) + room:
				return true
		return false

	func _width(up: float) -> float:
		match narrows:
			"pine":
				return reach * maxf(1.05 - up, 0.0)
			"oak":
				return reach * (0.92 if up > 0.28 else 0.35)
		return reach * 0.85

	func fade(_to: float) -> void:
		pass


# One plant among the many of a MultiMesh: while it fades, a translucent copy takes its place.
class Plant extends Cover:
	var where: Transform3D
	var tint: Color
	var patches: Array
	var index: int
	var meshes: Dictionary
	var material: Material
	var parent: Node3D
	var _copy: MeshInstance3D

	func fade(to: float) -> void:
		faded = to
		if to > 0.0 and _copy == null:
			_copy = Shapes.unlit(meshes["near" if Graphics.PLANT_REACH[Graphics.level()] > 0.0 else "far"], material, {"own_tint": tint})
			_copy.transform = where
			parent.add_child(_copy)
			_stand(where.scaled_local(Vector3.ONE * 0.0001))
		elif to <= 0.0 and _copy != null:
			_copy.queue_free()
			_copy = null
			_stand(where)
		if _copy != null:
			_copy.set_instance_shader_parameter("faded", to)

	func _stand(as_it_is: Transform3D) -> void:
		for patch: MultiMesh in patches:
			patch.set_instance_transform(index, as_it_is)


# A building or a lone rock: its own meshes change their material, and keep their shadow.
class Standing extends Cover:
	var root: Node3D
	var veil: Node3D
	var kind: String
	var _parts := []

	func fade(to: float) -> void:
		if to > 0.0 and faded <= 0.0:
			_change(true)
		elif to <= 0.0 and faded > 0.0:
			_change(false)
		faded = to
		for part in _parts:
			part[0].set_instance_shader_parameter("faded", to)

	func _change(veiled: bool) -> void:
		if _parts.is_empty():
			for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
				if mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
					continue
				var solid := []
				for i in mi.mesh.get_surface_count():
					solid.append(mi.get_active_material(i))
				var shadow := MeshInstance3D.new()
				shadow.mesh = mi.mesh
				shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				mi.add_child(shadow)
				_parts.append([mi, solid, shadow, mi.cast_shadow, mi.material_override])
		for part in _parts:
			var mi: MeshInstance3D = part[0]
			var casts: bool = part[3] != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			part[2].visible = veiled and casts
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if veiled else part[3]
			mi.material_override = null if veiled else part[4]
			for i in part[1].size():
				var own: Material = part[1][i]
				mi.set_surface_override_material(i, veil.veiled(own, kind) if veiled else own)


var _cells := {}
var _standing: Array[Standing] = []
var _fading := {}
static var _veiled_as := {}


func add_plant(plant: Plant) -> void:
	if plant.tall >= LEAST_COVER:
		_cells.get_or_add(_cell(plant.at.x, plant.at.z), []).append(plant)


# Lets a model that stands by itself fade like the rest.
func add_standing(root: Node3D, kind: String, reach: float, tall: float) -> void:
	if tall < LEAST_COVER:
		return
	var it := Standing.new()
	it.root = root
	it.veil = self
	it.kind = kind
	it.reach = reach
	it.tall = tall
	_standing.append(it)


# The translucent twin of a scenery material. Anything else stays as it is.
func veiled(own: Material, kind: String) -> Material:
	if not own is ShaderMaterial or not own.get_shader_parameter("paint"):
		return own
	if not _veiled_as.has(own):
		var colour := Shapes.shader_material(VEILED, {"stem_left": LEFT[kind][0], "leaf_left": LEFT[kind][1]})
		for key in ["paint", "relief", "sway", "height", "planted"]:
			colour.set_shader_parameter(key, own.get_shader_parameter(key))
		colour.render_priority = LAST + 1
		var depth := Shapes.shader_material(DEPTH, {"sway": own.get_shader_parameter("sway"), "height": own.get_shader_parameter("height")})
		depth.render_priority = LAST
		depth.next_pass = colour
		_veiled_as[own] = depth
	return _veiled_as[own]


# Fades what hides any of these units from `eye`. Each is where it stands, how tall it is and how much room to clear round it.
func uncover(units: Array, eye: Vector3) -> void:
	_standing = _standing.filter(func(s: Standing) -> bool: return is_instance_valid(s.root) and s.root.is_inside_tree())
	var near := []
	for s in _standing:
		s.at = s.root.global_position
		if Vector2(s.at.x - eye.x, s.at.z - eye.z).length() < IN_VIEW:
			near.append(s)
	for unit in units:
		for cover: Cover in _covers_before(unit[0], eye) + near:
			if cover.wanted < LINGER and cover.hides(unit[0], unit[1], unit[2], eye):
				cover.wanted = LINGER
				_fading[cover] = true


func _covers_before(at: Vector3, eye: Vector3) -> Array:
	var out := []
	var far := at + (Vector3(eye.x, 0, eye.z) - Vector3(at.x, 0, at.z)).limit_length(LOOK)
	var from := _cell(minf(at.x, far.x) - WIDEST, at.z - WIDEST)
	var to := _cell(maxf(at.x, far.x) + WIDEST, far.z + WIDEST)
	for y in range(from.y, to.y + 1):
		for x in range(from.x, to.x + 1):
			out.append_array(_cells.get(Vector2i(x, y), []))
	return out


static func _cell(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / CELL), floori(z / CELL))


func _process(delta: float) -> void:
	for cover: Cover in _fading.keys():
		if cover is Standing and not is_instance_valid(cover.root):
			_fading.erase(cover)
			continue
		cover.wanted -= delta
		cover.fade(move_toward(cover.faded, 1.0, delta / FADE_OUT) if cover.wanted > 0.0 else move_toward(cover.faded, 0.0, delta / FADE_IN))
		if cover.faded <= 0.0:
			_fading.erase(cover)
