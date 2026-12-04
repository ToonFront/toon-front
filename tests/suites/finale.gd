extends "res://tests/lib/test_case.gd"
# Lane finale (2026-11-28): the end of a match is its peak. One live match (bots fighting, so its last 10 s carry the
# battle's sounds), ended by the GameManager, then 12 s of the results measured frame by frame:
#   2. the quiet beat: the master mix stays under QUIET_DB for >= QUIET_S before the results screen shows
#   3. the reveal (the screen's first second) is the loudest moment from 10 s before it to 10 s after it, by PEAK_DB
#   4. the two ticket bars move to the final count over >= RACE_S
#   5. at the reveal the winners do a big move (cheer) and the losers a slapstick one (the forward pratfall); neither
#      started before the reveal
#   6. one award line a player, >= 3 kinds given, a human at most one, every bot's line tagged
#   6b. the Play of the Match hero's award line is on the share card (main's ruling 2): one line under the byline, wide and phone
#   7. the losers' excuse is the last line, shown last; music sounds only at the two edges (the sting at the reveal and
#      the outro under the excuse), never between them or in the quiet beat
# The mix meter: every playing source that can play (a source paused with the tree is silent), its samples' RMS over
# the 50 ms at its own play clock (16-bit WAV; any other stream counts at its loudest, SoundCues.loudness_db), its
# volume, its bus chain's volume and amplify effects up to the master, and the 3D distance the way the player
# attenuates. Summed by power. The finale is read untyped (by node name): on a build without it every check runs and fails.

const QUIET_DB := -40.0
const QUIET_S := 2.0
const PEAK_DB := 1.0
const RACE_S := 1.5
const LIVE_S := 75.0
const AFTER_S := 12.0
const REVEAL_WINDOW_S := 1.0
const BIG := [&"cheer"]
const SLAPSTICK := [&"death_fwd"]

var _clock := {} # source instance id -> [stream, seconds into it]

## R-F1 (2026-12-03): checks 1-7b read one live match's end, so they move with the match path. They are judged at
## the median of ARC_SEEDS' matches (a check passes when 2 of 3 pass; every bar keeps its number). Metrics: the first seed.
const ARC_SEEDS: Array[int] = [11, 21, 31]

var _seed_now := -1 # the seed of the live match being judged (ARC_SEEDS), -1 outside it
var _votes: Array = [] # one a seed: [[label, ok, detail], ...] in order

func run() -> void:
	timeout_sec = 1500.0
	for s: int in ARC_SEEDS:
		_seed_now = s
		_votes.append([])
		await _arc(s)
	_seed_now = -1
	_vote_out()
	await draw_titles()
	await duck_cap()
	await ticket_end()

func check(label: String, ok: bool, detail: String = "") -> bool:
	if _seed_now < 0:
		return super(label, ok, detail)
	(_votes[-1] as Array).append([label, ok, detail])
	print("INFO  seed %d %s %s%s" % [_seed_now, "pass" if ok else "fail", label, "   [" + detail + "]" if detail != "" else ""])
	return ok

func metric(name: String, value: float) -> void:
	if _seed_now < 0 or _seed_now == ARC_SEEDS[0]:
		super(name, value)

## One check a live-match check: passes when 2 of the 3 seeds pass it (its median); the label of a seed that voted the
## way the vote went, then each seed's verdict and numbers
func _vote_out() -> void:
	var n: int = (_votes[0] as Array).size()
	var same := _votes.all(func(v: Array) -> bool: return v.size() == n)
	if not super.check("the live-match checks: every seed of %s made the same %d checks" % [str(ARC_SEEDS), n], same and n > 0, str(_votes.map(func(v: Array) -> int: return v.size()))):
		return
	for i in n:
		var rows: Array = _votes.map(func(v: Array) -> Array: return v[i])
		var ok := rows.filter(func(r: Array) -> bool: return r[1]).size() * 2 > rows.size()
		var pick: Array = rows.filter(func(r: Array) -> bool: return r[1] == ok)[0]
		var why: Array = []
		for j in rows.size():
			why.append("seed %d %s: %s" % [ARC_SEEDS[j], "pass" if rows[j][1] else "FAIL", rows[j][0] + (" " + rows[j][2] if rows[j][2] != "" else "")])
		super.check("%s (median of %d matches)" % [pick[0], rows.size()], ok, " | ".join(why))

