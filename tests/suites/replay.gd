extends "res://tests/lib/test_case.gd"
# Replays: the recorder (what it costs and keeps), the file format, the replay player (puppets on the recorded
# spots, every event again in its frame, slow motion), the killcam (in time, over before the respawn, the killer
# and the victim in view, skippable) and the highlight finder (a planted triple kill comes out on top).
#   -- seconds=50   how much of a match to record for the replay checks

const TICK_KEY := 60.0

var truth: Dictionary = {} # round(match time * 60) -> {unit id: position}

## R-F1 (2026-12-03): the camera style checks frame one recorded match, so they move with the match path. They are
## judged at the median of STYLE_SEEDS' recordings (a check passes when 2 of 3 pass; every bar keeps its number). The
## other checks of the record and replay part count on the first seed only; the other seeds print them as INFO.
## The skip rule: a recording with no kill has no hero to frame, so its seed makes no style check and does not vote
## (SKIP line: the seed and why); the vote needs MIN_VOTERS seeds with a kill, else every style check FAILs.
const STYLE_SEEDS: Array[int] = [7, 8, 9]
const MIN_VOTERS := 2
const STYLE_PREFIX := "camera style "

var _seed_now := -1 # the seed being recorded and replayed (STYLE_SEEDS), -1 outside that part
var _votes: Array = [] # one a seed: [[label, ok, detail], ...] of its camera style checks, in order
var _skipped: Dictionary = {} # seed -> why it does not vote (the skip rule)

func run() -> void:
	timeout_sec = 380.0
	for s: int in STYLE_SEEDS:
		_seed_now = s
		_votes.append([])
		var rec := await _record_a_match(arg("seconds", 50.0), s)
		if rec == null:
			_seed_now = -1
			return
		await _replay_it(rec)
		await unboot() # the replay stage goes before the next seed boots (a kept stage doubles the flags and the navmesh)
	_seed_now = -1
	_vote_out()
	await _killcam()
	await _watch_the_finish()
	_highlights()

# ---- the recorder ---------------------------------------------------------------------------

## A camera style check of a seed is kept for the vote; any other check counts on the first seed and prints as INFO on the others
func check(label: String, ok: bool, detail: String = "") -> bool:
	if _seed_now < 0 or (_seed_now == STYLE_SEEDS[0] and not label.begins_with(STYLE_PREFIX)):
		return super(label, ok, detail)
	if label.begins_with(STYLE_PREFIX):
		(_votes[-1] as Array).append([label, ok, detail])
	print("INFO  seed %d %s %s%s" % [_seed_now, "pass" if ok else "fail", label, "   [" + detail + "]" if detail != "" else ""])
	return ok

func metric(name: String, value: float) -> void:
	if _seed_now < 0 or _seed_now == STYLE_SEEDS[0]:
		super(name, value)

## One check a camera style check: passes when 2 of the 3 seeds pass it (its median); the label and detail of a seed that
## voted the way the vote went, then each seed's verdict and detail
func _vote_out() -> void:
	var voters: Array[int] = []
	var votes: Array = []
	for j in STYLE_SEEDS.size():
		if _skipped.has(STYLE_SEEDS[j]):
			print("SKIP  [replay] camera style: seed %d does not vote: %s" % [STYLE_SEEDS[j], _skipped[STYLE_SEEDS[j]]])
		else:
			voters.append(STYLE_SEEDS[j])
			votes.append(_votes[j])
	if not super.check("camera style checks: at least %d of the seeds %s have a kill to frame (the skip rule)" % [MIN_VOTERS, str(STYLE_SEEDS)], voters.size() >= MIN_VOTERS,
		"voting %s, skipped %s" % [str(voters), str(_skipped)]):
		return
	var n: int = (votes[0] as Array).size()
	var same := votes.all(func(v: Array) -> bool: return v.size() == n)
	if not super.check("camera style checks: every voting seed of %s made the same %d checks" % [str(voters), n], same and n > 0, str(votes.map(func(v: Array) -> int: return v.size()))):
		return
	for i in n:
		var rows: Array = votes.map(func(v: Array) -> Array: return v[i])
		var ok := rows.filter(func(r: Array) -> bool: return r[1]).size() * 2 > rows.size()
		var pick: Array = rows.filter(func(r: Array) -> bool: return r[1] == ok)[0]
		var why: Array = []
		for j in rows.size():
			why.append("seed %d %s: %s" % [voters[j], "pass" if rows[j][1] else "FAIL", rows[j][2]])
		super.check("%s (median of %d recordings)" % [pick[0], rows.size()], ok, " | ".join(why) + ("" if _skipped.is_empty() else " | skipped %s" % str(_skipped.keys())))

