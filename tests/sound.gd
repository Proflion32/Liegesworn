extends SceneTree

# Plays a stretch of a real match in real time and reports what was heard:
#   godot --headless --audio-driver Dummy -s tests/sound.gd -- [--secs=90] [--from=150] [--role=commander] [--watch=me|beasts] [--faction=horde] [--wav=/tmp/mix]

const Bank = preload("res://scripts/sound_bank.gd")
const Settings = preload("res://scripts/sound_settings.gd")

const LOOK_EVERY := 6.0
const PRESSURE := ["Master", "Music", "SFX", "Voice", "UI", "Ambience"]

var _tally := {}
var _busiest := 0
var _peaks := {}
var _tracks := []
var _failures := 0


func _init() -> void:
	await process_frame
	var opts := {"secs": "90", "from": "150", "role": "hero", "class": "melee", "faction": "", "watch": "fights", "wav": ""}
	for arg in OS.get_cmdline_user_args():
		opts[arg.get_slice("=", 0).trim_prefix("--")] = arg.get_slice("=", 1)
	_check_bank()
	await _check_crowding()
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	for channel: String in Settings.CHANNELS:
		Settings._apply(channel, Settings.DEFAULT[channel])
	var net := root.get_node("Net")
	if opts["faction"] != "":
		net.set_faction(0, opts["faction"])
	net.start_solo("Listener", opts["class"], opts["role"])
	await process_frame
	var game = main.game
	if opts["role"] == "commander":
		game.sim._ai[0] = game.sim.CommanderAI.new(game.sim, 0)
	else:
		game.sim.ents[game.my_hero_id].peer = 0
	game.fast_forward(float(opts["from"]))
	game.world.sfx.decided.connect(_count)
	root.get_node("UiSound").played.connect(func(sound: String) -> void: _count(sound, "played"))
	var recorders := {}
	for bus: String in PRESSURE:
		recorders[bus] = AudioEffectRecord.new()
		AudioServer.add_bus_effect(AudioServer.get_bus_index(bus), recorders[bus])
		recorders[bus].set_recording_active(true)
	var began := Time.get_ticks_msec()
	var next_look := 0.0
	while Time.get_ticks_msec() - began < float(opts["secs"]) * 1000.0:
		await process_frame
		var at := (Time.get_ticks_msec() - began) / 1000.0
		if opts["watch"] == "fights" and at > next_look:
			next_look = at + LOOK_EVERY
			_watch_the_fight(game)
		elif opts["watch"] == "beasts" and at > next_look:
			next_look = at + LOOK_EVERY
			_watch_a_camp(game)
		_measure(game, at)
	for bus: String in recorders:
		recorders[bus].set_recording_active(false)
		if opts["wav"] != "":
			recorders[bus].get_recording().save_to_wav("%s_%s.wav" % [opts["wav"], bus.to_lower()])
	_report()
	quit(1 if _failures > 0 else 0)


func _watch_the_fight(game) -> void:
	var fighters: Array = game.world.visuals.values().filter(func(v: Dictionary) -> bool:
		return v["alive"] and v["kind"] in [game.Sim.Kind.HERO, game.Sim.Kind.SOLDIER, game.Sim.Kind.LEVY])
	var best := 0
	for v: Dictionary in fighters:
		var foes := fighters.filter(func(o: Dictionary) -> bool: return o["team"] != v["team"] and o["target"].distance_to(v["target"]) < 7.0).size()
		if foes > best:
			best = foes
			game.rig.follow = false
			game.rig.center_on(v["target"])


func _watch_a_camp(game) -> void:
	var beasts: Array = game.world.visuals.values().filter(func(v: Dictionary) -> bool: return v["alive"] and v["kind"] == game.Sim.Kind.CREEP)
	beasts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["hp"] / a["max_hp"] < b["hp"] / b["max_hp"])
	if not beasts.is_empty():
		var hurt: bool = beasts[0]["hp"] < beasts[0]["max_hp"]
		game.rig.follow = false
		game.rig.center_on((beasts[0] if hurt else beasts.pick_random())["target"])