## One live match to its end, then 12 s of the results (checks 1-7b)
func _arc(rng_seed: int) -> void:
	await boot(rng_seed)
	var p := player()
	# The match ends the way a match ends (agent 3's default, sent to main 16:00): the arc's time cap, LIVE_S from now,
	# so the end can be seen coming, as a time cap, an overtime and the last tickets can. A bare end_match() came with
	# no warning at all, which no match end does.
	var arc := main_node.get_node_or_null("MatchArc")
	if arc:
		arc.set("time_cap_seconds", gm.match_time + LIVE_S)
	var levels: Array[float] = [] # one a frame, the last 10 s before the end
	for f in roundi((LIVE_S + 5.0) * 60.0):
		await physics_frame
		if gm.is_game_over:
			break
		levels.append(level_now())
		if levels.size() > 600:
			levels.pop_front()
	var kills := 0
	for u: BaseCharacter in gm.scores:
		kills += (gm.scores[u] as GameManager.Score).kills
	check("precondition: the live match had kills before its end (%d)" % kills, kills >= 3)
	check("precondition: the arc's time cap ended the match, not a draw (over %s, draw %s, tickets %d : %d)" % [gm.is_game_over, gm.is_draw, gm.blue_tickets, gm.red_tickets],
		gm.is_game_over and not gm.is_draw)
	var end_index := levels.size()
	if not gm.is_game_over:
		gm.end_match(gm.blue_tickets >= gm.red_tickets)
	var winner_blue := gm.winner_is_blue
	var duck_at_end := float(main_node.get_node("Finale").call("duck_db")) if main_node.has_node("Finale") else 0.0
	print("INFO  the battle's duck at the end: %.1f dB" % duck_at_end)
	var screen := main_node.get_node_or_null("GameOverScreen") as Control
	var reveal := -1
	var music: Array[bool] = []
	var pose_before := ""
	var pose_after := {}
	var race_seen := -1
	var race_moving_at_reveal := false
	var race_done := -1
	var race_final := Vector2(-1, -1)
	var shown := {} # label name -> frame first visible (with text)
	var finale: Node = null
	var replay_f := -1 # the frame the Play of the Match starts: the match's end is over, the replay is the match again
	var last_label := ""
	var music_by := {} # source path -> frames it sounded (before the replay)
	for f in roundi(AFTER_S * 60.0):
		await process_frame
		levels.append(level_now())
		finale = main_node.get_node_or_null("Finale")
		if reveal < 0 and screen and screen.visible:
			reveal = f
		var watch := main_node.get_node_or_null("MatchReplay")
		if replay_f < 0 and watch and watch.get("active"):
			replay_f = f
		var on: Array = music_sources(screen, finale) if replay_f < 0 else []
		music.append(not on.is_empty())
		for n: Node in on:
			music_by[str(n.get_path())] = int(music_by.get(str(n.get_path()), 0)) + 1
		var rows := screen.get_node_or_null("Panel/VBoxContainer") if screen else null
		if rows and replay_f < 0:
			last_label = ""
			for c: Node in rows.get_children():
				if c is Label and (c as Label).is_visible_in_tree() and (c as Label).text != "":
					last_label = str(c.name)
		if rows:
			for c: Node in rows.get_children():
				if c is Label and (c as Label).is_visible_in_tree() and (c as Label).text != "" and not shown.has(str(c.name)):
					shown[str(c.name)] = f
		var race: Node = rows.get_node_or_null("FinaleRace") if rows else null
		if race and race.has_method("values"):
			var v: Vector2 = race.call("values")
			if race_seen < 0:
				race_seen = f
				race_final = Vector2(maxi(0, gm.blue_tickets), maxi(0, gm.red_tickets))
				race_moving_at_reveal = v.distance_to(race_final) > 1.0
			if race_done < 0 and v.distance_to(race_final) < 0.5:
				race_done = f
		if reveal < 0 and f == 60:
			pose_before = poses_line()
		if reveal >= 0 and f == reveal + 24:
			pose_after = poses()
	var r_s := reveal / 60.0
	metric("finale_reveal_s", r_s)
	print("INFO  reveal at frame %d, the Play of the Match starts at frame %d (%.2f s after the reveal); sounds by source: %s" % [reveal, replay_f, (replay_f - reveal) / 60.0, str(music_by)])
	# 2. the quiet beat
	var quiet_max := -INF
	if reveal >= roundi(QUIET_S * 60.0):
		for i in range(end_index + reveal - roundi(QUIET_S * 60.0), end_index + reveal):
			quiet_max = maxf(quiet_max, levels[i])
	metric("finale_quiet_max_db", maxf(quiet_max, -200.0))
	check("2. the mix stays under %.0f dBFS for >= %.1f s before the reveal (reveal at %.2f s after the end, loudest %.1f dB)" % [QUIET_DB, QUIET_S, r_s, quiet_max],
		reveal >= roundi(QUIET_S * 60.0) and quiet_max < QUIET_DB)
	# 3. the reveal is the loudest moment
	var peak := -INF
	var other := -INF
	var replay_peak := -INF
	if reveal >= 0:
		var at := end_index + reveal
		for i in levels.size():
			if i < at - 600 or i >= at + 600:
				continue
			if replay_f >= 0 and i >= end_index + replay_f:
				replay_peak = maxf(replay_peak, levels[i]) # the replay is the match again, not its end (the brief: the last 10 s of the match)
				continue
			if i >= at and i < at + roundi(REVEAL_WINDOW_S * 60.0):
				peak = maxf(peak, levels[i])
			else:
				other = maxf(other, levels[i])
	var before_end := -INF
	for i in range(maxi(0, end_index - 600), end_index):
		before_end = maxf(before_end, levels[i])
	metric("finale_reveal_margin_db", clampf(peak - other, -99.0, 99.0))
	print("INFO  levels: reveal %.1f dB, the rest of the end %.1f dB, the Play of the Match replay (not counted) %.1f dB" % [peak, other, replay_peak])
	# main's ruling 4b: the window is the full 10 s before the reveal and up to 10 s after it, to the replay's first
	# frame; less than 3 s after the reveal is a FAIL
	var after_s := (mini(replay_f if replay_f >= 0 else 1 << 30, reveal + 600) - reveal) / 60.0 if reveal >= 0 else -1.0
	var before_s := minf(10.0, (end_index + reveal) / 60.0) if reveal >= 0 else -1.0
	print("INFO  check 3 window: %.2f s before the reveal, %.2f s after it" % [before_s, after_s])
	check("3. the reveal is the loudest moment from 10 s before it to 10 s after (to the replay), by >= %.0f dB (window %.2f s before, %.2f s after; reveal %.1f dB, the rest %.1f dB; the 10 s before the end %.1f dB; the replay, not counted, %.1f dB)" % [PEAK_DB, before_s, after_s, peak, other, before_end, replay_peak],
		reveal >= 0 and before_s >= 10.0 and after_s >= 3.0 and peak >= other + PEAK_DB)
	# 4. the ticket bars
	var race_s := (race_done - race_seen) / 60.0 if race_seen >= 0 and race_done >= 0 else -1.0
	metric("finale_race_s", race_s)
	check("4. the two ticket bars move to the final count (%s) over >= %.1f s (%.2f s, moving at the reveal %s)" % [race_final, RACE_S, race_s, race_moving_at_reveal],
		race_seen >= 0 and race_seen <= reveal + 1 and race_moving_at_reveal and race_s >= RACE_S)
	# 5. the crew poses
	var won_team := BaseCharacter.Team.BLUE if winner_blue else BaseCharacter.Team.RED
	var big := 0
	var slap := 0
	var standing := 0
	for unit: BaseCharacter in pose_after:
		standing += 1
		var clip: StringName = pose_after[unit]
		if unit.team == won_team and clip in BIG:
			big += 1
		elif unit.team != won_team and clip in SLAPSTICK:
			slap += 1
	var early := BIG.any(func(c: StringName) -> bool: return pose_before.contains(str(c))) or SLAPSTICK.any(func(c: StringName) -> bool: return pose_before.contains(str(c)))
	check("5. 0.4 s after the reveal every standing winner does the big move and every standing loser the pratfall, none before (%d big + %d pratfalls of %d standing; before: %s; after: %s)" % [big, slap, standing, pose_before, str(pose_after.values())],
		standing > 0 and big + slap == standing and big > 0 and slap > 0 and not early)
	# 6. awards
	var awards: Array = finale.get("awards") if finale else []
	var kinds := {}
	var per := {}
	var tagged := true
	for a: Dictionary in awards:
		if a["kind"] != "steady_hand":
			kinds[a["kind"]] = true
		per[a["who"]] = int(per.get(a["who"], 0)) + 1
		if a["bot"] and not str(a["line"]).contains("[BOT]"):
			tagged = false
	var one_each := per.size() == gm.scores.size() and per.values().all(func(n: int) -> bool: return n == 1)
	var own_line := ""
	for a: Dictionary in awards:
		if p and a["who"] == p.character_name:
			own_line = a["line"]
	var own_shown := false
	var rows2 := screen.get_node_or_null("Panel/VBoxContainer") if screen else null
	if rows2:
		for c: Node in rows2.get_children():
			if c is Label and (c as Label).visible and own_line != "" and (c as Label).text == own_line:
				own_shown = true
	print("INFO  awards: " + " | ".join(awards.map(func(a: Dictionary) -> String: return str(a["line"]))))
	check("6. one award line a player (%d lines, %d players), >= 3 kinds (%d), a human at most one, bots tagged (%s), the player's own line on screen (%s)" % [awards.size(), gm.scores.size(), kinds.size(), tagged, own_line],
		one_each and kinds.size() >= 3 and tagged and own_shown)
	# 6b. main's ruling 2: the Play of the Match hero's award line is on the share card, wide and phone
	var results := main_node.get_node_or_null("ArcResults")
	var potm: Dictionary = results.get("potm") if results else {}
	var hero_line := ""
	for a: Dictionary in awards:
		if not potm.is_empty() and a["who"] == str(potm.get("hero_name", "")):
			hero_line = a["line"]
	var card_lines := []
	if not potm.is_empty():
		var spec: Dictionary = ShareCard.spec(potm)
		for layout in ["wide", "phone"]:
			var card := ShareCard.make(spec, layout, null)
			root.add_child(card)
			await process_frame
			var al := card.get_node_or_null("Award") as Label
			var by := card.get_node_or_null("Byline") as Label
			var hd := card.get_node_or_null("Headline") as Label
			# one line, under the byline, above the headline, inside the card
			var ok := al != null and al.text == str(spec.get("award", "")) and al.get_line_count() == 1 and by != null and hd != null \
				and al.position.y >= by.position.y + by.size.y - 0.5 and al.position.y + al.size.y <= hd.position.y + 0.5 \
				and Rect2(Vector2.ZERO, card.size).encloses(Rect2(al.position, al.size))
			card_lines.append("%s: %s" % [layout, ("\"%s\"" % al.text) if ok else "missing or out of place"])
			card.free()
	print("INFO  card award: hero %s, award line \"%s\", %s" % [str(potm.get("hero_name", "-")), hero_line, str(card_lines)])
	check("6b. the Play of the Match hero's award line is on the share card, one line under the byline, wide and phone (%s)" % str(card_lines),
		hero_line != "" and card_lines.size() == 2 and card_lines.all(func(l: String) -> bool: return l.ends_with("\"")))
	# 7. the excuse is the last line, shown last (the rows as they stood before the replay hid them); music only at the edges
	var excuse_f: int = shown.get("FinaleExcuse", -1)
	var latest := shown.values().all(func(f: int) -> bool: return f <= excuse_f) if excuse_f >= 0 else false
	var loser_name := ArcBanner.team_name(BaseCharacter.Team.RED if winner_blue else BaseCharacter.Team.BLUE)
	var excuse_text := str(finale.get("excuse_text")) if finale else ""
	check("7a. the losers' excuse is the last line and the last shown (last label %s, shown at frame %d, rows %s): %s" % [last_label, excuse_f, str(shown), excuse_text],
		last_label == "FinaleExcuse" and latest and excuse_text.begins_with(loser_name))
	var edge1 := false
	var edge2 := false
	var between := 0
	for f in music.size():
		if not music[f]:
			continue
		if reveal >= 0 and f >= reveal and f < reveal + 80:
			edge1 = true
		elif excuse_f >= 0 and f >= excuse_f and f < excuse_f + 150:
			edge2 = true
		else:
			between += 1
	check("7b. music sounds at the reveal (%s) and under the excuse (%s), and in no other frame of the end (%d frames: %s)" % [edge1, edge2, between, str(music_by)],
		edge1 and edge2 and between == 0)
	await unboot()

