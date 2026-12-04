extends "res://tests/suites/slapstick.gd"
# Lane gags (wave 4, showpiece pillar 2): the role tools' punchlines, the close kill, the world gags' sounds and size,
# and the proof that the world gags never move the sim. Reuses feature slapstick's camera and raster (watch_kill, rasterise).
#
#   tools  (rubric B5 strict) each role tool (KillGags.TOOL_GAGS) shows its word on a kill: seen from 20 m it covers
#          >= WORD_SHARE of the view, never lies on the aim box, and is gone after WORD_S (+ 1 frame)
#   close  (brief item 3) a kill 5 m from the lens covers >= CLOSE_SHARE of the view at its peak, flies TOWARD the lens,
#          and covers the aim point for <= AIM_CLEAR_S
#   world  (brief item 4) each of the 10 world gag kinds has a piece on the Cove and a sound of >= SOUND_MIN_S; no part
#          wider than HIDE_W hangs at body height (HIDE_Y) for longer than PIECE_HIDE_S
#   seen   (ruling 14 control) each kind's LOOK camera pose (CAM_M off, the clearest of 16 sides, as
#          tools/snapshot_world_gags.gd frames it) counts as seen by the camera, wall ray and all
#   same   (brief item 5) a seeded Cove bot match plays the same SAME_S with the world gags on and off, and they acted
#
# Bars: WORD_SHARE 1 % of the screen is the brief's "readable at 20 m"; CLOSE_SHARE 30 % is the brief's close kill.
# HIDE_W 0.9 m is a unit's shoulder width with a margin, HIDE_Y 0.8-2.2 m over the piece's ground the band a body fills.

const WORD_SHARE: float = 0.01
const WORD_RANGE_M: float = 20.0
const CLOSE_RANGE_M: float = 5.0
const CLOSE_SHARE: float = 0.30
const SOUND_MIN_S: float = 0.2
const HIDE_W: float = 0.9
const HIDE_Y: Vector2 = Vector2(0.8, 2.2)
const SAME_S: float = 60.0
const SAME_SEEDS: Array[int] = [7, 11, 23]
# The new classes are read by path, not by name, so this suite also runs on the base build (its fail-first lines)
const WORLD_PATH := "res://scripts/gags/world_gags.gd"
const SOUNDS_PATH := "res://scripts/gags/gag_sounds.gd"
const WORLD_GROUP := "world_gags"
const FrameProbe := preload("res://tests/lib/frame_probe.gd")
const CAM_M: float = 7.0 # as tools/snapshot_world_gags.gd
const CAM_UP: float = 2.2
const KINDS: Array[StringName] = [&"crab_pinch", &"barrel_roll", &"stall_boing", &"bell_ring", &"buoy_honk", &"chest_burst",
	&"wash_flap", &"gull_queue", &"hen_scatter", &"fish_leap"]
const WORD_S: float = 0.5 # WORD_S
const AIM_BOX: float = 0.08 # AIM_BOX
const PIECE_HIDE_S: float = 0.5 # PIECE_HIDE_S

func run() -> void:
	var only := str(arg("only", ""))
	MapRegistry.select(&"cove")
	if only == "" or only == "same":
		await section_world_same()
		if only == "same":
			return
	if only == "" or only == "seen":
		await section_seen()
		if only == "seen":
			return
	base_bodies()
	await boot(11)
	await freeze_ai()
	var gull := get_first_node_in_group("hat_gull")
	if gull:
		gull.set("active", false)
	await section_tools()
	await section_close()
	await section_world()
	await unboot()

# ---- the role tools' words ------------------------------------------------------------------------

