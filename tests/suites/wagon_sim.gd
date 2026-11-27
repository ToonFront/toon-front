extends "res://tests/lib/test_case.gd"
# The comeback wagon in whole matches (D22; feature escort): the judge of tools/wagon_arc.sh, which plays seeded
# sim_match children (tests/suites/sim_match.gd, untouched) on each map of the rotation with `wagon=on|off`
# (Comeback reads it) and logs each child's MATCH line (the arc's A1-A5 inputs) and the wagon's own WAGON line.
#   -- judge=<log>,<log>,...
# The bars (design note, 2026-11-23):
#   human scenario, wagon on:   A4 (comeback) 25 % or less and A5 (the half-time leader wins) 60 % or more, absolute
#                               (the base holds them: A4 0.024, A5 0.881 at n = 42).
#   bots scenario, on vs off on the same seeds and maps: A4 may rise by at most 10 points and A5 may fall by at most
#                               10 points; a bar fails only when the paired 95 % interval lies wholly past it
#                               (mean difference - 1.96 se > 0.10).
#   vehicle kill share (wagon on, pooled over all kills): 25 % or less (GAME_DESIGN 10).
# The sample: 3 maps x 8 seeds = 24 matches an arm. False-fail at n = 24 (binomial, PROGRESS.md session 7): human A4 bar
# (fail at 7 of 24 or more) 0.75 % if the true A4 with the wagon is 10 %; human A5 bar (fail at 14 of 24 or fewer)
# 1.3 % if the true A5 is 80 %; the paired bars 2.5 % or less when the wagon changes nothing.

const A4_MAX := 0.25
const A5_MIN := 0.60
const PAIR_STEP := 0.10
const KILL_SHARE_MAX := 0.25

func run() -> void:
	timeout_sec = 120.0
	var logs: String = arg("judge", "")
	if logs == "":
		check("wagon_sim: judge=<logs> given", false, "run tools/wagon_arc.sh, then judge its logs")
		return
	var rows := {} # "scenario/wagon/map/seed" -> {"match": {...}, "wagon": {...}}
	for path: String in logs.split(","):
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			check("wagon_sim: the log %s opens" % path, false, "")
			continue
		var key := ""
		while not f.eof_reached():
			var line := f.get_line()
			if line.begins_with("RUN "): # the runner's own line before each child: RUN scenario wagon map seed
				var p := line.split(" ")
				key = "%s/%s/%s/%s" % [p[1], p[2], p[3], p[4]]
				rows[key] = {}
			elif line.begins_with("MATCH ") and key != "":
				rows[key]["match"] = JSON.parse_string(line.substr(6))
			elif line.begins_with("WAGON ") and key != "":
				rows[key]["wagon"] = JSON.parse_string(line.substr(6))
	_judge(rows)

## A4 and A5 of one match from its arc (or -1 when the match does not report it)
func a4(m: Dictionary) -> int:
	var a: Dictionary = m.get("arc", {}) if m.get("arc") is Dictionary else {}
	return int(bool(a.get("comeback"))) if a.has("comeback") else -1

func a5(m: Dictionary) -> int:
	var a: Dictionary = m.get("arc", {}) if m.get("arc") is Dictionary else {}
	return int(bool(a.get("halftime_leader_won"))) if a.has("halftime_leader_won") else -1

func share(xs: Array) -> float:
	var v := xs.filter(func(x: int) -> bool: return x >= 0)
	var s := 0.0
	for x: int in v:
		s += x
	return s / v.size() if v.size() > 0 else NAN

## Mean and standard error of paired differences
func paired(ds: Array) -> Vector2:
	if ds.size() < 2:
		return Vector2(NAN, NAN)
	var mean := 0.0
	for d: float in ds:
		mean += d / ds.size()
	var var_sum := 0.0
	for d: float in ds:
		var_sum += (d - mean) * (d - mean)
	return Vector2(mean, sqrt(var_sum / (ds.size() - 1) / ds.size()))

