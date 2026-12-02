extends "res://tests/lib/test_case.gd"
# Lane clip (showpiece pillar 5, rubric D1 D3 D4): the clip's moment is the gag, and the share card tells it.
#   rank   recordings built by hand: a gag kill of the player with the commander's deed line after it and the victim's
#          yelp slot outranks a bot's triple and quad kill on bots and the player's own triple without a gag; a pure
#          bot streak never wins while such a moment exists; a kill on a person counts more than the same kill on a
#          bot; the caption is the deed line (bank id + closed facts), a free-text fact or an unknown id never reaches
#          it; every Play of the Match has a caption; ties pick the same moment every time
#   card   the share card from a Play of the Match: the commander's portrait, the quip (the bank line of the DEED
#          event), the deed in words, the BOT tag for a bot, the two layouts; built from ids (a caption or a fact
#          changed by hand does not show); a moment without a line falls back to its title
#   face   main's LOOK fixes 2 and 3 (2026-11-26): the player is their callsign on a card, never "You"; every card ends
#          with "Play free in your browser  -  <host>", the host from the one project setting (no domain in the card's
#          code), and the headline never runs into that line, also at the longest bank line with 24-letter names
#   frame  main's LOOK fixes 1 and 4: in 3 seeded matches the Play of the Match's replay flies the gag, and at the
#          picture's moment the card's camera shows the victim inside the picture of both layouts (above the band on
#          wide, above the portrait on phone), 10 % of the frame's height or more, with nothing in between; none of the
#          world's markers (unit diamonds, zone rings, spot rings, combat and muzzle flashes) is drawn by that camera
#   sims   3 seeded bot matches in which the player sends one foe packing with a hat shot mid-match: the recorder
#          holds the gag, the victim's role and the commander's DEED line; the Play of the Match is that moment
#          (tier 3, captioned with the line) even with no person preference, above every bot streak of the match;
#          and a seed where the player does nothing still has a captioned Play of the Match
# Scripts are read by path where the base lacks them, so on the base every check runs and FAILs with a number.

const CARD_PATH := "res://scripts/arc/share_card.gd"
const KILL := ReplayRecording.Kind.KILL
const SEEDS := [11, 23, 37]
const SHOT_M := 12.0 # the staged hat shot is this long, the same on every seed (a long shot would be another moment)
const STAGE_IN_M := 3.0 # the staged hat-shot victim stands this far inside the flag zone (PlayOfMatch.FLAG_ZONE_M 7.5)

var DEED: int = int(ReplayRecording.Kind.get("DEED", 9))
var ROLE: int = int(ReplayRecording.Kind.get("ROLE", 10))

func run() -> void:
	timeout_sec = 900.0
	var parts := str(arg("parts", "rank,card,face,old,sims,frame")).split(",")
	if "old" in parts:
		await _old_replay()
	if "rank" in parts:
		_rank()
	if "card" in parts:
		await _card()
	if "face" in parts:
		await _face()
	if "sims" in parts:
		await _sims()
	if "frame" in parts:
		await _frame()

## The scorer's new calls, read by name (the base has only `choose`): `fallback` when the method is missing
func pom(method: String, args: Array, fallback: Variant) -> Variant:
	var script: Script = load("res://scripts/arc/play_of_match.gd")
	for m: Dictionary in script.get_script_method_list():
		if m["name"] == method:
			return script.callv(method, args)
	return fallback

# ---- a recording by hand -------------------------------------------------------------------------

## Units: 0 the player (Marines), 1-4 Marine bots, 5-9 Smuggler bots, 10 a second person (Smugglers)
func rec_base() -> ReplayRecording:
	var rec := ReplayRecording.new()
	rec.meta = {"map": "test", "sample_hz": 20, "flags": []}
	for id in 11:
		var team := 0 if id < 5 else 1
		rec.units[id] = {"team": team, "name": "Player" if id == 0 else ("Guest" if id == 10 else "Bot%d" % id)}
	for i in 121:
		var t := i * 0.5
		rec.add_sample(ReplayRecording.encode_sample(t, Vector2i(100, 100), [], []), t)
	return rec

## A KILL event; with a gag it carries the victim's role as a 3rd extra entry that `sorted_events` turns into the
## recorder's ROLE event (the KILL itself keeps the base layout: 8 entries, + gag and accent)
func kill(t: float, victim: int, killer: int, head: bool = false, gag: String = "", role: String = "deckhand") -> Array:
	var e: Array = [t, KILL, victim, killer, head, "rifle", 12.0, 80.0]
	if gag != "":
		e += [gag, "", role]
	return e

## A real deed line of the Marines' commander: [line id, slots]
func deed_line(deed: String) -> Array:
	var commander := CommanderCast.of_team(0)
	var facts := {"who": CommanderFacts.who_values()[0], "deed": DeedLines.word(deed), "count": 3, "metres": 40}
	for step in [1, 2, 3, 4]:
		for line: Dictionary in DeedLines.lines_for(CommanderBank.all_lines(), commander, deed, step):
			var filled := CommanderLines.fill(line, facts)
			if not filled.is_empty():
				return [str(filled.id), filled.slots, str(filled.text)]
	return ["", {}, ""]

func deed_ev(t: float, unit: int, deed: String, line: Array) -> Array:
	return [t, DEED, unit, deed, 1, line[0], (line[1] as Dictionary).duplicate()]

func sorted_events(rec: ReplayRecording, events: Array) -> ReplayRecording:
	var all: Array = []
	for e: Array in events:
		if int(e[1]) == KILL and e.size() > ReplayRecording.KILL_GAG + 2:
			all.append(e.slice(0, ReplayRecording.KILL_GAG + 2))
			all.append([float(e[0]) + 0.3, ROLE, int(e[2]), str(e[ReplayRecording.KILL_GAG + 2]), float(e[0])])
		else:
			all.append(e)
	all.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for e: Array in all:
		rec.add_event(e)
	return rec

## The victim's role at kill `k` (the ROLE event; by name, since the base has no role_of_kill): "" when none
func role_of(rec: ReplayRecording, k: Array) -> String:
	if k.is_empty() or not rec.has_method(&"role_of_kill"):
		return ""
	return String(rec.call(&"role_of_kill", k))

## A recording with one flag (the Marines' own, at the origin) and standing units: `where` {id: place}; a unit not in
## it stands 80 m off or more (far from the flag)
func rec_staged(where: Dictionary) -> ReplayRecording:
	var rec := ReplayRecording.new()
	rec.meta = {"map": "test", "sample_hz": 20, "flags": [{"name": "Alpha", "short": "A", "pos": Vector3.ZERO}]}
	for id in 11:
		rec.units[id] = {"team": 0 if id < 5 else 1, "name": "Player" if id == 0 else ("Guest" if id == 10 else "Bot%d" % id)}
	for i in 121:
		var t := i * 0.5
		var states: Array = []
		for id in 11:
			states.append({"id": id, "pos": where.get(id, Vector3(80.0 + id * 3.0, 0.0, 80.0)), "yaw": 0.0, "pitch": 0.0, "vel": Vector3.ZERO, "hp": 100.0,
				"alive": true, "reloading": false, "floor": true, "burning": false, "bandaging": false, "weapon": 0, "ammo": 30})
		rec.add_sample(ReplayRecording.encode_sample(t, Vector2i(100, 100), [[1, 100.0, false]], states), t)
	return rec

func kinds_of(rec: ReplayRecording, potm: Dictionary) -> Array:
	for m: Dictionary in PlayOfMatch.rank(rec, [0, 10]):
		if is_equal_approx(float(m["key_time"]), float(potm.get("key_time", -1.0))) and int(m["hero"]) == int(potm.get("hero", -1)):
			return m.get("kinds", [m["kind"]])
	return []

## The design owner's playtest (2026-11-27): "a flag turned in last stand" and "a foe launched off a flag" rank near the top
func _stage_rank(line: Array) -> void:
	var at_flag := {0: Vector3(2.0, 0.0, 0.0), 6: Vector3(5.0, 0.0, 3.0), 7: Vector3(-4.0, 0.0, 2.0)}
	# 1. the player holds its own flag against two (no gag), and later sends a foe packing far from any flag (gag + yelp)
	var stand: Array = [kill(20.0, 6, 0), kill(22.0, 7, 0)]
	var rec1 := sorted_events(rec_staged(at_flag), stand + [kill(40.0, 8, 0, false, "rifle_zip")])
	var p1 := PlayOfMatch.choose(rec1, [0, 10])
	var found1 := PlayOfMatch.rank(rec1, [0, 10]).any(func(m: Dictionary) -> bool: return (m.get("kinds", []) as Array).has("last_stand"))
	check("the scorer: a flag held in a last stand (2 kills at the player's own flag, no gag) is the pick over a gag kill with a yelp far from any flag (the finder found the stand: %s)" % found1,
		found1 and kinds_of(rec1, p1).has("last_stand"), "picked %s at t=%.1f, tier %d, kinds %s" % [p1.get("kind", "none"), float(p1.get("key_time", -1.0)), int(p1.get("tier", -1)), str(kinds_of(rec1, p1))])
	# 2. two gag kills with a yelp: a hat shot far from any flag (the higher score), then a foe launched off the flag
	var rec2 := sorted_events(rec_staged({6: Vector3(3.0, 0.0, 1.0)}), [kill(20.0, 8, 0, true, "rifle_zip"), kill(40.0, 6, 0, false, "rifle_zip")])
	var p2 := PlayOfMatch.choose(rec2, [0, 10])
	var both: Array = PlayOfMatch.rank(rec2, [0, 10]).filter(func(m: Dictionary) -> bool: return m["kind"] == "gag_kill")
	check("the scorer: a foe launched off a flag (a gag kill, the victim 3.2 m from the flag) is the pick over a gag kill with the higher score far from any flag (%d gag moments ranked)" % both.size(),
		both.size() == 2 and is_equal_approx(float(p2.get("key_time", -1.0)), 40.0), "picked t=%.1f tier %d score %.1f; ranked %s" % [float(p2.get("key_time", -1.0)), int(p2.get("tier", -1)),
			float(p2.get("rank_score", -1.0)), str(both.map(func(m: Dictionary) -> String: return "t=%.0f tier %d stage %s score %.0f" % [float(m["key_time"]), int(m["tier"]), str(m.get("stage", "-")), float(m["rank_score"])]))])
	# 3. the order holds: the full showpiece (gag + line + yelp, far from any flag) still wins over a last stand with no gag
	var rec3 := sorted_events(rec_staged(at_flag), stand + gag_with_line(50.0, line))
	var p3 := PlayOfMatch.choose(rec3, [0, 10])
	check("the scorer: a gag kill with the commander's line and the yelp still wins over a last stand with no gag (near the top, not over the showpiece)",
		is_equal_approx(float(p3.get("key_time", -1.0)), 50.0) and int(p3.get("tier", 0)) == 3, "picked %s at t=%.1f tier %d" % [p3.get("kind", "none"), float(p3.get("key_time", -1.0)), int(p3.get("tier", -1))])