func _record_a_match(seconds: float, rng_seed: int = 7) -> ReplayRecording:
	truth.clear()
	await boot(rng_seed)
	await replace_player_with_bot()
	var recorder := main_node.get_node_or_null("ReplayRecorder") as ReplayRecorder
	if not check("the match carries a replay recorder", recorder != null):
		return null
	var spare := ReplayRecorder.new()
	check("a recorder keeps a ring of the last 10 s by default; a match's keeps it all (the Play of the Match, scripts/arc/)", spare.window == ReplayRecorder.RING_SECONDS and recorder.window == INF)
	spare.free()
	recorder.window = INF # this run keeps everything, to compare with what really happened
	recorder.cost_usec = 0
	recorder.cost_frames = 0
	for i in roundi(seconds * 60.0):
		await physics_frame
		# after physics_frame and before this frame's nodes run: the state the recorder sampled last frame
		var at := {}
		for u in characters():
			at[int(u.get_meta(UnitState.META_ID, -1))] = u.global_position
		truth[roundi(gm.match_time * TICK_KEY)] = at
	var rec := recorder.recording
	var cost := recorder.cost_ms_per_frame()
	metric("recorder_ms_per_frame", cost)
	check("recording costs well under 0.3 ms a frame (sampling 10 units at 20 Hz and every event)", cost < 0.15, "%.4f ms over %d frames" % [cost, recorder.cost_frames])
	between("20 samples a second", rec.times.size() / maxf(0.1, rec.duration()), 19.5, 20.5, " Hz")
	var units_per_sample: int = ReplayRecording.decode_sample(rec.samples[rec.samples.size() / 2])["units"].size()
	check("every sample holds all ten units", units_per_sample == 10, "%d" % units_per_sample)
	var kinds := {}
	for e: Array in rec.events:
		kinds[int(e[1])] = int(kinds.get(int(e[1]), 0)) + 1
	var K := ReplayRecording.Kind
	check("events: shots, damage and spawns were recorded", kinds.get(K.SHOT, 0) > 20 and kinds.get(K.DAMAGE, 0) > 5 and kinds.get(K.SPAWN, 0) >= 10, str(kinds))
	var hits := rec.events_of(K.SHOT).filter(func(e: Array) -> bool: return int(e[8]) >= 0)
	var bullet_damage := rec.events_of(K.DAMAGE).filter(func(e: Array) -> bool: return int(e[3]) >= 0).size()
	check("a shot that hit names its target (as many as there were bullet hits)", hits.size() > 0 and hits.size() <= bullet_damage, "%d shots with a target, %d damage events" % [hits.size(), bullet_damage])
	var worst := 0.0
	var compared := 0
	for k in rec.times.size():
		var key := roundi(rec.times[k] * TICK_KEY)
		if not truth.has(key):
			continue
		var s := ReplayRecording.decode_sample(rec.samples[k])
		for id: int in s["units"]:
			if truth[key].has(id):
				worst = maxf(worst, (s["units"][id]["pos"] as Vector3).distance_to(truth[key][id]))
				compared += 1
	check("a sample keeps every position to within 1 cm of the real one", compared > 1000 and worst < 0.01, "worst %.4f m over %d positions" % [worst, compared])

	# the file: written, read back whole, and small
	var path := OS.get_environment("TMPDIR").path_join("toonfront_replay_test_%d.tfr" % OS.get_process_id()) if OS.get_environment("TMPDIR") != "" else "/tmp/toonfront_replay_test_%d.tfr" % OS.get_process_id()
	check("the recording saves to a file", rec.save(path) == OK, path)
	var size := FileAccess.get_file_as_bytes(path).size()
	var per_minute := size / maxf(0.1, rec.duration() / 60.0)
	metric("bytes_per_minute", per_minute)
	check("a minute of a 5 v 5 fight takes under 200 KB on disk", per_minute < 200000.0, "%d bytes for %.0f s = %.0f KB/min" % [size, rec.duration(), per_minute / 1000.0])
	var back := ReplayRecording.load_file(path)
	DirAccess.remove_absolute(path)
	check("it loads back the same: units, samples and events", back != null and back.times.size() == rec.times.size() and back.events.size() == rec.events.size()
		and back.units.size() == rec.units.size() and back.samples[5] == rec.samples[5] and str(back.events[-1]) == str(rec.events[-1]) and back.meta["map"] == String(MapRegistry.active().id))
	check("the recording knows the map and its three flags", (rec.meta.get("flags", []) as Array).size() == 3, str(rec.meta.get("flags", [])))
	return back

# ---- the replay player ----------------------------------------------------------------------