# ---- main's ruling 6 -------------------------------------------------------------------------

## The World bus's amplify now, dB (0 = its normal level): the duck as the bus has it, not as the finale says
func world_amp_db() -> float:
	var bus := AudioServer.get_bus_index(&"World")
	var total := 0.0
	for k in AudioServer.get_bus_effect_count(bus):
		var fx := AudioServer.get_bus_effect(bus, k)
		if fx is AudioEffectAmplify and AudioServer.is_bus_effect_enabled(bus, k):
			total += (fx as AudioEffectAmplify).volume_db
	return total

## 8. on a draw, every visible frame of the results screen from the end to 3 s after the reveal says DRAW
func draw_titles() -> void:
	await boot(12)
	await freeze_ai()
	gm.end_match(false, true)
	var screen := main_node.get_node("GameOverScreen") as Control
	var title := screen.get_node("Panel/VBoxContainer/TitleLabel") as Label
	var reveal := -1
	var wrong := {}
	for f in roundi((QUIET_S + 6.0) * 60.0):
		await process_frame
		if not screen.is_visible_in_tree():
			continue
		if reveal < 0:
			reveal = f
		if f > reveal + 180:
			break
		if title.text != "DRAW":
			wrong[title.text] = int(wrong.get(title.text, 0)) + 1
	check("8. a draw: the results show and every visible frame from the end to 3 s after the reveal says DRAW, never VICTORY (reveal at frame %d; other titles by frames %s)" % [reveal, str(wrong)],
		reveal >= 0 and wrong.is_empty())
	await unboot()

