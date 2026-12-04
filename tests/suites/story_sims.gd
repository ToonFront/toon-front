extends "res://tests/lib/net_case.gd"
# The first session's match numbers (lane story; fun rubric B7 level 3, GAME_DESIGN 11 "the first 10 minutes"):
#   first kill   a novice proxy (an Easy-aim bot in the player's seat) plays its first beginner-room match: its own
#                first kill comes within FIRST_KILL_S in 80 % or more of the matches (rubric B7: "8 of 10")
#   win share    the novice proxy's side wins the beginner room's own band, front_sims.gd WIN_SHARE_LO-HI (60-75 %), read
#                from there (main's ruling R-S1, 2026-12-04: one number, one bar). Both suites play the same room (the
#                same door, map, sheets and an Easy bot in the seat); this check had its own 35-65 % (rubric B7), and the
#                two bars met only at 60-65 %. B7's 35-65 % grades a novice's share in public play, not this room, which
#                by design ends at the first win or match 2. The quick sample keeps its wide noise band (n=20).
#   length       the median beginner-room match lasts MAX_MEDIAN_MIN or less (the game-feel study: a player who leaves
#                at minute 6 of a 15-minute match never sees the end; fewer start tickets, never a clock)
# One child process a match (this script, role=match), `jobs` at a time (LANES.md: 2). Seeds are fixed (SEED0 + i).
#
#   (no argument)            the quick sample: N_QUICK_FIRST novice runs and N_QUICK full matches, wide bands
#   -- full=1                the gate sample: N_FIRST novice runs and N_FULL full matches (suite story_sims_slow)
#   -- check=first|full      one of them;  -- n=N jobs=J seed0=S   another sample (tuning; the bands stay)
#   -- tickets=T deckhand_ease=X mate_blend=Y grace=W              the beginner-room knobs for a tuning run (BeginnerRoom.tune);
#                            grace=1.0 is the room without the newcomer grace (the fail-first line)
#   -- role=match seed=N kind=first|full         one match: prints MATCH {json}
#
# Sample sizes from the binomial (a correct build must fail under 5 % of the time):
#   first kill, gate: N_FIRST = 200, needs >= 160 (0.80; main's ruling 2026-11-27). At a true 0.86, Bin(200, 0.86) < 160
#   is 0.5 %; at 0.85, 1.9 %.
#   first kill, quick: N_QUICK_FIRST = 20, needs >= 14 (0.70, the quick band). At a true 0.90, Bin(20, 0.9) < 14 is 0.2 %.
#   win share, gate: N_FULL = 200 in [120, 150] (0.60-0.75, front_sims' band). At a true 0.675 outside it: 1.9 % (front_sims).
#   win share, quick: N_QUICK = 20 in [4, 16] (0.20-0.80). At a true 0.55, Bin(20, 0.55) outside: 0.1 %.
#   length: the median of N_FULL (or N_QUICK) ended matches <= MAX_MEDIAN_MIN. A median far under the bar (the tuning
#   aims at about 6 min) cannot flip on seeds; the metric prints the spread.

const EASY := "res://data/bots/easy.tres"
const FIRST_KILL_S := 45.0
const FIRST_WATCH_S := 90.0 # a novice run stops at its first kill or here
const MAX_MEDIAN_MIN := 7.0
const N_FIRST := 200
const N_FULL := 200
const N_QUICK_FIRST := 20
const N_QUICK := 20
const SEED0 := 7000
const FRONT := preload("res://tests/suites/front_sims.gd") # the beginner room's win-share band (one copy)

func run() -> void:
	if str(arg("role", "")) == "match":
		await _one_match()
		return
	var gate := str(arg("full", "0")) == "1"
	var which: String = arg("check", "")
	net_setup("story-sims")
	if which == "" or which == "first":
		await _first_kill(gate)
	if which == "" or which == "full":
		await _full(gate)
	check_logs_clean()

# ---- the parent ------------------------------------------------------------------------------

func _knobs() -> Array:
	var out: Array = []
	for knob in ["tickets", "deckhand_ease", "mate_blend", "grace"]:
		if _extra.has(knob):
			out.append("%s=%s" % [knob, _extra[knob]])
	return out

## Plays `n` matches of `kind`, `jobs` at a time; returns their MATCH rows
func _play(kind: String, n: int) -> Array:
	var jobs: int = arg("jobs", 2)
	var seed0: int = arg("seed0", SEED0)
	var todo: Array = range(seed0, seed0 + n)
	var running: Array = []
	var out: Array = []
	var wall0 := Time.get_ticks_msec()
	while not todo.is_empty() or not running.is_empty():
		while running.size() < jobs and not todo.is_empty():
			var s: int = todo.pop_front()
			running.append(spawn_program("%s_%d" % [kind, s], [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"),
				"--script", "res://tests/suites/story_sims.gd", "--", "role=match", "seed=%d" % s, "kind=%s" % kind] + _knobs()))
		await wall_wait(0.5)
		for proc: Dictionary in running.duplicate():
			if alive(proc):
				continue
			running.erase(proc)
			var f := FileAccess.open(proc.log, FileAccess.READ)
			while f and not f.eof_reached():
				var line := f.get_line()
				if line.begins_with("MATCH {"):
					out.append(JSON.parse_string(line.substr(6)))
	metric("%s_wall_s" % kind, (Time.get_ticks_msec() - wall0) / 1000.0)
	return out

