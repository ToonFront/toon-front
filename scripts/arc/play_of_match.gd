class_name PlayOfMatch
extends RefCounted
# The Play of the Match (GAME_DESIGN.md section 8.4): the best moment of the whole match, 6-8 s long, titled, tagged
# BOT when a bot made it. A person's moment wins over any bot's: when a human made a moment, the best of those is the
# pick (audit S8). On screen it has an in-world name: "Play of the Game" is Overwatch's term. MatchReplay plays it;
# any key skips it.
#   The clip ranks the gag, not the kill count (showpiece pillar 5, rubric D1; lane clip). The candidates are the clip
#   factory's highlights (ReplayHighlights) plus every kill that played a kill gag (feature slapstick's optional KILL
#   field). Each candidate is read for three things a shared clip runs on: the kill gag, the commander's deed line
#   about it (feature deeds: a DEED event of the hero just after the gag kill) and the victim's yelp slot (the yelp of the
#   victim's role, a voice a person records: D8; the slot is named even while it is empty). The count of those three
#   (the tier) ranks first, so a gag with a line and a yelp beats any streak; inside a tier the highlight score ranks,
#   and a kill on a person counts twice a kill on a bot ("they're all bots": kills on bots carry no status).
#   The deed line is the caption, built from its bank id and its closed facts (never free text); a moment without a
#   line keeps the finder's honest caption. Ties break on the earlier moment, then the lower unit id: deterministic.

const SCREEN_NAME: String = "Talk of the Harbour"
const MIN_SECONDS: float = 6.0
const MAX_SECONDS: float = 8.0
const TAIL_SECONDS: float = 1.5 # after the decisive instant: the fall, the flag turning
## A deed line of the hero this soon after its gag kill is about that kill (DeedWatch settles 0.75 s, then the voice)
const LINE_AFTER_S: float = 3.0
## The caption stays this long after the line starts, inside MAX_SECONDS
const LINE_HOLD_S: float = 1.5
## A kill on a person counts (1 + this) times a kill on a bot
const HUMAN_VICTIM_BONUS: float = 1.0
## The design owner's playtest (2026-11-27): a flag held in a last stand, and a foe launched off a flag, rank near the top. Such a
## moment is on the map's stage and ranks STAGE_POINTS tiers up (the tier itself stays the count of gag, line and yelp).
## 2: a last stand with no gag ties a gag kill with a yelp and wins on its score, and loses only to the full showpiece
## (3); a foe launched off a flag (gag + yelp + 2 = 4) wins over a showpiece far from any flag.
const STAGE_POINTS: int = 2
const FLAG_ZONE_M: float = 7.5 # CapturePoint.CAPTURE_RADIUS: the victim stood in the flag's zone
const TITLES := {"headshot_streak": "Sharpshooter", "long_range": "Long shot", "low_hp_kill": "Last breath",
	"capture_under_fire": "Flag taken under fire", "last_stand": "Flag saved", "gag_kill": "Sent packing",
	"deed_kill": "Commended"}
## Every kind the finder knows (the sims count how often each one wins: check A10)
const KINDS: Array[String] = ["multi_kill", "headshot_streak", "long_range", "low_hp_kill", "capture_under_fire", "last_stand", "finish", "gag_kill", "deed_kill"]
const K := ReplayRecording.Kind

static var _bank: Array = []

## The best moment of `rec`: {kind, title, hero, hero_name, team, bot, from, to, key_time, caption, score, tier, gag,
## accent, yelp, line_id, line_t, deed, step, slots, commander, victim}, or {}.
## `human_ids`: the recorder ids of the units people played (the rest are bots); the best human moment wins.
static func choose(rec: ReplayRecording, human_ids: Array = []) -> Dictionary:
	if rec == null or rec.duration() < 2.0:
		return {}
	var ranked := rank(rec, human_ids)
	if ranked.is_empty():
		return {}
	var m: Dictionary = ranked[0]
	var span := clip_span(m, rec.start_time(), rec.end_time())
	return {"kind": m["kind"], "title": title_of(m), "hero": int(m["hero"]), "hero_name": m["hero_name"], "team": m["team"],
		"bot": not human_ids.has(int(m["hero"])), "from": span.x, "to": span.y, "key_time": m["key_time"],
		"caption": caption_of(m, human_ids.has(int(m["hero"]))), "score": m["score"], "rank_score": m["rank_score"],
		"tier": m["tier"], "gag": m["gag"], "accent": m["accent"], "yelp": m["yelp"], "victim": m["victim"], "head": m["head"],
		"line_id": m["line_id"], "line_t": m["line_t"], "deed": m["deed"], "step": m["step"], "slots": m["slots"],
		"commander": m["commander"], "stage": m["stage"]}

