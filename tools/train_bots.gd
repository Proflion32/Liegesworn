extends SceneTree

# Looks for better numbers for the bot heroes (scripts/bot_numbers.gd) by having them play each other in short drills.
#   godot --headless --path . -s tools/train_bots.gd -- --out=bots.json [--hours=8] [--workers=4]
#
# Each round nudges all the numbers at random and plays "nudged one way" against "nudged the other way", both on the same
# drill with the sides swapped. How far one is ahead says which way every number should move. Now and then the numbers so
# far play the best earlier ones, and take their place only if they are clearly ahead. The file keeps everything, so a
# run that was stopped goes on from where it was.
#
# Learning goes on in a rough copy of the game that takes half as many steps a second; only the checks use the real one.

const Cfg = preload("res://scripts/config.gd")
const Numbers = preload("res://scripts/bot_numbers.gd")
const Drills = preload("res://tools/bot_drills.gd")
const Sim = preload("res://scripts/sim.gd")

const FIGHTS := 96
const PUSHES := 24
const NUDGE := 0.14
const STEP := 0.025
const MEMORY := 0.8
const CHECK_EVERY := 16
const CHECK_FIGHTS := 200
const CHECK_PUSHES := 64
# How many times its own error a lead has to be before it is believed.
const SURE := 1.7
const ROUGH_STEPS := 10

var _args := {"out": "bots.json", "hours": "8", "workers": str(OS.get_processor_count())}


func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		_args[arg.get_slice("=", 0).trim_prefix("--")] = arg.get_slice("=", 1)
	if _args.has("job"):
		_work(_read(_args["job"]))
	else:
		_train()
	quit()


# --- the side that plays ---

func _work(job: Dictionary) -> void:
	var leads := []
	for duel in job["duels"]:
		var sum := 0.0
		for team in 2:
			var sides := [_numbers(duel["a"]), _numbers(duel["b"])]
			if team == 1:
				sides.reverse()
			var sim: Sim = Drills.push(duel["drill"], sides) if duel["push"] else Drills.fight(duel["drill"], sides)
			Drills.play(sim, Drills.PUSH_SECS if duel["push"] else Drills.FIGHT_SECS)
			sum += Drills.lead(sim, team) * 0.5
		leads.append(sum)
	_write(_args["job"] + ".done", {"leads": leads})


# Plays duels on every core and returns how far `a` came out ahead in each.
func _play(duels: Array, game: String) -> Array:
	var workers := int(_args["workers"])
	var running := []
	for w in workers:
		var share := range(w, duels.size(), workers).map(func(i: int) -> Dictionary: return duels[i])
		var path: String = "%s.job%d" % [ProjectSettings.globalize_path(_args["out"]), w]
		_write(path, {"duels": share})
		running.append([path, OS.create_process(OS.get_executable_path(), ["--headless", "--path", game,
			"-s", "tools/train_bots.gd", "--", "--job=" + path])])
	var leads := []
	leads.resize(duels.size())
	for w in workers:
		while OS.is_process_running(running[w][1]):
			OS.delay_msec(50)
		var done := _read(running[w][0] + ".done")
		for i in done["leads"].size():
			leads[w + i * workers] = done["leads"][i]
		DirAccess.remove_absolute(running[w][0])
		DirAccess.remove_absolute(running[w][0] + ".done")
	return leads


# --- the side that learns ---

func _make_rough() -> String:
	var rough: String = ProjectSettings.globalize_path(_args["out"]).get_base_dir().path_join("rough_game")
	for folder in ["scripts", "scripts/kits", "tools"]:
		DirAccess.make_dir_recursive_absolute(rough.path_join(folder))
		for file in DirAccess.get_files_at("res://" + folder):
			if file.ends_with(".gd"):
				DirAccess.copy_absolute(ProjectSettings.globalize_path("res://%s/%s" % [folder, file]), rough.path_join(folder).path_join(file))
	var config := FileAccess.get_file_as_string("res://scripts/config.gd")
	var steps := "const TICK_RATE := %d" % Cfg.TICK_RATE
	assert(steps in config)
	FileAccess.open(rough.path_join("scripts/config.gd"), FileAccess.WRITE).store_string(config.replace(steps, "const TICK_RATE := %d" % ROUGH_STEPS))
	FileAccess.open(rough.path_join("project.godot"), FileAccess.WRITE).store_string("config_version=5\n[application]\nconfig/name=\"rough\"\n[debug]\nfile_logging/enable_file_logging.pc=false\n")
	return rough


func _train() -> void:
	var rough := _make_rough()
	var stop := Time.get_ticks_msec() + int(float(_args["hours"]) * 3600000.0)
	var keys: Array = Numbers.ALL.keys()
	var start := keys.map(func(key: String) -> float: return _to_share(key, Numbers.standard()[key]))
	var state := {"keys": keys, "round": 0, "now": start.duplicate(), "best": start.duplicate(), "drift": _zeros(keys.size()), "spread": _zeros(keys.size()), "history": []}
	if FileAccess.file_exists(_args["out"]):
		var earlier := _read(_args["out"])
		if earlier.get("keys") == keys:
			state = earlier
		else:
			# The bots have learnt to use other numbers since: those they share are taken over, and the count starts again.
			for k in keys.size():
				if earlier["numbers"].has(keys[k]):
					state["now"][k] = clampf(_to_share(keys[k], earlier["numbers"][keys[k]]), 0.0, 1.0)
			state["best"] = state["now"].duplicate()
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	while Time.get_ticks_msec() < stop:
		state["round"] += 1
		_learn(state, keys, rng, rough)
		var last := Time.get_ticks_msec() >= stop
		if last or int(state["round"]) % CHECK_EVERY == 0:
			_check(state, start)
		state["numbers"] = _numbers(state["best"])
		_write(_args["out"], state)
		_report(state, last, maxf(0.0, (stop - Time.get_ticks_msec()) / 3600000.0))


