extends "res://tests/lib/net_case.gd"
# Feature unstick (2026-11-24): a sim's course must not follow the wall clock. Design note 21:55: "a sim course that
# follows the wall speed is a release blocker: no sim result can be trusted". Probe udP (PROGRESS.md session 10) showed
# seed 8045 ending at 1090.07 s when the run went fast and at 1073.98 s when it went slow, with the same tree and folder.
#
# The check: seed 8045's Bosun Harbour Siege run, played as siege_sims plays it (Bosun allies, the stand-in's shop buys,
# the Director's log on), in two fresh processes at once: one as fast as the machine goes and one held back by
# OS.delay_msec(SLOW_MS) after every physics frame. Both play to the run's end and report a hash of what the sim decided
# every CHECK_S of game time (each unit's place, hp and death; the run's phase, round, wave and salvage) and the end.
# They must agree. Without the shop buys the crew lost at 340 s, before the course split (the first version of this
# check, secs=600: the same 120 hashes fast and slow on the head before the fix, feature unstick session 12), so the run
# plays the whole course. The precondition is asserted: the fast run went at least 2x the slow one's speed, and both
# played to the run's end. Each run prints how many frames a gesture clip (a shout's cheer, a tool clip) held the walking
# clips off, and on which clock that gate counted ("wall": the head before the fix; "delta": process delta), and how
# many hurt sounds the crew played (the hurt gate's own clock), so a PASS shows its subject.
#
#   (no argument)                                    the check: SEED, SECS, fast against SLOW_MS
#   -- seed=N secs=S slow_ms=M tier=T                another course
#   -- role=run seed=N secs=S wall_ms=M tier=T       one run: prints COURSE {json}

const SEED := 8045
const TIER := "bosun"
const ALLIES := "bosun" # siege_sims plays every tier with Bosun allies
const SECS := 1500.0 # a cap (siege_sims' RUN_CAP_S): the run ends at its own end, about 1074-1090 s on this seed
const SLOW_MS := 8
const CHECK_S := 5.0
const STAND_IN_READ_S := 3.0 # siege_sims: the stand-in reads the board this long, then buys the first item it affords
const GESTURE_WALL := &"gesture_until_ms" # the head before the fix: a deadline on Time.get_ticks_msec
const GESTURE_DELTA := &"gesture_left_s" # after the fix: seconds left, counted in process delta

func run() -> void:
	if str(arg("role", "")) == "run":
		await _one_run()
		return
	timeout_sec = 1800.0
	var seed_no: int = arg("seed", SEED)
	var secs: float = arg("secs", SECS)
	var slow_ms: int = arg("slow_ms", SLOW_MS)
	var tier: String = arg("tier", TIER)
	net_setup("wall-speed")
	var running: Array = []
	for w: int in [0, slow_ms]:
		running.append(spawn_program("course_%d" % w, [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path",
			ProjectSettings.globalize_path("res://"), "--script", "res://tests/suites/wall_speed.gd", "--", "role=run", "seed=%d" % seed_no,
			"secs=%s" % secs, "wall_ms=%d" % w, "tier=%s" % tier]))
	while running.any(func(p: Dictionary) -> bool: return alive(p)):
		await wall_wait(1.0)
	var fast := _course(running[0])
	var slow := _course(running[1])
	if not check("both runs report a course", not fast.is_empty() and not slow.is_empty(), "fast %s, slow %s" % [not fast.is_empty(), not slow.is_empty()]):
		return
	for tag: String in ["fast", "slow"]:
		var c: Dictionary = fast if tag == "fast" else slow
		print("COURSE_%s end=%.2f over=%s frames=%d wall=%.1f s speed=%.2fx gesture_frames=%d gesture_by=%s hurt_sfx=%d" % [tag.to_upper(), c.end,
			c.over, c.frames, c.wall, c.end / maxf(c.wall, 0.001), c.gesture_frames, c.gesture_by, c.hurt_sfx])
		# kept in the report (run_all drops a green suite's console): the subject's numbers of each run
		metric("%s_end_s" % tag, float(c.end))
		metric("%s_gesture_frames" % tag, float(c.gesture_frames))
		metric("%s_gesture_by_delta" % tag, 1.0 if c.gesture_by == "delta" else 0.0)
		metric("%s_hurt_sfx" % tag, float(c.hurt_sfx))
	var fast_speed: float = fast.end / maxf(fast.wall, 0.001)
	var slow_speed: float = slow.end / maxf(slow.wall, 0.001)
	check("precondition: both runs played to the run's end (or every frame of %.0f s)" % secs,
		[fast, slow].all(func(c: Dictionary) -> bool: return bool(c.over) or int(c.frames) == roundi(secs * 60.0)),
		"fast over=%s %d frames, slow over=%s %d frames" % [fast.over, fast.frames, slow.over, slow.frames])
	check("precondition: the fast run went at least 2x the slow run's wall speed", fast_speed >= 2.0 * slow_speed,
		"fast %.2fx, slow %.2fx real time" % [fast_speed, slow_speed])
	var a: Array = fast.hashes
	var b: Array = slow.hashes
	var first := -1
	for k in mini(a.size(), b.size()):
		if a[k] != b[k]:
			first = k
			break
	if first < 0 and a.size() != b.size():
		first = mini(a.size(), b.size())
	metric("first_divergence_s", -1.0 if first < 0 else (first + 1) * CHECK_S)
	check("seed %d (%s): the course does not follow the wall speed (state hash every %.0f s, end time)" % [seed_no, tier, CHECK_S],
		first < 0 and is_equal_approx(float(fast.end), float(slow.end)),
		"first different hash at t=%s s of %d; end %.2f against %.2f" % ["-" if first < 0 else str((first + 1) * CHECK_S), a.size(), fast.end, slow.end])