func _replay_it(rec: ReplayRecording) -> void:
	await unboot()
	main_node = ReplayWorld.build_stage(self)
	var stage_gm := main_node.get_node("GameManager") as GameManager
	await frames(5)
	check("a replay stage has the map and nobody in it", characters().is_empty() and ReplayWorld.flags(self).size() == 3, "%d characters" % characters().size())
	var replay := ReplayPlayer.new()
	replay.drive_flags = true
	replay.game_manager = stage_gm
	main_node.add_child(replay)
	var fired: Array = [] # [replay time when fired, event time, kind]
	replay.event_fired.connect(func(e: Array) -> void: fired.append([replay.time, float(e[0]), int(e[1])]))
	var feed_kills := [0]
	stage_gm.unit_killed.connect(func(_v: BaseCharacter, _k: BaseCharacter, _h: bool) -> void: feed_kills[0] += 1)
	var from := rec.start_time()
	var to := rec.end_time()
	replay.play(rec, from, to)
	replay.playing = false # this check steps it by hand, one frame of match time at a time
	check("one puppet per recorded unit", replay.puppets.size() == 10, "%d" % replay.puppets.size())
	var worst := 0.0
	var worst_detail := ""
	var compared := 0
	var flag_worst := 0.0
	var tracers_seen := 0
	var dt := 1.0 / 60.0
	var sample_keys := {}
	for t in rec.times:
		sample_keys[roundi(t * TICK_KEY)] = true
	while replay.time < to - 0.0001:
		replay.advance(dt)
		await process_frame
		tracers_seen = maxi(tracers_seen, CombatFX.for_tree(self).active_tracers())
		var key := roundi(replay.time * TICK_KEY)
		if not sample_keys.has(key) or not truth.has(key):
			continue
		for id: int in replay.puppets:
			if truth[key].has(id) and replay.puppets[id].visible:
				var err := (replay.puppets[id] as Node3D).global_position.distance_to(truth[key][id])
				if err > worst:
					worst_detail = "unit %d at t=%.3f: puppet %s, real %s, recorded %s" % [id, replay.time, str(replay.puppets[id].global_position), str(truth[key][id]), str(rec.unit_at(id, replay.time))]
				worst = maxf(worst, err)
				compared += 1
		var at := rec.state_at(replay.time)
		var stage_flags := ReplayWorld.flags(self)
		for k in stage_flags.size():
			flag_worst = maxf(flag_worst, absf(stage_flags[k].capture_progress - float(at["flags"][k][1])))
	metric("replay_position_error_m", worst)
	check("replayed puppets stand where the units really stood at every sample (within 1 cm)", compared > 1000 and worst < 0.01, "worst %.4f m over %d positions; %s" % [worst, compared, worst_detail])
	var expected := rec.events.size() - rec.first_event_after(from)
	var late := fired.filter(func(f: Array) -> bool: return f[0] - f[1] > dt + 0.0001 or f[0] < f[1] - 0.0001)
	check("every event fires again, each within one frame of its time", fired.size() == expected and late.is_empty(), "%d of %d fired, %d off by more than a frame: %s" % [fired.size(), expected, late.size(), str(late.slice(0, 3))])
	var kills := fired.filter(func(f: Array) -> bool: return f[2] == ReplayRecording.Kind.KILL).size()
	check("kills reach the HUD's kill feed through the stage's match signals", kills == feed_kills[0], "%d kills, %d in the feed" % [kills, feed_kills[0]])
	check("the flags show the recorded owner and progress", flag_worst < 0.05, "worst %.3f %%" % flag_worst)
	check("re-fired shots draw their tracers", tracers_seen > 0, "%d at most in flight" % tracers_seen)
	var dead_puppets := replay.puppets.values().filter(func(p: BaseCharacter) -> bool: return p.health_component.is_dead).size()
	var dead_now := (rec.state_at(to)["units"] as Dictionary).values().filter(func(s: Dictionary) -> bool: return not s["alive"]).size()
	check("the fallen lie where they fell, the living stand (alive matches the recording at the end)", dead_puppets == dead_now, "%d dead puppets, %d dead in the recording" % [dead_puppets, dead_now])

	# slow motion: half speed from the middle, through the replay's own clock
	fired.clear()
	var mid := (from + to) * 0.5
	replay.play(rec, mid, minf(to, mid + 6.0))
	replay.speed = 0.5
	while replay.playing:
		await process_frame
	var slow_late := fired.filter(func(f: Array) -> bool: return f[0] - f[1] > 0.5 * dt + 0.002 or f[0] < f[1] - 0.0001)
	check("at half speed every event still fires within one (half-speed) frame", not fired.is_empty() and slow_late.is_empty(), "%d events, %d late" % [fired.size(), slow_late.size()])
	# the replay camera, started on a unit lying dead (a clip that opens just before a respawn): above the ground,
	# near the body, and a cut (not a flight across the map) when the unit respawns
	var dead_at := -1.0
	var dead_id := -1
	for e: Array in rec.events_of(ReplayRecording.Kind.KILL):
		if float(e[0]) > from + 1.0 and float(e[0]) < to - 6.0:
			dead_at = float(e[0]) + 1.0
			dead_id = int(e[2])
			break
	if dead_id >= 0:
		replay.play(rec, dead_at, minf(to, dead_at + 9.0))
		replay.playing = false
		var cam := ReplayCamera.new()
		main_node.add_child(cam)
		cam.setup(replay, {"hero": dead_id, "kills": [], "wide": []}, [], true)
		var lowest := INF
		var farthest := 0.0
		while replay.playing or replay.time < replay.end_time - 0.0001:
			replay.advance(1.0 / 60.0)
			cam.frame(1.0 / 60.0)
			lowest = minf(lowest, cam.global_position.y - Terrain.height(cam.global_position.x, cam.global_position.z))
			farthest = maxf(farthest, cam.global_position.distance_to(replay.puppet(dead_id).global_position))
			if replay.time >= replay.end_time - 0.0001:
				break
		cam.queue_free()
		check("a replay camera started on a fallen unit stays above the ground and near it, through its respawn", lowest > 0.2 and farthest < 12.0,
			"lowest %.2f m over the ground, farthest %.1f m from the unit" % [lowest, farthest])
	# every camera style frames the hero and the victim at each of the hero's kills, and stays above the ground
	var tally := {}
	for e: Array in rec.events_of(ReplayRecording.Kind.KILL):
		if int(e[3]) >= 0:
			tally[int(e[3])] = int(tally.get(int(e[3]), 0)) + 1
	var hero_id := -1
	for id: int in tally:
		if hero_id < 0 or tally[id] > tally[hero_id]:
			hero_id = id
	var hero_kills: Array = rec.events_of(ReplayRecording.Kind.KILL).filter(func(e: Array) -> bool: return int(e[3]) == hero_id) \
		.map(func(e: Array) -> Array: return [float(e[0]), int(e[2]), bool(e[4]), str(e[5]), float(e[6])])
	for frame_shape: Array in [[Vector2i(1080, 1920), true], [Vector2i(1920, 1080), false]]:
		root.size = frame_shape[0]
		for style in ReplayCamera.STYLES:
			_check_style(replay, rec, from, to, hero_id, hero_kills, style, frame_shape[1])
	root.size = Vector2i(1280, 720)
	# the wide shot on a capture: a hard cut, then a slow drift round the flag (never a frozen frame), the flag in view
	var flag_at: Vector3 = (rec.meta["flags"] as Array)[0]["pos"]
	var w0 := from + 2.0
	replay.play(rec, from, minf(to, from + 8.0))
	replay.playing = false
	var wide_cam := ReplayCamera.new()
	main_node.add_child(wide_cam)
	wide_cam.setup(replay, {"hero": hero_id, "kills": [], "wide": [[w0, w0 + 3.0, 0]]}, [flag_at], true, "follow")
	var wide_frames := 0
	var wide_moving := 0
	var flag_seen := 0
	var prev := Vector3.INF
	while replay.time < w0 + 3.0:
		replay.advance(1.0 / 60.0)
		wide_cam.frame(1.0 / 60.0)
		if wide_cam.shot == "wide":
			wide_frames += 1
			wide_moving += int(prev.is_finite() and wide_cam.global_position.distance_to(prev) > 0.001)
			flag_seen += int(wide_cam.sees(flag_at + Vector3.UP * 1.2)["on_screen"])
			prev = wide_cam.global_position
	wide_cam.queue_free()
	check("the wide shot on a capture keeps moving (every frame) and keeps the flag in view", wide_frames > 150 and wide_moving >= wide_frames - 1 and flag_seen == wide_frames,
		"%d wide frames, %d moving, flag seen in %d" % [wide_frames, wide_moving, flag_seen])
	_pre_kits_replay(replay)
	replay.stop()
	check("a stopped replay parks its puppets out of sight", replay.puppets.is_empty() and replay.spare.all(func(p: BaseCharacter) -> bool: return not p.visible))