## Red bleeds one ticket each 10/n s at n tickets, so the ticket prediction stays at about 10 s (near) while it lasts
## (the fight frozen, so no death adds to it); at `fast_below` tickets or fewer, one a second. Stops at `stop_at`
## tickets; runs `seconds`. Returns [seconds to the first duck, seconds the World bus was back at normal after it,
## deepest dB, dB at the end].
func bleed(stop_at: int, seconds: float, fast_below: int = -1) -> Array:
	var since := 0.0
	var first_down := -1.0
	var back := -1.0
	var deepest := 0.0
	for f in roundi(seconds * 60.0):
		await physics_frame
		var now := f / 60.0
		since += 1.0 / 60.0
		var step := 1.0 if gm.red_tickets <= fast_below else 10.0 / maxf(1.0, gm.red_tickets)
		if gm.red_tickets > stop_at and since >= step:
			since = 0.0
			gm.red_tickets -= 1
			gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
			gm.check_game_over()
		if gm.is_game_over:
			break
		var db := world_amp_db()
		deepest = minf(deepest, db)
		if first_down < 0.0 and db < -0.01:
			first_down = now
		if first_down >= 0.0 and back < 0.0 and db >= -0.01:
			back = now
	return [first_down, back, deepest, world_amp_db()]

func boot_bleed(rng_seed: int, start: int) -> void:
	await boot(rng_seed)
	await freeze_ai()
	var arc := main_node.get_node_or_null("MatchArc")
	if arc:
		arc.set("overtime_seconds", 0.0)
	gm.red_tickets = start
	gm.blue_tickets = maxi(gm.blue_tickets, 60)
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	await bleed(start, 11.0) # the plant leaves the rate's 10 s window

