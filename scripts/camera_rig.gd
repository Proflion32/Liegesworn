extends Node3D

const Cfg = preload("res://scripts/config.gd")

const SHAKE := 0.012
const SHAKE_REACH := 18.0

var cam := Camera3D.new()
var focus := Vector3(20, 0, 84)
var zoom := 22.0
var pitch_deg := 56.0
var follow := true
var follow_target := Vector3.ZERO
var edge_pan := true
var _dragging := false
var blocked_keys: Array = []
var hero_keys := true
var _shake := 0.0


func _ready() -> void:
	cam.fov = 45.0
	cam.far = 400.0
	add_child(cam)
	_apply()


func set_follow_target(p: Vector3) -> void:
	follow_target = p


func center_on(p: Vector3) -> void:
	focus = Vector3(p.x, 0, p.z)
	_apply()


func _apply() -> void:
	focus.x = clampf(focus.x, 4.0, Cfg.MAP_W - 4.0)
	focus.z = clampf(focus.z, 4.0, Cfg.MAP_H - 4.0)
	var pitch := deg_to_rad(pitch_deg)
	cam.position = focus + Vector3(0, sin(pitch) * zoom, cos(pitch) * zoom)
	cam.look_at(focus, Vector3.UP)
	if _shake > 0.0:
		var t := Time.get_ticks_msec() / 1000.0
		cam.position += (cam.basis.x * sin(t * 61.0) + cam.basis.y * sin(t * 53.0 + 1.3)) * _shake * _shake * SHAKE * zoom


# Jolts the camera, less the further `at` is from what it is looking at.
func shake(at: Vector3, strength: float) -> void:
	_shake = maxf(_shake, strength * clampf(1.0 - focus.distance_to(at) / SHAKE_REACH, 0.0, 1.0))


func _process(delta: float) -> void:
	_shake = maxf(0.0, _shake - delta * 2.2)
	var pan := Vector2.ZERO
	if _held("pan_left"):
		pan.x -= 1
	if _held("pan_right"):
		pan.x += 1
	if _held("pan_up"):
		pan.y -= 1
	if _held("pan_down"):
		pan.y += 1
	if edge_pan and DisplayServer.window_is_focused() and get_viewport().gui_get_hovered_control() == null:
		var mp := get_viewport().get_mouse_position()
		var vs := get_viewport().get_visible_rect().size
		var m := 6.0
		if mp.x >= 0 and mp.y >= 0 and mp.x <= vs.x and mp.y <= vs.y:
			if mp.x < m:
				pan.x -= 1
			elif mp.x > vs.x - m:
				pan.x += 1
			if mp.y < m:
				pan.y -= 1
			elif mp.y > vs.y - m:
				pan.y += 1
	if pan != Vector2.ZERO:
		follow = false
		var speed := zoom * 1.6
		focus += Vector3(pan.x, 0, pan.y).normalized() * speed * delta
	elif follow:
		focus = focus.lerp(Vector3(follow_target.x, 0, follow_target.z), 1.0 - exp(-8.0 * delta))
	_apply()


func _held(action: String) -> bool:
	for ev in InputMap.action_get_events(action):
		var k := (ev as InputEventKey).physical_keycode if ev is InputEventKey else KEY_NONE
		if k != KEY_NONE and not k in blocked_keys and Input.is_physical_key_pressed(k):
			return true
	return false


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom = maxf(10.0, zoom * 0.9)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom = minf(60.0, zoom * 1.1)
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging = mb.pressed
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		follow = false
		focus -= Vector3(mm.relative.x, 0, mm.relative.y) * zoom * 0.0025
	elif not hero_keys:
		return
	elif event.is_action_pressed("cam_follow"):
		follow = not follow
	elif event.is_action_pressed("cam_center"):
		follow = true
		center_on(follow_target)


func ground_point(screen_pos: Vector2) -> Vector3:
	var o := cam.project_ray_origin(screen_pos)
	var d := cam.project_ray_normal(screen_pos)
	if absf(d.y) < 0.0001:
		return focus
	var t := -o.y / d.y
	return o + d * t