func _check_style(replay: ReplayPlayer, rec: ReplayRecording, from: float, to: float, hero_id: int, hero_kills: Array, style: String, vertical: bool) -> void:
	if hero_kills.is_empty(): # the skip rule (see STYLE_SEEDS): no kill, no hero to frame, no vote
		_skipped[_seed_now] = "no kill in its %.0f s recording (%d kill events, none with a killer), so no hero to frame" % [rec.duration(), rec.events_of(ReplayRecording.Kind.KILL).size()]
		return
	var t0 := maxf(from, float(hero_kills[0][0]) - 3.0)
	var t1 := minf(to, float(hero_kills[-1][0]) + 1.0)
	replay.play(rec, t0, t1)
	replay.playing = false
	var cam := ReplayCamera.new()
	main_node.add_child(cam)
	cam.setup(replay, {"hero": hero_id, "kills": hero_kills, "wide": []}, [], vertical, style)
	cam.make_current()
	cam.start_intro(1.4)
	var framed := 0
	var detail := ""
	var lowest := INF
	var k := 0
	var crowd := {"share": 0.0, "unit": "", "gap": INF, "blocked": 0, "frames": 0, "walled": 0, "still_run": 0, "longest_still": 0}
	var last_xform := Transform3D()
	var hero_seen_at := -INF # the last time the hero was on screen
	var cuts := 0
	while replay.time < t1 - 0.0001:
		var before := replay.time
		replay.advance(1.0 / 60.0)
		cam.frame(1.0 / 60.0)
		if cam.sees(cam.hero_probe(replay.puppet(hero_id)))["on_screen"]:
			hero_seen_at = replay.time
		lowest = minf(lowest, cam.global_position.y - Terrain.height(cam.global_position.x, cam.global_position.z))
		var c := cam.crowding()
		crowd["frames"] += 1
		var hero_body := replay.puppet(hero_id)
		if not hero_body.health_component.is_dead and not cam.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(cam.global_position, cam.hero_probe(hero_body), 1)).is_empty():
			crowd["walled"] += 1
		var moved := cam.global_position.distance_to(last_xform.origin) > 0.001 or not cam.global_transform.basis.is_equal_approx(last_xform.basis)
		crowd["still_run"] = 0 if moved else crowd["still_run"] + 1
		crowd["longest_still"] = maxi(crowd["longest_still"], crowd["still_run"])
		last_xform = cam.global_transform
		crowd["gap"] = minf(crowd["gap"], c["gap"])
		crowd["blocked"] += int(c["blocker"] != "")
		if c["share"] > crowd["share"]:
			crowd["share"] = c["share"]
			crowd["unit"] = c["unit"]
		while k < hero_kills.size() and before < float(hero_kills[k][0]) + 0.0001 and replay.time >= float(hero_kills[k][0]) - 0.0001:
			var on_hero: bool = cam.sees(cam.hero_probe(replay.puppet(hero_id)))["on_screen"]
			var on_victim: bool = cam.sees(replay.puppet(hero_kills[k][1]).global_position + Vector3(0.0, 0.8, 0.0))["on_screen"]
			# lane replaycam, main's ruling 2026-11-27: a kill shows the victim. With no two-shot (a wall behind the
			# hero) the lens cuts to the victim: then the victim at the kill, and the hero in the second before it
			var kill_ok := on_hero and on_victim if cam.two_shot else on_victim and hero_seen_at >= float(hero_kills[k][0]) - 1.0
			framed += int(kill_ok)
			cuts += int(cam.victim_cut)
			if not kill_ok:
				var hb := replay.puppet(hero_id)
				detail += "kill at %.1f: hero %s victim %s two-shot %s cut %s, hero last seen %.2f s before (%s, %.1f m, hero %.1f m from the lens, alive %s); " % [hero_kills[k][0], on_hero, on_victim, cam.two_shot, cam.victim_cut,
					float(hero_kills[k][0]) - hero_seen_at, hero_kills[k][3], hero_kills[k][4], cam.global_position.distance_to(hb.global_position), not hb.health_component.is_dead]
			k += 1
	cam.queue_free()
	var shape := "vertical" if vertical else "landscape"
	metric("camera_%s_%s_worst_crowd_share" % [style, shape], crowd["share"])
	check("camera style %s, %s frame: no wall between the lens and the hero (98 %% of frames), and the lens never stands still for 0.8 s" % [style, shape],
		crowd["walled"] <= crowd["frames"] * 0.02 and crowd["longest_still"] < 48, "walled in %d of %d frames, longest still %d frames" % [crowd["walled"], crowd["frames"], crowd["longest_still"]])
	check("camera style %s, %s frame: no other unit within %.1f m of the lens or filling over %d %% of the frame, and the hero is seen clear of units in 95 %% of frames" % [style, shape, ReplayCamera.UNIT_GAP_M, roundi(ReplayCamera.CROWD_SHARE * 100.0)],
		crowd["gap"] >= ReplayCamera.UNIT_GAP_M and crowd["share"] <= ReplayCamera.CROWD_SHARE and crowd["blocked"] <= crowd["frames"] * 0.05,
		"nearest body %.2f m, worst share %.1f %% (%s), hero blocked in %d of %d frames" % [crowd["gap"], crowd["share"] * 100.0, crowd["unit"], crowd["blocked"], crowd["frames"]])
	metric("camera_%s_%s_kills_framed" % [style, "vertical" if vertical else "landscape"], framed / maxf(1.0, hero_kills.size()))
	check("camera style %s, %s frame: the hero and the victim are on screen at each of the hero's %d kills (with no two-shot: the victim, and the hero in the second before), and it stays above the ground" % [style, "vertical" if vertical else "landscape", hero_kills.size()],
		k == hero_kills.size() and framed == hero_kills.size() and lowest > 0.2, "%d of %d framed (%d by a cut to the victim), lowest %.2f m over the ground; %s" % [framed, hero_kills.size(), cuts, lowest, detail])