func gag_with_line(at: float, line: Array) -> Array:
	return [kill(at, 6, 0, true, "rifle_zip"), deed_ev(at + 0.9, 0, "kill_head", line)]

func _rank() -> void:
	var line := deed_line("kill_head")
	check("a real deed line of the Marines' commander for a hat shot (the test's own precondition)", line[0] != "", str(line))
	_stage_rank(line)
	var humans := [0, 10]
	var streaks := {
		"a bot's triple kill on bots": [kill(10.0, 1, 5), kill(11.0, 2, 5), kill(12.0, 3, 5)],
		"a bot's quad kill on bots with 4 hat shots": [kill(10.0, 1, 5, true), kill(11.0, 2, 5, true), kill(12.0, 3, 5, true), kill(13.0, 4, 5, true)],
		"the player's own triple kill on bots, no gag": [kill(10.0, 5, 0), kill(11.0, 7, 0), kill(12.0, 8, 0)],
		"a bot's triple kill on the two people": [kill(10.0, 0, 5), kill(11.0, 10, 6), kill(11.5, 0, 5), kill(12.0, 2, 5)],
	}
	var wins := 0
	var rows: Array = []
	for what: String in streaks:
		var rec := sorted_events(rec_base(), (streaks[what] as Array) + gag_with_line(40.0, line))
		var potm := PlayOfMatch.choose(rec, humans)
		var no_pref := PlayOfMatch.choose(rec, [])
		var ok: bool = int(potm.get("hero", -1)) == 0 and is_equal_approx(float(potm.get("key_time", 0.0)), 40.0) and int(potm.get("tier", 0)) == 3 \
			and int(no_pref.get("hero", -1)) == 0 and is_equal_approx(float(no_pref.get("key_time", 0.0)), 40.0)
		wins += 1 if ok else 0
		rows.append("%s: %s t=%.1f tier %d" % [what, potm.get("kind", "none"), float(potm.get("key_time", -1.0)), int(potm.get("tier", -1))])
	check("the player's gag kill with the commander's line and the yelp slot (tier 3) is the Play of the Match against each streak, with and without the person rule (%d of %d)" % [wins, streaks.size()],
		wins == streaks.size(), "; ".join(rows))
	# the moment's parts
	var rec := sorted_events(rec_base(), (streaks["a bot's triple kill on bots"] as Array) + gag_with_line(40.0, line))
	var potm := PlayOfMatch.choose(rec, humans)
	check("its parts: the gag id, the deed and its bank line id, the victim's yelp slot (yelp_deckhand)",
		potm.get("gag", "") == "rifle_zip" and potm.get("deed", "") == "kill_head" and potm.get("line_id", "") == line[0] and potm.get("yelp", "") == "yelp_deckhand",
		"%s %s %s %s" % [potm.get("gag", "?"), potm.get("deed", "?"), potm.get("line_id", "?"), potm.get("yelp", "?")])
	check("the caption is the commander's line, rendered from the DEED event's bank id and facts: \"%s\"" % str(potm.get("caption", "")),
		str(potm.get("caption", "")) == str(line[2]) and str(line[2]) != "", "want \"%s\"" % line[2])
	var span := Vector2(float(potm.get("from", 0.0)), float(potm.get("to", 0.0)))
	check("the clip holds the line: it runs on for 1.5 s after the line and stays 6-8 s (%.2f-%.2f)" % [span.x, span.y],
		span.y >= 40.9 + 1.5 - 0.01 and span.y - span.x >= 6.0 - 0.01 and span.y - span.x <= 8.0 + 0.01)
	# a pure bot streak never wins while a gag-with-line moment exists: the streak at every place in the match
	var lost := 0
	var tries := 0
	for at in [5.0, 20.0, 39.0, 41.0, 50.0]:
		for line_t in [0.8, 2.5]:
			tries += 1
			var events: Array = [kill(at, 1, 5, true), kill(at + 0.5, 2, 5, true), kill(at + 1.0, 3, 5, true), kill(at + 1.5, 4, 5, true)]
			events += [kill(30.0, 6, 0, false, "pistol_pop"), deed_ev(30.0 + line_t, 0, "kill_head", line)]
			var p := PlayOfMatch.choose(sorted_events(rec_base(), events), [])
			lost += 1 if int(p.get("hero", -1)) != 0 else 0
	check("a pure bot streak (a quad kill of hat shots, at 5 places, the line 0.8 s and 2.5 s after the gag) never wins over a gag-with-line moment (%d of %d lost)" % [lost, tries], lost == 0 and tries == 10)
	# kills on people count more
	var bots_first := sorted_events(rec_base(), [kill(10.0, 1, 5), kill(11.0, 2, 5), kill(40.0, 0, 5), kill(41.0, 10, 5)])
	var p2 := PlayOfMatch.choose(bots_first, humans)
	var ranked: Array = pom("rank", [bots_first, humans], [])
	var on_bots: Array = ranked.filter(func(m: Dictionary) -> bool: return m["kind"] == "multi_kill" and float(m["key_time"]) < 20.0)
	var on_people: Array = ranked.filter(func(m: Dictionary) -> bool: return m["kind"] == "multi_kill" and float(m["key_time"]) > 20.0)
	check("a kill on a person counts more than a kill on a bot: the same bot's double on two people beats its earlier double on two bots (%.0f against %.0f)" % [
		float(on_people[0]["rank_score"]) if not on_people.is_empty() else -1.0, float(on_bots[0]["rank_score"]) if not on_bots.is_empty() else -1.0],
		is_equal_approx(float(p2.get("key_time", 0.0)), 41.0) and not on_bots.is_empty() and not on_people.is_empty()
		and float(on_people[0].get("rank_score", 0.0)) > float(on_bots[0].get("rank_score", 0.0)))
	# no free text, an unknown id
	var free := line.duplicate(true)
	free[1]["who"] = "Free Text Name"
	var p3 := PlayOfMatch.choose(sorted_events(rec_base(), [kill(30.0, 6, 0, false, "pistol_pop"), deed_ev(30.9, 0, "kill_head", free)]), humans)
	var p4 := PlayOfMatch.choose(sorted_events(rec_base(), [kill(30.0, 6, 0, false, "pistol_pop"), deed_ev(30.9, 0, "kill_head", ["no_such_line", {}, ""])]), humans)
	check("a fact that is not one of the game's own values, or a line id not in the bank, never reaches the caption (the finder's caption instead, tier 2)",
		not "Free Text" in str(p3.get("caption", "Free Text")) and str(p3.get("caption", "")) != "" and int(p3.get("tier", -1)) == 2
		and str(p4.get("caption", "")) != "" and int(p4.get("tier", -1)) == 2, "%s / %s" % [p3.get("caption", "?"), p4.get("caption", "?")])
	# every Play of the Match has a caption
	var cases := {"bots only": [kill(10.0, 1, 5), kill(12.0, 2, 5)], "a gag, no line": [kill(20.0, 6, 0, false, "rifle_zip")],
		"a line, no gag": [kill(20.0, 6, 0, true), deed_ev(20.8, 0, "kill_head", line)], "one plain kill of a bot": [kill(20.0, 6, 7, false, "pistol_pop")],
		"the person's long double": [kill(20.0, 6, 0, true), kill(24.0, 7, 0, true)]}
	var bare: Array = []
	for what: String in cases:
		var p := PlayOfMatch.choose(sorted_events(rec_base(), cases[what]), humans)
		if p.is_empty() or str(p.get("caption", "")) == "" or str(p.get("caption", "")).begins_with("Bot Player"):
			bare.append("%s: \"%s\"" % [what, p.get("caption", "<no pick>")])
	check("every Play of the Match has a caption (%d cases; a person is never called a bot)" % cases.size(), bare.is_empty(), str(bare))
	# ties
	var tie := sorted_events(rec_base(), gag_with_line(35.0, line) + [kill(20.0, 7, 0, true, "rifle_zip"), deed_ev(20.9, 0, "kill_head", line)])
	var picks: Array = []
	for n in 3:
		picks.append(PlayOfMatch.choose(tie, humans))
	check("ties are deterministic: two equal gag-with-line moments, the earlier one, the same pick 3 times (t=%.1f)" % float(picks[0].get("key_time", -1.0)),
		is_equal_approx(float(picks[0].get("key_time", -1.0)), 20.0) and picks[0] == picks[1] and picks[1] == picks[2])

# ---- the share card ------------------------------------------------------------------------------

func card_script() -> Script:
	return load(CARD_PATH) as Script if ResourceLoader.exists(CARD_PATH) else null

func _card() -> void:
	var cs := card_script()
	var line := deed_line("kill_head")
	var humans := [0, 10]
	var rec := sorted_events(rec_base(), [kill(10.0, 1, 5), kill(11.0, 2, 5), kill(12.0, 3, 5)] + gag_with_line(40.0, line))
	var potm := PlayOfMatch.choose(rec, humans)
	if not check("the share card exists (%s)" % CARD_PATH, cs != null):
		for label in ["portrait, quip and deed", "two layouts", "BOT tag", "ids only", "no line falls back"]:
			check("share card: %s" % label, false, "no %s" % CARD_PATH)
		return
	var s: Dictionary = cs.call("spec", potm)
	var portrait := "res://assets/commanders/%s.png" % CommanderCast.of_team(0)
	check("the card carries the commander's portrait (%s), the quip (the line) and the deed in words (\"%s\")" % [s.get("portrait", ""), s.get("deed_words", "")],
		s.get("portrait", "") == portrait and ResourceLoader.exists(portrait) and s.get("quip", "") == line[2] and str(line[2]) != ""
		and str(s.get("deed_words", "")).to_lower() == DeedLines.word("kill_head") and s.get("line_id", "") == line[0] and not s.get("fallback", true),
		str(s))
	var sizes: Array = []
	var texts_ok := true
	for layout in ["wide", "phone"]:
		var card: Control = cs.call("make", s, layout, null)
		root.add_child(card)
		await frames(2)
		sizes.append(Vector2i(card.size))
		var head := card.get_node_or_null("Headline") as Label
		var by := card.get_node_or_null("Byline") as Label
		texts_ok = texts_ok and head != null and str(line[2]) in head.text and by != null and DeedLines.word("kill_head") in by.text.to_lower() and card.get("face") != null
		card.queue_free()
	check("two layouts, 16:9 and phone (%s), each with the quip, the deed and the painted portrait" % str(sizes),
		sizes == [Vector2i(1280, 720), Vector2i(720, 1280)] and texts_ok)
	var bot_potm := PlayOfMatch.choose(sorted_events(rec_base(), [kill(10.0, 1, 5), kill(11.0, 2, 5), kill(12.0, 3, 5)]), humans)
	var bs: Dictionary = cs.call("spec", bot_potm)
	var bot_by: String = cs.call("byline", bs)
	check("a bot's card keeps the server's BOT tag (D4): \"%s\"" % bot_by, bot_potm.get("bot", false) and bs.get("bot_tag", "") == BotTag.TEXT and ("[%s]" % BotTag.TEXT) in bot_by)
	var forged := potm.duplicate(true)
	forged["caption"] = "FORGED CAPTION"
	var forged_fact := potm.duplicate(true)
	forged_fact["slots"]["who"] = "Free Text Name"
	var fs: Dictionary = cs.call("spec", forged)
	var ff: Dictionary = cs.call("spec", forged_fact)
	check("the card is built from the event ids: a caption changed by hand does not show, a fact that is no game value drops the quip",
		fs.get("quip", "") == line[2] and not "FORGED" in str(fs.get("headline", "")) and ff.get("quip", "x") == "" and ff.get("fallback", false)
		and not "Free Text" in str(ff.get("headline", "")))
	var plain := PlayOfMatch.choose(sorted_events(rec_base(), [kill(20.0, 6, 0, true, "rifle_zip")]), humans)
	var ps: Dictionary = cs.call("spec", plain)
	var pcard: Control = cs.call("make", ps, "wide", null)
	root.add_child(pcard)
	await frames(2)
	var ph := pcard.get_node_or_null("Headline") as Label
	var pb := pcard.get_node_or_null("Byline") as Label
	# main's LOOK fix 4 (2026-11-26): "Sent packing" stood in the byline, as the headline and in "X sends Y packing"
	# under it; the title says once (the byline), the headline is the caption
	var title := str(plain.get("title", "?"))
	var said := ((pb.text if pb else "") + "\n" + (ph.text if ph else "")).count(title)
	check("a match with no line falls back cleanly: the caption as headline, the title once (in the byline: %d times on the card), the commander's portrait (\"%s\" / \"%s\")" % [
		said, pb.text if pb else "", ph.text.replace("\n", " / ") if ph else ""],
		ps.get("fallback", false) and ps.get("quip", "x") == "" and ph != null and ph.text == str(plain.get("caption", "?")) and said == 1
		and str(ps.get("portrait", "")) != "")
	pcard.queue_free()

