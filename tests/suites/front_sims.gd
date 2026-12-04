extends "res://tests/lib/net_case.gd"
# The beginner room's first-match numbers (GAME_DESIGN 11, "the first 10 minutes"; roadmap M3):
#   newcomer   an Easy-aim bot in the player's seat plays its first match in the beginner room. Its own first kill:
#              median under 60 s, and 90 % or more of the matches see one by 90 s
#   win share  the crew (that newcomer and its 4 mates) wins 60-75 % of beginner matches: about 2 of 3, never all
# One child process a match (this script, role=match: the existing sim harness, as fast as the CPU allows), JOBS at
# a time. Seeds are fixed (SEED0 + i), so a run repeats exactly; a new seed set is a new sample.
#
#   (no argument)                       both checks at their full samples (the numbers below)
#   -- check=newcomer | check=winshare  one of them
#   -- n=N jobs=J seed0=S               another sample (tuning); the pass bands stay the same
#   -- mate_blend=X deckhand_ease=Y     the sheets for a tuning run (BeginnerRoom.MATE_BLEND, DECKHAND_EASE otherwise)
#   -- role=match seed=N kind=newcomer|full     one match: prints MATCH {json}
#
# Sample sizes, from the binomial (a correct build must fail under 5 % of the time; the measured rates are in
# PROGRESS.md of feature front):
#   newcomer:  N_NEWCOMER = 60. The 90 s share must be >= 0.90: at a true 0.96, Bin(60, 0.96) < 54 has 1.0 %
#              (0.95: 3.0 %; 0.94: 6.7 %). The median must be < 60 s: at a true P(kill by 60 s) of 0.75,
#              Bin(60, 0.75) <= 30 has 0.003 %.
#   win share: N_WIN = 200. The share must be in 0.60-0.75: at a true 0.675, Bin(200, 0.675) outside [120, 150] has
#              1.9 % (at 0.65 or 0.70 it is 5-6 %: the tuning aims at the band's middle).

const EASY := "res://data/bots/easy.tres"
const N_NEWCOMER := 60
const N_WIN := 200
const NEWCOMER_SECONDS := 90.0
const SEED0 := 5000
## The beginner room's win-share bar (its design: the crew wins about 2 of 3, never all). The one copy: story_sims reads it.
const WIN_SHARE_LO := 0.60
const WIN_SHARE_HI := 0.75

func run() -> void:
	if str(arg("role", "")) == "match":
		await _one_match()
		return
	if OS.get_environment("TF_FRONT_SIMS") == "" and not _extra.has("check") and not _extra.has("n"):
		skip("the first-match sims: newcomer first kill and beginner-room win share", "260 matches, about 3 h at 2 processes: run them with TF_FRONT_SIMS=1 "
			+ "tests/run_all.sh --only front_sims -j 2 (last results: PROGRESS.md of feature front)")
		return
	var which: String = arg("check", "")
	net_setup("front-sims")
	if which == "" or which == "newcomer":
		await _newcomer()
	if which == "" or which == "winshare":
		await _win_share()
	check_logs_clean()

# ---- the parent ------------------------------------------------------------------------------

## Plays `n` matches of `kind`, `jobs` at a time; returns their MATCH rows
func _play(kind: String, n: int) -> Array:
	var jobs: int = arg("jobs", 2) # LANES.md: at most 2 Godot processes in one slot
	var seed0: int = arg("seed0", SEED0)
	var extra: Array = []
	for knob in ["mate_blend", "deckhand_ease"]:
		if _extra.has(knob):
			extra.append("%s=%s" % [knob, _extra[knob]])
	var todo: Array = range(seed0, seed0 + n)
	var running: Array = []
	var out: Array = []
	var wall0 := Time.get_ticks_msec()
	while not todo.is_empty() or not running.is_empty():
		while running.size() < jobs and not todo.is_empty():
			var s: int = todo.pop_front()
			running.append(spawn_program("%s_%d" % [kind, s], [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"),
				"--script", "res://tests/suites/front_sims.gd", "--", "role=match", "seed=%d" % s, "kind=%s" % kind] + extra))
		await wall_wait(0.5)
		for proc: Dictionary in running.duplicate():
			if alive(proc):
				continue
			running.erase(proc)
			var f := FileAccess.open(proc.log, FileAccess.READ)
			while f and not f.eof_reached():
				var line := f.get_line()
				if line.begins_with("MATCH "):
					out.append(JSON.parse_string(line.substr(6)))
	metric("%s_wall_s" % kind, (Time.get_ticks_msec() - wall0) / 1000.0)
	return out

