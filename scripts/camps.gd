extends Node3D

const Cfg = preload("res://scripts/config.gd")
const Nature = preload("res://scripts/nature.gd")
const Effects = preload("res://scripts/effects.gd")
const POND := preload("res://shaders/pond.gdshader")
const EARTH := preload("res://shaders/bare_earth.gdshader")
const SOIL := "res://assets/textures/terrain/sand.png"

# The lairs of the jungle's creatures. Props stand round the rim, where nobody fights:
# plant, distance from the middle, degrees from the side facing away from the middle of the map, size, lean.
const EARTH_TINT := {"small": Color("#9c8a62"), "medium": Color("#8d8268"), "large": Color("#80634a"), "ancient": Color("#6f8a5a"),
	"den": Color("#77706c"), "pond": Color("#7a8460")}
const PROPS := {
	"small": [["bush", 2.5, 0, 1.25, 0], ["bush", 2.6, 38, 1.0, 0], ["bush", 2.6, -40, 1.1, 0], ["stump", 2.4, 82, 1.0, 0], ["mushrooms", 2.3, -78, 0.9, 0]],
	"medium": [["rocks", 2.7, 0, 1.0, 0], ["boulder", 2.8, 48, 0.8, 0], ["boulder", 2.7, -50, 0.65, 0], ["mushrooms", 2.4, 88, 1.0, 0], ["stump", 2.6, -95, 0.9, 0]],
	"large": [["boulder", 3.3, 0, 1.5, 0], ["rocks", 3.2, 42, 1.15, 0], ["rocks", 3.3, -44, 1.05, 0], ["boulder", 3.1, 84, 0.7, 0], ["boulder", 3.2, -88, 0.8, 0],
		["stump", 2.9, 130, 1.1, 0]],
	"ancient": [["menhir", 3.1, 0, 1.25, 4], ["menhir", 3.0, 45, 1.0, -7], ["menhir", 3.0, -45, 1.05, 6], ["menhir", 3.0, 90, 0.8, 9], ["menhir", 3.0, -90, 0.85, -5],
		["mushrooms", 2.5, 24, 1.3, 0], ["mushrooms", 2.6, -66, 1.1, 0], ["mushrooms", 2.7, 112, 1.0, 0]],
	"den": [["boulder", 2.9, 0, 1.45, 0], ["boulder", 2.7, 48, 1.1, 0], ["boulder", 2.7, -48, 1.15, 0], ["rocks", 2.8, 92, 0.75, 0], ["stump", 2.6, -96, 0.9, 0]],
	"pond": [["rocks", 2.7, 0, 0.8, 0], ["boulder", 2.6, 52, 0.6, 0], ["bush", 2.7, -42, 1.0, 0], ["mushrooms", 2.4, 94, 1.0, 0], ["bush", 2.6, 130, 0.8, 0], ["rocks", 2.6, -100, 0.6, 0]],
}
const REACH := {"large": 4.0, "ancient": 3.9}
const POND_SIZE := 4.4

var _nature: Nature
var _effects: Effects


func _init(nature: Nature, effects: Effects) -> void:
	_nature = nature
	_effects = effects
	for camp in Cfg.CREEP_CAMPS:
		_build(Vector3(camp[0].x, 0, camp[0].y), camp[1])


func _build(at: Vector3, kind: String) -> void:
	var out := at - Vector3(Cfg.MAP_W, 0, Cfg.MAP_H) / 2.0
	var away := Vector3.FORWARD if out.length() < 1.0 else out.normalized()
	if ResourceLoader.exists(SOIL):
		var earth := _patch(at, float(REACH.get(kind, 3.4)) * 2.0, 0.02, EARTH)
		earth.material_override.set_shader_parameter("soil", load(SOIL))
		earth.set_instance_shader_parameter("tint", EARTH_TINT[kind])
	if kind == "pond":
		_patch(at, POND_SIZE, 0.04, POND)
	if kind == "ancient":
		var motes := _effects.haze(Color("#9dffb4"), 2.8)
		motes.position = at + Vector3(0, 0.8, 0)
		add_child(motes)
	for prop in PROPS[kind]:
		var way := away.rotated(Vector3.UP, deg_to_rad(prop[2]))
		var turn := Basis(Vector3.UP, atan2(-way.x, -way.z)) * Basis(Vector3.FORWARD, deg_to_rad(prop[4]))
		var size := Vector3.ONE * float(prop[3])
		var model: String = prop[0]
		if model == "menhir":
			model = "boulder"
			size *= Vector3(0.5, 1.75, 0.42)
		_nature.place(self, model, Transform3D(turn.scaled_local(size), at + way * float(prop[1])))


func _patch(at: Vector3, size: float, lift: float, shader: Shader) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * size
	quad.orientation = PlaneMesh.FACE_Y
	var mat := ShaderMaterial.new()
	mat.shader = shader
	var patch := MeshInstance3D.new()
	patch.mesh = quad
	patch.material_override = mat
	patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	patch.position = at + Vector3(0, lift, 0)
	add_child(patch)
	return patch