# ---- main's LOOK fixes 2 and 3: the callsign, the play line ------------------------------------------------

const CALLSIGN := "Bright Raft 79"
const PLAY_SETTING := "toon_front/front/public_host" # ShareCard.PLAY_HOST_SETTING, by value (the base lacks it)
const LONG_NAME := "Bright Harbourmaster 799" # PlayerNames.MAX_LENGTH (24) letters

## The cards of `s` in both layouts, in the tree (a label measures its lines only there): [wide, phone]
func cards_of(s: Dictionary) -> Array:
	var out: Array = []
	for layout in ["wide", "phone"]:
		var card: Control = card_script().call("make", s, layout, null)
		root.add_child(card)
		out.append(card)
	await frames(2)
	return out

## A label's real bottom: its top plus its shown lines (the label clips the rest)
func label_bottom(l: Label) -> float:
	return l.position.y + l.get_visible_line_count() * (l.get_line_height() + l.label_settings.line_spacing)

## The longest bank line, its slots filled with 24-letter names and big numbers
func longest_line() -> String:
	var best := ""
	for line: Dictionary in CommanderBank.all_lines():
		var values := {}
		for slot: String in CommanderLines.slots_in(str(line.get("text", ""))):
			values[slot] = LONG_NAME if slot in ["who", "victim", "foe", "mate", "name"] else "199"
		var text := CommanderLines.fill_slots(str(line.get("text", "")), values, str(line.get("commander", "")))
		if text.length() > best.length():
			best = text
	return best

func _face() -> void:
	var cs := card_script()
	if cs == null:
		check("share card: the callsign and the play line", false, "no %s" % CARD_PATH)
		return
	var humans := [0, 10]
	var line := deed_line("kill_head")
	var was := PlayerNames.own_name
	PlayerNames.own_name = CALLSIGN
	# fix 2: the player recorded as "Player" (offline) and under their callsign; the quip's own words are the bank's
	var named := []
	var you := []
	for rec_name in ["Player", CALLSIGN]:
		var rec := sorted_events(rec_base(), gag_with_line(40.0, line))
		rec.units[0]["name"] = rec_name
		var potm := PlayOfMatch.choose(rec, humans)
		var s: Dictionary = cs.call("spec", potm)
		for card: Control in await cards_of(s):
			var by := card.get_node_or_null("Byline") as Label
			var top := card.get_node_or_null("Top") as Label
			var texts := [by.text if by else "", top.text if top else ""]
			named.append("%s/%s: \"%s\"" % [rec_name, card.get("layout"), texts[0]])
			if not texts[0].ends_with(CALLSIGN) or texts.any(func(t: String) -> bool: return t.ends_with("- You") or t.contains("-  You")):
				you.append(texts[0])
			card.queue_free()
	PlayerNames.own_name = was
	check("never \"You\" on a card: the player is their callsign on both layouts, recorded as \"Player\" or by name (%d of 4 bylines wrong)" % you.size(),
		you.is_empty(), " | ".join(named))
	# fix 3: one play line, host from the setting, never under the headline (the longest bank line, a line, a bot, no line)
	var host := str(ProjectSettings.get_setting(PLAY_SETTING, ""))
	var src := FileAccess.get_file_as_string(CARD_PATH)
	var cases := {}
	var lp := PlayOfMatch.choose(sorted_events(rec_base(), gag_with_line(40.0, line)), humans)
	cases["line"] = cs.call("spec", lp)
	cases["bot"] = cs.call("spec", PlayOfMatch.choose(sorted_events(rec_base(), [kill(10.0, 1, 5), kill(11.0, 2, 5), kill(12.0, 3, 5)]), humans))
	cases["noline"] = cs.call("spec", PlayOfMatch.choose(sorted_events(rec_base(), [kill(20.0, 6, 0, true, "rifle_zip")]), humans))
	var longest := longest_line()
	var ls: Dictionary = (cases["line"] as Dictionary).duplicate()
	ls["quip"] = longest
	ls["headline"] = longest
	cases["longest"] = ls
	var bad: Array = []
	var rows: Array = []
	for key: String in cases:
		for card: Control in await cards_of(cases[key]):
			var play := card.get_node_or_null("Play") as Label
			var head := card.get_node_or_null("Headline") as Label
			var lines := "%d/%d" % [head.get_visible_line_count(), head.get_line_count()] if head else "?"
			var gap := (play.position.y - label_bottom(head)) if play and head else -999.0
			rows.append("%s/%s: lines %s, gap %.0f px, size %d" % [key, card.get("layout"), lines, gap, head.label_settings.font_size if head else 0])
			if play == null or play.text != "Play free in your browser  -  %s" % host or gap < 0.0 or head.get_visible_line_count() < head.get_line_count():
				bad.append("%s/%s" % [key, card.get("layout")])
			card.queue_free()
	check("every card ends with \"Play free in your browser  -  %s\" (host from %s, not in the card's code) and the headline shows whole above it, also at the longest bank line (%d chars) (%d of %d cards wrong)" % [host, PLAY_SETTING, longest.length(), bad.size(), cases.size() * 2],
		host != "" and not src.contains(host) and bad.is_empty(), " | ".join(rows))

# ---- main's LOOK fixes 1 and 4: the picture shows the moment, without markers ------------------------------

const MOMENT_PATH := "res://scripts/arc/share_card_moment.gd"

## The part of a picture of `tex` pixels (pixels of it) that a `layout` card draws in its frame box. The card says it
## when it can (grab_cut, 2026-11-27: the phone card cuts closer so that one camera aim centres both layouts); the base's
## card draws the middle of the picture, cut to cover the box.
func cut_of(layout: String, tex: Vector2) -> Rect2:
	var card: Control = card_script().call("make", {}, layout, null)
	var fr: Rect2 = card.call("boxes")["frame"]
	var own: Variant = card.call("grab_cut", layout, tex) if card.has_method("grab_cut") else null
	card.free()
	if own is Rect2:
		return own
	var cut := fr.size / maxf(fr.size.x / tex.x, fr.size.y / tex.y)
	return Rect2((tex - cut) * 0.5, cut)

## The part of a picture of `tex` pixels that a `layout` card shows (shares): its cut, above the band (wide) or the
## portrait (phone)
func area_of(layout: String, tex: Vector2) -> Rect2:
	var card: Control = card_script().call("make", {}, layout, null)
	var b: Dictionary = card.call("boxes")
	card.free()
	var fr: Rect2 = b["frame"]
	var cut := cut_of(layout, tex)
	var bottom: float = (b["band"] as Rect2).position.y if layout == "wide" else (b["portrait"] as Rect2).position.y
	return Rect2(cut.position / tex, Vector2(cut.size.x, (bottom - fr.position.y) * cut.size.y / fr.size.y) / tex)

## The frame box's height on a `layout` card as a share of the picture's
func frame_of(layout: String, tex: Vector2) -> float:
	return cut_of(layout, tex).size.y / tex.y

## main's ruling of 2026-11-27 11:29 (hat LOOK i), measured in the card's own pixels on a `layout` card: how `vr` (the
## victim) and `hr` (the hat), screen rects of a picture of `tex` pixels, lie to the card's furniture. The clear area is
## the frame under the top strip, above the text band and, on the phone, above the portrait's top edge.
## Returns {under (px2 of the two boxes under the strip, the portrait, the band or outside the frame), gap_top, gap_bottom,
## off (the union's middle from the clear area's, up-down), fill: shares of the clear area's height}
func clear_fit(layout: String, tex: Vector2, vr: Rect2, hr: Rect2) -> Dictionary:
	var card: Control = card_script().call("make", {}, layout, null)
	var b: Dictionary = card.call("boxes")
	var card_size: Vector2 = card.size
	card.free()
	var fr: Rect2 = b["frame"]
	var cut := cut_of(layout, tex)
	var sc := fr.size.y / cut.size.y
	var strip := Rect2(0, 0, card_size.x, STRIP_PX)
	var bottom: float = (b["band"] as Rect2).position.y if layout == "wide" else (b["portrait"] as Rect2).position.y
	var clear := Rect2(fr.position.x, strip.end.y, fr.size.x, bottom - strip.end.y)
	var under := 0.0
	var on_card: Array[Rect2] = []
	for r: Rect2 in [vr, hr]:
		var c := Rect2(fr.position + (r.position * tex - cut.position) * sc, r.size * tex * sc)
		on_card.append(c)
		under += c.get_area() - c.intersection(fr).get_area()
		for cover: Rect2 in [strip, b["portrait"], b["band"]]:
			under += c.intersection(cover).get_area()
	var u := on_card[0].merge(on_card[1])
	return {"under": under, "gap_top": (u.position.y - clear.position.y) / clear.size.y, "gap_bottom": (clear.end.y - u.end.y) / clear.size.y,
		"off": absf(u.get_center().y - clear.get_center().y) / clear.size.y, "fill": u.size.y / clear.size.y}

## The screen rect (0..1) of `pts` (the body's turned corners when the moment gives them), else of the box's corners
func rect_on(cam: Camera3D, box: AABB, pts: Array = []) -> Rect2:
	var view := Vector2(cam.get_viewport().get_visible_rect().size)
	if pts.is_empty():
		for i in 8:
			pts.append(box.get_endpoint(i))
	var r := Rect2()
	for i in pts.size():
		if cam.is_position_behind(pts[i]):
			return Rect2()
		var q := cam.unproject_position(pts[i]) / view
		r = Rect2(q, Vector2.ZERO) if i == 0 else r.expand(q)
	return r

