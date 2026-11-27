class_name ReplayHighlights
extends RefCounted
# Finds the moments in a full-match ReplayRecording worth a clip, scores them and says what happened in one honest
# line. Every claim in a caption is read from the recording (kills, distances, headshots, hp, flags, tickets);
# the units are bots and every caption says so.
#
# A moment: {kind, kinds, hero, hero_name, team, start, end, key_time, victims, flag, place, hook, caption, score}
#   start/end    the stretch of match time the action covers (a clip adds its own pre-roll and tail)
#   key_time     the decisive instant: the last kill, the capture, the final ticket
#
# Kinds: multi_kill (2/3/4+ kills within 6 s), headshot_streak (3+ headshot kills in a row in one life), long_range
# (a kill from 30 m+), capture_under_fire (in the zone, shot at, when the flag turns), last_stand (2+ kills
# defending an own flag while outnumbered), finish (comeback or last-ticket win), low_hp_kill (a kill on 25 hp or less).

const K := ReplayRecording.Kind
const MULTI_WINDOW: float = 6.0
const LONG_RANGE_M: float = 30.0
const LOW_HP: float = 25.0
const CAPTURE_RADIUS: float = 7.5 # CapturePoint.CAPTURE_RADIUS
const UNDER_FIRE_SECONDS: float = 6.0
const STAND_RADIUS: float = 14.0
const NEAR_FLAG_M: float = 9.0
const AROUND_FLAG_M: float = 30.0
const LAST_TICKETS: int = 15
const COMEBACK_TICKETS: int = 30
const MAX_SPAN: float = 16.0 # a moment longer than this does not fit a short clip
const MULTI_NAMES := {2: "Double kill", 3: "Triple kill", 4: "Quad kill"}
const NUMBER_WORDS := {2: "two", 3: "three", 4: "four", 5: "five", 6: "six"}
const TEAM_NAMES := {0: "Marines", 1: "Smugglers"}

## Every moment in the recording, best first
static func find(rec: ReplayRecording) -> Array:
	var kills := rec.events_of(K.KILL)
	var found: Array = []
	found.append_array(_multi_kills(rec, kills))
	found.append_array(_headshot_streaks(rec, kills))
	found.append_array(_long_range(rec, kills))
	found.append_array(_low_hp(rec, kills))
	found.append_array(_captures_under_fire(rec))
	found.append_array(_last_stands(rec, kills))
	found.append_array(_finish(rec, kills))
	var merged := _merge(found)
	merged.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["score"] > b["score"])
	return merged

static func _moment(rec: ReplayRecording, kind: String, hero: int, start: float, end: float, key_time: float, score: float, victims: Array = [], flag: int = -1) -> Dictionary:
	var at: Dictionary = rec.unit_at(hero, key_time) if hero >= 0 else {}
	var place := ""
	var flag_index := flag
	if flag >= 0:
		place = "at " + String(rec.meta["flags"][flag]["name"])
	elif not at.is_empty():
		var near := rec.nearest_flag(at["pos"])
		if near["index"] >= 0 and near["distance"] <= NEAR_FLAG_M:
			place = "at " + String(near["name"])
			flag_index = near["index"]
		elif near["index"] >= 0 and near["distance"] <= AROUND_FLAG_M:
			place = "near " + String(near["name"])
			flag_index = near["index"]
		else:
			place = "out on the flank"
	return {"kind": kind, "kinds": [kind], "hero": hero, "hero_name": rec.unit_name(hero), "team": rec.unit_team(hero),
		"start": start, "end": end, "key_time": key_time, "victims": victims, "flag": flag_index, "place": place,
		"score": score, "hook": "", "caption": ""}

static func _by_killer(kills: Array) -> Dictionary:
	var out := {}
	for e: Array in kills:
		var killer := int(e[3])
		if killer < 0:
			continue
		if not out.has(killer):
			out[killer] = []
		out[killer].append(e)
	return out