## 9. a ticket bleed that stalls (main's ruling 8): the prediction says near for longer than the cap, then the bleed
## stops at 3 tickets, with no time cap near: the battle ducks, and the World bus is back at its normal level within
## 16 s of its first duck
func duck_cap() -> void:
	await boot_bleed(13, 20)
	var r: Array = await bleed(3, 26.0)
	var held := float(r[1]) - float(r[0]) if r[0] >= 0.0 and r[1] >= 0.0 else -1.0
	check("9. a ticket bleed that stalls: the battle ducks (deepest %.1f dB) and is back at its normal level within 16 s of its first duck (down at %.2f s, back at %.2f s: %.2f s; %.1f dB at the end; over %s)" % [r[2], r[0], r[1], held, r[3], gm.is_game_over],
		float(r[2]) <= -11.0 and held >= 0.0 and held <= 16.0 and absf(float(r[3])) < 0.01 and not gm.is_game_over)
	await unboot()
	await clock_uncapped()
	await rearm()

## 9b. the time cap's clock is exact, so its duck has no cap (main's ruling 8): a time cap kept 11 s away for 16 s,
## the fight frozen, leaves the battle ducked all the way
func clock_uncapped() -> void:
	await boot(15)
	await freeze_ai()
	var arc := main_node.get_node_or_null("MatchArc")
	var back := -1.0
	var deepest := 0.0
	for f in roundi(16.0 * 60.0):
		if arc:
			arc.set("time_cap_seconds", gm.match_time + 11.0)
		await physics_frame
		var db := world_amp_db()
		deepest = minf(deepest, db)
		if deepest <= -11.0 and back < 0.0 and db > -11.0:
			back = f / 60.0
	check("9b. a time cap 11 s away for 16 s: the battle ducks (deepest %.1f dB) and stays ducked (it came back at %.2f s; %.1f dB at 16 s)" % [deepest, back, world_amp_db()],
		deepest <= -11.0 and back < 0.0 and world_amp_db() <= -11.0)
	await unboot()