## The world's markers (the test's own list): CharacterVisual's marker, CapturePoint's ZoneRing, CombatFX's and the
## spot board's meshes, WeaponFX's muzzle flash and light
func world_markers() -> Array:
	var out: Array = []
	for node: Node in root.find_children("*", "", true, false):
		var add: Array = []
		if node is CharacterVisual:
			add = [node.get("_marker")]
		elif node is WeaponFX:
			add = [node.get("_flash"), node.get("_light")]
		elif node is CapturePoint:
			add = [node.get_node_or_null("ZoneRing")]
		elif node is CombatFX or node.is_in_group(SpotBoard.GROUP):
			add = node.find_children("*", "VisualInstance3D", true, false)
		for n in add:
			if n is VisualInstance3D and not out.has(n):
				out.append(n)
	return out

## The KO puff hides the body until its bottom is this far over the launch point (the puff's middle: the victim's
## position + 1.0 m, as KillGags.replay_gag is called). Measured on tiles3 (87920fa): the puff cloud spans about
## launch - 1.0 .. launch + 1.4 m; at PEAK_U 0.25 the blunderbuss body (still in its 4.5 m skid) was 0.3 m up, behind it.
const PUFF_CLEAR_M := 1.5

func _frame() -> void:
	var cs := card_script()
	var has_moment := ResourceLoader.exists(MOMENT_PATH)
	var staged := cs != null and cs.get_script_method_list().any(func(m: Dictionary) -> bool: return m["name"] == "stage")
	var rows: Array = []
	var good := 0
	var flown := 0
	var clean := 0
	var marked := 0
	var out_of_puff := 0
	var live_look := 0
	var hats_in := 0
	var hat_shots := 0
	var thin := 0
	var hat_air := 0
	var hat_framed := 0
	var hat_clear := 0
	var star_ok := 0
	var rows3: Array = []
	var rows2: Array = []
	# ruling 4 (2026-11-27): a hat shot's picture is taken at the hit, before the gag flies, so the checks that count
	# the flight AT the picture hold for the other shots (a body shot a seed), and a hat shot's flight is counted later
	var body_shots := 0
	var flown_later := 0
	var own_body := 0
	var card_only := 0
	var shots: Array = []
	for hc: Array in HAT_CASES:
		shots.append([hc[0], true, hc[1], hc[2], hc[3]])
	for s: int in SEEDS:
		shots.append([s, false, 12.0, 0.0, false])
	var hat_n := HAT_CASES.size()
	var placed := 0
	var keys := {}
	var hat_filled := 0
	var hat_in_clear := 0
	var vic_wide := 0
	var rows4: Array = []
	var sight_ok := 0
	var rows5: Array = []
	var cam_free := 0
	var no_loose := 0
	var walled := 0
	for shot: Array in shots:
		var s := int(shot[0])
		var head_hit := bool(shot[1])
		var place := {}
		await boot(s)
		await sim_seconds(30.0)
		var me := player()
		var waited := 0
		while me.health_component.is_dead and waited < 40:
			await sim_seconds(0.5)
			waited += 1
		var foes := team_units(BaseCharacter.Team.RED).filter(func(c: BaseCharacter) -> bool: return not c.health_component.is_dead)
		if not foes.is_empty():
			var victim: BaseCharacter = foes[0]
			if head_hit:
				place = plant_hat(me, victim, float(shot[2]), float(shot[3]), bool(shot[4]))
				victim.global_position = place["pos"]
				victim.velocity = Vector3.ZERO
			else:
				victim.global_position = me.global_position + Vector3(12.0, 0.0, 0.0)
			victim.health_component.take_damage(10000.0, head_hit, me, victim.global_position + Vector3.UP * (1.6 if head_hit else 1.0))
		await sim_seconds(4.0)
		var rec := (main_node.get_node("ReplayRecorder") as ReplayRecorder).recording
		var potm := PlayOfMatch.choose(rec, [int(me.get_meta(UnitState.META_ID, -1))])
		paused = true
		var loose_before := loose_hats(null)
		var replay := main_node.get_node_or_null("MatchReplay") as MatchReplay
		var played := PlayOfMatch.play(replay, potm)
		var moment: Node = replay.get_node_or_null("ShareCardMoment") if played and has_moment else null
		var guard := 0
		while played and replay.active and guard < 900 and not (moment.call("ready") if moment else replay.replay.time >= float(potm.get("key_time", 0.0))):
			await frames(1)
			guard += 1
		var target: Dictionary = moment.call("target") if moment else {}
		var st: Dictionary = cs.call("stage", root, target) if staged and played else {}
		var cam: Camera3D = st["cam"] if st.has("cam") else root.get_camera_3d()
		var box: AABB = target.get("box", AABB())
		var exclude: Array[RID] = []
		exclude.assign(target.get("exclude", []))
		if box.size == Vector3.ZERO and played: # the base: the victim's puppet where the screen's camera is
			var vp: BaseCharacter = replay.replay.puppet(int(potm.get("victim", -1)))
			if vp:
				box = AABB(vp.global_position - Vector3(0.4, 0.0, 0.4), Vector3(0.8, 1.8, 0.8))
				exclude.append(vp.get_rid())
		var flight := int(moment.get("flight_id")) if moment else -1
		var hat_shot := bool(potm.get("head", false)) or str(potm.get("deed", "")) == "kill_head"
		body_shots += 0 if hat_shot else 1
		flown += 1 if flight >= 0 and not hat_shot else 0
		var vic: BaseCharacter = replay.replay.puppet(int(potm.get("victim", -1))) if played else null
		var launch: Vector3 = target.get("launch", vic.global_position + Vector3.UP * 1.0 if vic else Vector3.INF)
		var lift := box.position.y - launch.y if launch.is_finite() and box.size != Vector3.ZERO else -INF
		out_of_puff += 1 if flight >= 0 and lift >= PUFF_CLEAR_M and not hat_shot else 0
		var tex := Vector2(cam.get_viewport().get_visible_rect().size) if cam else Vector2(1280, 720)
		var r := rect_on(cam, box, (target.get("points", []) as Array).duplicate()) if cam and box.size != Vector3.ZERO else Rect2()
		var shares: Array = []
		var inside := r.size.y > 0.0
		for layout in ["wide", "phone"]:
			var area := area_of(layout, tex)
			shares.append(r.size.y / frame_of(layout, tex))
			inside = inside and area.encloses(r)
		var space := root.find_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(cam.global_position, box.get_center(), 1, exclude) if cam else null
		var clear := q != null and r.size.y > 0.0 and space.intersect_ray(q).is_empty()
		var ok: bool = inside and float(shares.min()) >= 0.10 and clear
		good += 1 if ok else 0
		var all := world_markers()
		var seen := all.filter(func(n: VisualInstance3D) -> bool: return n.is_visible_in_tree() and (n.layers & cam.cull_mask) != 0) if cam else all
		marked += all.size()
		clean += 1 if seen.is_empty() and not all.is_empty() else 0
		var ready_by := str(target.get("ready_by", "peak (no ready_by)"))
		# main's ruling of 2026-11-27 11:45 (desktop only, 12:14): every card's victim, hat shot or body shot, on the WIDE card
		# a flying stand-in is measured by its drawn vertices: its turned box is half again its drawn size (the base's
		# double kill passed 0.37 by the box while the body drawn was 0.27 of the clear area)
		var jr := r
		var jb: Variant = target.get("body")
		if cam and jb is MeshInstance3D and (jb as MeshInstance3D).visible and (jb as MeshInstance3D).mesh:
			var wp: Array = []
			for vq: Vector3 in (jb as MeshInstance3D).mesh.get_faces():
				wp.append((jb as MeshInstance3D).global_transform * vq)
			jr = rect_on(cam, AABB(), wp)
		var cw := clear_fit("wide", tex, jr, jr) if jr.size.y > 0.0 else {}
		vic_wide += 1 if not cw.is_empty() and float(cw["under"]) < 0.5 and float(cw["fill"]) >= VICTIM_CLEAR_MIN else 0
		rows4.append("seed %d %s: %s; flight %d at the picture, taken by %s; lens: %s" % [s, "hat" if hat_shot else "body",
			("victim %.3f of the wide clear area's height, %.0f px2 under the strip, the portrait or the band (or off the frame), gaps %.3f over / %.3f below" % [
			cw["fill"], float(cw["under"]) * 0.5, cw["gap_top"], cw["gap_bottom"]]) if not cw.is_empty() else "no victim rect", flight, ready_by,
			str((st.get("aim", {}) as Dictionary).get("closer", "the poster aim"))])
		var sm: Dictionary = CardSight.measure(cam, target.get("box", AABB()), target.get("exclude", [])) if cam else {"seen": 0.0, "near": 1.0, "dist": 0.0}
		sight_ok += 1 if float(sm["seen"]) >= SIGHT_SEEN_MIN and float(sm["near"]) <= SIGHT_NEAR_MAX and float(sm["tallest"]) <= 1.0 else 0
		rows5.append("seed %d %s%s: seen %.2f, near wall %.2f, largest other unit by area %.2f, %.1f m; lens: %s" % [s, "hat" if hat_shot else "body",
			(" (planted at heading %.0f deg, %s)" % [float(place.get("heading", -1.0)), "frame free" if place.get("framed_free", false) else "NO free heading"]) if head_hit else "",
			sm["seen"], sm["near"], sm["tallest"], sm["dist"],
			str((st.get("aim", {}) as Dictionary).get("closer", "the poster aim"))])
		var aim: Dictionary = st.get("aim", {})
		# main's LOOK 2026-11-26, fixes 1-3, read off what is drawn at the picture (after stage)
		var gags := get_first_node_in_group(KillGags.GROUP)
		var body := flight_body(gags, flight)
		var look := KillGags.look_of(vic) if vic else {}
		var glow_card := rim_glow(body.get_surface_override_material(0) if body else null)
		var glow_live := rim_glow(look.get("material") as Material)
		var solid := body != null and body.visible and body.transparency == 0.0 and not writes_alpha(body.get_surface_override_material(0))
		var puppet_drawn := vic != null and vic.visual != null and vic.visual.is_visible_in_tree()
		# 2026-11-27 11:45: a body card's still is the hit too: no stand-in body (the pale ghost of fix 1) can be in it,
		# the unit's own puppet is drawn in its own material
		live_look += 1 if not hat_shot and flight < 0 and puppet_drawn and (body == null or not body.visible) else 0
		own_body += 1 if flight < 0 and puppet_drawn else 0
		var subj: Array = target.get("subject", [])
		var hr := rect_on(cam, AABB(), subj.duplicate()) if cam and not subj.is_empty() else Rect2()
		var hat_in := hr.size.y > 0.0 and area_of("wide", tex).encloses(hr) and area_of("phone", tex).encloses(hr)
		hats_in += 1 if hat_shot and hat_in else 0
		hat_shots += 1 if hat_shot else 0
		var covers: Array = [puff_cover(cam, gags, "wide", tex), puff_cover(cam, gags, "phone", tex)] if cam and gags else [1.0, 1.0]
		thin += 1 if not hat_shot and flight < 0 and float(covers.max()) <= PUFF_COVER_MAX else 0 # the still is before the puff
		var e_row := ""
		var card_hat: VisualInstance3D = (moment.call("card_hat") if moment.has_method("card_hat") else moment.get("hat")) if moment else null
		var screen_cam := root.get_camera_3d()
		var hat_layers: int = card_hat.layers if card_hat else 0
		var seen_by: Array = [screen_cam != null and (hat_layers & screen_cam.cull_mask) != 0, cam != null and (hat_layers & cam.cull_mask) != 0]
		var hat_card_only := card_hat != null and cam != null and screen_cam != null and cam != screen_cam \
			and (card_hat.layers & screen_cam.cull_mask) == 0 and (card_hat.layers & cam.cull_mask) != 0
		if hat_shot: # main's hat-shot LOOK (2026-11-27), a-d
			var hc := hat_card(cam, tex, box, subj, gags, moment)
			var loose_now := loose_hats(moment)
			var free := eye_free(cam, box, subj, exclude)
			placed += 1 if place.get("ok", false) else 0
			walled += 1 if bool(shot[4]) and float(place.get("wall_m", INF)) <= 1.0 else 0
			hat_filled += 1 if hc["filled"] else 0
			hat_in_clear += 1 if hc["clear_area"] else 0
			cam_free += 1 if free["ok"] else 0
			no_loose += 1 if loose_before > 0 and loose_now == 0 else 0
			keys["%.0f m, %.0f deg, eye %s, %s" % [float(place.get("dist", -1.0)), float(place.get("heading", -1.0)),
				str(cam.global_position.snapped(Vector3.ONE * 0.1)) if cam else "-", str(hc["rects"])]] = true
			hc["row"] = "case %s; %s; %s; loose hats %d before the clip, %d at the picture" % [str(place.get("row", "not placed")), hc["row"], free["row"], loose_before, loose_now]
			hat_air += 1 if hc["air"] else 0
			hat_framed += 1 if hc["framed"] else 0
			hat_clear += 1 if hc["clear"] else 0
			star_ok += 1 if hc["star"] else 0
			e_row = "; sized by %s, branch side %s up %s of %d, clear %s, killer over %s" % [str(aim.get("sized_by", "?")), str(aim.get("side", "?")),
				str(aim.get("up", "?")), int(aim.get("candidates", 0)), str(aim.get("clear", "?")), str(aim.get("killer_over", "?"))]
			rows3.append("seed %d: %s%s" % [s, hc["row"], e_row])
		rows2.append("seed %d %s: body drawn %s solid %s, rim glow %.2f (live %.2f); hat shot %s, hat at (%.2f,%.2f) %.3f high inside %s; puff over the centre third wide %.2f phone %.2f (%d blobs drawn, biggest %s); eye %.1f m from the victim" % [s, "hat" if hat_shot else "body",
			body != null and body.visible, solid, glow_card, glow_live, hat_shot, hr.position.x, hr.position.y, hr.size.y, hat_in,
			covers[0], covers[1], fx_drawn(gags), biggest_blob(), cam.global_position.distance_to(box.get_center()) if cam else -1.0])
		rows.append("seed %d %s: gag %s flight %d, victim at (%.2f,%.2f) %.2f high (wide %.2f, phone %.2f), inside %s, clear %s, killer in %s, branch %s, cover %s; body bottom %.2f m over the launch, taken by %s; markers %d, drawn %d" % [s, "hat" if hat_shot else "body",
			potm.get("gag", ""), flight, r.position.x, r.position.y, r.size.y, shares[0], shares[1], inside, clear, aim.get("killer_in", "?"),
			("fallback" if aim.get("fallback", false) else "candidate %d" % int(aim.get("candidates", 0))) if not aim.is_empty() else "screen camera", str(aim.get("cover", "?")), lift, ready_by, all.size(), seen.size()])
		if not st.is_empty():
			cs.call("unstage", st)
		if moment: # the clip goes on after the still: its gag flies, and a hat shot's own hat pops at the puff
			var more := 0
			while replay.active and more < 240 and int(moment.get("flight_id")) < 0:
				await frames(1)
				more += 1
			var later := int(moment.get("flight_id"))
			var popped: Variant = moment.get("hat_popped_at")
			var pop_s := float(popped) - float(potm.get("key_time", 0.0)) if popped != null else -INF
			flown_later += 1 if later >= 0 else 0
			var live_timing := pop_s >= DeathClips.PUFF_S - 0.05
			card_only += 1 if hat_shot and hat_card_only and live_timing else 0
			if hat_shot:
				rows3[rows3.size() - 1] += "; the card's hat on layers %d (screen camera sees it %s, card camera %s); after the still: flight %d, the clip's own hat popped %.2f s after the hit (the puff is at %.2f s)" % [
				hat_layers, str(seen_by[0]), str(seen_by[1]), later, pop_s, DeathClips.PUFF_S]
			rows[rows.size() - 1] += "; after the still: flight %d" % later
		if played:
			replay.finish(true)
		await unboot()
	for row: String in rows:
		print("  CLIP_FRAME ", row)
	check("the picture shows the moment: the card's camera has the victim inside both layouts' pictures, 10 %% of the frame high or more, nothing between (%d of %d shots), and the gag flies in the clip after the still, body shots and hat shots alike (2026-11-27 11:45: every still is the hit; %d of %d; %d flew at the picture)" % [
		good, shots.size(), flown_later, shots.size(), flown],
		good == shots.size() and body_shots == 3 and hat_shots == hat_n and flown == 0 and flown_later == shots.size(), " | ".join(rows))
	check("the victim is seen: at every shot's picture (the hit) the victim's own puppet is drawn, no flight yet, body shots and hat shots alike (%d of %d)" % [
		own_body, shots.size()], body_shots == 3 and hat_shots == hat_n and own_body == shots.size(), " | ".join(rows))
	check("no world marker is drawn in the card's picture (%d of %d clean; %d markers in the %d matches)" % [clean, shots.size(), marked, shots.size()], clean == shots.size() and marked > 0, " | ".join(rows))
	for row: String in rows2:
		print("  CLIP_LOOK ", row)
	check("LOOK fix 1, the victim is no pale ghost: a body shot's still (the hit) draws the unit's own puppet, no stand-in body (%d of 3 body shots)" % [
		live_look], body_shots == 3 and live_look == body_shots, " | ".join(rows2))
	check("LOOK fix 2, a hat shot shows the hat: the popped hat's screen box is inside both layouts' pictures (%d of %d hat shots)" % [
		hats_in, hat_shots], hat_shots == hat_n and hats_in == hat_shots, " | ".join(rows2))
	check("LOOK fix 3, the KO puff does not cover the middle: the drawn dust covers %d %% or less of the picture's centre third on both layouts, the still being the hit, before the puff (%d of 3 body shots)" % [
		int(PUFF_COVER_MAX * 100.0), thin], body_shots == 3 and thin == body_shots, " | ".join(rows2))
	for row: String in rows3:
		print("  CLIP_HAT ", row)
	check("hat LOOK a, the picture is the moment the hat is in the air over the head: its bottom over the victim's top, within %.1f m of its middle across, still flying (%d of %d hat shots)" % [
		HAT_OVER_M, hat_air, hat_shots], hat_shots == hat_n and hat_air == hat_shots, " | ".join(rows3))
	check("hat LOOK b, the camera frames victim and hat: hat %.2f and victim %.2f of the frame high or more, both inside both layouts' pictures and in their middle %d %% across (%d of %d)" % [
		HAT_MIN, VICTIM_MIN, int(MIDDLE * 100.0), hat_framed, hat_shots], hat_shots == hat_n and hat_framed == hat_shots, " | ".join(rows3))
	check("hat LOOK f (2026-11-27 11:12), a tight poster: the victim+hat box is %.2f of the picture area's height or more on both layouts (%d of %d)" % [
		FILL_MIN, hat_filled, hat_shots], hat_shots == hat_n and hat_filled == hat_shots, " | ".join(rows3))
	check("hat LOOK i (2026-11-27 11:29), clear of the card's furniture: 0 px of the hat's or the victim's box under the top strip, the portrait or the text band; the victim+hat box %d %% of the clear area's height or more from its top and its bottom, its middle within %d %% of the clear area's, %.2f of its height or more, on both layouts (%d of %d)" % [
		int(CLEAR_GAP * 100.0), int(CLEAR_OFF * 100.0), FILL_MIN, hat_in_clear, hat_shots], hat_shots == hat_n and hat_in_clear == hat_shots, " | ".join(rows3))
	check("card LOOK j (2026-11-27 11:45, the wide card only), every card's victim is big and clear: its box lies fully inside the wide card's clear area (0 px under the top strip, the portrait or the text band) and is %.2f of that area's height or more, hat shots and body shots (%d of %d)" % [
		VICTIM_CLEAR_MIN, vic_wide, shots.size()], vic_wide == shots.size(), " | ".join(rows4))
	check("card LOOK k (lane clip 2026-11-27, tiles11's bot card), the victim is in free sight: %.2f of it or more reached by a free ray from the eye (walls and units), %.2f of the wide clear area or less under a wall nearer than half the way to it, no other unit drawn taller (%d of %d)" % [
		SIGHT_SEEN_MIN, SIGHT_NEAR_MAX, sight_ok, shots.size()], shots.size() > 0 and sight_ok == shots.size(), " | ".join(rows5))
	check("hat LOOK g, the tight camera stands free: nothing solid within %.1f m of the eye, a free line both ways to victim and hat (%d of %d; the wall case has its wall within 1 m: %d)" % [
		EYE_FREE_M, cam_free, hat_shots, walled], hat_shots == hat_n and cam_free == hat_shots and walled == 1, " | ".join(rows3))
	check("hat LOOK h, no loose hat but the card's own: the match's dropped hats (1 or more before the clip) are gone at the picture (%d of %d)" % [
		no_loose, hat_shots], hat_shots == hat_n and no_loose == hat_shots, " | ".join(rows3))
	check("the %d hat cases are really different: each placed at its own distance and heading (%d placed), no two rows equal (%d different)" % [
		hat_n, placed, keys.size()], placed == hat_n and keys.size() == hat_n, " | ".join(keys.keys()))
	check("hat LOOK c, nothing covers them: dust and star over %d %% or less of the hat's box and %d %% or less of the victim's (%d of %d)" % [
		int(HAT_COVER_MAX * 100.0), int(VICTIM_COVER_MAX * 100.0), hat_clear, hat_shots], hat_shots == hat_n and hat_clear == hat_shots, " | ".join(rows3))
	check("hat LOOK d, the gag's end star is on the victim's box or not drawn (%d of %d)" % [star_ok, hat_shots],
		hat_shots == hat_n and star_ok == hat_shots, " | ".join(rows3))
	check("hat LOOK e (ruling 2), the still's hat is the card's alone and the clip keeps the live timing: the screen's camera does not draw the card's hat, the card's does, and the clip's own hat pops at the puff, %.2f s after the hit (%d of %d)" % [
		DeathClips.PUFF_S, card_only, hat_shots], hat_shots == hat_n and card_only == hat_shots, " | ".join(rows3))