func _judge(rows: Dictionary) -> void:
	var human_on := []
	var human_pairs := [] # [on, off] on the same map and seed, when the run has a human:off arm (session 9)
	var pairs4 := []
	var pairs5 := []
	var kills := 0
	var vkills := 0
	var earned := 0
	var on_n := 0
	var lengths := []
	for key: String in rows:
		var r: Dictionary = rows[key]
		if not r.has("match"):
			continue
		var p := key.split("/")
		var m: Dictionary = r.match
		if p[1] == "on":
			on_n += 1
			var w: Dictionary = r.get("wagon", {})
			kills += int(w.get("kills", 0))
			vkills += int(w.get("vehicle_kills", 0))
			earned += 1 if int(w.get("earned_team", -1)) >= 0 else 0
			lengths.append(snappedf(float(m.get("duration", 0.0)) / 60.0, 0.1))
		if p[0] == "human" and p[1] == "on":
			human_on.append(m)
			var hoff := "human/off/%s/%s" % [p[2], p[3]]
			if rows.has(hoff) and (rows[hoff] as Dictionary).has("match"):
				human_pairs.append([m, rows[hoff].match])
		if p[0] == "bots" and p[1] == "on":
			var off_key := "bots/off/%s/%s" % [p[2], p[3]]
			if rows.has(off_key) and (rows[off_key] as Dictionary).has("match"):
				var mo: Dictionary = rows[off_key].match
				if a4(m) >= 0 and a4(mo) >= 0:
					pairs4.append(float(a4(m) - a4(mo)))
				if a5(m) >= 0 and a5(mo) >= 0:
					pairs5.append(float(a5(mo) - a5(m)))
	var h4 := share(human_on.map(a4))
	var h5 := share(human_on.map(a5))
	var n5 := human_on.filter(func(m: Dictionary) -> bool: return a5(m) >= 0).size()
	metric("wagon_human_a4", h4)
	metric("wagon_human_a5", h5)
	check("wagon_sim: human scenario, wagon on: A4 (comeback) %.0f %% or less over %d matches" % [A4_MAX * 100.0, human_on.size()],
		human_on.size() >= 20 and h4 <= A4_MAX, "A4 %.3f (n %d)" % [h4, human_on.size()])
	check("wagon_sim: human scenario, wagon on: A5 (the half-time leader wins) %.0f %% or more" % (A5_MIN * 100.0),
		n5 >= 20 and h5 >= A5_MIN, "A5 %.3f (n %d with a half-time leader)" % [h5, n5])
	if not human_pairs.is_empty(): # a diagnostic, not a bar: does the base build hold the human bars without the wagon?
		var off := human_pairs.map(func(x: Array) -> Dictionary: return x[1])
		var hd4 := paired(human_pairs.filter(func(x: Array) -> bool: return a4(x[0]) >= 0 and a4(x[1]) >= 0).map(func(x: Array) -> float: return float(a4(x[0]) - a4(x[1]))))
		var hd5 := paired(human_pairs.filter(func(x: Array) -> bool: return a5(x[0]) >= 0 and a5(x[1]) >= 0).map(func(x: Array) -> float: return float(a5(x[1]) - a5(x[0]))))
		metric("wagon_human_off_a4", share(off.map(a4)))
		metric("wagon_human_off_a5", share(off.map(a5)))
		metric("wagon_human_a4_rise", hd4.x)
		metric("wagon_human_a5_fall", hd5.x)
		print("INFO  human scenario, wagon off on the same seeds: A4 %.3f, A5 %.3f (n %d); on vs off: A4 rise %.3f (se %.3f), A5 fall %.3f (se %.3f)" % [
			share(off.map(a4)), share(off.map(a5)), off.size(), hd4.x, hd4.y, hd5.x, hd5.y])
	var d4 := paired(pairs4)
	var d5 := paired(pairs5)
	metric("wagon_bots_a4_rise", d4.x)
	metric("wagon_bots_a5_fall", d5.x)
	check("wagon_sim: bots scenario, wagon on vs off on the same seeds: A4 rises by %.0f points or less (fails when its 95 %% interval lies wholly past)" % (PAIR_STEP * 100.0),
		pairs4.size() >= 20 and not (d4.x - 1.96 * d4.y > PAIR_STEP), "rise %.3f, se %.3f, n %d pairs" % [d4.x, d4.y, pairs4.size()])
	check("wagon_sim: bots scenario, wagon on vs off on the same seeds: A5 falls by %.0f points or less (same rule)" % (PAIR_STEP * 100.0),
		pairs5.size() >= 20 and not (d5.x - 1.96 * d5.y > PAIR_STEP), "fall %.3f, se %.3f, n %d pairs" % [d5.x, d5.y, pairs5.size()])
	var ks := float(vkills) / maxf(1.0, float(kills))
	metric("wagon_vehicle_kill_share", ks)
	check("wagon_sim: vehicle kill share %.0f %% or less with the wagon on (pooled over %d matches)" % [KILL_SHARE_MAX * 100.0, on_n],
		kills > 0 and ks <= KILL_SHARE_MAX, "%d of %d kills from a seat, %.1f %%" % [vkills, kills, ks * 100.0])
	print("WAGONSIM earned in %d of %d wagon-on matches; lengths (min) %s" % [earned, on_n, lengths])
