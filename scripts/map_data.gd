extends RefCounted

const Cfg = preload("res://scripts/config.gd")

const T_GRASS := 0
const T_PATH := 1
const T_TREE := 2
const T_ROCK := 3
const T_PLAZA := 4
const T_BUSH := 5

# What cutting through a tile of trees counts for against walking round, in tiles, and how wide a trail is cut.
const CUT_COST := 12.0
const TRAIL_WIDTH := 1.4
# Room for the workers to go all the way round a mine.
const MINE_CLEAR := 4.5

var seed_value: int
var w := Cfg.MAP_W
var h := Cfg.MAP_H
var tiles := PackedByteArray()
var lane_waypoints := {}
var towers := []
var astar := AStarGrid2D.new()
var occupied := PackedByteArray()


func _init(map_seed: int = 1) -> void:
	seed_value = map_seed
	_generate()


static func blocks(t: int) -> bool:
	return t == T_TREE or t == T_ROCK


func tile_at(x: int, y: int) -> int:
	if x < 0 or y < 0 or x >= w or y >= h:
		return T_ROCK
	return tiles[y * w + x]


func is_walkable(p: Vector2) -> bool:
	return p.x >= 0.0 and p.y >= 0.0 and p.x < w and p.y < h and not astar.is_point_solid(Vector2i(p))


# Marks the cells under a building as blocked (or frees them), so paths go around it.
func occupy(center: Vector2, radius: float, on: bool) -> void:
	for y in range(int(floor(center.y - radius)), int(ceil(center.y + radius)) + 1):
		for x in range(int(floor(center.x - radius)), int(ceil(center.x + radius)) + 1):
			if x < 0 or y < 0 or x >= w or y >= h:
				continue
			if Vector2(x + 0.5, y + 0.5).distance_to(center) > radius:
				continue
			var i := y * w + x
			occupied[i] = clampi(occupied[i] + (1 if on else -1), 0, 255)
			astar.set_point_solid(Vector2i(x, y), blocks(tiles[i]) or occupied[i] > 0)


func set_occupied(cells: PackedByteArray) -> void:
	for i in cells.size():
		if cells[i] != occupied[i]:
			astar.set_point_solid(Vector2i(i % w, i / w), blocks(tiles[i]) or cells[i] > 0)
	occupied = cells


# Whether a tile lies within the wall of trees at the edge.
func _inside(x: int, y: int) -> bool:
	return x >= 1 and y >= 1 and x < w - 1 and y < h - 1


# The tiles inside the edge whose middle lies within `radius` of a point.
func _round(at: Vector2, radius: float) -> Array:
	var out := []
	for y in range(int(at.y - radius), int(at.y + radius) + 1):
		for x in range(int(at.x - radius), int(at.x + radius) + 1):
			if _inside(x, y) and Vector2(x + 0.5, y + 0.5).distance_to(at) < radius:
				out.append(y * w + x)
	return out


