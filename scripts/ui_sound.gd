extends Node

# Sounds of the interface, and the short calls that tell the player how the match is going.

const Bank = preload("res://scripts/sound_bank.gd")
const Settings = preload("res://scripts/sound_settings.gd")

const VOICES := 6
# How far the music steps back for a call, and for how long.
const DUCK := {"sting_": [8.0, 1.6], "alarm_": [6.0, 1.4], "level_up": [5.0, 1.2], "collapse": [6.0, 1.5]}
# Meta key a button can carry to sound different, or "" to stay silent.
const META := "sound"

signal played(sound: String)

var _voices: Array[AudioStreamPlayer] = []
var _next := 0
var _last := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Settings.apply()
	for i in VOICES:
		var player := AudioStreamPlayer.new()
		add_child(player)
		_voices.append(player)
	get_tree().node_added.connect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		var button := node as BaseButton
		button.pressed.connect(func() -> void: play(button.get_meta(META, "ui_click")))
		button.mouse_entered.connect(func() -> void:
			if not button.disabled:
				play("ui_hover"))


func play(sound: String, bus := &"UI") -> void:
	var stream := Bank.stream(sound)
	if stream == null:
		return
	var mix := Bank.mix(sound)
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_last.get(sound, -1.0)) < mix.gap:
		return
	_last[sound] = now
	var player := _voices[_next]
	_next = (_next + 1) % VOICES
	player.stream = stream
	player.volume_db = mix.db
	player.bus = bus
	player.play()
	for loud: String in DUCK:
		if sound.begins_with(loud):
			Music.duck(DUCK[loud][0], DUCK[loud][1])
	played.emit(sound)