func _count(sound: String, outcome: String) -> void:
	var row: Dictionary = _tally.get_or_add(sound, {"played": 0, "far": 0, "limit": 0, "crowded": 0})
	row[outcome] += 1


func _measure(game, at: float) -> void:
	_busiest = maxi(_busiest, game.world.sfx.busy())
	for bus: String in PRESSURE:
		var i := AudioServer.get_bus_index(bus)
		var peak := maxf(AudioServer.get_bus_peak_volume_left_db(i, 0), AudioServer.get_bus_peak_volume_right_db(i, 0))
		_peaks[bus] = maxf(_peaks.get(bus, -200.0), peak)
	var track: String = root.get_node("Music").current
	if _tracks.is_empty() or _tracks[-1][1] != track:
		_tracks.append([snappedf(at, 0.1), track])


func _check_bank() -> void:
	var files := _sounds()
	for sound: String in files:
		if Bank.mix(sound).most == 1 and Bank.mix(sound).worth == 0:
			_fail("no place in the mix for " + sound)
	var words := RegEx.create_from_string("\"((?:blade|axe|blunt|pierce|swing|cast|spell|sting|alarm|ui|step|wear|fall|build|built|mine|wolf|fox|bull|stag|deer|horse)_[a-z_]*[a-z])\"")
	for script in ResourceLoader.list_directory("res://scripts/"):
		if not script.ends_with(".gd") or script == "sound_bank.gd":
			continue
		for found in words.search_all(FileAccess.get_file_as_string("res://scripts/" + script)):
			var sound := found.get_string(1)
			if not files.has(sound) and not ["ui_theme", "ui_sound"].has(sound):
				_fail("%s asks for %s, which has no file" % [script, sound])


func _sounds() -> Dictionary:
	var out := {}
	for file in ResourceLoader.list_directory(Bank.DIR):
		if file.ends_with(".ogg") and FileAccess.file_exists(Bank.DIR + file):
			out[file.get_basename().rsplit("_", true, 1)[0]] = true
	return out


# Fills every voice with small sounds, then asks for one of the player's own.
func _check_crowding() -> void:
	var sfx = load("res://scripts/sfx.gd").new()
	root.add_child(sfx)
	var outcomes := []
	sfx.decided.connect(func(_sound: String, outcome: String) -> void: outcomes.append(outcome))
	for family: String in Bank.FAMILIES:
		for sound: String in _sounds():
			if sound.begins_with(family):
				sfx.play(sound, Vector3.ZERO)
	var before: int = sfx.busy()
	sfx.play("blade_armour", Vector3.ZERO, 0.0, true)
	if outcomes[-1] != "played":
		_fail("the player's own blow was dropped in a crowd of %d" % before)
	print("crowding: %d voices busy, own blow %s" % [before, outcomes[-1]])
	sfx.queue_free()


func _fail(what: String) -> void:
	_failures += 1
	print("  FAIL  ", what)


func _report() -> void:
	print("%-18s %7s %7s %7s %7s" % ["sound", "played", "far", "limit", "crowded"])
	var names := _tally.keys()
	names.sort()
	var sum := {"played": 0, "far": 0, "limit": 0, "crowded": 0}
	for sound: String in names:
		var row: Dictionary = _tally[sound]
		print("%-18s %7d %7d %7d %7d" % [sound, row["played"], row["far"], row["limit"], row["crowded"]])
		for outcome: String in sum:
			sum[outcome] += row[outcome]
	print("%-18s %7d %7d %7d %7d" % ["all", sum["played"], sum["far"], sum["limit"], sum["crowded"]])
	print("busiest moment: %d voices" % _busiest)
	print("peaks dB: ", _peaks)
	print("music: ", _tracks)