static func _multi_kills(rec: ReplayRecording, kills: Array) -> Array:
	var out: Array = []
	var by := _by_killer(kills)
	for hero: int in by:
		var list: Array = by[hero]
		var i := 0
		while i < list.size():
			var j := i
			while j + 1 < list.size() and float(list[j + 1][0]) - float(list[i][0]) <= MULTI_WINDOW:
				j += 1
			var n := j - i + 1
			if n >= 2:
				var chain := list.slice(i, j + 1)
				var t0 := float(chain[0][0])
				var t1 := float(chain[-1][0])
				var heads := chain.filter(func(e: Array) -> bool: return e[4]).size()
				var m := _moment(rec, "multi_kill", hero, t0, t1, t1, [40.0, 75.0, 100.0][mini(n, 4) - 2] + 4.0 * heads, chain.map(func(e: Array) -> int: return e[2]))
				m["count"] = n
				m["headshots"] = heads
				m["seconds"] = t1 - t0
				out.append(m)
			i = j + 1
	return out

static func _headshot_streaks(rec: ReplayRecording, kills: Array) -> Array:
	var out: Array = []
	var by := _by_killer(kills)
	var deaths := {}
	for e: Array in kills:
		if not deaths.has(int(e[2])):
			deaths[int(e[2])] = []
		deaths[int(e[2])].append(float(e[0]))
	for hero: int in by:
		var list: Array = by[hero]
		var run: Array = []
		for k in list.size() + 1:
			var e: Array = list[k] if k < list.size() else []
			var head := not e.is_empty() and bool(e[4])
			if head and (run.is_empty() or not (deaths.get(hero, []) as Array).any(
					func(d: float) -> bool: return d > float(run[-1][0]) and d < float(e[0]))):
				run.append(e)
				continue
			if run.size() >= 3 and float(run[-1][0]) - float(run[0][0]) <= MAX_SPAN:
				var m := _moment(rec, "headshot_streak", hero, float(run[0][0]), float(run[-1][0]), float(run[-1][0]), 50.0 + 10.0 * (run.size() - 3), run.map(func(x: Array) -> int: return x[2]))
				m["count"] = run.size()
				out.append(m)
			run = [e] if head else []
	return out

static func _long_range(rec: ReplayRecording, kills: Array) -> Array:
	var out: Array = []
	for e: Array in kills:
		if int(e[3]) >= 0 and float(e[6]) >= LONG_RANGE_M:
			var m := _moment(rec, "long_range", e[3], float(e[0]), float(e[0]), float(e[0]), minf(70.0, 30.0 + (float(e[6]) - LONG_RANGE_M) * 2.0) + (8.0 if e[4] else 0.0), [e[2]])
			m["distance"] = float(e[6])
			m["weapon"] = e[5]
			m["headshots"] = 1 if e[4] else 0
			out.append(m)
	return out

static func _low_hp(rec: ReplayRecording, kills: Array) -> Array:
	var out: Array = []
	for e: Array in kills:
		if int(e[3]) >= 0 and float(e[7]) > 0.0 and float(e[7]) <= LOW_HP:
			var m := _moment(rec, "low_hp_kill", e[3], float(e[0]), float(e[0]), float(e[0]), 35.0 + (LOW_HP - float(e[7])), [e[2]])
			m["hp"] = float(e[7])
			out.append(m)
	return out

static func _captures_under_fire(rec: ReplayRecording) -> Array:
	var out: Array = []
	var flags: Array = rec.meta.get("flags", [])
	var damage := rec.events_of(K.DAMAGE)
	for e: Array in rec.events_of(K.FLAG):
		var new_owner := int(e[3])
		if new_owner == CapturePoint.OwnerTeam.NEUTRAL or int(e[2]) >= flags.size():
			continue
		var team := new_owner - 1 # OwnerTeam BLUE 1 / RED 2 -> Team BLUE 0 / RED 1
		var t := float(e[0])
		var flag_pos: Vector3 = flags[int(e[2])]["pos"]
		var best := -1
		var best_hits := 0
		var units: Dictionary = rec.state_at(t)["units"]
		for id: int in units:
			var s: Dictionary = units[id]
			if rec.unit_team(id) != team or not s["alive"] or Vector2(s["pos"].x - flag_pos.x, s["pos"].z - flag_pos.z).length() > CAPTURE_RADIUS + 0.5:
				continue
			var hits := damage.filter(func(d: Array) -> bool: return int(d[2]) == id and float(d[0]) >= t - UNDER_FIRE_SECONDS and float(d[0]) <= t).size()
			if hits > best_hits:
				best = id
				best_hits = hits
		if best >= 0 and best_hits >= 2:
			var m := _moment(rec, "capture_under_fire", best, t - UNDER_FIRE_SECONDS, t, t, 45.0 + minf(25.0, 3.0 * best_hits), [], int(e[2]))
			m["hits_taken"] = best_hits
			out.append(m)
	return out