# Feature kits (BRIEF "Wire"): a recording made before the kits still loads and plays. A recording holds unit states and
# events, never commands, and kits changed neither the format (VERSION 1) nor a sample's fields, so an old replay
# plays EXACTLY what was recorded - also what the kits retired: a Boarder (unit 3) bandaging with the old shared E, a
# Blazing (old Q) burn on a Crimson. The new commands' meaning (E gadget, Q moment) never enters a replay.
func _pre_kits_replay(replay: ReplayPlayer) -> void:
	var old := _planted_recording()
	old.units[3]["role"] = "boarder"
	var K := ReplayRecording.Kind
	var marked := ReplayRecording.new()
	marked.meta = old.meta
	marked.units = old.units
	marked.events = old.events.duplicate()
	for i in old.samples.size():
		var t: float = old.times[i]
		var s := ReplayRecording.decode_sample(old.samples[i])
		var states: Array = s["units"].values()
		for st: Dictionary in states:
			if t >= 20.0 and t < 23.0:
				st["bandaging"] = st["bandaging"] or int(st["id"]) == 3
				st["burning"] = st["burning"] or int(st["id"]) == 7
		marked.add_sample(ReplayRecording.encode_sample(t, s["tickets"], s["flags"], states), t)
	# an old Blazing shot (is_blazing true, the shared Q of the first prototype) from Dawson (2) at Kane (7)
	marked.add_event([21.0, K.SHOT, 2, Vector3(-29, 1.2, 3), Vector3(-12, 1.2, 3), Vector3.UP, 0, true, 7, false, 0])
	marked.events.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0])) # the player reads them in time order
	var bytes := marked.to_bytes()
	var back := ReplayRecording.from_bytes(bytes)
	var parsed := back != null and ReplayRecording.VERSION == 1 and back.samples.size() == marked.samples.size() and back.events.size() == marked.events.size()
	var shown := {"bandaging": false, "burning": false, "after": true}
	if parsed:
		replay.play(back, 18.0, 26.0)
		replay.playing = false
		while replay.time < 25.0:
			replay.advance(1.0 / 60.0)
			var boarder := replay.puppet(3)
			var crimson := replay.puppet(7)
			if boarder == null or crimson == null:
				break
			if replay.time > 20.5 and replay.time < 22.5:
				shown["bandaging"] = shown["bandaging"] or boarder.is_bandaging()
				shown["burning"] = shown["burning"] or crimson.is_burning()
			elif replay.time > 23.5:
				shown["after"] = shown["after"] and not boarder.is_bandaging() and not crimson.is_burning()
	check("a pre-kits recording (format VERSION 1, a Boarder bandaging with the old shared E, an old Blazing burn) parses and replays its states exactly: kits changed no recorded field, and a replay holds no commands",
		parsed and shown["bandaging"] and shown["burning"] and shown["after"], "parsed %s, %d bytes; %s" % [parsed, bytes.size(), str(shown)])