## The COURSE a child printed, or {} (its last lines printed)
func _course(proc: Dictionary) -> Dictionary:
	var text := FileAccess.get_file_as_string(proc.log)
	for l in text.split("\n"):
		if l.begins_with("COURSE {"):
			var j: Variant = JSON.parse_string(l.substr(7))
			return j if j is Dictionary else {}
	print("      %s printed no COURSE line; its last lines: %s" % [proc.name, text.right(600)])
	return {}

func _one_run() -> void:
	timeout_sec = 3600.0
	var seed_no: int = arg("seed", SEED)
	var secs: float = arg("secs", SECS)
	var wall_ms: int = arg("wall_ms", 0)
	MatchModes.reset()
	MapRegistry.reset()
	NetBoot.options["mode"] = "siege"
	NetBoot.options["siege"] = str(arg("tier", TIER))
	NetBoot.options["allies"] = ALLIES
	await boot(seed_no)
	await frames(3)
	var m = gm.get("mode")
	if m == null or not m.has_method("adopt") or m.run == null:
		print("COURSE null")
		return
	m.adopt(await replace_player_with_bot()) # no human: the run plays out
	m.director.logging = true # as siege_sims
	var r = m.run
	var hurt := [0]
	for c: BaseCharacter in characters():
		if c.visual:
			c.visual.voiced.connect(func(s: AudioStream) -> void: hurt[0] += 1 if s == CharacterVisual.SFX_HURT else 0)
	var hashes: Array = []
	var gesture_frames := 0
	var gesture_by := "none"
	var per_check := roundi(CHECK_S * 60.0)
	var total := roundi(secs * 60.0)
	var played := 0
	var shop_t := 0.0
	var t0 := Time.get_ticks_msec()
	while played < total and r.phase != r.Phase.OVER and not gm.is_game_over:
		await physics_frame
		if wall_ms > 0:
			OS.delay_msec(wall_ms)
		played += 1
		shop_t = shop_t + 1.0 / 60.0 if SiegeShop.is_open(m) else 0.0
		if shop_t >= STAND_IN_READ_S:
			for item: Dictionary in SiegeShop.ITEMS:
				if SiegeShop.can_buy(m, item.id):
					SiegeShop.buy(m, item.id)
					break
		for c: BaseCharacter in characters():
			if c.has_meta(GESTURE_WALL):
				gesture_by = "wall"
				gesture_frames += 1 if int(c.get_meta(GESTURE_WALL)) > Time.get_ticks_msec() else 0
			elif c.has_meta(GESTURE_DELTA):
				gesture_by = "delta"
				gesture_frames += 1 if float(c.get_meta(GESTURE_DELTA)) > 0.0 else 0
		if played % per_check == 0:
			hashes.append(_state(m).hash())
	print("COURSE " + JSON.stringify({"seed": seed_no, "wall_ms": wall_ms, "frames": played, "end": gm.match_time, "over": r.phase == r.Phase.OVER or gm.is_game_over,
		"wall": (Time.get_ticks_msec() - t0) / 1000.0, "hashes": hashes, "gesture_frames": gesture_frames, "gesture_by": gesture_by, "hurt_sfx": hurt[0]}))

## What the sim decided, as text: each unit's place (mm), hp, death; the run's phase, round, wave and salvage
func _state(m) -> String:
	var rows: Array = []
	for c: BaseCharacter in characters():
		rows.append([c.character_name, int(c.team), c.global_position.snapped(Vector3.ONE * 0.001), snappedf(c.health_component.current_hp, 0.01),
			c.health_component.is_dead])
	rows.append([int(m.run.phase), m.run.round_no, m.run.wave_no, m.salvage_earned, snappedf(gm.match_time, 0.001)])
	return str(rows)