## Every candidate of `rec`, read for gag, line and yelp, best first (the order `choose` picks from)
static func rank(rec: ReplayRecording, human_ids: Array = []) -> Array:
	var kills := rec.events_of(K.KILL)
	var deeds := rec.events_of(K.DEED)
	var found: Array = ReplayHighlights.find(rec)
	for e: Array in kills:
		if ReplayRecording.gag_of_kill(e) != &"" and int(e[3]) >= 0:
			found.append(_gag_moment(rec, e))
	for d: Array in deeds: # a commander's line on a kill with no gag: its own moment, so a line always has a pick
		var k := _kill_before_line(kills, d)
		if not k.is_empty() and ReplayRecording.gag_of_kill(k) == &"":
			found.append(_line_moment(rec, k))
	for m: Dictionary in found:
		_read(m, kills, deeds, human_ids, rec)
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return better(a, b, human_ids))
	return found

## a before b: a person's moment first, then the tier plus the stage points, then the weighted score, then the earlier moment, the lower id
static func better(a: Dictionary, b: Dictionary, human_ids: Array = []) -> bool:
	var ha := human_ids.has(int(a["hero"]))
	var hb := human_ids.has(int(b["hero"]))
	if ha != hb:
		return ha
	var ta := int(a["tier"]) + int(a.get("stage", 0))
	var tb := int(b["tier"]) + int(b.get("stage", 0))
	if ta != tb:
		return ta > tb
	if not is_equal_approx(float(a["rank_score"]), float(b["rank_score"])):
		return float(a["rank_score"]) > float(b["rank_score"])
	if not is_equal_approx(float(a["key_time"]), float(b["key_time"])):
		return float(a["key_time"]) < float(b["key_time"])
	if int(a["hero"]) != int(b["hero"]):
		return int(a["hero"]) < int(b["hero"])
	return str(a["kind"]) < str(b["kind"])

## One kill that played a gag, as a moment of its own (the finder keeps only streaks, long shots and the like)
static func _gag_moment(rec: ReplayRecording, e: Array) -> Dictionary:
	var t := float(e[0])
	var hero := int(e[3])
	return {"kind": "gag_kill", "kinds": ["gag_kill"], "hero": hero, "hero_name": rec.unit_name(hero), "team": rec.unit_team(hero),
		"start": t - 1.0, "end": t, "key_time": t, "victims": [int(e[2])], "flag": -1, "place": "", "score": 20.0 + (4.0 if e[4] else 0.0),
		"hook": "SENT PACKING", "caption": "%s sends %s packing" % [rec.unit_name(hero), rec.unit_name(int(e[2]))]}

## The newest kill by the line's unit at most LINE_AFTER_S before the line, or []
static func _kill_before_line(kills: Array, d: Array) -> Array:
	var k: Array = []
	for e: Array in kills:
		if int(e[3]) == int(d[2]) and float(e[0]) <= float(d[0]) + 0.01 and float(e[0]) >= float(d[0]) - LINE_AFTER_S:
			k = e
	return k

## One kill the commander spoke about (no gag): the line is its caption, its title is the fallback
static func _line_moment(rec: ReplayRecording, e: Array) -> Dictionary:
	var m := _gag_moment(rec, e)
	m["kind"] = "deed_kill"
	m["kinds"] = ["deed_kill"]
	m["score"] = 10.0 + (4.0 if e[4] else 0.0)
	m["hook"] = "COMMENDED"
	m["caption"] = "%s downs %s" % [rec.unit_name(int(e[3])), rec.unit_name(int(e[2]))]
	return m

## Writes into `m` what a clip runs on: the gag kill in it, the deed line after that kill, the victim's yelp slot, the
## tier and the weighted score
static func _read(m: Dictionary, kills: Array, deeds: Array, human_ids: Array, rec: ReplayRecording) -> void:
	var hero := int(m["hero"])
	var gag_kill: Array = []
	for e: Array in kills:
		if int(e[3]) == hero and float(e[0]) >= float(m["start"]) - 0.01 and float(e[0]) <= float(m["key_time"]) + 0.01 \
				and ReplayRecording.gag_of_kill(e) != &"":
			gag_kill = e # the last gag kill of the moment: the one its line is about
	var line: Array = []
	var after := float(gag_kill[0]) if not gag_kill.is_empty() else float(m["start"])
	var until := after + LINE_AFTER_S if not gag_kill.is_empty() else float(m["key_time"]) + LINE_AFTER_S
	for d: Array in deeds:
		if int(d[2]) == hero and float(d[0]) >= after - 0.01 and float(d[0]) <= until and line.is_empty():
			line = d
	var victims: Array = m.get("victims", [])
	var human_victims := victims.filter(func(v: int) -> bool: return human_ids.has(int(v))).size()
	var share := float(human_victims) / victims.size() if not victims.is_empty() else 0.0
	m["gag"] = String(ReplayRecording.gag_of_kill(gag_kill)) if not gag_kill.is_empty() else ""
	m["accent"] = String(ReplayRecording.accent_of_kill(gag_kill)) if not gag_kill.is_empty() else ""
	m["victim"] = int(gag_kill[2]) if not gag_kill.is_empty() else (int(victims[-1]) if not victims.is_empty() else -1)
	m["head"] = bool(gag_kill[4]) if not gag_kill.is_empty() else false # a hat shot: the card shows the hat (LOOK fix 2)
	m["yelp"] = yelp_slot(String(rec.role_of_kill(gag_kill))) if not gag_kill.is_empty() else ""
	m["line_id"] = str(line[5]) if not line.is_empty() else ""
	m["line_t"] = float(line[0]) if not line.is_empty() else -1.0
	m["deed"] = str(line[3]) if not line.is_empty() else ""
	m["step"] = int(line[4]) if not line.is_empty() else 0
	m["slots"] = (line[6] as Dictionary).duplicate() if line.size() > 6 and line[6] is Dictionary else {}
	m["commander"] = CommanderCast.of_team(rec.unit_team(hero)) if hero >= 0 else ""
	m["tier"] = (1 if m["gag"] != "" else 0) + (1 if m["line_id"] != "" and line_text(m) != "" else 0) + (1 if m["yelp"] != "" else 0)
	m["rank_score"] = float(m["score"]) * (1.0 + HUMAN_VICTIM_BONUS * share)
	var off_flag := false # the gag's victim stood in a flag's zone when it was launched
	if not gag_kill.is_empty():
		var stood: Dictionary = rec.unit_at(int(gag_kill[2]), float(gag_kill[0]))
		var near: Dictionary = rec.nearest_flag(stood["pos"]) if not stood.is_empty() else {"index": -1}
		off_flag = int(near["index"]) >= 0 and float(near["distance"]) <= FLAG_ZONE_M
	m["stage"] = STAGE_POINTS if off_flag or (m.get("kinds", [m["kind"]]) as Array).has("last_stand") else 0