## Fix 1: how strongly a toon material's fresnel rim lights the body (rim_amount x the rim colour's brightest channel);
## the flying stand-in wore a rim of its team's coat x 2.2 at amount 1.0, which washed a red body out to pale pink
const LIVE_GLOW_TOL := 0.10
## Fix 3: main's cap: the dust may cover this share of the picture's centre third (alpha-weighted)
const PUFF_COVER_MAX := 0.15
## main's hat-shot LOOK (2026-11-27): the numbers are main's
const HAT_MIN := 0.06
const VICTIM_MIN := 0.25
const MIDDLE := 0.70
const HAT_COVER_MAX := 0.10
const VICTIM_COVER_MAX := 0.25
## "over the head": the hat's middle within this of the victim box's middle across (m); "flying": this over its ground
const HAT_OVER_M := 1.0
const HAT_FLYING_M := 0.3

## main's ruling of 2026-11-27 11:12: the victim+hat box fills this share of each layout's picture area (its height)
const FILL_MIN := 0.60
## main's ruling of 2026-11-27 11:29: the card's top strip is this high (card pixels, ShareCard._draw); the victim+hat box
## keeps CLEAR_GAP of the clear area's height free over the hat and under the feet, its middle within CLEAR_OFF of the
## clear area's middle (shares of the clear area's height)
const STRIP_PX := 64.0
## main's ruling of 2026-11-27 11:45: every card's victim box is this share of the wide card's clear area's height or more
const VICTIM_CLEAR_MIN := 0.30
const SIGHT_SEEN_MIN := 0.85 # card LOOK k (2026-11-27), as tools/snapshot_share_card.gd
const SIGHT_NEAR_MAX := 0.25
const CardSight := preload("res://tests/lib/card_sight.gd")
const CLEAR_GAP := 0.03
const CLEAR_OFF := 0.10
## the card's camera keeps this far from anything solid (its near plane never cuts a wall or a body)
const EYE_FREE_M := 0.3
## Really different hat shots (ruling 4): [seed, the shooter's distance (m), heading (deg about UP, 0 = +X), a wall within 1 m]
const HAT_CASES := [[11, 5.0, 0.0, false], [23, 15.0, 120.0, false], [37, 30.0, 240.0, false], [53, 12.0, 60.0, true]]
const WALL_AT_M := 0.9

