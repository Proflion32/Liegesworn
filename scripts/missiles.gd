extends Node3D

const Effects = preload("res://scripts/effects.gd")
const Models = preload("res://scripts/models.gd")
const Cfg = preload("res://scripts/config.gd")
const Sim = preload("res://scripts/sim.gd")
const Spells = preload("res://scripts/spells.gd")

# Everything in flight. The simulation moves missiles along the ground; here they leave the shooter's hand, arc, turn
# with their path and land in the target's chest.

const QUARREL := "projectiles/quarrel.glb"
const STONE := "projectiles/stone.glb"
# How high each thrown thing arcs, as a share of the distance it covers.
const ARC := {"javelin": 0.1, "boulder": 0.3, "bomb": 0.32, "sling": 0.08}
const TUMBLING := ["boulder", "bomb", "sling"]
const SIZE := {"crossbow": 1.25, "javelin": 0.8, "sling": 1.4}
const TOWER_HEIGHT := 4.2
const CHEST := 0.65
const BOLT_TINT := Color("#a987ff")
const CATCH_UP := 14.0
const LANDING := 0.25

signal landed(at: Vector3, missile: Dictionary)

var mats: Dictionary
var _flying := {}
var _effects: Effects
var _orb: SphereMesh
var _halo: QuadMesh
var _streak: CylinderMesh


func _init(materials: Dictionary, effects: Effects) -> void:
	mats = materials
	_effects = effects
	_orb = SphereMesh.new()
	_orb.radius = 0.11
	_orb.height = 0.22
	_orb.radial_segments = 12
	_orb.rings = 6
	_halo = QuadMesh.new()
	_halo.size = Vector2.ONE * 1.1
	_streak = CylinderMesh.new()
	_streak.top_radius = 0.035
	_streak.bottom_radius = 0.0
	_streak.height = 1.3
	_streak.radial_segments = 6
	_streak.material = mats["streak"]


func update(projs: PackedFloat32Array, visuals: Dictionary) -> void:
	var seen := {}
	for i in range(0, projs.size(), Sim.PROJ_STRIDE):
		var id := int(projs[i])
		var ground := Vector3(projs[i + 1], 0.0, projs[i + 2])
		seen[id] = true
		if not _flying.has(id):
			_flying[id] = _launch(ground, Sim.PROJ_KINDS[int(projs[i + 3])], int(projs[i + 4]),
				visuals.get(int(projs[i + 5]), {}), visuals.get(int(projs[i + 6]), {}), int(projs[i + 7]))
		_flying[id]["to"] = ground
	for id in _flying:
		if not seen.has(id) and _flying[id]["landing"] < 0.0:
			_flying[id]["landing"] = 0.0


func _launch(ground: Vector3, kind: String, team: int, shooter: Dictionary, target: Dictionary, code: int) -> Dictionary:
	var glows := kind in ["tower", "bolt", "ability"]
	var tint: Color = Spells.tints(Spells.look_of(code))[0] if code >= 0 else BOLT_TINT if kind == "bolt" else Cfg.TEAM_COLORS[team]
	var from := ground + Vector3(0, TOWER_HEIGHT if kind == "tower" else 1.2, 0)
	var rel := ""
	if shooter.get("rig") != null:
		from = shooter["rig"].hand()
		rel = shooter["rig"].weapon
	var weapon := Models.kind_of(rel) if rel != "" else ""
	var node := _orb_of(tint, code >= 0) if glows else _model(weapon, rel)
	add_child(node)
	node.position = from
	var goal: Vector3 = target.get("target", ground)
	if goal != ground:
		node.quaternion = Quaternion(Vector3.UP, (goal - ground).normalized())
	_stretch(node.get_node_or_null("Streak"), 0.0)
	return {"node": node, "from": from, "start": ground, "shooter": shooter, "ground": ground, "to": ground, "target": target, "goal": goal,
		"span": maxf(ground.distance_to(goal), 0.5), "arc": ARC.get(weapon, 0.0), "tumbles": weapon in TUMBLING, "landing": -1.0,
		"magic": glows, "tint": tint}


func _model(weapon: String, rel: String) -> Node3D:
	var node := Node3D.new()
	var model := Models.instance(STONE if weapon == "sling" else rel if ARC.has(weapon) else QUARREL)
	model.scale = Vector3.ONE * SIZE.get(weapon, 1.0)
	node.add_child(model)
	if not weapon in TUMBLING:
		var streak := MeshInstance3D.new()
		streak.mesh = _streak
		streak.name = "Streak"
		node.add_child(streak)
	return node


# A pale core inside a coloured glow, shedding sparks behind it. Abilities fly larger than towers' shots.
func _orb_of(tint: Color, large: bool) -> Node3D:
	var node := Node3D.new()
	node.scale = Vector3.ONE * (1.7 if large else 1.0)
	var core := MeshInstance3D.new()
	core.mesh = _orb
	core.material_override = mats["core"]
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(core)
	var halo := MeshInstance3D.new()
	halo.mesh = _halo
	halo.material_override = mats["halo"]
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	halo.set_instance_shader_parameter("tint", tint)
	node.add_child(halo)
	var light := OmniLight3D.new()
	light.light_color = tint
	light.light_energy = 1.6
	light.omni_range = 3.5
	node.add_child(light)
	node.add_child(_effects.wake(tint))
	return node


# A streak grows out behind its missile, never further back than the shooter.
func _stretch(streak: Node3D, flown: float) -> void:
	if streak != null:
		streak.scale.y = clampf(flown / _streak.height, 0.01, 1.0)
		streak.position.y = -_streak.height * streak.scale.y / 2.0


func _process(delta: float) -> void:
	for id in _flying.keys():
		var m: Dictionary = _flying[id]
		var goal: Vector3 = m["target"].get("target", m["goal"])
		m["goal"] = goal
		if m["landing"] >= 0.0:
			m["landing"] += delta
			m["to"] = goal
		m["ground"] = (m["ground"] as Vector3).lerp(m["to"], 1.0 - exp(-CATCH_UP * delta))
		var ground: Vector3 = m["ground"]
		var flown := clampf(1.0 - ground.distance_to(goal) / float(m["span"]), 0.0, 1.0)
		var from: Vector3 = m["from"]
		var at := ground + (from - (m["start"] as Vector3)) * (1.0 - flown)
		at.y = lerpf(from.y, float(m["target"].get("height", 1.8)) * CHEST, flown) + 4.0 * flown * (1.0 - flown) * float(m["arc"]) * float(m["span"])
		var node: Node3D = m["node"]
		var way := at - node.position
		node.position = at
		if m["tumbles"]:
			node.rotate_object_local(Vector3.RIGHT, delta * 9.0)
		elif way.length() > 0.001:
			node.quaternion = Quaternion(Vector3.UP, way.normalized())
			_stretch(node.get_node_or_null("Streak"), at.distance_to(from))
		if m["landing"] > LANDING:
			landed.emit(at, m)
			node.queue_free()
			_flying.erase(id)