func _generate() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	tiles.resize(w * h)
	tiles.fill(T_GRASS)

	for i in 440:
		var cx := 4.0 + rng.randf() * (w - 8)
		var cy := 4.0 + rng.randf() * (h - 8)
		var r := 1.0 + rng.randf() * 2.4
		var kind := T_TREE if rng.randf() < 0.8 else T_ROCK
		for spot in _round(Vector2(cx, cy), r):
			tiles[spot] = kind

	for i in w:
		tiles[i] = T_TREE
		tiles[(h - 1) * w + i] = T_TREE
	for j in h:
		tiles[j * w] = T_TREE
		tiles[j * w + w - 1] = T_TREE

	for y in h:
		for x in w:
			var c := Vector2(x + 0.5, y + 0.5)
			for lane in Cfg.LANES:
				var d := distance_to_line(c, Cfg.LANE_PATHS[lane])
				if d < 2.2:
					tiles[y * w + x] = T_PATH
				elif d < 3.6 and blocks(tiles[y * w + x]):
					tiles[y * w + x] = T_GRASS
			for base in Cfg.BASE_POS:
				var d2 := c.distance_to(base)
				if d2 < 9.5:
					tiles[y * w + x] = T_PLAZA
				elif d2 < 12.0 and blocks(tiles[y * w + x]):
					tiles[y * w + x] = T_GRASS

	var clearings := [Vector3(52, 52, 3), Vector3(52, 31, 4), Vector3(52, 73, 4),
		Vector3(38, 30, 3), Vector3(66, 74, 3), Vector3(30, 58, 3), Vector3(74, 46, 3),
		Vector3(46, 62, 3), Vector3(58, 42, 3), Vector3(26, 44, 4.5), Vector3(78, 60, 4.5),
		Vector3(44, 68, 3.6), Vector3(60, 36, 3.6), Vector3(27, 25, 3.8), Vector3(77, 79, 3.8), Vector3(44, 25, 3.8), Vector3(60, 79, 3.8)]
	for team in 2:
		var mine := Cfg.mine_pos(team)
		clearings.append(Vector3(mine.x, mine.y, MINE_CLEAR))
	for cp in clearings:
		for i in _round(Vector2(cp.x, cp.y), cp.z):
			if blocks(tiles[i]):
				tiles[i] = T_GRASS

	var bush_seeds := [Vector2(26, 76), Vector2(30, 36), Vector2(17, 56), Vector2(44, 24), Vector2(48, 47),
		Vector2(40, 60), Vector2(60, 80), Vector2(56, 14), Vector2(27, 17), Vector2(44, 87)]
	for b in bush_seeds:
		for c in [b, Vector2(w - b.x, h - b.y)]:
			var n := 5 + rng.randi_range(0, 3)
			for i in n:
				var x := int(round(c.x + (rng.randf() - 0.5) * 3.4))
				var y := int(round(c.y + (rng.randf() - 0.5) * 3.4))
				if _inside(x, y) and tiles[y * w + x] == T_GRASS:
					tiles[y * w + x] = T_BUSH

	# Neither base may have the clearer roads: the map looks the same from both.
	for i in tiles.size() / 2:
		tiles[tiles.size() - 1 - i] = tiles[i]
	_open_camps()

	for lane in Cfg.LANES:
		lane_waypoints[lane] = _resample(Cfg.LANE_PATHS[lane], 3.0)

	for lane in Cfg.LANES:
		for f in Cfg.TOWER_FRACTIONS:
			var p := point_along_lane(lane, f).round()
			towers.append({"team": 0, "lane": lane, "pos": p})
			towers.append({"team": 1, "lane": Cfg.MIRRORED_LANE[lane], "pos": Vector2(w, h) - p})

	_build_astar()


# Cuts a trail to every camp the trees have closed off, the same on both sides, and grows over ground nobody can reach.
func _open_camps() -> void:
	var trails := AStarGrid2D.new()
	trails.region = Rect2i(0, 0, w, h)
	trails.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	trails.update()
	for i in tiles.size():
		if not _inside(i % w, i / w):
			trails.set_point_solid(Vector2i(i % w, i / w))
		elif blocks(tiles[i]):
			trails.set_point_weight_scale(Vector2i(i % w, i / w), CUT_COST)
	var reached := _reachable()
	for camp in Cfg.CREEP_CAMPS:
		var at := Vector2i(camp[0])
		if reached.has(at.y * w + at.x):
			continue
		for c in trails.get_id_path(at, Vector2i(Cfg.BASE_POS[0])):
			for i in _round(Vector2(c) + Vector2(0.5, 0.5), TRAIL_WIDTH):
				for side in [i, tiles.size() - 1 - i]:
					if blocks(tiles[side]):
						tiles[side] = T_GRASS
		reached = _reachable()
	for i in tiles.size():
		if not blocks(tiles[i]) and not reached.has(i):
			tiles[i] = T_TREE


# Every tile that can be walked to from a base.
func _reachable() -> Dictionary:
	var start := Vector2i(Cfg.BASE_POS[0])
	var out := {start.y * w + start.x: true}
	var edge := out.keys()
	while not edge.is_empty():
		var i: int = edge.pop_back()
		for next in [i - 1, i + 1, i - w, i + w]:
			if not out.has(next) and not blocks(tiles[next]):
				out[next] = true
				edge.append(next)
	return out