func _first_kill(gate: bool) -> void:
	var n: int = arg("n", N_FIRST if gate else N_QUICK_FIRST)
	var need_share := 0.80 if gate else 0.70
	timeout_sec += 60.0 * n
	var rows := await _play("first", n)
	var times: Array = rows.map(func(r: Dictionary) -> float: return r.first_kill if r.first_kill >= 0.0 else 1.0e9)
	times.sort()
	var in_bar := times.filter(func(t: float) -> bool: return t <= FIRST_KILL_S).size()
	var median: float = percentile(times, 0.5) if not times.is_empty() else 1.0e9
	metric("story_first_kill_runs", rows.size())
	metric("story_first_kill_median_s", minf(median, 999.0))
	metric("story_first_kill_by_45_share", in_bar / maxf(1.0, rows.size()))
	print("INFO  novice first kill (s), sorted: " + ", ".join(times.map(func(t: float) -> String: return "%.0f" % t if t < 1.0e8 else "-")))
	var subject_ran := rows.filter(func(r: Dictionary) -> bool: return r.beginner and r.proxy).size()
	check("first kill: all %d novice runs reported, each in the beginner room with the proxy in the player's seat" % n, rows.size() == n and subject_ran == n,
		"%d reported, %d in the room with the proxy" % [rows.size(), subject_ran])
	var graced := rows.filter(func(r: Dictionary) -> bool: return float(r.grace) < 1.0).size()
	var killers := rows.filter(func(r: Dictionary) -> bool: return r.first_kill >= 0.0 and r.first_kill < BeginnerRoom.GRACE_SECONDS)
	var ended_by_kill := killers.filter(func(r: Dictionary) -> bool:
		return str(r.grace_end) == "kill" and float(r.grace_now) == 1.0 and is_equal_approx(float(r.grace_dmg_now), 1.0) and absf(float(r.grace_end_s) - float(r.first_kill)) < 0.05).size()
	var late := rows.filter(func(r: Dictionary) -> bool: return r.first_kill < 0.0 or r.first_kill >= BeginnerRoom.GRACE_SECONDS)
	var ended_by_clock := late.filter(func(r: Dictionary) -> bool: return str(r.grace_end) == "clock" and float(r.grace_now) == 1.0 and is_equal_approx(float(r.grace_dmg_now), 1.0)).size()
	var boosted := rows.filter(func(r: Dictionary) -> bool: return is_equal_approx(float(r.grace_dmg), 1.0)).size()
	check("first kill: the newcomer grace was on for the proxy at the start of all %d runs (enemy bots' target weight %.2f: %d had it; its weapons at their own damage, no assist: %d had it)" % [n, BeginnerRoom.GRACE_WEIGHT, graced,
		boosted], graced == n and boosted == n and n > 0)
	check("first kill: the grace ended at the proxy's first kill (weight back to 1.0 at that second, no weapon's damage changed) in %d of %d runs with a kill inside %d s, and on the clock in %d of the %d others" % [
		ended_by_kill, killers.size(), int(BeginnerRoom.GRACE_SECONDS), ended_by_clock, late.size()], graced == n and ended_by_kill == killers.size() and ended_by_clock == late.size() and killers.size() > 0)
	check("first kill: the novice proxy's first kill is within %d s in %d %% or more of its first matches (%d of %d, %.1f %%; median %.1f s)" % [FIRST_KILL_S, int(need_share * 100.0),
		in_bar, rows.size(), 100.0 * in_bar / maxf(1.0, rows.size()), median if median < 1.0e8 else -1.0], rows.size() > 0 and in_bar >= need_share * rows.size())