## 11. the re-arm (main's ruling 8): the prediction says near past the cap (the duck goes), then the end comes after
## all (from 60 tickets; one a second from 6 tickets on): the duck re-arms and the battle is ducked at the end
func rearm() -> void:
	await boot_bleed(16, 60)
	var r: Array = await bleed(0, 45.0, 6)
	var duck_end := float(r[3])
	check("11. the cap runs out, then the end comes: the duck went back (down at %.2f s, back at %.2f s) and the battle is ducked at the end (%.1f dB; over %s, red %d)" % [r[0], r[1], duck_end, gm.is_game_over, gm.red_tickets],
		gm.is_game_over and r[1] >= 0.0 and duck_end <= -11.0)
	await unboot()

## 10. the ticket path (main's rulings 6 and 7): a live fight; the red side starts at 20 tickets and, after 11 s
## (the rate's 10 s window is past the plant), bleeds one a second on top of its deaths until it is out, with no
## overtime: the battle is ducked at the end and the reveal is the loudest moment, as in check 3
func ticket_end() -> void:
	await boot(14)
	var arc := main_node.get_node_or_null("MatchArc")
	if arc:
		arc.set("overtime_seconds", 0.0) # tickets out ends the match at once (no overtime): the plain ticket path
	gm.red_tickets = 20
	gm.blue_tickets = maxi(gm.blue_tickets, 60)
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	var levels: Array[float] = []
	for f in roundi(60.0 * 60.0):
		await physics_frame
		if gm.is_game_over:
			break
		if f >= 660 and f % 60 == 0:
			gm.red_tickets -= 1
			gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
			gm.check_game_over()
			if gm.is_game_over:
				break
		levels.append(level_now())
		if levels.size() > 600:
			levels.pop_front()
	var duck_end := world_amp_db()
	var end_index := levels.size()
	var screen := main_node.get_node("GameOverScreen") as Control
	var reveal := -1
	var replay_f := -1
	for f in roundi((QUIET_S + 1.0 + 6.0) * 60.0):
		await process_frame
		levels.append(level_now())
		if reveal < 0 and screen.visible:
			reveal = f
		var watch := main_node.get_node_or_null("MatchReplay")
		if replay_f < 0 and watch and watch.get("active"):
			replay_f = f
	var peak := -INF
	var other := -INF
	if reveal >= 0:
		var at := end_index + reveal
		var stop := end_index + (replay_f if replay_f >= 0 else reveal + 600)
		for i in range(maxi(0, at - 600), mini(levels.size(), mini(stop, at + 600))):
			if i >= at and i < at + roundi(REVEAL_WINDOW_S * 60.0):
				peak = maxf(peak, levels[i])
			else:
				other = maxf(other, levels[i])
	var before_s := minf(10.0, (end_index + reveal) / 60.0) if reveal >= 0 else -1.0
	check("10. the ticket path: the match ends on tickets (over %s, draw %s, blue won %s), the battle is ducked at the end (%.1f dB) and the reveal is the loudest by >= %.0f dB (window %.2f s before; reveal %.1f dB, the rest %.1f dB)" % [gm.is_game_over, gm.is_draw, gm.winner_is_blue, duck_end, PEAK_DB, before_s, peak, other],
		gm.is_game_over and not gm.is_draw and gm.winner_is_blue and duck_end <= -11.0 and before_s >= 10.0 and peak >= other + PEAK_DB)
	await unboot()

# ---- the meter -------------------------------------------------------------------------------

func music_sources(screen: Node, finale: Node) -> Array:
	var out: Array = []
	for root_node: Node in [screen, finale, main_node.get_node_or_null("MatchMusic")]:
		if root_node:
			sources(root_node, out)
	return out