# Says in plain words how far the training is, in progress.txt beside the numbers.
func _report(state: Dictionary, done: bool, left: float) -> void:
	var lines := ["FINISHED" if done else "RUNNING, %.1f hours left" % left, "Rounds: %d" % state["round"]]
	if state["history"].is_empty():
		lines.append("Not checked yet: that happens every %d rounds and at the end." % CHECK_EVERY)
	else:
		var check: Dictionary = state["history"].back()
		lines.append("At round %d, against the numbers it began with: %+.2f in fights and %+.2f in matches. Above 0 is better, about 1 a clear win." % [
			check["round"], check["start"]["fights"][0], check["start"]["pushes"][0]])
	FileAccess.open(_args["out"].get_base_dir().path_join("progress.txt"), FileAccess.WRITE).store_string("\n".join(lines) + "\n")


func _learn(state: Dictionary, keys: Array, rng: RandomNumberGenerator, rough: String) -> void:
	var duels := []
	var nudges := []
	for i in FIGHTS + PUSHES:
		var nudge := keys.map(func(key: String) -> float:
			var way := NUDGE if rng.randf() < 0.5 else -NUDGE
			return 0.0 if i < FIGHTS and key in Numbers.OVER_A_MATCH else way)
		nudges.append(nudge)
		duels.append({"drill": rng.randi_range(1000, 1000000), "push": i >= FIGHTS, "a": _moved(state["now"], nudge, 1.0), "b": _moved(state["now"], nudge, -1.0)})
	var leads := _play(duels, rough)
	var wins := _zeros(keys.size())
	for kind in [range(FIGHTS), range(FIGHTS, FIGHTS + PUSHES)]:
		var size := sqrt(_mean(kind.map(func(i: int) -> float: return leads[i] * leads[i]))) + 0.001
		for i in kind:
			for k in keys.size():
				wins[k] += signf(nudges[i][k]) * leads[i] / size / sqrt(kind.size())
	# Numbers that keep being pulled one way move a full step; those pulled back and forth stay about where they are.
	for k in keys.size():
		state["drift"][k] = MEMORY * state["drift"][k] + (1.0 - MEMORY) * wins[k]
		state["spread"][k] = 0.95 * state["spread"][k] + 0.05 * wins[k] * wins[k]
		var worn := 1.0 - pow(0.95, state["round"])
		state["now"][k] = clampf(state["now"][k] + STEP * state["drift"][k] / (1.0 - pow(MEMORY, state["round"])) / maxf(0.5, sqrt(state["spread"][k] / worn)), 0.0, 1.0)
	print("round %d" % state["round"])


# The numbers so far against the best, and against those the training began with.
func _check(state: Dictionary, start: Array) -> void:
	var line := {"round": state["round"]}
	for foe in [["best", state["best"]], ["start", start]]:
		var duels := range(CHECK_FIGHTS + CHECK_PUSHES).map(func(i: int) -> Dictionary:
			return {"drill": i, "push": i >= CHECK_FIGHTS, "a": state["now"], "b": foe[1]})
		var leads := _play(duels, ProjectSettings.globalize_path("res://"))
		var fights := _summed(leads.slice(0, CHECK_FIGHTS))
		var pushes := _summed(leads.slice(CHECK_FIGHTS))
		line[foe[0]] = {"fights": fights, "pushes": pushes}
		print("  against %s: fights %+.3f +- %.3f, pushes %+.3f +- %.3f" % [foe[0], fights[0], fights[1], pushes[0], pushes[1]])
	var ahead: Array = line["best"]["fights"]
	var pushed: Array = line["best"]["pushes"]
	if ahead[0] / ahead[1] + pushed[0] / pushed[1] > SURE * sqrt(2.0):
		state["best"] = state["now"].duplicate()
		line["taken"] = true
		print("  taken: ", _numbers(state["best"]))
	state["history"].append(line)


# --- small things ---

# Numbers are learnt as shares of the way from their least to their most.
static func _to_share(key: String, value: float) -> float:
	return inverse_lerp(Numbers.ALL[key][1], Numbers.ALL[key][2], value)


static func _numbers(shares: Array) -> Dictionary:
	var out := {}
	for i in shares.size():
		var key: String = Numbers.ALL.keys()[i]
		out[key] = snappedf(lerpf(Numbers.ALL[key][1], Numbers.ALL[key][2], shares[i]), 0.001)
	return out


static func _moved(from: Array, by: Array, way: float) -> Array:
	return range(from.size()).map(func(i: int) -> float: return clampf(from[i] + way * by[i], 0.0, 1.0))


static func _zeros(size: int) -> Array:
	return range(size).map(func(_i: int) -> float: return 0.0)


static func _mean(values: Array) -> float:
	return values.reduce(func(sum: float, x: float) -> float: return sum + x, 0.0) / values.size()


static func _summed(leads: Array) -> Array:
	var mean := _mean(leads)
	var spread := _mean(leads.map(func(x: float) -> float: return (x - mean) * (x - mean)))
	return [mean, maxf(0.001, sqrt(spread / leads.size()))]


static func _read(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(path))


static func _write(path: String, what: Dictionary) -> void:
	# Written beside and then put in place, so that being stopped halfway leaves the earlier file whole.
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	file.store_string(JSON.stringify(what))
	file.close()
	DirAccess.rename_absolute(path + ".new", path)