# ---- the killcam ----------------------------------------------------------------------------

func _killcam() -> void:
	await unboot()
	await boot(11)
	var p := player()
	var cam := main_node.get_node_or_null("Killcam") as Killcam
	var recorder := main_node.get_node("ReplayRecorder") as ReplayRecorder
	if not check("the match carries a killcam", cam != null and p != null):
		return
	recorder.cost_usec = 0
	recorder.cost_frames = 0
	await sim_seconds(7.0)
	check("the ring keeps about the last 10 s", recorder.recording.duration() <= ReplayRecorder.RING_SECONDS + ReplayRecorder.RING_MARGIN + 0.1, "%.2f s" % recorder.recording.duration())
	metric("ring_recorder_ms_per_frame", recorder.cost_ms_per_frame())
	var killer: BaseCharacter = null
	for u in team_units(BaseCharacter.Team.RED):
		if not u.health_component.is_dead:
			killer = u
			break
	var log := {"started": -1.0, "ended": -1.0, "skipped": false, "respawn_left": -1.0}
	cam.started.connect(func() -> void: log["started"] = gm.match_time)
	cam.ended.connect(func(skipped: bool) -> void:
		log["ended"] = gm.match_time
		log["skipped"] = skipped
		log["respawn_left"] = gm.respawn_time_left(p))
	var seen := {"kill": false, "checked": false, "killer_on": false, "victim_on": false, "detail": ""}
	cam.replay.event_fired.connect(func(e: Array) -> void:
		if int(e[1]) == ReplayRecording.Kind.KILL and int(e[2]) == recorder.id_of(p):
			seen["kill"] = true)
	var death := gm.match_time
	p.health_component.take_damage(1000.0, false, killer)
	var hidden_during := false
	var hud_hidden_during := false
	var bar := ""
	for i in 9 * 60:
		await physics_frame
		await process_frame
		if cam.active:
			hidden_during = hidden_during or team_units(BaseCharacter.Team.RED).all(func(u: BaseCharacter) -> bool: return not u.visible)
			hud_hidden_during = hud_hidden_during or not main_node.get_node("HUD").visible
			bar = cam._title.text
			if seen["kill"] and not seen["checked"]:
				seen["checked"] = true
				var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
				for who in ["killer", "victim"]:
					var puppet: BaseCharacter = cam.replay.puppet(recorder.id_of(killer if who == "killer" else p))
					var chest := puppet.global_position + Vector3(0.0, 1.0, 0.0)
					var on := not cam.camera.is_position_behind(chest) and view.has_point(cam.camera.unproject_position(chest))
					seen[who + "_on"] = on
					seen["detail"] += "%s at %s; " % [who, str(cam.camera.unproject_position(chest))]
		if log["ended"] >= 0.0:
			break
	metric("killcam_setup_ms", cam.setup_ms)
	between("the killcam starts within 1 s of the death", log["started"] - death, 0.5, 1.0, " s")
	check("it runs out on its own before the respawn (at least 0.5 s to spare)", log["ended"] > 0.0 and not log["skipped"] and log["respawn_left"] >= 0.5 and p.health_component.is_dead,
		"ended %.2f s after the death, %.2f s before the respawn" % [log["ended"] - death, log["respawn_left"]])
	check("the killer is in view at the kill moment", seen["checked"] and seen["killer_on"], seen["detail"])
	check("so is the victim", seen["checked"] and seen["victim_on"], seen["detail"])
	check("the bar names the killer, the weapon and the distance", bar.contains(killer.character_name) and bar.contains(killer.current_weapon.weapon_name) and bar.contains(" m"), bar)
	check("while it runs the live units are hidden and the HUD is off", hidden_during and hud_hidden_during)
	check("afterwards the live units and the HUD are back and the view is the player's own again",
		team_units(BaseCharacter.Team.RED).all(func(u: BaseCharacter) -> bool: return u.visible) and main_node.get_node("HUD").visible and root.get_camera_3d() == p.camera)
	await frames(2)
	check("and its puppets are gone: between deaths the match carries no extra models or gun voices", main_node.find_children("Puppet*", "", true, false).is_empty(),
		str(main_node.find_children("Puppet*", "", true, false).size()))

	# skip: the next death, a key press
	while p.health_component.is_dead:
		await physics_frame
	await sim_seconds(5.0)
	log["ended"] = -1.0
	p.health_component.take_damage(1000.0, false, killer)
	for i in 3 * 60:
		await physics_frame
		if cam.active:
			break
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.physical_keycode = KEY_SPACE
	key.pressed = true
	var was_active := cam.active
	Input.parse_input_event(key)
	await process_frame
	await process_frame
	key.pressed = false
	Input.parse_input_event(key)
	check("a key press skips it at once and gives the view back", was_active and log["ended"] >= 0.0 and log["skipped"] and root.get_camera_3d() == p.camera, "active %s, ended %.2f, skipped %s" % [was_active, log["ended"], log["skipped"]])