func section_tools() -> void:
	var g := gags()
	var words: Node = g.get("words") if g else null
	if not check("tools: the kill gags have the role-tool words node (precondition)", words != null):
		return
	var pr := pair()
	var victim: BaseCharacter = pr[1]
	var killer: BaseCharacter = pr[0]
	var was := Roles.of(killer)
	for role: StringName in KillGags.TOOL_GAGS:
		var accent: StringName = KillGags.TOOL_GAGS[role]
		Roles.assign(killer, role)
		await frames(2)
		var at := victim.global_position
		var away := Vector3(at.x - killer.global_position.x, 0.0, at.z - killer.global_position.z).normalized()
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.global_position = at - away * WORD_RANGE_M + Vector3.UP * 1.7
		cam.look_at(at + Vector3.UP * 1.0, Vector3.UP)
		cam.make_current()
		await frames(1)
		ko(victim, killer)
		var best := 0.0
		var on_aim := false
		var up_frames := 0
		var first_up := -1
		var last_up := -1
		for f in 60:
			await physics_frame
			for w: Array in words.call("words"):
				if StringName(w[0]) != accent:
					continue
				var r: Rect2 = w[1]
				var view: Vector2 = w[2]
				best = maxf(best, r.get_area() / (view.x * view.y))
				var box := Rect2(view * 0.5 - Vector2.ONE * view.y * AIM_BOX * 0.5, Vector2.ONE * view.y * AIM_BOX)
				on_aim = on_aim or r.intersects(box)
				up_frames += 1
				if first_up < 0:
					first_up = f
				last_up = f
		cam.queue_free()
		await revive(victim)
		var max_frames := ceili(WORD_S * 60.0) + 1
		check("tools: %s's kill shows its word (%s) at %d m on %.2f %% of the view (bar %.0f %%), off the aim box, up %d frames, frame %d to %d (<= %d)" % [role,
			accent, int(WORD_RANGE_M), best * 100.0, WORD_SHARE * 100.0, up_frames, first_up, last_up, max_frames],
			up_frames > 0 and best >= WORD_SHARE and not on_aim and last_up - first_up + 1 <= max_frames, "on aim box" if on_aim else "")
	if was:
		Roles.assign(killer, was.id)

# ---- the close kill ---------------------------------------------------------------------------------

func section_close() -> void:
	var pr := pair()
	var out := await watch_kill(pr[1], pr[0], &"", 0.0, false, CLOSE_RANGE_M)
	check("close: a kill %d m from the lens covers %.0f %% of the view at its peak (bar %.0f %%), flies toward the lens (along %.2f < 0), aim covered %.2f s (<= %.1f)" % [
		int(CLOSE_RANGE_M), out.frame * 100.0, CLOSE_SHARE * 100.0, out.along, out.aim_s, AIM_CLEAR_S],
		out.logged >= 1 and out.frame >= CLOSE_SHARE and out.along < 0.0 and out.aim_s <= AIM_CLEAR_S, str(out))

# ---- the world gags: a piece and a sound each, nothing hides a body ---------------------------------

func section_world() -> void:
	var node := get_first_node_in_group(WORLD_GROUP)
	var have: Array = node.call("kinds") if node else []
	var missing := PackedStringArray()
	for k in KINDS:
		if not have.has(k):
			missing.append(String(k))
	check("world: each of the %d world gag kinds has a piece on the Cove (%d have one)" % [KINDS.size(), have.size()],
		node != null and missing.is_empty(), "missing " + ", ".join(missing))
	var short := PackedStringArray()
	for k in KINDS:
		var sounds: Script = load(SOUNDS_PATH) if ResourceLoader.exists(SOUNDS_PATH) else null
		var s: AudioStream = sounds.call("stream", k) if sounds else null
		var len_s := s.get_length() if s else 0.0
		if len_s < SOUND_MIN_S:
			short.append("%s %.2f s" % [k, len_s])
	check("world: each kind has its own sound of >= %.1f s (made in code)" % SOUND_MIN_S, short.is_empty(), ", ".join(short))
	if node == null:
		return
	var done := {}
	var hides := PackedStringArray()
	for p: Node3D in node.get("pieces"):
		var kind: StringName = p.get("kind")
		if done.has(kind):
			continue
		done[kind] = true
		var home: Vector3 = p.get("home")
		while float(p.get("since")) < float(p.call("tune", "cool")):
			await physics_frame
		var rest := _boxes(p)
		if not p.call("poke", home):
			hides.append("%s would not act" % kind)
			continue
		var hide_frames := 0
		for f in ceili(float(p.call("tune", "run")) * 60.0) + 10:
			await physics_frame
			if _hides_body(p, rest):
				hide_frames += 1
		if hide_frames / 60.0 > PIECE_HIDE_S:
			hides.append("%s %.2f s" % [kind, hide_frames / 60.0])
	check("world: no gag part wider than %.1f m stays at body height for more than %.1f s (%d kinds acted)" % [HIDE_W, PIECE_HIDE_S, done.size()],
		hides.is_empty() and done.size() == have.size(), ", ".join(hides))