func _hit(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	q.collide_with_areas = false
	return root.find_world_3d().direct_space_state.intersect_ray(q)

## The nearest static thing around a unit standing at `feet` (16 chest-high rays, 3 m): its distance (INF: none)
func wall_near(feet: Vector3) -> float:
	var best := INF
	for i in 16:
		var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(i) / 16.0)
		var h := _hit(feet + Vector3.UP * 1.0, feet + Vector3.UP * 1.0 + d * 3.0)
		if not h.is_empty():
			best = minf(best, (h["position"] as Vector3).distance_to(feet + Vector3.UP * 1.0))
	return best

## The ground under `p` (a ray from 3 m over the shooter's feet), INF with none or with a slope no unit stands on
func ground_at(p: Vector3, eye_y: float) -> Vector3:
	var h := _hit(Vector3(p.x, eye_y + 3.0, p.z), Vector3(p.x, eye_y - 30.0, p.z))
	return h["position"] if not h.is_empty() and (h["normal"] as Vector3).y > 0.7 else Vector3.INF

## Where a hat case's victim stands: `dist` m from the shooter at `heading` deg, on the ground there, in the shooter's
## sight, not inside a wall. The heading turns in 15 deg steps until such a place exists (the distance stays). With
## `wall`: WALL_AT_M in front of the first upright wall a chest-high ray from the shooter meets 6 m off or more.
## {ok, pos, dist, heading, wall_m, row}; not ok: the unit stays 12 m off along +X and the case fails its checks.
func place_victim(me: BaseCharacter, dist: float, heading: float, wall: bool) -> Dictionary:
	var from := me.global_position
	for i in 24:
		var deg := heading + 15.0 * float(i)
		var d := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(deg))
		var p := from + d * dist
		if wall:
			var h := _hit(from + Vector3.UP * 1.0, from + Vector3.UP * 1.0 + d * 45.0)
			if h.is_empty() or absf((h["normal"] as Vector3).y) > 0.3 or (h["position"] as Vector3).distance_to(from + Vector3.UP * 1.0) < 6.0 + WALL_AT_M:
				continue
			var n := Vector3((h["normal"] as Vector3).x, 0.0, (h["normal"] as Vector3).z).normalized()
			p = (h["position"] as Vector3) + n * WALL_AT_M
		var g := ground_at(p, from.y)
		if not g.is_finite() or absf(g.y - from.y) > 3.0:
			continue
		var floor_hit := _hit(Vector3(g.x, g.y + 0.5, g.z), Vector3(g.x, g.y - 0.5, g.z))
		var floor_name := str((floor_hit["collider"] as Node).name) if not floor_hit.is_empty() else "?"
		var near := wall_near(g)
		if near < 0.5 or (wall and near > 1.0) or not _hit(from + Vector3.UP * 1.4, g + Vector3.UP * 1.6).is_empty():
			continue
		var real := Vector2(g.x - from.x, g.z - from.z).length()
		return {"ok": true, "pos": g, "dist": real, "heading": fposmod(deg, 360.0), "wall_m": near,
			"row": "shooter %.1f m off at heading %.0f deg (asked %.0f m, %.0f deg), %s, standing on %s %.1f m %s the shooter's feet" % [real, fposmod(deg, 360.0), dist, heading,
				"a wall %.2f m from the victim" % near if near < INF else "no wall within 3 m", floor_name, absf(g.y - from.y), "over" if g.y >= from.y else "under"]}
	return {"ok": false, "pos": from + Vector3(12.0, 0.0, 0.0), "dist": 12.0, "heading": 0.0, "wall_m": INF,
		"row": "NO free place %.0f m off (asked heading %.0f deg, wall %s): the unit stands 12 m off along +X" % [dist, heading, wall]}

## main's ruling F3b (2026-11-29): a hat case's plant tries 8 headings, 45 deg apart from the case's own, and keeps the
## first where no other unit stands in the card's frame: a probe eye where the poster's tight camera stands (POSTER_EYE_M
## from the victim toward the shooter, POSTER_EYE_UP m up, looking at the victim's middle, the scene camera's fov), and
## no other live unit's box (0.6 x 1.8 x 0.6 m, as CardSight) drawn in the wide card's clear area. No heading
## qualifies: not ok (the case FAILS). place_victim()'s dict plus {framed_free, tried}.
const POSTER_EYE_M := 3.0
const POSTER_EYE_UP := 1.5
func plant_hat(me: BaseCharacter, victim: BaseCharacter, dist: float, heading: float, wall: bool) -> Dictionary:
	var probe := Camera3D.new()
	var live := root.get_camera_3d()
	probe.fov = live.fov if live else 75.0
	root.add_child(probe)
	var tried: Array = []
	var out := {}
	for i in 8:
		var h := fposmod(heading + 45.0 * float(i), 360.0)
		var p := place_victim(me, dist, h, wall)
		if not p["ok"]:
			tried.append("%.0f: no place" % h)
			continue
		var feet: Vector3 = p["pos"]
		var to_me := Vector3(me.global_position.x - feet.x, 0.0, me.global_position.z - feet.z).normalized()
		probe.global_position = feet + to_me * POSTER_EYE_M + Vector3.UP * POSTER_EYE_UP
		probe.look_at(feet + Vector3.UP * 0.9, Vector3.UP)
		var clear := ShareCard.clear_area("wide")
		var by := ""
		for u: BaseCharacter in team_units(BaseCharacter.Team.RED) + team_units(BaseCharacter.Team.BLUE):
			if u == victim or u.health_component.is_dead or Vector2(u.global_position.x - feet.x, u.global_position.z - feet.z).length() < 0.8:
				continue
			if probe.is_position_behind(u.global_position + Vector3.UP * 0.9):
				continue
			var ur := ShareCard.points_rect(probe, ShareCard.corners(AABB(u.global_position - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 1.8, 0.6))))
			if ur.size.y > 0.0 and ur.intersects(clear):
				by = "%s %.1f m from the victim" % [u.name, Vector2(u.global_position.x - feet.x, u.global_position.z - feet.z).length()]
				break
		tried.append("%.0f -> %.0f: %s" % [h, p["heading"], ("unit in frame (%s)" % by) if by != "" else "frame free"])
		if by == "":
			out = p
			break
	probe.queue_free()
	if out.is_empty():
		out = place_victim(me, dist, heading, wall)
		out["ok"] = false
		out["framed_free"] = false
	else:
		out["framed_free"] = true
	out["tried"] = "; ".join(tried)
	out["row"] = "chosen heading %.0f deg (%s) [%s], %s" % [out["heading"], "no other unit in the card's frame" if out["framed_free"] else "NO heading with the frame free",
		out["tried"], out["row"]]
	return out

## Loose hats in the world:## Loose hats in the world: SentPacking's fallen and carried hats, and the clip's own popped hat (not the card's poster hat)
func loose_hats(moment: Node) -> int:
	var packing := get_first_node_in_group(SentPacking.GROUP) as SentPacking
	var n: int = (packing.hats.size() + packing.carried.size()) if packing else 0
	var own: Variant = moment.get("hat") if moment else null
	return n + (1 if own != null and is_instance_valid(own) and (own as Node3D).is_visible_in_tree() else 0)

## The card's camera stands free: nothing solid (the world, a unit's body) within EYE_FREE_M of the eye, and a free line
## from the eye to the victim's middle and to the hat AND back (a ray that starts inside a wall does not hit it)
func eye_free(cam: Camera3D, box: AABB, subj: Array, exclude: Array[RID]) -> Dictionary:
	if cam == null or box.size == Vector3.ZERO or subj.is_empty():
		return {"ok": false, "row": "no camera"}
	var space := root.find_world_3d().direct_space_state
	var ball := SphereShape3D.new()
	ball.radius = EYE_FREE_M
	var sq := PhysicsShapeQueryParameters3D.new()
	sq.shape = ball
	sq.transform = Transform3D(Basis.IDENTITY, cam.global_position)
	sq.collision_mask = 1 | 2 | 4
	sq.collide_with_areas = false
	var touching := space.intersect_shape(sq, 4).size()
	var hat_mid := Vector3.ZERO
	for q: Vector3 in subj:
		hat_mid += q / float(subj.size())
	var cut := 0
	var by := ""
	for to: Vector3 in [box.get_center(), hat_mid]:
		for pair: Array in [[cam.global_position, to], [to, cam.global_position]]:
			var rq := PhysicsRayQueryParameters3D.create(pair[0], pair[1], 1, exclude)
			rq.collide_with_areas = false
			var h := space.intersect_ray(rq)
			cut += 0 if h.is_empty() else 1
			if not h.is_empty() and by == "":
				by = " (by %s, %.1f m from the eye)" % [str((h["collider"] as Node).get_path()).right(60), (h["position"] as Vector3).distance_to(cam.global_position)]
	return {"ok": touching == 0 and cut == 0, "row": "eye %s: %d solid within %.1f m, %d of 4 lines cut%s" % [
		str(cam.global_position.snapped(Vector3.ONE * 0.1)), touching, EYE_FREE_M, cut, by]}