# ---- "Watch the finish" on the game-over screen ----------------------------------------------

func _watch_the_finish() -> void:
	await unboot()
	await boot(5)
	var watch := main_node.get_node_or_null("MatchReplay") as MatchReplay
	if not check("the match carries the finish replay", watch != null):
		return
	await sim_seconds(14.0)
	var p := player()
	gm.red_tickets = 0
	gm.check_game_over()
	await process_frame
	await process_frame
	check("game over: the screen offers \"Watch the finish\" next to Play Again", watch.button != null and watch.button.visible and watch.button.get_parent() == main_node.get_node("GameOverScreen/Panel/VBoxContainer") and paused)
	var camera_before := root.get_camera_3d()
	var log := {"ended": -1, "skipped": false}
	var frame := [0]
	watch.ended.connect(func(skipped: bool) -> void:
		log["ended"] = frame[0]
		log["skipped"] = skipped)
	watch.button.pressed.emit()
	check("pressing it plays the finish over the paused match: every unit as a puppet, the live ones hidden, the screen away",
		watch.active and watch.replay.puppets.size() == 10 and characters().all(func(u: BaseCharacter) -> bool: return not u.visible) and not main_node.get_node("GameOverScreen").visible and paused,
		"%d puppets, following %s (%s)" % [watch.replay.puppets.size(), watch.hero.get("name", "?"), watch.hero.get("reason", "?")])
	var length := watch.replay.end_time - watch.replay.time
	var seen := 0
	var looked := 0
	var t0 := watch.replay.time
	while log["ended"] < 0 and frame[0] < roundi((length + 2.0) * 60.0):
		await process_frame
		frame[0] += 1
		if watch.active and watch.replay.time > t0 + 0.5:
			var hero := watch.replay.puppet(watch.hero["id"])
			looked += 1
			if hero and watch.camera.sees(hero.global_position + Vector3(0.0, 1.0, 0.0))["on_screen"]:
				seen += 1
	check("it plays the whole ring (%.1f s) and ends by itself" % length, log["ended"] >= 0 and not log["skipped"] and absf(log["ended"] / 60.0 - length) < 0.5, "ended after %.2f s" % (log["ended"] / 60.0))
	check("the camera keeps the unit it follows on screen", looked > 0 and seen >= looked * 0.9, "%d of %d frames" % [seen, looked])
	check("then the game-over screen, the live units and the player's view are back, and the match stays over",
		main_node.get_node("GameOverScreen").visible and characters().all(func(u: BaseCharacter) -> bool: return u.visible) and root.get_camera_3d() == camera_before and paused and gm.is_game_over)
	await process_frame
	check("it leaves no puppet behind", main_node.find_children("Puppet*", "", true, false).is_empty())
	watch.button.pressed.emit()
	await process_frame
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.pressed = true
	Input.parse_input_event(key)
	await process_frame
	await process_frame
	key.pressed = false
	Input.parse_input_event(key)
	check("a key press ends it early", not watch.active and log["skipped"] and main_node.get_node("GameOverScreen").visible)
	paused = false