## Each shown mesh's world box, by node (the piece at rest: a part that does not move is the map's art, like a crate)
func _boxes(p: Node3D) -> Dictionary:
	var out := {}
	for m in p.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.is_visible_in_tree():
			out[mi] = mi.global_transform * mi.get_aabb()
	return out

## A moving part (not at its rest box) wider than HIDE_W at body height
func _hides_body(p: Node3D, rest: Dictionary) -> bool:
	var home: Vector3 = p.get("home")
	var now := _boxes(p)
	for mi: MeshInstance3D in now:
		var box: AABB = now[mi]
		if rest.has(mi) and (rest[mi] as AABB).position.distance_to(box.position) < 0.05 and (rest[mi] as AABB).size.distance_to(box.size) < 0.05:
			continue
		var y := box.get_center().y - home.y
		if maxf(box.size.x, box.size.z) > HIDE_W and y >= HIDE_Y.x and y <= HIDE_Y.y:
			return true
	return false

# ---- the sim is the same with the world gags on and off ---------------------------------------------

func section_world_same() -> void:
	var world: Script = load(WORLD_PATH) if ResourceLoader.exists(WORLD_PATH) else null
	await _same_run(world, SAME_SEEDS[0], true) # the first boot of a process warms caches (as slapstick's same sim)
	var acts_on := PackedStringArray()
	var detail := PackedStringArray()
	var all_acted := true
	var all_off_none := true
	var all_same := true
	for seed_n: int in SAME_SEEDS: # ruling 7: >= 3 seeds
		var on: Dictionary = await _same_run(world, seed_n, true)
		var off: Dictionary = await _same_run(world, seed_n, false)
		var first_diff := -1
		var why := ""
		for k in on["samples"].size():
			var a: Array = on["samples"][k]
			var b: Array = off["samples"][k]
			var same: bool = a.size() == b.size() and a.back() == b.back()
			for j in mini(a.size(), b.size()) - 1:
				var unit_same: bool = (a[j][0] as Vector3).distance_to(b[j][0]) <= 0.001 and absf(a[j][1] - b[j][1]) <= 0.001
				if not unit_same and why == "":
					why = " (unit %d %s: %.2f m apart, hp %.0f vs %.0f)" % [j, on["names"][j] if j < on["names"].size() else "?", (a[j][0] as Vector3).distance_to(b[j][0]), a[j][1], b[j][1]]
				same = same and unit_same
			if not same and first_diff < 0:
				first_diff = k
		all_acted = all_acted and int(on["acts"]) > 0
		all_off_none = all_off_none and int(off["acts"]) == -1
		all_same = all_same and first_diff < 0
		acts_on.append("seed %d on %d off %d" % [seed_n, on["acts"], off["acts"]])
		detail.append("seed %d %s%s" % [seed_n, "identical" if first_diff < 0 else "differs after %d s" % ((first_diff + 1) * 5), why])
	# agent 9 control: gags on against gags ON AGAIN (same seed, same process). A difference here is not the gags.
	var again_seed: int = SAME_SEEDS[1]
	var run_a: Dictionary = await _same_run(world, again_seed, true)
	var run_b: Dictionary = await _same_run(world, again_seed, true)
	var control := "identical"
	for k in run_a["samples"].size():
		var ca: Array = run_a["samples"][k]
		var cb: Array = run_b["samples"][k]
		var cs: bool = ca.size() == cb.size() and ca.back() == cb.back()
		for j in mini(ca.size(), cb.size()) - 1:
			cs = cs and (ca[j][0] as Vector3).distance_to(cb[j][0]) <= 0.001 and absf(ca[j][1] - cb[j][1]) <= 0.001
		if not cs:
			control = "differs after %d s" % ((k + 1) * 5)
			break
	print("INFO  control: seed %d gags on against gags on again: %s" % [again_seed, control])
	check("same: each Cove run with the world gags on had acts and each run with them off had no node (the subject ran)", all_acted and all_off_none,
		", ".join(acts_on))
	check("same: %d seeds each play the same %d s on the Cove with the world gags on and off (positions, health, tickets every 5 s)" % [SAME_SEEDS.size(), int(SAME_S)],
		all_same and all_acted, ", ".join(detail))