## The victim's yelp: one per role, recorded by a person (D8), so a named slot (empty until then). "" without a gag
## or without the victim's recorded role (a replay made before lane clip)
static func yelp_slot(role: String) -> String:
	return "yelp_%s" % role if role != "" else ""

## The commander's line of a moment, from its bank id and its closed facts as that commander says them; "" when the id
## is not in the bank or a fact is not one of the game's own values (no free text reaches a caption)
static func line_text(m: Dictionary) -> String:
	var id := str(m.get("line_id", ""))
	if id == "":
		return ""
	if _bank.is_empty():
		_bank = CommanderBank.all_lines()
	var line := CommanderLines.find(_bank, id)
	if line.is_empty() or str(line.get("commander", "")) != str(m.get("commander", "")):
		return ""
	return CommanderLines.render(str(line.get("text", "")), m.get("slots", {}), str(line.get("commander", "")))

## The caption: the commander's line when the moment has one, else the finder's line (a person's moment loses the
## finder's "Bot" word: the finder writes for bot sims)
static func caption_of(m: Dictionary, human: bool) -> String:
	var said := line_text(m)
	if said != "":
		return said
	var text := str(m.get("caption", ""))
	if human:
		text = text.replace("Bot %s" % m["hero_name"], str(m["hero_name"]))
	return text if text != "" else "%s  -  %s" % [title_of(m), m["hero_name"]]

static func title_of(m: Dictionary) -> String:
	match str(m["kind"]):
		"multi_kill":
			return String(ReplayHighlights.MULTI_NAMES.get(mini(int(m.get("count", 2)), 4), "Multi kill"))
		"finish":
			return "Comeback" if m.get("comeback", false) else "Down to the wire"
	return String(TITLES.get(m["kind"], "Moment"))

## The stretch to play: it ends TAIL_SECONDS after the decisive instant (or LINE_HOLD_S after the commander's line)
## and lasts MIN..MAX seconds, starting at the moment's own start when that fits (all inside the recording)
static func clip_span(m: Dictionary, rec_start: float, rec_end: float) -> Vector2:
	var end := float(m["key_time"]) + TAIL_SECONDS
	if float(m.get("line_t", -1.0)) >= 0.0:
		end = maxf(end, float(m["line_t"]) + LINE_HOLD_S)
	var to := minf(rec_end, end)
	var from := clampf(float(m["start"]) - 0.5, to - MAX_SECONDS, to - MIN_SECONDS)
	return Vector2(maxf(from, rec_start), to)

## "Flag saved  -  Richter [BOT]"
static func label(potm: Dictionary) -> String:
	if potm.is_empty():
		return ""
	var who: String = "You" if potm["hero_name"] in ["Player", PlayerNames.own_name] and not potm["bot"] else Moderation.shown_name(str(potm["hero_name"])) # a muted name stays hidden (safety)
	return "%s  -  %s%s" % [potm["title"], who, "  [BOT]" if potm["bot"] else ""]

## Plays it over the paused match through the game-over screen's replay (false when it cannot); its gag flies in it
## and the share card's picture is due at the gag's peak (ShareCardMoment, found with ShareCardMoment.of(replay))
static func play(replay: MatchReplay, potm: Dictionary) -> bool:
	if replay == null or replay.active or potm.is_empty() or replay.recorder == null:
		return false
	var clip := replay.recorder.recording.slice(potm["from"], potm["to"])
	replay.play(clip, {"id": potm["hero"], "name": potm["hero_name"], "reason": potm["kind"]},
		"%s  -  %s  -  any key to skip" % [SCREEN_NAME.to_upper(), label(potm)])
	if replay.active:
		ShareCardMoment.attach(replay, potm)
	return replay.active