# ---- the highlight finder -------------------------------------------------------------------

func _highlights() -> void:
	var rec := _planted_recording()
	var found := ReplayHighlights.find(rec)
	var top: Dictionary = found[0] if not found.is_empty() else {}
	check("a planted triple kill ranks first", not top.is_empty() and top["kind"] == "multi_kill" and top["count"] == 3 and top["hero"] == 2,
		str(found.map(func(m: Dictionary) -> String: return "%s %s %.0f" % [m["kind"], m["hero_name"], m["score"]])))
	if top.is_empty():
		return
	check("its hook and caption say what happened, where, and that it is a bot", top["hook"] == "TRIPLE KILL" and top["caption"].begins_with("Bot Dawson") and top["caption"].contains("three kills") and top["caption"].contains("Pier Outpost"), top["caption"])
	check("its window covers the three kills", top["start"] <= 30.0 and top["end"] >= 34.5 and top["key_time"] == 34.5, "%.1f..%.1f key %.1f" % [top["start"], top["end"], top["key_time"]])
	var kinds := found.map(func(m: Dictionary) -> String: return m["kind"])
	check("the double kill and the long shot are found too", kinds.has("multi_kill") and found.any(func(m: Dictionary) -> bool: return m["kinds"].has("long_range")), str(kinds))
	var caps := found.map(func(m: Dictionary) -> String: return m["caption"])
	check("every caption calls the hero a bot (never a player)", caps.all(func(c: String) -> bool: return c.begins_with("Bot ") or c.begins_with("The ")), str(caps))
	# variety: two copies of the same match, three picks: never two overlapping moments of one match, kinds spread
	var pool: Array = []
	for match_id in ["a", "b"]:
		for m: Dictionary in ReplayHighlights.find(rec):
			var c := m.duplicate(true)
			c["match"] = match_id
			pool.append(c)
	var picks := ReplayHighlights.pick(pool, 3)
	check("picking three for variety takes the triple kill once and something else next", picks.size() == 3 and picks[0]["kind"] == "multi_kill" and picks[0]["count"] == 3
		and picks.filter(func(m: Dictionary) -> bool: return m["kind"] == "multi_kill" and m["count"] == 3).size() <= 2, str(picks.map(func(m: Dictionary) -> String: return "%s/%s" % [m["match"], m["kind"]])))

# A minute of a made-up match: ten units standing still, Dawson (2) drops three Crimsons at the Pier Outpost in
# 4.5 s, Vance (6) gets a double kill, Miller (1) a 31 m pistol kill
func _planted_recording() -> ReplayRecording:
	var rec := ReplayRecording.new()
	var names := ["Pat", "Miller", "Dawson", "Hayes", "Brooks", "Richter", "Vance", "Kane", "Brandt", "Graves"]
	rec.meta = {"map": "test", "flags": [
		{"id": "alpha", "name": "Pier Outpost", "short": "A", "pos": Vector3(-30, 0, 0)},
		{"id": "bravo", "name": "Lighthouse Hill", "short": "B", "pos": Vector3(0, 3.8, 6)},
		{"id": "charlie", "name": "Ruined Bastion", "short": "C", "pos": Vector3(30, 0, 0)}]}
	for id in 10:
		rec.units[id] = {"team": 0 if id < 5 else 1, "name": names[id]}
	var K := ReplayRecording.Kind
	var kills := [[10.0, 1, 6, false, 14.0], [13.0, 3, 6, false, 16.0], [30.0, 6, 2, true, 12.0], [32.0, 7, 2, false, 15.0],
		[34.5, 8, 2, false, 11.0], [45.0, 9, 1, false, 31.0]]
	for k: Array in kills:
		rec.add_event([k[0], K.KILL, k[1], k[2], k[3], "Peashooter SMG" if k[4] < 30.0 else "Pug Pistol", k[4], 80.0])
	for i in 60 * 20:
		var t := i / 20.0
		var states: Array = []
		for id in 10:
			var x := -30.0 + (id % 5) * 2.0 if id < 5 else -18.0 + (id % 5) * 2.0
			if id == 2:
				x = -29.0
			states.append({"id": id, "pos": Vector3(x, 0.0, (id % 5) * 1.5), "yaw": 0.0, "pitch": 0.0, "vel": Vector3.ZERO, "hp": 100.0,
				"alive": true, "reloading": false, "floor": true, "burning": false, "bandaging": false, "weapon": 0, "ammo": 30})
		rec.add_sample(ReplayRecording.encode_sample(t, Vector2i(150, 150), [[1, 100.0, false], [0, 0.0, false], [2, -100.0, false]], states), t)
	return rec