func _same_run(world: Script, seed_n: int, on: bool) -> Dictionary:
	if world:
		world.set("enabled", on)
	await boot(seed_n)
	await replace_player_with_bot()
	var samples: Array = []
	var names: Array = []
	for c: BaseCharacter in characters():
		names.append(c.character_name)
	for k in int(SAME_S / 5.0):
		await sim_seconds(5.0)
		var row: Array = []
		for c: BaseCharacter in characters():
			row.append([c.global_position, c.health_component.current_hp])
		row.append([gm.blue_tickets, gm.red_tickets])
		samples.append(row)
	var node := get_first_node_in_group(WORLD_GROUP)
	var n := 0 if node else -1
	if node:
		for k in (node.get("fired") as Dictionary):
			n += int(node.get("fired")[k])
	await unboot()
	if world:
		world.set("enabled", true)
	return {"samples": samples, "acts": n, "names": names}

# ---- control: the LOOK camera pose of each kind counts as seen (ruling 14) ---------------------------

func section_seen() -> void:
	await boot(11)
	await freeze_ai()
	var node := get_first_node_in_group(WORLD_GROUP)
	if not check("seen: the Cove has the world gag node (precondition)", node != null, ""):
		await unboot()
		return
	for c: BaseCharacter in characters(): # the camera alone judges here: no unit may see a piece for it
		c.health_component.current_hp = 0
		c.health_component.is_dead = true
	node.visible = false
	var holder := Node3D.new()
	root.add_child(holder)
	FrameProbe.build(main_node.get_node("Map"), holder)
	await frames(3)
	node.visible = true
	var space := root.get_world_3d().direct_space_state
	var bad := PackedStringArray()
	var done := {}
	for p: Node3D in node.get("pieces"):
		var kind: StringName = p.get("kind")
		if done.has(kind):
			continue
		done[kind] = true
		var home: Vector3 = p.get("home")
		var at: Vector3 = p.call("view_point") if p.has_method("view_point") else home + Vector3.UP
		var away := Vector3(home.x, 0.0, home.z).normalized() * -1.0
		if away.length() < 0.5:
			away = Vector3.FORWARD
		var best := away
		var best_score := -1.0
		for k in 16:
			var dir := away.rotated(Vector3.UP, TAU * k / 16.0)
			var eye := home - dir * CAM_M + Vector3.UP * CAM_UP
			var clear := 0
			for h: float in [0.3, 0.8, 1.6]:
				if space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, home + Vector3.UP * h, FrameProbe.PROBE_LAYER)).is_empty():
					clear += 1
			var score := clear * 10.0 - absf(wrapf(TAU * k / 16.0, -PI, PI))
			if score > best_score:
				best_score = score
				best = dir
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.global_position = home - best * CAM_M + Vector3.UP * CAM_UP
		cam.look_at(home + Vector3.UP * 0.8, Vector3.UP)
		cam.make_current()
		await frames(2)
		var saw: bool = node.call("cam_sees", at, p.get("own_rids")) if node.has_method("cam_sees") else node.call("is_seen", at)
		var q := PhysicsRayQueryParameters3D.create(cam.global_position, at, 1)
		var hit := space.intersect_ray(q)
		print("SEEN %s %s at %s cam %s saw=%s ray_hit=%s" % [kind, p.get("spot_name"), str(at.snapped(Vector3.ONE * 0.1)), str(cam.global_position.snapped(Vector3.ONE * 0.1)), saw,
			"none" if hit.is_empty() else "%s@%s" % [String(root.get_path_to(hit["collider"])), str((hit["position"] as Vector3).snapped(Vector3.ONE * 0.1))]])
		if not saw:
			bad.append(String(kind))
		cam.queue_free()
	holder.queue_free()
	check("seen: each kind's LOOK camera pose counts as seen through the wall ray (%d kinds)" % done.size(), done.size() >= 10 and bad.is_empty(),
		"not seen: %s" % ", ".join(bad) if not bad.is_empty() else "all seen")
	await unboot()