## main's hat-shot LOOK a-d, read at the picture: {air, framed, clear, star, filled, rects, row}
func hat_card(cam: Camera3D, tex: Vector2, box: AABB, subj: Array, gags: Node, moment: Node) -> Dictionary:
	var out := {"air": false, "framed": false, "clear": false, "star": false, "filled": false, "clear_area": false, "rects": "-", "row": "no camera, victim or hat"}
	if cam == null or box.size == Vector3.ZERO or subj.is_empty():
		return out
	var hb := AABB(subj[0], Vector3.ZERO)
	for q: Vector3 in subj:
		hb = hb.expand(q)
	var hat: Node3D = (moment.call("card_hat") if moment.has_method("card_hat") else moment.get("hat")) if moment else null
	var above := hat.global_position.y - float(moment.get("_hat_ground")) if hat else -1.0
	var across := Vector2(hb.get_center().x - box.get_center().x, hb.get_center().z - box.get_center().z).length()
	out["air"] = hb.position.y > box.end.y and across <= HAT_OVER_M and above > HAT_FLYING_M
	var vr := rect_on(cam, box)
	var hr := rect_on(cam, AABB(), subj.duplicate())
	var framed := vr.size.y > 0.0 and hr.size.y > 0.0
	var shares: Array = []
	var ur := vr.merge(hr)
	var fills: Array = []
	for layout in ["wide", "phone"]:
		var a := area_of(layout, tex)
		# 2026-11-27 11:12: the middle 70 % holds ACROSS only (0.60 of the phone picture's height is 0.51 of the grab's,
		# and the wide picture's middle 70 % is 0.45 of it high: the old up-and-down middle cannot hold with the new fill)
		var mid := Rect2(a.position.x + a.size.x * (1.0 - MIDDLE) * 0.5, a.position.y, a.size.x * MIDDLE, a.size.y)
		var f := frame_of(layout, tex)
		shares.append([vr.size.y / f, hr.size.y / f])
		fills.append(ur.size.y / a.size.y)
		framed = framed and mid.encloses(vr) and mid.encloses(hr) and vr.size.y / f >= VICTIM_MIN and hr.size.y / f >= HAT_MIN
	out["framed"] = framed
	out["filled"] = framed and float(fills.min()) >= FILL_MIN
	var fits: Array[String] = []
	var in_clear := framed
	for layout in ["wide", "phone"]:
		var cf := clear_fit(layout, tex, vr, hr)
		in_clear = in_clear and float(cf["under"]) < 0.5 and float(cf["gap_top"]) >= CLEAR_GAP and float(cf["gap_bottom"]) >= CLEAR_GAP \
			and float(cf["off"]) <= CLEAR_OFF and float(cf["fill"]) >= FILL_MIN
		fits.append("%s %.0f px2 under, gaps %.3f over / %.3f below, %.3f off the middle, fill %.3f" % [layout, cf["under"], cf["gap_top"], cf["gap_bottom"], cf["off"], cf["fill"]])
	out["clear_area"] = in_clear
	out["rects"] = "victim (%.3f,%.3f %.3fx%.3f) hat (%.3f,%.3f %.3fx%.3f)" % [vr.position.x, vr.position.y, vr.size.x, vr.size.y, hr.position.x, hr.position.y, hr.size.x, hr.size.y]
	var discs: Array = []
	var star_on := true
	for d: Array in (gags.call("drawn") if gags else []):
		var p: Vector3 = d[0]
		if int(d[2]) == 2 or float(d[3]) <= 0.0 or cam.is_position_behind(p):
			continue
		var c := cam.unproject_position(p)
		var rad := c.distance_to(cam.unproject_position(p + cam.global_basis.x * float(d[1])))
		discs.append([c, rad, float(d[3])])
		if int(d[2]) == 1:
			star_on = star_on and Rect2(vr.position * tex, vr.size * tex).grow(rad).has_point(c)
	var hat_cover := box_cover(Rect2(hr.position * tex, hr.size * tex), discs)
	var vic_cover := box_cover(Rect2(vr.position * tex, vr.size * tex), discs)
	out["clear"] = framed and hat_cover <= HAT_COVER_MAX and vic_cover <= VICTIM_COVER_MAX
	out["star"] = star_on
	out["row"] = "hat bottom %.2f m vs victim top %.2f m, %.2f m across, %.2f m over its ground; victim %.3f/%.3f, hat %.3f/%.3f of the frame (wide/phone), victim rect (%.2f,%.2f %.2fx%.2f), hat rect (%.2f,%.2f %.2fx%.2f); cover hat %.2f victim %.2f; star on the victim %s; victim+hat %.3f/%.3f of the picture area (wide/phone), eye %.1f m off; clear area: %s" % [
		hb.position.y, box.end.y, across, above, shares[0][0], shares[1][0], shares[0][1], shares[1][1],
		vr.position.x, vr.position.y, vr.size.x, vr.size.y, hr.position.x, hr.position.y, hr.size.x, hr.size.y, hat_cover, vic_cover, star_on,
		fills[0], fills[1], cam.global_position.distance_to(box.get_center()), "; ".join(fits)]
	return out

## The alpha-weighted share of `px` (pixels) that `discs` ([centre, radius, alpha]) cover, on a 16 x 16 grid
func box_cover(px: Rect2, discs: Array) -> float:
	if px.size.x <= 0.0 or px.size.y <= 0.0:
		return 1.0
	var sum := 0.0
	for iy in 16:
		for ix in 16:
			var q := px.position + px.size * Vector2((ix + 0.5) / 16.0, (iy + 0.5) / 16.0)
			var top := 0.0
			for d: Array in discs:
				if q.distance_to(d[0]) <= float(d[1]):
					top = maxf(top, float(d[2]))
			sum += top
	return sum / 256.0

func rim_glow(m: Material) -> float:
	var sm := m as ShaderMaterial
	if sm == null:
		return 0.0
	var c: Variant = sm.get_shader_parameter("rim_color")
	var a: Variant = sm.get_shader_parameter("rim_amount")
	var col: Color = c if c is Color else Color(1.0, 0.96, 0.86)
	return (float(a) if a != null else 0.0) * maxf(col.r, maxf(col.g, col.b))

func writes_alpha(m: Material) -> bool:
	var sm := m as ShaderMaterial
	return sm != null and sm.shader != null and "ALPHA" in sm.shader.code

func flight_body(gags: Node, flight: int) -> MeshInstance3D:
	if gags == null or flight < 0:
		return null
	for f: Dictionary in gags.get("flights"):
		if int(f["id"]) == flight and int(f["slot"]) >= 0:
			return (gags.get("_body_nodes") as Array)[int(f["slot"])] as MeshInstance3D
	return null

func fx_drawn(gags: Node) -> int:
	var holder := gags.get_node_or_null("Fx") as MultiMeshInstance3D if gags else null
	return holder.multimesh.visible_instance_count if holder else 0

## Fix 3: the share of the `layout` picture's centre third (its middle column, the whole picture's height) that the drawn dust
## blobs cover, alpha-weighted: read off KillGags.drawn() as drawn (each blob a camera-facing disc of its radius; the star
## is the gag's end and the body the victim, both left out), sampled on a 24 x 24 grid. Not the Fx MultiMesh: headless,
## the dummy renderer keeps no instance data (every blob read back at the origin, 1 m, alpha 1: the base passed at 0.00
## while tiles5 showed rings of r 68-185 px over the lower middle)
func puff_cover(cam: Camera3D, gags: Node, layout: String, tex: Vector2) -> float:
	var discs: Array = []
	for d: Array in gags.call("drawn"):
		var p: Vector3 = d[0]
		if int(d[2]) != 0 or float(d[3]) <= 0.0 or cam.is_position_behind(p):
			continue
		var c := cam.unproject_position(p)
		discs.append([c, c.distance_to(cam.unproject_position(p + cam.global_basis.x * float(d[1]))), float(d[3])])
	var area := area_of(layout, tex)
	var px := Rect2(area.position * tex, area.size * tex)
	var cell := Rect2(px.position + Vector2(px.size.x / 3.0, 0.0), Vector2(px.size.x / 3.0, px.size.y))
	var sum := 0.0
	const N := 24
	for iy in N:
		for ix in N:
			var q := cell.position + cell.size * Vector2((ix + 0.5) / N, (iy + 0.5) / N)
			var top := 0.0
			for d: Array in discs:
				if q.distance_to(d[0]) <= float(d[1]):
					top = maxf(top, float(d[2]))
			sum += top
	last_discs = discs
	return sum / float(N * N)

var last_discs: Array = []

## The biggest drawn blob of the last puff_cover: "r <px> at (x,y) a <alpha>"
func biggest_blob() -> String:
	var big: Array = []
	for d: Array in last_discs:
		if big.is_empty() or float(d[1]) > float(big[1]):
			big = d
	return "r %.0f px at (%.0f,%.0f) a %.2f" % [big[1], (big[0] as Vector2).x, (big[0] as Vector2).y, big[2]] if not big.is_empty() else "none"

# ---- a replay recorded before lane clip ----------------------------------------------------------

## Main's ruling 2 (2026-11-26): a replay recorded on the base build (tools/clip_base_replay.gd, no DEED or ROLE event)
## parses, ranks and plays. Not a fail-first check: it says what a pre-clip replay does, so a change to the replay
## path that breaks it fails here. The fixture's KILL events keep the base layout, so the new kinds are additive.
const OLD_REPLAY := "res://tests/fixtures/clip_base_replay.tfr"

