extends SceneTree

# Plays bot matches between the factions and reports who wins and why.
#   godot --headless --path . -s tests/balance.gd -- [--pairs=bastion/horde,...] [--seeds=1-4] [--minutes=40] [--budget=250] [--out=file]
# Each seed is played twice with the sides swapped. Runs that hit the time budget stop between matches; with --out the
# rows are appended, and `--report=file` sums up everything in it.

const Sim = preload("res://scripts/sim.gd")
const Cfg = preload("res://scripts/config.gd")

var _args := {}


func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		_args[arg.get_slice("=", 0).trim_prefix("--")] = arg.get_slice("=", 1)
	if _args.has("report"):
		_report(Array(FileAccess.get_file_as_string(_args["report"]).split("\n", false)).map(func(l: String) -> Dictionary: return JSON.parse_string(l)))
		quit()
		return
	var pairs: PackedStringArray = _args.get("pairs", "bastion/horde,bastion/covenant,horde/covenant").split(",")
	var seeds: PackedStringArray = _args.get("seeds", "1-2").split("-")
	var stop := Time.get_ticks_msec() + int(_args.get("budget", "250")) * 1000
	var longest := 0
	var rows := []
	for map_seed in range(int(seeds[0]), int(seeds[-1]) + 1):
		for pair in pairs:
			for swap in 2:
				if Time.get_ticks_msec() + longest > stop:
					print("time is up")
					_report(rows)
					quit()
					return
				var began := Time.get_ticks_msec()
				var teams := [pair.get_slice("/", swap), pair.get_slice("/", 1 - swap)]
				var row := _play(map_seed, teams)
				longest = maxi(longest, Time.get_ticks_msec() - began)
				rows.append(row)
				_keep(row)
				print("%d %s-%s: %s in %.1f min, kills %s (%d ms)" % [map_seed, teams[0], teams[1], row["won"], row["minutes"], row["kills"],
					Time.get_ticks_msec() - began])
	_report(rows)
	quit()


func _keep(row: Dictionary) -> void:
	if _args.has("out"):
		var f := FileAccess.open(_args["out"], FileAccess.READ_WRITE if FileAccess.file_exists(_args["out"]) else FileAccess.WRITE)
		f.seek_end()
		f.store_line(JSON.stringify(row))


func _play(map_seed: int, teams: Array) -> Dictionary:
	var sim := Sim.new(map_seed, [], teams)
	for i in int(float(_args.get("minutes", "40")) * 60.0) * Cfg.TICK_RATE:
		sim.step()
		sim.events.clear()
		if sim.winner >= 0:
			break
	var heroes := {}
	var towers := [0, 0]
	for e: Sim.Ent in sim.ents.values():
		if e.kind == Sim.Kind.HERO:
			heroes[e.faction + "/" + e.cls] = [e.damage_done, e.earned, e.kills, e.deaths, e.assists, e.level]
		elif e.kind == Sim.Kind.TOWER and e.alive:
			towers[e.team] += 1
	return {"seed": map_seed, "teams": teams, "won": teams[sim.winner] if sim.winner >= 0 else "nobody", "minutes": sim.time / 60.0,
		"kills": sim.team_kills, "towers": towers, "heroes": heroes}


func _report(rows: Array) -> void:
	var pairs := {}
	var heroes := {}
	for row in rows:
		var names: Array = row["teams"].duplicate()
		names.sort()
		var key := "%s v %s" % names
		if not pairs.has(key):
			pairs[key] = {"names": names, "won": [0, 0], "kills": [0, 0], "blue": 0, "minutes": []}
		var p: Dictionary = pairs[key]
		p["minutes"].append(row["minutes"])
		p["blue"] += int(row["won"] == row["teams"][0])
		for i in 2:
			p["won"][i] += int(row["won"] == names[i])
			p["kills"][i] += row["kills"][row["teams"].find(names[i])]
		for h in row["heroes"]:
			if not heroes.has(h):
				heroes[h] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0]
			for i in 6:
				heroes[h][i] += row["heroes"][h][i]
			heroes[h][6] += 1
	print("\n%d matches" % rows.size())
	for key in pairs:
		var p: Dictionary = pairs[key]
		var n: int = p["minutes"].size()
		p["minutes"].sort()
		print("%-22s n=%2d  %s %d%%  %s %d%%  (blue side %d%%)  minutes %.0f/%.0f/%.0f  kills %.0f-%.0f" % [key, n, p["names"][0],
			100 * p["won"][0] / n, p["names"][1], 100 * p["won"][1] / n, 100 * p["blue"] / n, p["minutes"][0], p["minutes"][n / 2],
			p["minutes"][-1], p["kills"][0] / float(n), p["kills"][1] / float(n)])
	print("%-20s %8s %7s %5s %5s %5s %5s" % ["hero (per match)", "damage", "gold", "K", "D", "A", "level"])
	var keys := heroes.keys()
	keys.sort()
	for h in keys:
		var x: Array = heroes[h].map(func(v: float) -> float: return v / heroes[h][6])
		print("%-20s %8.0f %7.0f %5.1f %5.1f %5.1f %5.1f" % [h, x[0], x[1], x[2], x[3], x[4], x[5]])