static func _last_stands(rec: ReplayRecording, kills: Array) -> Array:
	var out: Array = []
	var flags: Array = rec.meta.get("flags", [])
	var by := _by_killer(kills)
	for hero: int in by:
		var list: Array = by[hero]
		for i in list.size():
			var t0 := float(list[i][0])
			var at := rec.unit_at(hero, t0)
			if at.is_empty():
				continue
			var near := rec.nearest_flag(at["pos"])
			if near["index"] < 0 or near["distance"] > STAND_RADIUS:
				continue
			var state := rec.state_at(t0)
			var own := int(state["flags"][near["index"]][0]) == rec.unit_team(hero) + 1 if near["index"] < (state["flags"] as Array).size() else false
			if not own:
				continue
			var flag_pos: Vector3 = flags[near["index"]]["pos"]
			var mates := 0
			var foes := 0
			for id: int in state["units"]:
				var s: Dictionary = state["units"][id]
				if s["alive"] and Vector2(s["pos"].x - flag_pos.x, s["pos"].z - flag_pos.z).length() <= STAND_RADIUS + 6.0:
					if rec.unit_team(id) == rec.unit_team(hero):
						mates += 1
					else:
						foes += 1
			var chain := list.slice(i).filter(func(e: Array) -> bool: return float(e[0]) - t0 <= 10.0)
			if chain.size() < 2 or foes < 2 or mates > 1:
				continue
			var t1 := float(chain[-1][0])
			var after := rec.state_at(t1 + 3.0)
			if near["index"] >= (after["flags"] as Array).size() or int(after["flags"][near["index"]][0]) != rec.unit_team(hero) + 1:
				continue
			var m := _moment(rec, "last_stand", hero, t0, t1, t1, 60.0 + 10.0 * (chain.size() - 2) + 5.0 * (foes - 2), chain.map(func(e: Array) -> int: return e[2]), near["index"])
			m["count"] = chain.size()
			m["outnumbered"] = foes
			out.append(m)
			break
	return out

static func _finish(rec: ReplayRecording, kills: Array) -> Array:
	var ends := rec.events_of(K.END)
	if ends.is_empty():
		return []
	var t_end := float(ends[0][0])
	var winner := 0 if ends[0][2] else 1
	var final := rec.state_at(t_end)["tickets"] as Vector2i
	var winner_left := final.x if winner == 0 else final.y
	var worst_gap := 0
	for e: Array in rec.events_of(K.TICKETS):
		var mine := int(e[2]) if winner == 0 else int(e[3])
		var theirs := int(e[3]) if winner == 0 else int(e[2])
		worst_gap = maxi(worst_gap, theirs - mine)
	var last_ticket := winner_left <= LAST_TICKETS
	var comeback := worst_gap >= COMEBACK_TICKETS
	if not last_ticket and not comeback:
		return []
	# the hero: the winning side's unit with the most kills in the last 30 s
	var tally := {}
	for e: Array in kills:
		if float(e[0]) >= t_end - 30.0 and int(e[3]) >= 0 and rec.unit_team(e[3]) == winner:
			tally[int(e[3])] = int(tally.get(int(e[3]), 0)) + 1
	var hero := -1
	for id: int in tally:
		if hero < 0 or tally[id] > tally[hero]:
			hero = id
	if hero < 0:
		return []
	var m := _moment(rec, "finish", hero, t_end - 8.0, t_end, t_end, (55.0 if last_ticket else 0.0) + (65.0 if comeback else 0.0) - (40.0 if last_ticket and comeback else 0.0))
	m["winner"] = winner
	m["tickets_left"] = winner_left
	m["comeback_gap"] = worst_gap
	m["last_ticket"] = last_ticket
	m["comeback"] = comeback
	return [m]