func _old_replay() -> void:
	var rec := ReplayRecording.load_file(ProjectSettings.globalize_path(OLD_REPLAY))
	if not check("old replay: the pre-clip replay file %s parses" % OLD_REPLAY, rec != null and rec.times.size() > 100,
			"%d samples" % (rec.times.size() if rec else -1)):
		return
	var kills := rec.events_of(KILL)
	var new_kinds := rec.events.filter(func(e: Array) -> bool: return int(e[1]) == DEED or int(e[1]) == ROLE).size()
	var sizes := {}
	for e: Array in kills:
		sizes[e.size()] = true
	var gag_kills := kills.filter(func(e: Array) -> bool: return ReplayRecording.gag_of_kill(e) != &"")
	var roles := gag_kills.filter(func(e: Array) -> bool: return role_of(rec, e) != "").size()
	check("old replay: %d KILL events in the base layout (sizes %s), %d with a gag, none with a role (%d), no DEED or ROLE event (%d)" % [
		kills.size(), str(sizes.keys()), gag_kills.size(), roles, new_kinds],
		not kills.is_empty() and sizes.keys().all(func(n: int) -> bool: return n == ReplayRecording.KILL_GAG or n == ReplayRecording.KILL_GAG + 2) \
		and not gag_kills.is_empty() and roles == 0 and new_kinds == 0)
	var potm := PlayOfMatch.choose(rec, [])
	check("old replay: it still has a Play of the Match, with no line and no yelp, captioned: %s tier %d \"%s\"" % [potm.get("kind", "none"),
		int(potm.get("tier", -1)), potm.get("caption", "")],
		not potm.is_empty() and str(potm.get("line_id", "")) == "" and str(potm.get("yelp", "")) == "" and str(potm.get("caption", "")) != "")
	await unboot()
	main_node = ReplayWorld.build_stage(self)
	await frames(5)
	var replay := ReplayPlayer.new()
	replay.drive_flags = true
	replay.game_manager = main_node.get_node("GameManager") as GameManager
	main_node.add_child(replay)
	var fired := [0]
	var ended := [false]
	replay.event_fired.connect(func(_e: Array) -> void: fired[0] += 1)
	replay.finished.connect(func() -> void: ended[0] = true)
	var in_span := rec.events.filter(func(e: Array) -> bool: return float(e[0]) >= rec.start_time() and float(e[0]) <= rec.end_time()).size()
	replay.play(rec, rec.start_time(), rec.end_time())
	var waited := 0.0
	while not ended[0] and waited < rec.duration() + 5.0:
		await sim_seconds(0.5)
		waited += 0.5
	check("old replay: it plays to the end (%d puppets of %d units, %d of %d events in its span fired, %.1f s)" % [replay.puppets.size(),
		rec.units.size(), fired[0], in_span, waited], ended[0] and replay.puppets.size() == rec.units.size() and in_span > 0 and fired[0] >= in_span)
	await unboot()

# ---- seeded sims ---------------------------------------------------------------------------------

## The SEEDS plant's flag (ruling F3b): the nearest flag to the player whose state would not turn a kill on it into
## flag_save. {flag (flag_info entry, {} = none), row: every flag's distance and state, the nearest one, the chosen one}
func stage_flag(me: BaseCharacter) -> Dictionary:
	var mine := CapturePoint.owner_for_team(me.team)
	var info := ReplayWorld.flag_info(self)
	var points := ReplayWorld.flags(self)
	var nearest := -1
	var chosen := -1
	var states: Array = []
	for i in info.size():
		var pt: CapturePoint = points[i]
		var gone := pt.current_owner == mine and absf(pt.capture_progress) <= DeedWatch.SAVE_PROGRESS
		var dist := me.global_position.distance_to(info[i]["pos"])
		states.append("%s %.1f m %s %.1f%s" % [pt.point_id, dist, CapturePoint.OwnerTeam.keys()[pt.current_owner], pt.capture_progress,
			" NEARLY GONE (a kill there is flag_save)" if gone else ""])
		if nearest < 0 or dist < me.global_position.distance_to(info[nearest]["pos"]):
			nearest = i
		if not gone and (chosen < 0 or dist < me.global_position.distance_to(info[chosen]["pos"])):
			chosen = i
	var row := "flags [%s]; nearest %s; staged at %s" % [", ".join(states), info[nearest]["id"] if nearest >= 0 else "none",
		("%s (%s, progress %.1f)" % [info[chosen]["id"], CapturePoint.OwnerTeam.keys()[points[chosen].current_owner], points[chosen].capture_progress]) if chosen >= 0 else "NO flag that is not nearly gone"]
	return {"flag": info[chosen] if chosen >= 0 else {}, "row": row}

func _sims() -> void:
	var rows: Array = []
	var good := 0
	var no_pref := 0
	var above := 0
	var streaks := 0
	var same := 0
	var stage_ok := 0
	for s: int in SEEDS:
		await boot(s)
		await sim_seconds(30.0)
		var me := player()
		var waited := 0
		while me.health_component.is_dead and waited < 40:
			await sim_seconds(0.5)
			waited += 1
		var foes := team_units(BaseCharacter.Team.RED).filter(func(c: BaseCharacter) -> bool: return not c.health_component.is_dead)
		var victim: BaseCharacter = foes[0] if not foes.is_empty() else null
		var death := Vector3.INF # read from the unit itself at the kill: the guard against a stale recorded position
		# main's ruling F3b (2026-11-29): the stage is the nearest flag that is NOT nearly gone, so the kill stays a hat
		# shot (a kill on a flag of the player's team at |progress| <= DeedWatch.SAVE_PROGRESS is rightly flag_save,
		# which outranks kill_head). No such flag in the match: the case FAILS, never skips.
		var pick := stage_flag(me)
		var flag: Dictionary = pick["flag"]
		rows.append("seed %d stage: %s" % [s, pick["row"]])
		if flag.is_empty():
			victim = null
		if victim:
			# A fixed point inside the zone of that flag (STAGE_IN_M toward the player), so the hat shot earns the stage
			# points by the rule; then one recorder sample, so the recording holds the new spot
			var to_me := Vector3(me.global_position.x - flag["pos"].x, 0.0, me.global_position.z - flag["pos"].z).normalized()
			victim.global_position = (flag["pos"] as Vector3) + to_me * STAGE_IN_M
			me.global_position = victim.global_position + to_me * SHOT_M # the hat shot stays a hat shot, not a long shot
			await frames(ReplayRecorder.TICKS_PER_SAMPLE)
			death = victim.global_position
			victim.health_component.take_damage(10000.0, true, me, death + Vector3.UP * 1.6)
		await sim_seconds(4.0)
		var rec_node := main_node.get_node_or_null("ReplayRecorder") as ReplayRecorder
		var rec: ReplayRecording = rec_node.recording if rec_node else null
		var my_id := int(me.get_meta(UnitState.META_ID, -1))
		var vid := int(victim.get_meta(UnitState.META_ID, -2)) if victim else -2
		var k: Array = []
		for e: Array in rec.events_of(KILL):
			if int(e[2]) == vid and int(e[3]) == my_id:
				k = e
		var d: Array = rec.events.filter(func(e: Array) -> bool: return int(e[1]) == DEED and int(e[2]) == my_id)
		var potm := PlayOfMatch.choose(rec, [my_id])
		var np := PlayOfMatch.choose(rec, [])
		var ranked: Array = pom("rank", [rec, []], [])
		var bot_streaks: Array = ranked.filter(func(m: Dictionary) -> bool: return int(m["hero"]) != my_id and m["kind"] == "multi_kill")
		streaks += bot_streaks.size()
		var best_bot: Array = ranked.filter(func(m: Dictionary) -> bool: return int(m["hero"]) != my_id)
		var role := role_of(rec, k)
		var ok: bool = k.size() == ReplayRecording.KILL_GAG + 2 and role != "" and not d.is_empty() \
			and int(potm.get("hero", -1)) == my_id and int(potm.get("tier", 0)) == 3 and str(potm.get("caption", "")) != "" \
			and str(potm.get("kind", "")) == "gag_kill" and str(potm.get("deed", "")) == "kill_head" \
			and str(potm.get("caption", "")) == str(pom("line_text", [potm], "<none>"))
		good += 1 if ok else 0
		no_pref += 1 if int(np.get("hero", -1)) == my_id and int(np.get("tier", 0)) == 3 else 0
		above += 1 if best_bot.is_empty() or bool(pom("better", [np, best_bot[0], []], false)) else 0
		same += 1 if PlayOfMatch.choose(rec, [my_id]) == potm else 0
		var flag_d := float(rec.nearest_flag(death)["distance"]) if victim else INF
		var true_stage := PlayOfMatch.STAGE_POINTS if flag_d <= PlayOfMatch.FLAG_ZONE_M else 0
		stage_ok += 1 if is_finite(flag_d) and int(potm.get("hero", -1)) == my_id and int(potm.get("stage", -1)) == true_stage else 0
		var bb: Dictionary = best_bot[0] if not best_bot.is_empty() else {"tier": 0, "stage": 0, "rank_score": 0.0}
		rows.append("seed %d caption: %s / %s \"%s\"" % [s, potm.get("kind", "none"), potm.get("deed", "none"), str(potm.get("caption", ""))])
		rows.append("seed %d ranks: player %d+%d=%d (%.1f) vs best bot %d+%d=%d (%.1f); victim died %.1f m from a flag, stage %d (true %d)" % [s,
			int(potm.get("tier", 0)), int(potm.get("stage", 0)),
			int(potm.get("tier", 0)) + int(potm.get("stage", 0)), float(potm.get("rank_score", 0.0)), int(bb["tier"]), int(bb.get("stage", 0)),
			int(bb["tier"]) + int(bb.get("stage", 0)), float(bb["rank_score"]), flag_d, int(potm.get("stage", -1)), true_stage])
		rows.append("seed %d: kill %s, %d deed lines, pick %s tier %d \"%s\", %d bot streaks (best bot %s %.0f)" % [s,
			str(k.slice(ReplayRecording.KILL_GAG) + [role]) if not k.is_empty() else "none", d.size(), potm.get("kind", "none"), int(potm.get("tier", -1)),
			str(potm.get("caption", "")), bot_streaks.size(), best_bot[0]["kind"] if not best_bot.is_empty() else "-",
			float(best_bot[0]["rank_score"]) if not best_bot.is_empty() else 0.0])
		await unboot()
	for r: String in rows:
		print("  CLIP_SIM ", r)
	check("3 seeded matches: the player's hat shot is recorded with its gag, the victim's role and the commander's DEED line, and it is the Play of the Match, tier 3, captioned with its hat line (kind gag_kill, deed kill_head) (%d of 3)" % good, good == 3, " | ".join(rows))
	check("the scorer's stage for the player's moment matches where the victim really died (the unit's own position at the kill, within %.1f m of a flag = %d) (%d of 3)" % [PlayOfMatch.FLAG_ZONE_M, PlayOfMatch.STAGE_POINTS, stage_ok], stage_ok == 3, " | ".join(rows))
	check("with no person preference it still wins (%d of 3), above every bot moment of the match (%d of 3; %d bot multi kills in the 3 matches)" % [no_pref, above, streaks], no_pref == 3 and above == 3)
	check("the pick is the same when chosen again (%d of 3)" % same, same == 3)
	# a seed where the player does nothing: a captioned pick all the same
	await boot(SEEDS[0])
	await sim_seconds(45.0)
	var rn := main_node.get_node_or_null("ReplayRecorder") as ReplayRecorder
	var idle := PlayOfMatch.choose(rn.recording, [int(player().get_meta(UnitState.META_ID, -1))]) if rn else {}
	check("a match where the player does nothing still has a Play of the Match with a caption: %s \"%s\"" % [idle.get("kind", "none"), idle.get("caption", "")],
		not idle.is_empty() and str(idle.get("caption", "")) != "")
	await unboot()
