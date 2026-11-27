class_name ArcStats
extends RefCounted
# The shape of one finished match, measured from MatchArc's log: what the sim checks A1-A10 (GAME_DESIGN.md
# section 8) count over many matches, and what the results line says. Pure functions: the same log in, the same
# numbers out, so a test can feed a made-up match.
#
#   timeline    [[t, blue, red], ...] at every ticket change, in time order
#   kill_times  the match time of every kill
#   winner      0 blue, 1 red, -1 none (the match did not end)

const CLOSE_SHARE: float = 0.15 # A1: final margin at most this share of the start tickets
const BLOWOUT_SHARE: float = 0.5 # A3: final margin at least this share
const COMEBACK_SHARE: float = 0.1 # A4: the winner was behind by at least this share ...
const COMEBACK_AFTER_S: float = 120.0 # ... after this time
const LATE_S: float = 90.0 # A2: the winner took the lead for good in the last 90 s; A7 reads the same window

static func measure(timeline: Array, kill_times: PackedFloat32Array, winner: int, duration: float, start_tickets: int) -> Dictionary:
	var out := {"duration": duration, "winner": winner, "start_tickets": start_tickets}
	if timeline.is_empty() or winner < 0:
		return out
	var last: Array = timeline[-1]
	var margin := absi(int(last[1]) - int(last[2]))
	var lead_at := lead_for_good_at(timeline, winner)
	out["winner_tickets"] = int(last[1]) if winner == 0 else int(last[2])
	out["margin"] = margin
	out["margin_share"] = margin / float(start_tickets)
	out["lead_for_good_at"] = lead_at
	out["decided_in_last_s"] = duration - lead_at
	out["close_finish"] = margin <= CLOSE_SHARE * start_tickets # A1
	out["decided_late"] = duration - lead_at <= LATE_S # A2
	out["blowout"] = margin >= BLOWOUT_SHARE * start_tickets # A3
	out["worst_deficit_after_2min"] = worst_deficit(timeline, winner, COMEBACK_AFTER_S, duration)
	out["comeback"] = out["worst_deficit_after_2min"] >= COMEBACK_SHARE * start_tickets # A4
	var half := leader_at(timeline, duration / 2.0)
	out["halftime_leader"] = half # -1: level at half-time (A5 leaves the match out)
	if half >= 0:
		out["halftime_leader_won"] = half == winner # A5
	out["kills"] = kill_times.size()
	out["final_peak_ratio"] = final_peak_ratio(kill_times, duration) # A7
	return out

## The time the winner last went from not leading to leading (0 when it led from the first ticket on)
static func lead_for_good_at(timeline: Array, winner: int) -> float:
	var at := 0.0
	var leading := false
	for e: Array in timeline:
		var lead := (int(e[1]) - int(e[2])) * (1 if winner == 0 else -1)
		if lead > 0 and not leading:
			at = float(e[0])
		leading = lead > 0
	return at

## The side ahead on tickets at time t: 0 blue, 1 red, -1 level
static func leader_at(timeline: Array, t: float) -> int:
	var row: Array = timeline[0]
	for e: Array in timeline:
		if float(e[0]) > t:
			break
		row = e
	var diff := int(row[1]) - int(row[2])
	return 0 if diff > 0 else (1 if diff < 0 else -1)

## The most tickets the winner trailed by at any time from `after` to the end (0 for a match over before `after`)
static func worst_deficit(timeline: Array, winner: int, after: float, duration: float) -> int:
	if duration < after:
		return 0
	var worst := 0
	for e: Array in timeline:
		if float(e[0]) > after:
			worst = maxi(worst, _deficit(e, winner))
	var at := -1 # the row still in force at `after`
	for i in timeline.size():
		if float(timeline[i][0]) <= after:
			at = i
	return maxi(worst, _deficit(timeline[at], winner)) if at >= 0 else worst

static func _deficit(row: Array, winner: int) -> int:
	return (int(row[2]) - int(row[1])) * (1 if winner == 0 else -1)

## Kills a minute in the last LATE_S seconds over the kills a minute of the whole match (0 without kills)
static func final_peak_ratio(kill_times: PackedFloat32Array, duration: float) -> float:
	if kill_times.is_empty() or duration <= LATE_S:
		return 0.0
	var late := 0
	for t in kill_times:
		if t >= duration - LATE_S:
			late += 1
	return (late / (LATE_S / 60.0)) / (kill_times.size() / (duration / 60.0))

## One line for the results screen: who won, with what left, and when it was decided
static func result_line(summary: Dictionary, team_names: Array) -> String:
	if int(summary.get("winner", -1)) < 0 or not summary.has("winner_tickets"):
		return ""
	var line := "%s win with %d ticket%s left" % [team_names[summary.winner], summary.winner_tickets, "" if summary.winner_tickets == 1 else "s"]
	var decided: float = summary.decided_in_last_s
	if decided <= LATE_S:
		line += ", decided in the last %d s" % maxi(1, roundi(decided))
	else:
		line += ", in the lead for the last %d:%02d" % [int(decided) / 60, int(decided) % 60]
	match str(summary.get("end_reason", "")):
		"time_cap":
			line += " (the time cap ended it)"
		"overtime_left_zone", "overtime_time_up", "overtime_both_out":
			line += " (after overtime)"
	if summary.get("reprieve_win", false):
		line += " (saved by the reprieve)"
	return line