func _newcomer() -> void:
	timeout_sec += 3600.0
	var n: int = arg("n", N_NEWCOMER)
	var rows := await _play("newcomer", n)
	var times: Array = []
	for row: Dictionary in rows:
		times.append(row.first_kill if row.first_kill >= 0.0 else 1.0e9) # no kill in 90 s: later than any
	times.sort()
	var by_60 := times.filter(func(t: float) -> bool: return t <= 60.0).size()
	var by_90 := times.filter(func(t: float) -> bool: return t <= NEWCOMER_SECONDS).size()
	var median: float = percentile(times, 0.5) if not times.is_empty() else 1.0e9
	metric("newcomer_matches", rows.size())
	metric("newcomer_first_kill_median_s", minf(median, 999.0))
	metric("newcomer_first_kill_by_60_share", by_60 / maxf(1.0, rows.size()))
	metric("newcomer_first_kill_by_90_share", by_90 / maxf(1.0, rows.size()))
	print("INFO  newcomer first kill (s), sorted: " + ", ".join(times.map(func(t: float) -> String: return "%.0f" % t if t < 1.0e8 else "-")))
	check("newcomer sim: all %d matches reported" % n, rows.size() == n, "%d of %d" % [rows.size(), n])
	check("newcomer sim: the median first kill is under 60 s (%.1f s over %d matches)" % [median if median < 1.0e8 else -1.0, rows.size()], rows.size() > 0 and median < 60.0)
	check("newcomer sim: 90 %% or more see their first kill by 90 s (%d of %d, %.1f %%)" % [by_90, rows.size(), 100.0 * by_90 / maxf(1.0, rows.size())],
		rows.size() > 0 and by_90 >= 0.9 * rows.size())

func _win_share() -> void:
	timeout_sec += 4.0 * 3600.0
	var n: int = arg("n", N_WIN)
	var rows := await _play("full", n)
	var ended := rows.filter(func(r: Dictionary) -> bool: return r.ended)
	var wins := ended.filter(func(r: Dictionary) -> bool: return r.winner_blue).size()
	var share := wins / maxf(1.0, ended.size())
	var minutes: Array = ended.map(func(r: Dictionary) -> float: return r.duration / 60.0)
	minutes.sort()
	metric("winshare_matches", ended.size())
	metric("winshare_crew", share)
	metric("winshare_match_minutes_median", percentile(minutes, 0.5))
	check("win share sim: all %d matches reported and ended" % n, ended.size() == n, "%d reported, %d ended" % [rows.size(), ended.size()])
	check("beginner-room win share is %d-%d %% (%d of %d, %.1f %%)" % [roundi(WIN_SHARE_LO * 100.0), roundi(WIN_SHARE_HI * 100.0), wins, ended.size(), 100.0 * share], ended.size() > 0 and share >= WIN_SHARE_LO and share <= WIN_SHARE_HI)

# ---- one match (a child) -------------------------------------------------------------------

func _one_match() -> void:
	timeout_sec = 900.0
	var rng_seed: int = arg("seed", 1)
	var kind: String = arg("kind", "full")
	if _extra.has("mate_blend") or _extra.has("deckhand_ease"):
		BeginnerRoom.tune(float(_extra.get("mate_blend", BeginnerRoom.MATE_BLEND)), float(_extra.get("deckhand_ease", BeginnerRoom.DECKHAND_EASE)))
	FrontProfile.use_memory()
	FrontDoor.room = "beginner"
	MapRegistry.select(MapRegistry.ids()[0])
	await boot(rng_seed)
	if not main_node.has_node("BeginnerRoom"):
		print("MATCH null")
		return
	var newcomer := await replace_player_with_bot() # takes the player's place in the formation
	newcomer.character_name = "Newcomer"
	brain_of(newcomer).difficulty = load(EASY) as BotDifficulty # Easy aim: a first-timer's stand-in
	var seen := {"first_kill": -1.0, "kills": 0, "team_kills": 0} # (a lambda copies a local; a dictionary is shared)
	gm.unit_killed.connect(func(victim: BaseCharacter, killer: BaseCharacter, _headshot: bool) -> void:
		if killer and killer.team == BaseCharacter.Team.BLUE and victim.team == BaseCharacter.Team.RED:
			seen.team_kills += 1
		if killer == newcomer:
			seen.kills += 1
			if seen.first_kill < 0.0:
				seen.first_kill = gm.match_time)
	var cap := 20.0 * 60.0 * 60.0
	var frame := 0
	while not gm.is_game_over and frame < cap:
		await physics_frame
		frame += 1
		if kind == "newcomer" and (seen.first_kill >= 0.0 or gm.match_time >= NEWCOMER_SECONDS):
			break
	print("MATCH " + JSON.stringify({"seed": rng_seed, "kind": kind, "first_kill": seen.first_kill, "kills": seen.kills, "crew_kills": seen.team_kills,
		"ended": gm.is_game_over, "winner_blue": gm.is_game_over and gm.red_tickets <= 0, "duration": gm.match_time, "tickets": [gm.blue_tickets, gm.red_tickets]}))