func sources(node: Node, out: Array) -> void:
	if (node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D) and node.get("playing") \
			and node.get("stream") != null and not node.get("stream_paused") and node.can_process():
		out.append(node)
	for child in node.get_children():
		sources(child, out)

## The master mix now, dBFS (RMS of the 50 ms each source is at, summed by power)
func level_now() -> float:
	var out: Array = []
	sources(root, out)
	var ear := Vector3.ZERO
	var cam := root.get_viewport().get_camera_3d()
	if cam:
		ear = cam.global_position
	var power := 0.0
	var seen := {}
	for node: Node in out:
		var id := node.get_instance_id()
		seen[id] = true
		var stream: AudioStream = node.get("stream")
		var c: Array = _clock.get(id, [])
		if c.is_empty() or c[0] != stream:
			c = [stream, float(node.call("get_playback_position"))]
		else:
			c[1] = float(c[1]) + 1.0 / 60.0 * float(node.get("pitch_scale"))
		_clock[id] = c
		var db := window_db(stream, c[1]) + float(node.get("volume_db")) + chain_db(node.get("bus"))
		var p3 := node as AudioStreamPlayer3D
		if p3:
			var d := maxf(p3.global_position.distance_to(ear), 0.01)
			if p3.max_distance > 0.0 and d > p3.max_distance:
				continue
			match p3.attenuation_model:
				AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE:
					db += minf(0.0, 20.0 * log(p3.unit_size / d) / log(10.0))
				AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE:
					db += minf(0.0, 40.0 * log(p3.unit_size / d) / log(10.0))
				AudioStreamPlayer3D.ATTENUATION_LOGARITHMIC:
					db += minf(0.0, -20.0 * log(d / p3.unit_size))
		power += pow(10.0, db / 10.0)
	for id: int in _clock.keys():
		if not seen.has(id):
			_clock.erase(id)
	return 10.0 * log(maxf(power, 1e-20)) / log(10.0)

## RMS of the 50 ms of `stream` from `at` seconds, dB (a stream that is not 16-bit WAV: its loudest 50 ms)
func window_db(stream: AudioStream, at: float) -> float:
	var wav := stream as AudioStreamWAV
	if wav == null or wav.format != AudioStreamWAV.FORMAT_16_BITS or wav.data.is_empty():
		return SoundCues.loudness_db(stream)
	var ch := 2 if wav.stereo else 1
	var frames_total := wav.data.size() / (2 * ch)
	var start := int(at * wav.mix_rate)
	if wav.loop_mode != AudioStreamWAV.LOOP_DISABLED and frames_total > 0:
		start = start % frames_total
	var n := int(0.05 * wav.mix_rate)
	var sum := 0.0
	var count := 0
	for k in range(start, mini(start + n, frames_total)):
		for c in ch:
			var v := wav.data.decode_s16((k * ch + c) * 2) / 32768.0
			sum += v * v
			count += 1
	if count == 0:
		return -200.0
	return 10.0 * log(maxf(sum / count, 1e-20)) / log(10.0)

## The volume of a bus and every bus it sends to, the master too, with their amplify effects
func chain_db(bus: StringName) -> float:
	var total := 0.0
	var name := str(bus)
	for i in AudioServer.bus_count:
		var index := AudioServer.get_bus_index(name)
		if index < 0:
			break
		if AudioServer.is_bus_mute(index):
			return -200.0
		total += AudioServer.get_bus_volume_db(index)
		for k in AudioServer.get_bus_effect_count(index):
			var fx := AudioServer.get_bus_effect(index, k)
			if fx is AudioEffectAmplify and AudioServer.is_bus_effect_enabled(index, k):
				total += (fx as AudioEffectAmplify).volume_db
		if index == 0:
			break
		name = str(AudioServer.get_bus_send(index))
	return total

# ---- the poses -------------------------------------------------------------------------------

## Each standing unit's clip now
func poses() -> Dictionary:
	var out := {}
	for c in characters():
		var unit := c as BaseCharacter
		if unit and not unit.health_component.is_dead and unit.visual and unit.visual.animation_player:
			var ap: AnimationPlayer = unit.visual.animation_player
			out[unit] = ap.assigned_animation if ap.speed_scale > 0.0 or AccessSettings.reduced_motion else &"(held)"
	return out

func poses_line() -> String:
	return ",".join(poses().values().map(func(s: StringName) -> String: return str(s)))