# Two moments of one hero that overlap are one moment: the better one leads, the other adds to its score
static func _merge(found: Array) -> Array:
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["score"] > b["score"])
	var out: Array = []
	for m: Dictionary in found:
		var host: Dictionary = {}
		for o: Dictionary in out:
			if o["hero"] == m["hero"] and m["start"] <= o["end"] + 1.0 and m["end"] >= o["start"] - 1.0:
				host = o
				break
		if host.is_empty():
			out.append(m)
		elif not host["kinds"].has(m["kind"]):
			host["kinds"].append(m["kind"])
			host["score"] += 0.25 * m["score"]
			host["start"] = minf(host["start"], m["start"])
			host["end"] = maxf(host["end"], m["end"])
			for key in ["distance", "hp", "hits_taken", "headshots"]:
				if m.has(key) and not host.has(key):
					host[key] = m[key]
	for m: Dictionary in out:
		if m["end"] - m["start"] > MAX_SPAN:
			m["score"] = 0.0
		_write_lines(m)
	return out.filter(func(m: Dictionary) -> bool: return m["score"] > 0.0)

## The hook (a few words for the first 1.5 s) and the caption (one honest line, naming the hero as a bot)
static func _write_lines(m: Dictionary) -> void:
	var who := "Bot %s" % m["hero_name"]
	var place: String = m["place"]
	var flag_name := place.trim_prefix("at ").trim_prefix("near ")
	match m["kind"]:
		"multi_kill":
			var n: int = m["count"]
			m["hook"] = String(MULTI_NAMES.get(mini(n, 4), "Multi kill")).to_upper()
			m["caption"] = "%s: %s kills in %d seconds %s" % [who, NUMBER_WORDS.get(n, str(n)), maxi(1, ceili(m["seconds"])), place]
		"headshot_streak":
			m["hook"] = "%d HEADSHOTS IN A ROW" % m["count"]
			m["caption"] = "%s: %d headshot kills in a row %s" % [who, m["count"], place]
		"long_range":
			m["hook"] = "%d M SHOT" % roundi(m["distance"])
			m["caption"] = "%s: a kill from %d m with the %s" % [who, roundi(m["distance"]), m["weapon"]]
		"low_hp_kill":
			m["hook"] = "ON %d HP" % maxi(1, ceili(m["hp"]))
			m["caption"] = "%s wins a duel on %d hp %s" % [who, maxi(1, ceili(m["hp"])), place]
		"capture_under_fire":
			m["hook"] = "CAPTURE UNDER FIRE"
			m["caption"] = "%s takes %s while under fire" % [who, flag_name]
		"last_stand":
			m["hook"] = "LAST STAND"
			m["caption"] = "%s holds %s: %d kills, outnumbered %d to %d" % [who, flag_name, m["count"], m["outnumbered"], 1]
		"finish":
			m["hook"] = "COMEBACK WIN" if m["comeback"] else "DOWN TO THE LAST TICKETS"
			m["caption"] = "The %s win with %d tickets left%s" % [TEAM_NAMES.get(m["winner"], "?"), m["tickets_left"],
				(", after trailing by %d" % m["comeback_gap"]) if m["comeback"] else ""]
	if m["kind"] in ["multi_kill", "low_hp_kill", "last_stand"] and int(m.get("headshots", 0)) > 0:
		m["caption"] += " (%d headshot%s)" % [m["headshots"], "" if m["headshots"] == 1 else "s"]

## Picks `count` moments from moments of several matches ({moment..., match: id}) for variety: a kind, flag or
## team already picked counts for less, and no two picks overlap in one match
static func pick(moments: Array, count: int) -> Array:
	var left := moments.duplicate()
	var picked: Array = []
	while picked.size() < count and not left.is_empty():
		var best := -1
		var best_value := -INF
		for i in left.size():
			var m: Dictionary = left[i]
			var value: float = m["score"]
			for p: Dictionary in picked:
				if p.get("match", "") == m.get("match", "") and m["start"] <= p["end"] + 3.0 and m["end"] >= p["start"] - 3.0:
					value = -INF
					break
				if p["kind"] == m["kind"]:
					value *= 0.6
				if p["flag"] == m["flag"] and m["flag"] >= 0:
					value *= 0.85
				if p["team"] == m["team"]:
					value *= 0.92
			if value > best_value:
				best_value = value
				best = i
		if best < 0 or best_value == -INF:
			break
		picked.append(left[best])
		left.remove_at(best)
	return picked
