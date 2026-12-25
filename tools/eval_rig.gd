extends SceneTree

# Scores rigs by how much they tear: plays demanding clips, skins the mesh on the CPU and counts triangles stretched
# past STRETCH or squashed under SQUASH against the rest pose, per body part, plus the body's proportions.
#   godot --headless --path . -s tools/eval_rig.gd -- bastion/captain horde/brawler

const Models = preload("res://scripts/models.gd")

const CLIPS := ["Idle", "Walk", "Sword_Regular_A", "Sword_Regular_C", "TreeChopping", "Punch_Cross", "OverhandThrow",
	"Spell_Simple_Shoot", "Death01"]
const SAMPLES := 5
const STRETCH := 1.6
const SQUASH := 0.5


func _init() -> void:
	await process_frame
	for key in OS.get_cmdline_user_args():
		var made := Models.rigged_unit(key, 1.5)
		if made.is_empty():
			print(key, ": not found")
			continue
		root.add_child(made[0])
		await process_frame
		_report(key, made[1])
		made[0].queue_free()
	quit()


func _report(key: String, rig) -> void:
	var skel: Skeleton3D = rig.skeleton
	var player: AnimationPlayer = rig.player
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	var meshes: Array = skel.find_children("*", "MeshInstance3D", false, false)
	skel.reset_bone_poses()
	var rest := _skin_all(skel, meshes)
	var tris := _triangles(meshes)
	var bad := {}
	var worst := 0.0
	var total := 0
	var per_clip := []
	for clip in CLIPS:
		if not player.has_animation(clip):
			continue
		var before := 0
		for v in bad.values():
			before += v
		var seen := total
		var length := player.get_animation(clip).length
		for s in SAMPLES:
			player.play(clip)
			player.seek(length * (s + 0.5) / SAMPLES, true)
			var posed := _skin_all(skel, meshes)
			for t in tris:
				var ratio := 1.0
				for e in [[0, 1], [1, 2], [2, 0]]:
					var a: int = t[e[0]]
					var b: int = t[e[1]]
					var r0: float = rest[a].distance_to(rest[b])
					if r0 > 1e-5:
						var r: float = posed[a].distance_to(posed[b]) / r0
						ratio = r if absf(log(r)) > absf(log(ratio)) else ratio
				total += 1
				if ratio > STRETCH or ratio < SQUASH:
					var part: String = _part(t[3])
					bad[part] = bad.get(part, 0) + 1
				worst = maxf(worst, maxf(ratio, 1.0 / maxf(ratio, 1e-4)))
		var after := 0
		for v in bad.values():
			after += v
		per_clip.append("%s %.1f%%" % [clip, 100.0 * (after - before) / maxf(total - seen, 1)])
	var count := 0
	for v in bad.values():
		count += v
	var parts := bad.keys()
	parts.sort_custom(func(x, y): return bad[x] > bad[y])
	var top := []
	for p in parts.slice(0, 4):
		top.append("%s %.2f%%" % [p, 100.0 * bad[p] / maxf(total, 1)])
	print("%s: torn %.2f%% of triangle-poses, worst x%.1f, parts: %s | %s" % [key, 100.0 * count / maxf(total, 1), worst,
		", ".join(top), _proportions(skel, rest)])
	print("    per clip: ", ", ".join(per_clip))


var _owner: PackedStringArray = []


func _skin_all(skel: Skeleton3D, meshes: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	_owner = PackedStringArray()
	for mi: MeshInstance3D in meshes:
		var skin: Skin = mi.skin
		var binds := []
		for i in skin.get_bind_count():
			var bone := skin.get_bind_bone(i)
			if bone < 0:
				bone = skel.find_bone(skin.get_bind_name(i))
			binds.append(skel.get_bone_global_pose(bone) * skin.get_bind_pose(i))
		for s in mi.mesh.get_surface_count():
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var per := bones.size() / maxi(verts.size(), 1)
			for v in verts.size():
				var p := Vector3.ZERO
				var top_w := -1.0
				var top_b := 0
				for k in per:
					var w := weights[v * per + k]
					if w > 0.0:
						p += (binds[bones[v * per + k]] * verts[v]) * w
						if w > top_w:
							top_w = w
							top_b = bones[v * per + k]
				out.append(p)
				_owner.append(skel.get_bone_name(skin.get_bind_bone(top_b)) if skin.get_bind_bone(top_b) >= 0 else skin.get_bind_name(top_b))
	return out


func _triangles(meshes: Array) -> Array:
	var tris := []
	var offset := 0
	for mi: MeshInstance3D in meshes:
		for s in mi.mesh.get_surface_count():
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			for i in range(0, idx.size(), 3):
				tris.append([idx[i] + offset, idx[i + 1] + offset, idx[i + 2] + offset, _owner[idx[i] + offset]])
			offset += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	return tris


func _part(bone: String) -> String:
	for group in ["Hand", "LowerArm", "UpperArm", "Shoulder", "Foot", "Toes", "LowerLeg", "UpperLeg", "Head", "Neck"]:
		if bone.contains(group):
			return group
	return bone


func _proportions(skel: Skeleton3D, rest: PackedVector3Array) -> String:
	var top := -INF
	var bottom := INF
	for p in rest:
		top = maxf(top, p.y)
		bottom = minf(bottom, p.y)
	var h := top - bottom
	var g := func(n: String) -> Vector3: return skel.get_bone_global_rest(skel.find_bone(n)).origin
	var leg: float = g.call("LeftUpperLeg").distance_to(g.call("LeftLowerLeg")) + g.call("LeftLowerLeg").distance_to(g.call("LeftFoot"))
	return "head %.2f, leg %.2f of height" % [(top - g.call("Neck").y) / h, leg / h]