func _build_astar() -> void:
	astar.region = Rect2i(0, 0, w, h)
	astar.cell_size = Vector2(1, 1)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.update()
	occupied.resize(w * h)
	occupied.fill(0)
	for y in h:
		for x in w:
			if blocks(tiles[y * w + x]):
				astar.set_point_solid(Vector2i(x, y), true)


func find_path(from: Vector2, to: Vector2) -> PackedVector2Array:
	var a := _nearest_open(from, to)
	var b := _nearest_open(to, from)
	var out := PackedVector2Array()
	if a == b:
		out.append(to if is_walkable(to) else Vector2(b) + Vector2(0.5, 0.5))
		return out
	var cells := astar.get_id_path(a, b)
	if cells.is_empty():
		return out
	var pts := PackedVector2Array()
	for c in cells:
		pts.append(Vector2(c) + Vector2(0.5, 0.5))
	var anchor := from
	var i := 0
	while i < pts.size():
		var j := pts.size() - 1
		while j > i and not line_clear(anchor, pts[j]):
			j -= 1
		out.append(pts[j])
		anchor = pts[j]
		i = j + 1
	if is_walkable(to):
		out[out.size() - 1] = to
	return out


func line_clear(a: Vector2, b: Vector2) -> bool:
	var d := a.distance_to(b)
	var steps := int(ceil(d / 0.35))
	for s in range(1, steps + 1):
		var p := a.lerp(b, float(s) / steps)
		if not is_walkable(p) or not is_walkable(p + Vector2(0.25, 0.25)) or not is_walkable(p - Vector2(0.25, 0.25)):
			return false
	return true


# The open tile closest to a spot, and of those about as close the one on the side of `toward`.
func _nearest_open(spot: Vector2, toward: Vector2) -> Vector2i:
	var c := Vector2i(clampi(floori(spot.x), 0, w - 1), clampi(floori(spot.y), 0, h - 1))
	if not astar.is_point_solid(c):
		return c
	var best := c
	var least := INF
	for r in range(1, 8):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var n := c + Vector2i(dx, dy)
				if maxi(absi(dx), absi(dy)) < r or not astar.is_in_boundsv(n) or astar.is_point_solid(n):
					continue
				var at := Vector2(n) + Vector2(0.5, 0.5)
				var far := at.distance_to(spot) + 0.05 * at.distance_to(toward)
				if far < least:
					least = far
					best = n
		# The corners of this ring are further off than the sides of the next.
		if least < r + 1.0:
			break
	return best


func lane_waypoints_for(lane: String, team: int) -> PackedVector2Array:
	var wps: PackedVector2Array = lane_waypoints[lane]
	if team == 0:
		return wps
	var rev := PackedVector2Array()
	for i in range(wps.size() - 1, -1, -1):
		rev.append(wps[i])
	return rev


func point_along_lane(lane: String, t: float) -> Vector2:
	var wps: PackedVector2Array = lane_waypoints[lane]
	var total := 0.0
	for i in range(1, wps.size()):
		total += wps[i - 1].distance_to(wps[i])
	var want := t * total
	for i in range(1, wps.size()):
		var seg := wps[i - 1].distance_to(wps[i])
		if want <= seg:
			return wps[i - 1].lerp(wps[i], 0.0 if seg == 0.0 else want / seg)
		want -= seg
	return wps[wps.size() - 1]


static func _resample(points: Array, step: float) -> PackedVector2Array:
	var out := PackedVector2Array([points[0]])
	for i in range(1, points.size()):
		var a: Vector2 = points[i - 1]
		var b: Vector2 = points[i]
		var n := maxi(1, int(round(a.distance_to(b) / step)))
		for k in range(1, n + 1):
			out.append(a.lerp(b, float(k) / n))
	return out


static func distance_to_line(p: Vector2, points: Array) -> float:
	var best := INF
	for i in range(1, points.size()):
		var a: Vector2 = points[i - 1]
		var b: Vector2 = points[i]
		var ab := b - a
		var l2 := ab.length_squared()
		var t := 0.0 if l2 == 0.0 else clampf((p - a).dot(ab) / l2, 0.0, 1.0)
		best = minf(best, p.distance_to(a + ab * t))
	return best