func _full(gate: bool) -> void:
	var n: int = arg("n", N_FULL if gate else N_QUICK)
	var lo: float = FRONT.WIN_SHARE_LO if gate else 0.20
	var hi: float = FRONT.WIN_SHARE_HI if gate else 0.80
	timeout_sec += 150.0 * n
	var rows := await _play("full", n)
	var ended := rows.filter(func(r: Dictionary) -> bool: return r.ended)
	var wins := ended.filter(func(r: Dictionary) -> bool: return r.winner_blue).size()
	var share := wins / maxf(1.0, ended.size())
	var minutes: Array = ended.map(func(r: Dictionary) -> float: return r.duration / 60.0)
	minutes.sort()
	var median: float = percentile(minutes, 0.5) if not minutes.is_empty() else 99.0
	metric("story_full_matches", ended.size())
	metric("story_novice_side_win_share", share)
	metric("story_match_minutes_median", median)
	if not minutes.is_empty():
		metric("story_match_minutes_p10", percentile(minutes, 0.1))
		metric("story_match_minutes_p90", percentile(minutes, 0.9))
	var tickets: Array = rows.map(func(r: Dictionary) -> int: return int(r.start_tickets))
	print("INFO  start tickets: %s; minutes sorted: %s" % [str(tickets.slice(0, 1)), ", ".join(minutes.map(func(m: float) -> String: return "%.1f" % m))])
	check("full: all %d matches reported and ended, each in the beginner room with the proxy" % n,
		ended.size() == n and ended.filter(func(r: Dictionary) -> bool: return r.beginner and r.proxy).size() == n, "%d reported, %d ended" % [rows.size(), ended.size()])
	check("full: the novice proxy's side wins %d-%d %% (%d of %d, %.1f %%)" % [int(lo * 100.0), int(hi * 100.0), wins, ended.size(), 100.0 * share],
		ended.size() > 0 and share >= lo and share <= hi)
	check("full: the median beginner-room match lasts %.0f min or less (%.2f min over %d)" % [MAX_MEDIAN_MIN, median, ended.size()],
		ended.size() > 0 and median <= MAX_MEDIAN_MIN)

# ---- one match (a child) -------------------------------------------------------------------

func _one_match() -> void:
	timeout_sec = 1500.0
	var rng_seed: int = arg("seed", 1)
	var kind: String = arg("kind", "full")
	BeginnerRoom.tune(float(_extra.get("mate_blend", BeginnerRoom.MATE_BLEND)), float(_extra.get("deckhand_ease", BeginnerRoom.DECKHAND_EASE)),
		int(_extra.get("tickets", BeginnerRoom.START_TICKETS)), float(_extra.get("grace", BeginnerRoom.GRACE_WEIGHT)))
	FrontProfile.use_memory()
	FrontDoor.room = "beginner"
	MapRegistry.select(MapRegistry.ids()[0])
	await boot(rng_seed)
	var beginner := main_node.has_node("BeginnerRoom")
	await physics_frame # BeginnerRoom._deckhands (deferred) has set the room's tickets
	var start_tickets := gm.starting_tickets
	var proxy := await replace_player_with_bot() # takes the player's place in the formation
	proxy.character_name = "Newcomer"
	brain_of(proxy).difficulty = load(EASY) as BotDifficulty # Easy aim: a first-timer's stand-in
	var room := main_node.get_node_or_null("BeginnerRoom") as BeginnerRoom
	# each weapon's own sheet before the grace (the grace must change none): a bot that switches weapons, or takes a new
	# role at a respawn, ends the match with another weapon in hand, so the damage is read on these sheets, not on the gun
	var sheets: Array = proxy.weapons.map(func(w: WeaponBase) -> Array: return [w.stats, w.stats.damage_torso])
	if room:
		room.grace_for(proxy) # the room gave it to the player the proxy replaced
	var grace_start := TargetWeight.of(proxy)
	var grace_damage := _dmg_now(sheets)
	var seen := {"first_kill": -1.0, "kills": 0}
	gm.unit_killed.connect(func(_victim: BaseCharacter, killer: BaseCharacter, _headshot: bool) -> void:
		if killer == proxy:
			seen.kills += 1
			if seen.first_kill < 0.0:
				seen.first_kill = gm.match_time)
	var cap := 20.0 * 60.0 * 60.0
	var frame := 0
	while not gm.is_game_over and frame < cap:
		await physics_frame
		frame += 1
		if kind == "first" and (seen.first_kill >= 0.0 or gm.match_time >= FIRST_WATCH_S):
			break
	print("MATCH " + JSON.stringify({"seed": rng_seed, "kind": kind, "beginner": beginner, "proxy": proxy.team == BaseCharacter.Team.BLUE and brain_of(proxy) != null,
		"start_tickets": start_tickets, "grace": grace_start, "grace_end": room.grace_ended_by if room else "-", "grace_end_s": room.grace_ended_at if room else -1.0,
		"grace_now": TargetWeight.of(proxy), "grace_dmg": grace_damage, "grace_dmg_now": _dmg_now(sheets), "first_kill": seen.first_kill, "kills": seen.kills, "ended": gm.is_game_over,
		"winner_blue": gm.is_game_over and gm.winner_is_blue and not gm.is_draw, "draw": gm.is_draw, "duration": gm.match_time, "tickets": [gm.blue_tickets, gm.red_tickets]}))

## The damage ratio, now against before the grace, of the weapon sheet farthest from 1.0 (1.0: every sheet the
## grace touched is back at its own damage)
func _dmg_now(sheets: Array) -> float:
	var worst := 1.0
	for row: Array in sheets:
		var r: float = (row[0] as WeaponStats).damage_torso / float(row[1])
		if absf(r - 1.0) > absf(worst - 1.0):
			worst = r
	return worst
