extends RefCounted

# How loud each kind of sound is, from 0 to 1, chosen in the sound menu and kept in user://settings.cfg.

const PATH := "user://settings.cfg"
const CHANNELS := {"Master": "Everything", "Music": "Music", "SFX": "Battle", "Voice": "Voices", "Ambience": "Surroundings", "UI": "Interface"}
const DEFAULT := {"Master": 0.9, "Music": 0.7, "SFX": 0.9, "Voice": 0.8, "Ambience": 0.8, "UI": 0.8}


static func level(channel: String) -> float:
	return clampf(_file().get_value("sound", channel, DEFAULT[channel]), 0.0, 1.0)


static func set_level(channel: String, value: float) -> void:
	var file := _file()
	file.set_value("sound", channel, value)
	file.save(PATH)
	_apply(channel, value)


static func reset() -> void:
	for channel: String in CHANNELS:
		set_level(channel, DEFAULT[channel])


static func apply() -> void:
	for channel: String in CHANNELS:
		_apply(channel, level(channel))


static func _apply(channel: String, value: float) -> void:
	var bus := AudioServer.get_bus_index(channel)
	AudioServer.set_bus_mute(bus, value < 0.01)
	AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(value, 0.01)) * 1.5)


static func _file() -> ConfigFile:
	var file := ConfigFile.new()
	file.load(PATH)
	return file
