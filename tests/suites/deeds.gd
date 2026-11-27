extends "res://tests/lib/net_case.gd"
# The commander reacts to the player's own deed, and it escalates (feature deeds; showpiece pillar 1; rubric C1, C2, C3, C5).
#   bank     the deed table holds 20 deeds; each has 8 lines or more a commander and every ladder step; every chatter
#            moment has 8 lines or more a commander; the whole bank passes the validator; no custom name reaches a slot
#   ladder   the same deed 4 times in a match gives 4 distinct steps, the 4th from the composure-loss set
#   react    C1 (2026-11-25): each of the 20 deed types, alone in its window, scripted through the game's own
#            signals in a running bot match (the chatter flows): a line starts within 2 s for 16 or more of the 20
#            types, in match 1 AND in match 10 of the same device; an early end of a chatter line is clean
#   repeats  C3 (split by 2026-11-25): 10 matches of the realistic stream through the real picker, the deed
#            budget and the device memory: (a) no repeat inside a match and no chatter or feud line from the last 3
#            matches (0 breaks); a deed is never silent (no older line: its least recently heard one); (b) deed lines
#            (own deeds + feud) under 10 % repeats; (c) chatter under 25 %; the answered share is a metric
#   net      one deed line on a net client (the client picks it; the server sends none)
#   card     the radio card never meets the aim box, nor the open score sheet or its safety hint (C5), at 16:9, 16:10, 19.5:9
#   same     one seed, deed lines on, off and no voice at all: the same match (three processes)
# The voice is read untyped (scripts loaded by path): on a build without the deed scripts every check runs and fails.
#   -- part=bank,ladder      only these parts
#   -- mode=sim deeds=on|off voice=character|off seed=N minutes=M     one bot match, then a DEED_SIM {json} line

const DIR := "res://scripts/commander_voice/"
const DEED_COUNT := 20
const LINES_A_MOMENT := 8
## Chatter moments the 10 sims never show: this many lines a commander (2026-11-25: the freed lines went to the
## frequent moments)
const RARE_MOMENTS: Array[String] = ["bleeding", "pressing"]
const RARE_LINES := 4
## The whole bank, starter and deed bank together: at least, and main's cap (2026-11-25: 450 -> 520)
const BANK_LINES := Vector2i(420, 520)
const STEPS := 4
const REACT_S := 2.0
## C1: this many of the 20 deed types get their line in REACT_S, in each of these matches of one device
const REACT_TYPES := 16
const REACT_MATCHES: Array = [1, 10]
const REACT_SEED := 7101
## C3, split (2026-11-25; under 10 % for all lines does not fit 520 lines at this volume). The point: the
## player does not notice a repeat. (a) hard: no line repeats inside a match, and no line from the last 3 matches (a
## deed with no older line takes its least recently heard one: a deed is never silent); (b) the deed lines (own deeds
## and the feud) under 10 % repeats over 10 matches; (c) the chatter under 25 %
const REPEAT_SHARE_DEEDS := 0.10
const REPEAT_SHARE_CHATTER := 0.25
const MATCHES := 10
## One match of the stream lasts this long (the budget earns a line every DeedLines.BUDGET_EVERY_S)
const MATCH_S := 300.0
## Deed lines a match on the stream: the commander is not a ticker (main: about 8-12)
const DEED_LINES_A_MATCH := Vector2(6.0, 12.0)
## Chatter picks a commander a match with the deeds on (main: about 13), and chatter lines ended early a match
const CHATTER_A_COMMANDER := 15
const EARLY_ENDS_A_MATCH := 5
const NET_PORTS := Vector2i(9220, 9229)
## Seconds between two scripted deeds (longer than the multi-kill window and the longest line)
const SPACING_S := 9.0
## The busy-card bar (2026-11-25): the card busy seconds of the same 5-minute sims on the lane's merge base
## edcad90 (no deed lines; measured 2026-11-25 by .runs/a7_busy.sh, deeds.gd of head, minutes=5). With the deeds on,
## head may keep the card busy at most BUSY_MARGIN more than that. A fail is fixed with a longer DeedLines.HUSH_S.
const BASE_BUSY_S := {4242: 134.8, 777: 215.9}
const BASE_BUSY_COMMIT := "edcad90 (2026-11-25)"
const BUSY_MARGIN := 0.05
const SCREENS := {"16:9": Vector2i(1280, 720), "16:10": Vector2i(1280, 800), "19.5:9": Vector2i(1560, 720)}
## The aim box (tests/lib/own_view_probe.gd): 20 % x 30 % of the screen round the crosshair
const BOX := Vector2(0.20, 0.30)
## One match of the stream, per commander: how often each chatter moment is SHOWN on the card with the deeds on (measured
## 2026-11-25 on the full bank, seed 4242, 5 minutes, plan 60 s, crew_down 90 s, flag news 15 s: the larger of the two
## commanders for each moment; plan_regroup and plan_guard as picked; PROGRESS.md "the stream, agent 5")
## Main (2026-11-25): a chatter moment speaks at most once a match a commander unless it has
## CommanderVoice.AGAIN_LINES lines or more; no moment has, so every moment is once
const CHATTER := {"match_start": 1, "plan_attack": 1, "plan_flank": 1, "plan_regroup": 1, "plan_guard": 1, "flag_taken": 1, "flag_lost": 1,
	"enemy_took": 1, "tickets_low": 1, "enemy_tickets_low": 1, "crew_down": 1}
## ... and the player's deeds in one match (the common ones several times: the ladder climbs)
const DEED_STREAM := {"kill_close": 3, "kill_head": 3, "kill_long": 2, "kill_double": 2, "flag_team": 2, "bandage": 2, "tool": 2,
	"flag_solo": 1, "flag_defend": 1, "kill_keg": 1, "kill_streak": 1, "first_blood": 1, "silly_death": 1}

var _parts: Array = []

func run() -> void:
	timeout_sec = 1450.0
	if str(arg("mode", "")) == "sim":
		await _sim()
		return
	_parts = str(arg("part", "")).split(",", false)
	if want("bank"):
		_bank()
	if want("repeats"):
		_repeats()
	if want("ladder"):
		await _ladder()
	if want("card"):
		await _card()
	if want("react"):
		await _react()
	if want("same"):
		await _same()
	if want("net"):
		await _net()

func want(part: String) -> bool:
	return _parts.is_empty() or part in _parts

# ---- helpers ------------------------------------------------------------------------------------

func sc(file: String) -> Script:
	var path := DIR + file + ".gd"
	return load(path) if ResourceLoader.exists(path) else null

func sx(file: String, method: String, args: Array = [], default: Variant = null) -> Variant:
	var s := sc(file)
	return s.callv(method, args) if s and s.has_method(method) else default

func sk(file: String, constant: String, default: Variant = null) -> Variant:
	var s := sc(file)
	return s.get_script_constant_map().get(constant, default) if s else default

func all_lines() -> Array:
	var lines: Variant = sx("commander_bank", "all_lines", [], [])
	return lines if lines is Array else []

func deed_ids() -> Array:
	var deeds: Variant = sk("deed_lines", "DEEDS", {})
	return (deeds as Dictionary).keys() if deeds is Dictionary else []

func deed_lines(commander: String, deed: String, step: int) -> Array:
	var out: Variant = sx("deed_lines", "lines_for", [all_lines(), commander, deed, step], [])
	return out if out is Array else []

func forget() -> void:
	sx("line_memory", "reset")

func voice_node() -> Node:
	return main_node.get_node_or_null("CommanderVoice") if main_node else null

func _voice_on(deeds: String = "on") -> void:
	var s := sc("commander_voice")
	if s:
		s.set("voice_override", "character")
		s.set("deeds_override", deeds)

## The callsign of a generated name ("Kind Buoy 42" -> "Kind Buoy")
func callsign(unit_name: String) -> String:
	var parts := unit_name.split(" ")
	return "%s %s" % [parts[0], parts[1]] if parts.size() >= 2 else unit_name

# ---- 1 the bank -----------------------------------------------------------------------------------

func _bank() -> void:
	var lines := all_lines()
	var starter: Variant = sx("commander_bank", "starter_lines", [], [])
	var ids := deed_ids()
	metric("bank_lines_all", lines.size())
	check("the deed table holds the top %d deeds (%d)" % [DEED_COUNT, ids.size()], ids.size() >= DEED_COUNT, str(ids))
	check("the whole bank loads: the starter bank and the deed bank together, %d to %d lines (main's cap; %d)" % [BANK_LINES.x, BANK_LINES.y, lines.size()],
		lines.size() >= BANK_LINES.x and lines.size() <= BANK_LINES.y and starter is Array and lines.size() > (starter as Array).size(), "%d lines" % lines.size())
	var problems: Variant = sx("commander_lines", "validate", [lines, lines.size()], ["no validator"])
	check("every line of the whole bank passes the validator", not lines.is_empty() and problems is Array and (problems as Array).is_empty(), str(problems).left(400))
	var thin: Array = []
	var no_step: Array = []
	for who: String in CommanderCast.ids():
		for deed: String in ids:
			var any := {}
			for step in range(1, STEPS + 1):
				var fits := deed_lines(who, deed, step)
				if fits.is_empty():
					no_step.append("%s/%s step %d" % [who, deed, step])
				for line: Dictionary in fits:
					any[line.get("id", "")] = true
			if any.size() < LINES_A_MOMENT:
				thin.append("%s/%s: %d" % [who, deed, any.size()])
	check("every deed has %d lines or more for each commander" % LINES_A_MOMENT, not ids.is_empty() and thin.is_empty(), "%d thin: %s" % [thin.size(), str(thin.slice(0, 4))])
	check("every deed has a line at each of the %d ladder steps, for each commander" % STEPS, not ids.is_empty() and no_step.is_empty(), "%d: %s" % [no_step.size(), str(no_step.slice(0, 4))])
	var chatter_thin: Array = []
	var moments: Dictionary = CommanderLines.MOMENTS
	for who: String in CommanderCast.ids():
		for moment: String in moments:
			var n := lines.filter(func(l: Dictionary) -> bool: return l.get("commander") == who and l.get("moment") == moment).size()
			if n < (RARE_LINES if RARE_MOMENTS.has(moment) else LINES_A_MOMENT):
				chatter_thin.append("%s/%s: %d" % [who, moment, n])
	check("every chatter moment has %d lines or more for each commander (%d for %s: the sims never show them)" % [LINES_A_MOMENT, RARE_LINES, ", ".join(RARE_MOMENTS)], chatter_thin.is_empty(), "%d thin: %s" % [chatter_thin.size(), str(chatter_thin.slice(0, 4))])
	var calm := 0
	var lost := 0
	for line: Dictionary in lines:
		if int(line.get("step", 0)) == STEPS:
			lost += 1
		elif int(line.get("step", 0)) > 0:
			calm += 1
	check("the top step is its own set: composure-loss lines apart from the calmer steps (%d and %d lines)" % [lost, calm], lost >= 16 and calm >= 3 * lost / 2)
	# the name slot: a generated callsign or a role, never anything typed
	var has_who := CommanderFacts.FACTS.has("who")
	var good := "Kind Buoy" if PlayerNames.ADJECTIVES.has("Kind") and PlayerNames.NOUNS.has("Buoy") else "%s %s" % [PlayerNames.ADJECTIVES[0], PlayerNames.NOUNS[0]]
	var typed: Array = ["xX_Sniper_Xx", "the design owner", "Kind Buoy 42", "kind buoy", "Kind  Buoy", "Buoy Kind", "Kind Buoy!", "Kind the design owner", "our the design owner", "{who}", "Kind\nBuoy", "", "a" + "b".repeat(40)]
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	for i in 1000:
		var text := ""
		for k in rng.randi_range(1, 14):
			text += char(rng.randi_range(32, 126))
		typed.append(text)
	var leaks: Array = []
	var who_lines := lines.filter(func(l: Dictionary) -> bool: return (l.get("slots", []) as Array).has("who"))
	var rendered := 0
	for value: String in typed:
		if has_who and CommanderFacts.valid("who", value):
			leaks.append("valid: " + value.left(20))
		for line: Dictionary in who_lines.slice(0, 12):
			var filled := CommanderLines.fill(line, {"who": value, "flag": CommanderFacts.flag_names()[0], "flag_letter": CommanderFacts.flag_letters()[0], "count": 3})
			if not filled.is_empty():
				leaks.append("%s said with %s" % [line.id, value.left(20)])
	var role_values: Array = (CommanderFacts.values_of("who") as Array).filter(func(v: Variant) -> bool: return str(v).begins_with("our ")) if has_who else []
	for line: Dictionary in who_lines:
		var facts := {"who": good, "flag": CommanderFacts.flag_names()[0], "flag_letter": CommanderFacts.flag_letters()[0]}
		for slot: String in line.get("slots", []):
			if not facts.has(slot):
				facts[slot] = 3 if CommanderFacts.kind_of(slot) == CommanderFacts.COUNT else CommanderFacts.values_of(slot)[0]
		rendered += int(str(CommanderLines.fill(line, facts).get("text", "")).contains(good))
	check("the name slot takes a generated callsign (\"%s\") or a role (%d roles), and none of %d typed names: %d lines name the player" % [good, role_values.size(), typed.size(), who_lines.size()],
		has_who and who_lines.size() >= 100 and rendered == who_lines.size() and role_values.size() >= 3 and leaks.is_empty(), "%d rendered, leaks: %s" % [rendered, str(leaks.slice(0, 3))])
	var mocked: Array = sx("deed_lines", "feud_problems", [lines], ["no feud check"])
	var feud := lines.filter(func(l: Dictionary) -> bool: return str(l.get("moment", "")).begins_with("feud"))
	check("the feud: each commander heckles the other by name (%d lines), and a line of the enemy commander never names the player" % feud.size(),
		feud.size() >= 2 * LINES_A_MOMENT and mocked.is_empty(), str(mocked.slice(0, 3)))

# ---- 2 the ladder ---------------------------------------------------------------------------------

func _ladder() -> void:
	forget()
	_voice_on()
	await boot(7201)
	await sim_seconds(3.0)
	var voice := voice_node()
	var me := player()
	var ids := deed_ids()
	var has: bool = voice != null and voice.has_method("deed")
	var bad: Array = []
	var signals: Array = []
	if has and voice.has_signal("deed_line"):
		voice.connect("deed_line", func(deed: String, step: int, line_id: String) -> void: signals.append([deed, step, line_id]))
	for deed: String in ids.slice(0, 5):
		var said: Array = []
		for n in STEPS + 1:
			var line: Dictionary = voice.call("deed", deed, me) if has else {}
			said.append(line)
			await sim_seconds(float(sk("deed_lines", "DEED_GAP_S", 6.0)) + 0.5)
		var steps := said.slice(0, STEPS).map(func(l: Dictionary) -> int: return int(l.get("step", 0)))
		var uniq := {}
		for l: Dictionary in said.slice(0, STEPS):
			uniq[l.get("id", "")] = true
		if steps != [1, 2, 3, 4] or uniq.size() != STEPS or not (said[STEPS] as Dictionary).is_empty():
			bad.append("%s: steps %s, %d ids, a 5th: %s" % [deed, str(steps), uniq.size(), str((said[STEPS] as Dictionary).get("id", "-"))])
	check("the same deed 4 times in a match gives 4 distinct lines at steps 1, 2, 3 and 4 (the composure-loss set); after it the commander has quit that deed (5 deeds)",
		has and not ids.is_empty() and bad.is_empty(), str(bad.slice(0, 3)))
	check("each deed line is announced once on the signal deed_line(deed, step, line id) (%d signals)" % signals.size(),
		signals.size() == 5 * STEPS and signals.all(func(s: Array) -> bool: return s[1] >= 1 and s[1] <= STEPS and str(s[2]) != ""))
	await unboot()

# ---- 3 every deed gets its line in 2 s ------------------------------------------------------------

func _react() -> void:
	var ids := deed_ids()
	var named := 0
	var lines_seen := 0
	var in_time := {} # match number -> deed types answered within REACT_S
	var slow := {}
	var clean := [0, 0] # deed lines shown; of them with their own text on the card in the frame they start
	var cuts: Array = [] # problems of the chatter lines ended early
	var cut_count := 0
	var clicks := 0
	for match_no: int in REACT_MATCHES:
		forget()
		if match_no > 1: # the device has played match_no - 1 matches of the stream
			var rng := RandomNumberGenerator.new()
			rng.seed = 4711
			var pick_rng := RandomNumberGenerator.new()
			pick_rng.seed = 7070
			var tally := _tally()
			for m in match_no - 1:
				sx("line_memory", "next_match")
				_stream_match(m, rng, pick_rng, all_lines(), _stream_facts(), tally)
		_voice_on()
		await boot(REACT_SEED) # the voice starts the next match in the memory
		var voice := voice_node()
		var card: Control = voice.get("card") as Control if voice else null
		var watch: Node = voice.get_node_or_null("DeedWatch") if voice else null
		if card and card.has_signal("line_shown"):
			card.connect("line_shown", func(entry: Dictionary) -> void:
				if str(entry.get("deed", "")) != "":
					clean[0] += 1
					clean[1] += int((card.get("subtitle") as Label).text == str(entry.text) and str((card.get("current") as Dictionary).get("id", "")) == str(entry.id) and card.visible))
		await sim_seconds(2.0)
		var got := 0
		var late: Array = []
		for deed: String in ids:
			var me := player()
			if card == null or watch == null or me == null:
				late.append(deed + " -")
				continue
			# alone in its window: a deed line still up (it is never ended early) has its time first
			for wait in 16:
				if str((card.get("current") as Dictionary).get("deed", "")) == "":
					break
				await sim_seconds(0.25)
			watch.call("forget", me)
			var mark := (card.get("history") as Array).size()
			var picks_mark := (voice.get("picks") as Array).size()
			var seen0 := int(watch.get("seen"))
			var held0 := int(watch.get("held"))
			await _script_deed(deed, me)
			var t0: float = card.get("_clock")
			await sim_seconds(SPACING_S)
			var latency := -1.0
			for h: Dictionary in (card.get("history") as Array).slice(mark):
				if str(h.get("deed", "")) == deed:
					latency = float(h.start) - t0
					lines_seen += 1
					var who := str((h.get("slots", {}) as Dictionary).get("who", ""))
					named += int(who != "" and str(h.text).to_lower().contains(who.to_lower()) and (who == callsign(me.character_name) or who.begins_with("our ")))
					break
			if latency >= 0.0 and latency <= REACT_S:
				got += 1
			else:
				# why: the deed moments the voice picked in the window, and the tap's reads and holds
				var picked: Array = []
				for p: Array in (voice.get("picks") as Array).slice(picks_mark):
					picked.append("%s@%.1f" % [str(p[2]).trim_prefix("deed_"), float(p[0])])
				var before_it: Array = []
				for h: Dictionary in (card.get("history") as Array).slice(maxi(mark - 1, 0)):
					before_it.append("%s %.2f..%.2f%s" % [str(h.id), float(h.start) - t0, float(h.get("end", -1.0)) - t0, " cut" if h.get("cut", false) else ""])
				late.append("%s %.2f (seen %d held %d picks %s card %s)" % [deed, latency, int(watch.get("seen")) - seen0, int(watch.get("held")) - held0, str(picked), str(before_it)])
		in_time[match_no] = got
		slow[match_no] = late
		metric("deed_types_in_2s_match_%d" % match_no, got)
		if card:
			var floor_s := float(sk("radio_card", "CUT_FLOOR_S", 1.2))
			for h: Dictionary in card.get("history") as Array:
				if not h.get("cut", false):
					continue
				cut_count += 1
				var text := str(h.text)
				var at := float(h.get("cut_at", -1.0))
				var voice_s := float(h.get("audio_s", 0.0))
				var gap := roundi(at / (voice_s / text.length())) if voice_s > 0.0 and not text.is_empty() else -1
				var at_gap: bool = at >= voice_s or (gap >= 0 and gap < text.length() and text[gap] == " ")
				if int(h.get("priority", 1)) >= 2 or str(h.get("deed", "")) != "" or float(h.seen_s) < floor_s or not at_gap:
					cuts.append("%s: up %.2f s, cut at %.2f of %.2f s, priority %d" % [str(h.id), float(h.seen_s), at, voice_s, int(h.get("priority", 1))])
			clicks += int(voice.get("clicks")) if voice.get("clicks") != null else -1000
		await unboot()
	var enough := true
	for match_no: int in REACT_MATCHES:
		enough = enough and int(in_time.get(match_no, 0)) >= REACT_TYPES
	check("C1: each deed type, alone in its window, gets a line that starts within %.0f s: %d of %d types in match %d and %d of %d in match %d of the same device (%d or more in each)" % [REACT_S,
		int(in_time.get(REACT_MATCHES[0], 0)), ids.size(), REACT_MATCHES[0], int(in_time.get(REACT_MATCHES[1], 0)), ids.size(), REACT_MATCHES[1], REACT_TYPES],
		ids.size() >= DEED_COUNT and enough, "late or silent: %s" % str(slow))
	check("each deed line names its deed and the player by callsign or role (%d of %d lines)" % [named, lines_seen], lines_seen >= REACT_TYPES * REACT_MATCHES.size() and named == lines_seen)
	metric("react_chatter_lines_ended_early", cut_count)
	check("an early end is clean: at a word gap, never in a line's first %.1f s, never a deed line (%d chatter lines ended early, each with the radio click: %d); the deed line's own text is on the card in the frame it starts (%d of %d)" % [
		float(sk("radio_card", "CUT_FLOOR_S", 1.2)), cut_count, clicks, clean[1], clean[0]],
		cuts.is_empty() and clicks == cut_count and clean[0] >= REACT_TYPES and clean[1] == clean[0], str(cuts.slice(0, 3)))

## One deed, through the signals the game emits itself (the deed tap listens to them)
func _script_deed(deed: String, me: Player) -> void:
	# the deed alone in its window: the living units first (a kill is only the game's signal, so a foe the bots sent
	# packing still serves), and no streak from the running match (a foe on a streak would make every kill a shutdown)
	var alive_first := func(a: BaseCharacter, b: BaseCharacter) -> bool: return not a.health_component.is_dead and b.health_component.is_dead
	var foes := team_units(BaseCharacter.Team.RED)
	foes.sort_custom(alive_first)
	var mates := team_units(BaseCharacter.Team.BLUE).filter(func(c: BaseCharacter) -> bool: return c != me)
	mates.sort_custom(alive_first) # flag_team needs a living mate on the flag; the others take any
	if foes.size() < 3 or mates.is_empty():
		push_warning("deeds react: %s not scripted (%d foes, %d living mates)" % [deed, foes.size(), mates.size()])
		return
	var tap: Node = voice_node().get_node("DeedWatch")
	tap.set("_streaks", {})
	tap.call("_wire") # a cart the depot brought back since the tap last looked
	var foe: BaseCharacter = foes[0]
	var at := me.global_position
	var point: CapturePoint = flags()[0]
	var kill := func(victim: BaseCharacter, metres: float, head: bool = false) -> void:
		victim.global_position = at + Vector3(metres, 0.0, 0.0)
		gm.unit_killed.emit(victim, me, head)
	match deed:
		"first_blood":
			(voice_node().get_node("DeedWatch")).set("kills_seen", 0) # the next kill is the first of the match
			kill.call(foe, 15.0)
		"kill_close":
			kill.call(foe, 3.0)
		"kill_long":
			kill.call(foe, 45.0)
		"kill_head":
			kill.call(foe, 15.0, true)
		"kill_double", "kill_triple":
			var count := 2 if deed == "kill_double" else 3
			for n in count:
				kill.call(foes[n], 15.0)
				if n < count - 1: # the wait is between the kills only: the 2 s start at the last one
					await sim_seconds(0.5)
		"kill_streak":
			# the streak's first kills as the tap's count (the bots may send the player packing in the 17 s five spaced
			# kills take, which ends a streak), then the kill that makes it
			tap.set("_streaks", {me.get_instance_id(): int(sk("deed_watch", "STREAK", 5)) - 1})
			kill.call(foe, 15.0)
		"kill_keg":
			var weapon := me.current_weapon
			var stats: Resource = weapon.stats
			weapon.stats = stats.duplicate()
			weapon.stats.set("lobbed", true)
			kill.call(foe, 15.0)
			weapon.stats = stats
		"kill_clutch":
			var hp := me.health_component.current_hp
			me.health_component.current_hp = me.health_component.max_hp * 0.1
			kill.call(foe, 15.0)
			me.health_component.current_hp = hp
		"kill_revenge":
			gm.unit_killed.emit(me, foe, false)
			await sim_seconds(0.5)
			kill.call(foe, 15.0)
		"kill_air":
			me.global_position = at + Vector3(0.0, 4.0, 0.0)
			await frames(3)
			at = me.global_position
			kill.call(foe, 15.0)
		"shutdown":
			for n in 3:
				gm.unit_killed.emit(mates[n % mates.size()], foe, false)
			kill.call(foe, 15.0)
		"flag_solo", "flag_team":
			var before: Array = point.blue_occupants.duplicate()
			point.blue_occupants.assign([me] if deed == "flag_solo" else [me, mates[0]])
			point.ownership_changed.emit(CapturePoint.OwnerTeam.BLUE, CapturePoint.OwnerTeam.NEUTRAL)
			point.blue_occupants.assign(before)
		"flag_defend", "flag_save":
			var owner_was := point.current_owner
			var progress := point.capture_progress
			var reds: Array = point.red_occupants.duplicate()
			point.current_owner = CapturePoint.OwnerTeam.BLUE
			point.capture_progress = 90.0 if deed == "flag_defend" else 10.0
			point.red_occupants.assign([foe])
			kill.call(foe, 15.0)
			point.red_occupants.assign(reds)
			point.current_owner = owner_was
			point.capture_progress = progress
		"bandage":
			var hp2 := me.health_component.current_hp
			me.health_component.current_hp = me.health_component.max_hp * 0.2
			me.ability_bandage_used.emit()
			me.health_component.current_hp = hp2
		"tool":
			var state := Roles.state(me)
			if state and state.role:
				state.tool_used.emit(state.role.id)
		"cart_wreck":
			# the enemy cart; when the depot has none out, a cart dressed as the enemy's for the signal only
			var carts := get_nodes_in_group("mule_carts").filter(func(c: Node) -> bool: return not c.is_queued_for_deletion())
			carts.sort_custom(func(a: Node, b: Node) -> bool: return int(a.get("team")) != me.team and int(b.get("team")) == me.team)
			if carts.is_empty():
				push_warning("deeds react: no cart to wreck")
			for cart: Node in carts.slice(0, 1):
				var team_was: int = cart.get("team")
				cart.set("team", 1 - int(me.team))
				cart.emit_signal("wrecked_by", me)
				cart.set("team", team_was)
		"silly_death":
			gm.unit_killed.emit(me, null, false)

# ---- 4 no repeats over 10 matches -----------------------------------------------------------------

func _tally() -> Dictionary:
	return {"said": {}, "says": 0, "repeats": 0, "in_match": 0, "deeds": 0, "held": 0, "deed_lines": 0,
		"asked": {"deed": 0, "chatter": 0, "feud": 0}, "answered": {"deed": 0, "chatter": 0, "feud": 0},
		"silent_fresh": 0, "early_repeat": 0, "not_oldest": 0, "too_soon": 0, "lru": 0,
		"group_says": {"deed": 0, "chatter": 0}, "group_repeats": {"deed": 0, "chatter": 0}}

func _stream_facts() -> Dictionary:
	return {"who": "%s %s" % [PlayerNames.ADJECTIVES[0], PlayerNames.NOUNS[0]], "flag": CommanderFacts.flag_names()[0], "flag_letter": CommanderFacts.flag_letters()[0],
		"flags_held": 2, "enemy_flags": 1, "tickets": 120, "enemy_tickets": 90, "downed": 3, "minute": 2, "order": "attack", "matches": 3,
		"last_route": CommanderFacts.flag_names()[0], "last_result": "won", "count": 5, "metres": 40}

## One ask to the real picker, checked against main's rule: a fresh line first; with none fresh the line heard longest
## ago, but never one heard in the last LineMemory.AGAIN_AFTER matches; else silence. `named`: a deed id (kind "deed")
## or a moment.
func _ask(kind: String, team: int, named: String, step: int, lines: Array, facts: Dictionary, pick_rng: RandomNumberGenerator, tally: Dictionary, this_match: Dictionary) -> Dictionary:
	var commander := CommanderCast.of_team(team)
	var window := int(sk("line_memory", "WINDOW", 10))
	# chatter and the feud never take a line from the last AGAIN_AFTER matches; a deed is never silent (main, decision 5):
	# with no older line it takes its least recently heard line, never one from this match
	var again_after := int(sk("line_memory", "AGAIN_AFTER", 3)) if kind != "deed" else 0
	var pool: Array = []
	var fill_facts := facts
	var moment := named
	if kind == "deed":
		pool = deed_lines(commander, named, step)
		fill_facts = facts.merged({"deed": str(sx("deed_lines", "word", [named], ""))}, true)
		moment = str(sx("deed_lines", "moment", [named], ""))
	else:
		pool = lines.filter(func(l: Dictionary) -> bool: return l.get("commander") == commander and l.get("moment") == named)
	var ages := {}
	var best := -1
	var fresh := false
	for l: Dictionary in pool:
		var filled := CommanderLines.fill(l, fill_facts)
		if filled.is_empty():
			continue
		var age := int(sx("line_memory", "age", [str(filled.id)], 0))
		ages[str(filled.id)] = age
		best = maxi(best, age)
		fresh = fresh or age >= window
	tally.asked[kind] += 1
	var line: Dictionary = sc("commander_voice").call("choose", lines, commander, moment, facts, pick_rng, step)
	var got := int(ages.get(str(line.get("id", "")), -1))
	if fresh:
		tally.silent_fresh += int(line.is_empty())
		tally.early_repeat += int(not line.is_empty() and got < window)
	elif best > again_after:
		tally.not_oldest += int(got != best)
		tally.lru += int(kind == "deed" and got >= 0 and got <= int(sk("line_memory", "AGAIN_AFTER", 3)))
	else:
		tally.too_soon += int(not line.is_empty())
	if line.is_empty():
		return line
	tally.answered[kind] += 1
	tally.says += 1
	var group := "chatter" if kind == "chatter" else "deed"
	tally.group_says[group] += 1
	tally.group_repeats[group] += int(tally.said.has(line.id))
	if tally.said.has(line.id) and OS.get_environment("DEEDS_DEBUG") != "":
		print("REPEAT %s %s step %d id %s got %d" % [kind, named, step, line.id, got])
	tally.repeats += int(tally.said.has(line.id))
	tally.in_match += int(this_match.has(line.id))
	tally.said[line.id] = true
	this_match[line.id] = true
	return line

## One match of the realistic stream (CHATTER for both commanders, DEED_STREAM for the player, on team 0) through the
## real picker, the deed budget, the gap rule, the feud and the device memory. The caller starts the match in the
## memory (LineMemory.next_match). `m`: the match's place (the first has the opening line, the later ones the memory's)
func _stream_match(m: int, rng: RandomNumberGenerator, pick_rng: RandomNumberGenerator, lines: Array, facts: Dictionary, tally: Dictionary) -> void:
	var events: Array = [] # [time, kind, team, moment or deed]
	for team in 2:
		for moment: String in CHATTER:
			for n in int(CHATTER[moment]):
				var named := moment
				if moment == "match_start" and m > 0:
					named = "memory_crew" if team == 0 else "memory_rival"
				events.append([rng.randf_range(2.0, MATCH_S), "chatter", team, named])
	for deed: String in DEED_STREAM:
		for n in int(DEED_STREAM[deed]):
			events.append([rng.randf_range(5.0, MATCH_S), "deed", 0, deed])
	events.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var gap_s := float(sk("deed_lines", "DEED_GAP_S", 6.0))
	var feud_rule: Dictionary = sk("deed_lines", "FEUD_RULE", {})
	var gentle: Array = sk("deed_lines", "GENTLE", [])
	var counts := {} # deed -> lines said for it (the ladder)
	var deed_lines_said := 0
	var last_deed := [-INF, 0] # match time, weight
	var feud := [-INF, 0] # match time of the last feud line, turns
	var this_match := {}
	for e: Array in events:
		var now := float(e[0])
		var named := str(e[3])
		if e[1] == "chatter":
			_ask("chatter", int(e[2]), named, 0, lines, facts, pick_rng, tally, this_match)
			continue
		tally.deeds += 1
		var step := int(sx("deed_lines", "next_step", [counts, named], 0))
		var weight := int(sx("deed_lines", "weight", [named], 0))
		if step == 0 or not bool(sx("deed_lines", "admits", [deed_lines_said, named, step, now], false)) or (now - float(last_deed[0]) < gap_s and weight <= int(last_deed[1])):
			tally.held += 1
			continue
		if _ask("deed", 0, named, step, lines, facts, pick_rng, tally, this_match).is_empty():
			continue
		counts[named] = step
		deed_lines_said += 1
		tally.deed_lines += 1
		last_deed = [now, weight]
		if (weight >= 2 or step >= 3) and not gentle.has(named) and now - float(feud[0]) >= float(feud_rule.get("cooldown", 40.0)) and int(feud[1]) < int(sk("deed_lines", "FEUD_A_MATCH", 99)):
			var gloat := (int(feud[1]) + m + 1) % 2 == 0
			if not _ask("feud", 0 if gloat else 1, "feud_gloat" if gloat else "feud_grumble", 0, lines, facts, pick_rng, tally, this_match).is_empty():
				feud = [now, int(feud[1]) + 1]

func _repeats() -> void:
	forget()
	var lines := all_lines()
	var choose := sc("commander_voice") != null and sc("commander_voice").has_method("choose")
	var rng := RandomNumberGenerator.new()
	rng.seed = 4711
	var pick_rng := RandomNumberGenerator.new()
	pick_rng.seed = 7070
	var tally := _tally()
	for m in MATCHES:
		sx("line_memory", "next_match")
		if choose:
			_stream_match(m, rng, pick_rng, lines, _stream_facts(), tally)
	var said: Dictionary = tally.said
	var says := int(tally.says)
	var asked := int(tally.asked.deed) + int(tally.asked.chatter) + int(tally.asked.feud)
	var a_match := float(tally.deed_lines) / MATCHES
	metric("repeat_share_10_matches", float(tally.repeats) / maxi(says, 1))
	metric("lines_said_10_matches", says)
	metric("answered_share_10_matches", float(says) / maxi(asked, 1))
	metric("answered_share_deeds", float(tally.answered.deed) / maxi(int(tally.asked.deed), 1))
	metric("answered_share_chatter", float(tally.answered.chatter) / maxi(int(tally.asked.chatter), 1))
	metric("answered_share_feud", float(tally.answered.feud) / maxi(int(tally.asked.feud), 1))
	metric("stream_deed_lines_a_match", a_match)
	metric("stream_deeds_held_a_match", float(tally.held) / MATCHES)
	var deed_says := int(tally.group_says.deed)
	var chatter_says := int(tally.group_says.chatter)
	metric("repeat_share_deed_lines", float(tally.group_repeats.deed) / maxi(deed_says, 1))
	metric("repeat_share_chatter", float(tally.group_repeats.chatter) / maxi(chatter_says, 1))
	metric("deed_lru_fallbacks_10_matches", int(tally.lru))
	check("C3a (hard): no line repeats inside a match (%d), and no chatter or feud line comes from the last 3 matches (%d); a deed with no older line takes its least recently heard one (%d times in %d matches)" % [
		int(tally.in_match), int(tally.too_soon), int(tally.lru), MATCHES],
		choose and says >= 200 and int(tally.in_match) == 0 and int(tally.too_soon) == 0)
	check("C3b: over %d matches of the stream, under %.0f %% of the deed lines (own deeds and the feud) are repeats (%d of %d)" % [
		MATCHES, REPEAT_SHARE_DEEDS * 100.0, int(tally.group_repeats.deed), deed_says],
		choose and deed_says >= 50 and int(tally.group_repeats.deed) < REPEAT_SHARE_DEEDS * deed_says)
	check("C3c: over %d matches of the stream, under %.0f %% of the chatter lines are repeats (%d of %d; all lines: %d of %d, %d distinct)" % [
		MATCHES, REPEAT_SHARE_CHATTER * 100.0, int(tally.group_repeats.chatter), chatter_says, int(tally.repeats), says, said.size()],
		choose and chatter_says >= 100 and int(tally.group_repeats.chatter) < REPEAT_SHARE_CHATTER * chatter_says)
	check("the picker's rule: a fresh line first (silent beside a fresh line: %d; a repeat beside one: %d), else the line heard longest ago (another one: %d); %d of %d asks answered (deeds %d of %d, chatter %d of %d, feud %d of %d)" % [
		int(tally.silent_fresh), int(tally.early_repeat), int(tally.not_oldest), says, asked, int(tally.answered.deed), int(tally.asked.deed),
		int(tally.answered.chatter), int(tally.asked.chatter), int(tally.answered.feud), int(tally.asked.feud)],
		choose and asked >= 200 and int(tally.silent_fresh) + int(tally.early_repeat) + int(tally.not_oldest) == 0 and int(tally.answered.deed) == int(tally.asked.deed))
	check("the budget: %.1f deed lines a match on the stream of %d deeds a match (the commander is not a ticker: %.0f to %.0f)" % [a_match, int(tally.deeds) / MATCHES, DEED_LINES_A_MATCH.x, DEED_LINES_A_MATCH.y],
		a_match >= DEED_LINES_A_MATCH.x and a_match <= DEED_LINES_A_MATCH.y)
	# the memory is the device's: it carries across matches, holds bank ids only, and follows the consent
	var kept: Variant = sx("line_memory", "ids", [], null)
	sx("line_memory", "note", ["no_such_line <script>"])
	var after: Variant = sx("line_memory", "ids", [], null)
	check("the device-held memory carries the lines said across matches (%d ids) and takes bank ids only" % (kept.size() if kept is Array else 0),
		kept is Array and (kept as Array).size() >= mini(said.size(), 200) and after is Array and (after as Array).size() == (kept as Array).size())
	forget()

# ---- 5 the card never covers the aim box or the scoreboard ------------------------------------------

func _card() -> void:
	var was := root.size
	var bad: Array = []
	var shown := 0
	var longest := ""
	var names: Array = (CommanderFacts.values_of("who") as Array) if CommanderFacts.FACTS.has("who") else []
	var who := ""
	for v: Variant in names.slice(0, 4000):
		if str(v).length() > who.length():
			who = str(v)
	var flag_name := ""
	for v: String in CommanderFacts.flag_names():
		if v.length() > flag_name.length():
			flag_name = v
	for line: Dictionary in all_lines():
		var filled := CommanderLines.fill(line, {"who": who, "flag": flag_name, "flag_letter": "B", "last_route": flag_name, "flags_held": 3, "enemy_flags": 3, "tickets": 9999,
			"enemy_tickets": 9999, "downed": 16, "minute": 99, "order": "regroup", "matches": 9999, "last_result": "lost", "count": 99, "metres": 999})
		if str(filled.get("text", "")).length() > longest.length():
			longest = str(filled.text)
	metric("longest_filled_line_chars", longest.length())
	for label: String in SCREENS:
		root.size = SCREENS[label]
		forget()
		_voice_on()
		await boot(4)
		await sim_seconds(1.0)
		var voice := voice_node()
		var card: Control = voice.get("card") as Control if voice else null
		var hud := main_node.get_node_or_null("HUD")
		var board: Control = hud.get("scoreboard") as Control if hud else null
		if card == null or board == null or longest == "":
			bad.append("%s: no card, scoreboard or line" % label)
			await unboot()
			continue
		card.call("enqueue", {"id": "test_long", "team": 0, "commander": "puddifoot", "intercepted": false, "announcer": false, "text": longest, "audio_s": 30.0, "deed": "kill_head", "priority": 2})
		await frames(4)
		var canvas := root.get_visible_rect().size
		var box := Rect2(canvas * 0.5 - canvas * BOX * 0.5, canvas * BOX)
		var rect := card.get_global_rect()
		shown += int(card.is_visible_in_tree())
		if not card.is_visible_in_tree() or rect.intersects(box) or not Rect2(Vector2.ZERO, canvas).encloses(rect):
			bad.append("%s: card %s, aim box %s, canvas %s" % [label, str(rect), str(box), str(canvas)])
		# C5 (2026-11-25): the card never covers the score sheet panel nor the safety menu's hint under it, in any
		# frame the sheet is open; a line that starts while it is open waits hidden too
		var safety := main_node.get_node_or_null("SafetyMenu")
		var hint: Control = safety.get("hint") as Control if safety else null
		if hint == null:
			bad.append("%s: no safety menu hint" % label)
		Input.action_press("scoreboard") # the HUD shows the board while the key is held (board.open() alone lasts one frame)
		for f in 8:
			if f == 3:
				card.call("enqueue", {"id": "test_under", "team": 0, "commander": "puddifoot", "intercepted": false, "announcer": false, "text": longest, "audio_s": 30.0, "deed": "kill_long", "priority": 2})
			await frames(1)
			if not board.visible:
				if f >= 1:
					bad.append("%s: the scoreboard did not open" % label)
				continue
			var panel := Rect2(board.get_global_rect().position + (board.size - Scoreboard.PANEL_SIZE) * 0.5, Scoreboard.PANEL_SIZE)
			var hint_rect := hint.get_global_rect() if hint and hint.is_visible_in_tree() else Rect2()
			if card.is_visible_in_tree() and (card.get_global_rect().intersects(panel) or (hint_rect.has_area() and card.get_global_rect().intersects(hint_rect))):
				bad.append("%s frame %d: card %s on the score sheet %s or its hint %s" % [label, f, str(card.get_global_rect()), str(panel), str(hint_rect)])
				break
		Input.action_release("scoreboard")
		await frames(4)
		if not card.is_visible_in_tree():
			bad.append("%s: the card did not come back after the scoreboard closed" % label)
		await unboot()
	root.size = was
	check("the radio card with its longest line (%d characters) never meets the aim box (%.0f %% x %.0f %% round the crosshair) nor the open score sheet panel and its hint ('Right-click: report or mute a player') (C5), at %s" % [longest.length(), BOX.x * 100.0, BOX.y * 100.0, ", ".join(SCREENS.keys())],
		shown == SCREENS.size() and bad.is_empty(), str(bad.slice(0, 3)))

# ---- 6 deed lines never change the match ------------------------------------------------------------

func _sim() -> void:
	timeout_sec = 1400.0
	forget()
	var s := sc("commander_voice")
	if s:
		s.set("voice_override", str(arg("voice", "character")))
		s.set("deeds_override", str(arg("deeds", "on")))
		s.set("hush_override", float(arg("hush", -1.0)))
	var dl: Script = sc("deed_lines")
	if dl:
		dl.set("budget_override", int(arg("budget", -1)))
	await boot(int(arg("seed", 4242)))
	var flips := [0]
	var kills := [0, 0]
	for f in flags():
		f.ownership_changed.connect(func(_n: int, _o: int) -> void: flips[0] += 1)
	gm.unit_killed.connect(func(_victim: BaseCharacter, killer: BaseCharacter, _h: bool) -> void:
		if killer:
			kills[killer.team] += 1)
	var frames_max := int(float(arg("minutes", 5.0)) * 3600.0)
	var frame := 0
	var voice := voice_node()
	var watch: Node = voice.get_node_or_null("DeedWatch") if voice else null
	# the idle player's deeds: one match of the stream, in a seeded order of its own, one every 13 s, offered to the tap
	# (presentation only: no game signal is touched, and the match's RNG is not read)
	var stream: Array = []
	for deed: String in DEED_STREAM:
		for n in int(DEED_STREAM[deed]):
			stream.append(deed)
	var order := RandomNumberGenerator.new()
	order.seed = 99
	for i in range(stream.size() - 1, 0, -1):
		var j := order.randi_range(0, i)
		var swap: String = stream[i]
		stream[i] = stream[j]
		stream[j] = swap
	var next := 0
	while not gm.is_game_over and frame < frames_max:
		await physics_frame
		frame += 1
		if frame % 780 == 390 and watch and watch.has_method("offer") and next < stream.size():
			var deed: String = stream[next]
			next += 1
			var extra := {}
			if deed.begins_with("flag_"):
				extra = {"flag": CommanderFacts.flag_names()[0], "flag_letter": CommanderFacts.flag_letters()[0]}
			elif deed == "kill_long":
				extra = {"metres": 40}
			elif deed in ["kill_double", "kill_triple", "kill_streak"]:
				extra = {"count": 2 if deed == "kill_double" else (3 if deed == "kill_triple" else 5)}
			watch.call("offer", deed, extra, float(sk("deed_watch", "SETTLE_S", 0.75)) if deed.begins_with("kill_") else 0.0)
	var picks: Array = voice.get("picks") if voice else []
	var positions := []
	for c in characters():
		positions.append("%.3f,%.3f" % [c.global_position.x, c.global_position.z])
	var by_moment := {}
	for p: Array in picks:
		by_moment["%d %s" % [int(p[1]), str(p[2])]] = int(by_moment.get("%d %s" % [int(p[1]), str(p[2])], 0)) + 1
	var card: Control = voice.get("card") as Control if voice else null
	var history: Array = card.get("history") if card else []
	var busy := 0.0
	for h: Dictionary in history:
		busy += float(h.get("seen_s", 0.0))
	var shown_by_moment := {} # chatter lines SHOWN on the card (a dropped line goes back to the memory): the CHATTER table
	for h: Dictionary in history:
		if str(h.get("deed", "")) == "" and CommanderLines.MOMENTS.has(str(h.get("moment", ""))):
			var key := "%d %s" % [int(h.get("team", -1)), str(h.get("moment", ""))]
			shown_by_moment[key] = int(shown_by_moment.get(key, 0)) + 1
	var chatter := [0, 0] # picks a commander that are no deed and no feud line
	for p: Array in picks:
		chatter[int(p[1])] += int(CommanderLines.MOMENTS.has(str(p[2])))
	print("DEED_SIM " + JSON.stringify({"deeds": str(arg("deeds", "on")), "voice": str(arg("voice", "character")), "tickets": [gm.blue_tickets, gm.red_tickets], "kills": kills,
		"flips": flips[0], "frames": frame, "positions": positions, "picks": picks.size(), "by_moment": by_moment, "shown_by_moment": shown_by_moment, "shown": history.size(), "card_busy_s": snappedf(busy, 0.1),
		"chatter": chatter, "cut": int(card.get("cut")) if card and card.get("cut") != null else -1, "clicks": int(voice.get("clicks")) if voice and voice.get("clicks") != null else -1,
		"held": int(watch.get("held")) if watch else 0, "feud": picks.filter(func(p: Array) -> bool: return str(p[2]).begins_with("feud_")).size(),
		"deed_lines": picks.filter(func(p: Array) -> bool: return str(p[2]).begins_with("deed_")).size(), "deeds_seen": int(watch.get("seen")) if watch else 0}))
	check("sim: the match ran", frame > 0)

func _result(proc: Dictionary) -> Dictionary:
	var f := FileAccess.open(proc.log, FileAccess.READ)
	while f and not f.eof_reached():
		var line := f.get_line()
		if line.begins_with("DEED_SIM "):
			var parsed: Variant = JSON.parse_string(line.substr(9))
			return parsed if parsed is Dictionary else {}
	return {}

func _same() -> void:
	if work_dir == "":
		net_setup("deeds")
	var results := {}
	# [deeds, voice, seed]; seed 777 (a flag churn) is the second chatter-count check (2026-11-25)
	for group: Array in [[["on", "character", 4242], ["off", "character", 4242]], [["on", "off", 4242], ["on", "character", 777]]]:
		var running: Array = []
		for run_as: Array in group:
			running.append(spawn("sim_%s_%s_%d" % run_as, ["mode=sim", "deeds=" + run_as[0], "voice=" + run_as[1], "seed=%d" % run_as[2], "minutes=%s" % float(arg("sim_minutes", 5.0)),
				"hush=%s" % float(arg("sim_hush", -1.0)), "budget=%d" % int(arg("sim_budget", -1))],
				["--fixed-fps", "60", "--script", "res://tests/suites/deeds.gd"]))
		var until := Time.get_ticks_msec() + 1300 * 1000
		while Time.get_ticks_msec() < until and running.any(func(p: Dictionary) -> bool: return alive(p) and _result(p).is_empty()):
			await wall_wait(2.0)
		for k in group.size():
			var key := "%s_%s" % [group[k][0], group[k][1]] + ("" if int(group[k][2]) == 4242 else "_%d" % int(group[k][2]))
			results[key] = _result(running[k])
			stop(running[k])
	var on: Dictionary = results.get("on_character", {})
	var off: Dictionary = results.get("off_character", {})
	var silent: Dictionary = results.get("on_off", {})
	var same := func(x: Dictionary, y: Dictionary) -> bool:
		return not x.is_empty() and not y.is_empty() and x.tickets == y.tickets and x.kills == y.kills and x.flips == y.flips and x.frames == y.frames
	var brief := func(r: Dictionary) -> String:
		return "(no result)" if r.is_empty() else "tickets %s kills %s flips %d frames %d deed lines %d deeds seen %d" % [str(r.tickets), str(r.kills), int(r.flips), int(r.frames), int(r.deed_lines), int(r.deeds_seen)]
	check("the same seed gives the same match with the deed lines on, off and with no voice at all (tickets, kills, flag flips, frames; on and off also every unit's position)",
		same.call(on, off) and same.call(on, silent) and on.get("positions", []) == off.get("positions", [0]), "on %s | off %s | none %s" % [brief.call(on), brief.call(off), brief.call(silent)])
	check("the subject ran: with the deeds on the tap saw the match's deeds (%d) and the commander said deed lines (%d); off, none" % [int(on.get("deeds_seen", 0)), int(on.get("deed_lines", 0))],
		int(on.get("deeds_seen", 0)) >= 10 and int(on.get("deed_lines", 0)) >= 6 and int(off.get("deed_lines", -1)) == 0, "on %s | off %s" % [brief.call(on), brief.call(off)])
	var busy_on := float(on.get("card_busy_s", 0.0))
	var busy_off := float(off.get("card_busy_s", 0.0))
	var chatter_on: Array = on.get("chatter", [99, 99])
	var chatter_off: Array = off.get("chatter", [0, 0])
	metric("sim_deed_lines", float(on.get("deed_lines", 0)))
	metric("sim_feud_lines", float(on.get("feud", 0)))
	metric("sim_card_busy_s_on", busy_on)
	metric("sim_card_busy_s_off", busy_off)
	metric("sim_chatter_picks_blue_on", float(chatter_on[0]))
	metric("sim_chatter_picks_red_on", float(chatter_on[1]))
	metric("sim_chatter_lines_ended_early", float(on.get("cut", -1)))
	print("SIM_STREAM on %s | off %s" % [JSON.stringify(on.get("by_moment", {})), JSON.stringify(off.get("by_moment", {}))])
	print("SIM_SHOWN on %s | off %s" % [JSON.stringify(on.get("shown_by_moment", {})), JSON.stringify(off.get("shown_by_moment", {}))])
	var churn: Dictionary = results.get("on_character_777", {})
	# main's bar: head with the deeds on against the merge base, seed by seed; the deeds-off number is printed only
	var busy_777 := float(churn.get("card_busy_s", 0.0))
	var base_4242: float = BASE_BUSY_S[4242]
	var base_777: float = BASE_BUSY_S[777]
	var minutes := float(arg("sim_minutes", 5.0))
	print("SIM_BUSY base %s: 4242 %.1f s, 777 %.1f s | head on: 4242 %.1f s, 777 %.1f s | head off 4242 %.1f s (info) | hush %s" % [
		BASE_BUSY_COMMIT, base_4242, base_777, busy_on, busy_777, busy_off, str(arg("sim_hush", "HUSH_S"))])
	metric("sim_card_busy_s_on_777", busy_777)
	check("deed lines do not add talk: with the deeds on the card is busy at most %d %% more than on the base %s, same sims (seed 4242: base %.1f s, head on %.1f s, margin %+.1f %%; seed 777: base %.1f s, head on %.1f s, margin %+.1f %%; head off 4242 %.1f s, info)" % [
		int(BUSY_MARGIN * 100.0), BASE_BUSY_COMMIT, base_4242, busy_on, (busy_on / base_4242 - 1.0) * 100.0, base_777, busy_777, (busy_777 / base_777 - 1.0) * 100.0, busy_off],
		is_equal_approx(minutes, 5.0) and busy_on > 0.0 and busy_777 > 0.0 and busy_on <= base_4242 * (1.0 + BUSY_MARGIN) and busy_777 <= base_777 * (1.0 + BUSY_MARGIN),
		"" if is_equal_approx(minutes, 5.0) else "the base was measured on 5-minute sims; sim_minutes=%s" % minutes)
	var chatter_777: Array = churn.get("chatter", [99, 99])
	metric("sim_chatter_picks_blue_on_777", float(chatter_777[0]))
	metric("sim_chatter_picks_red_on_777", float(chatter_777[1]))
	print("SIM_SHOWN_777 %s" % JSON.stringify(churn.get("shown_by_moment", {})))
	check("the commander is not a ticker: %d and %d chatter picks a commander with the deeds on, seed 4242 (%d and %d off), and %d and %d on seed 777 (a flag churn); at most %d each" % [
		int(chatter_on[0]), int(chatter_on[1]), int(chatter_off[0]), int(chatter_off[1]), int(chatter_777[0]), int(chatter_777[1]), CHATTER_A_COMMANDER],
		int(chatter_on[0]) <= CHATTER_A_COMMANDER and int(chatter_on[1]) <= CHATTER_A_COMMANDER and int(chatter_777[0]) <= CHATTER_A_COMMANDER and int(chatter_777[1]) <= CHATTER_A_COMMANDER)
	check("chatter lines ended early by a deed line: %d in the match, each with the radio click (%d); main is told when it is over %d" % [int(on.get("cut", -1)), int(on.get("clicks", -1)), EARLY_ENDS_A_MATCH],
		int(on.get("cut", -1)) >= 0 and int(on.get("cut", -1)) == int(on.get("clicks", -2)) and int(on.get("cut", 99)) <= EARLY_ENDS_A_MATCH)
	for p: Dictionary in procs:
		var errors := log_errors(p)
		check("%s: no engine or script error in its console" % p.name, errors.is_empty(), str(errors.slice(0, 4)))

# ---- 7 a deed line on a net client -----------------------------------------------------------------

## Deed lines are the client's own (packet 70 is unchanged; the server picks chatter only). The client's deed drill
## (`deed_drill=<s>`) feeds the tap a hat shot by the client's own unit on a puppet of the other team.
func _net() -> void:
	if work_dir == "":
		net_setup("deeds")
	var port := free_port(Ports.at(NET_PORTS.x), Ports.at(NET_PORTS.y))
	check("a free port in %d-%d" % [NET_PORTS.x, NET_PORTS.y], port > 0)
	if port <= 0:
		return
	var server := start_server(port, ["bots=idle", "immortal=1"], "deeds_server")
	var up := false
	for i in 120:
		if accepts("127.0.0.1", port):
			up = true
			break
		await wall_wait(0.5)
	check("the server listens", up)
	var client := start_client(port, ["team=blue", "deed_drill=3"], "deeds_client")
	var row: Dictionary = await wait_for(client, func(r: Dictionary) -> bool: return r.get("event") == "voice_heard" and str(r.get("deed", "")) != "", 90.0)
	check("on a net client the player's own deed gets its line, picked on the client: deed %s, line %s, said by the client's own commander" % [str(row.get("deed", "-")), str(row.get("id", "-"))],
		not row.is_empty() and deed_ids().has(str(row.get("deed", ""))) and not bool(row.get("intercepted", true)) and int(row.get("team", -1)) == 0 and int(row.get("step", 0)) >= 1, str(row).left(300))
	stop(client)
	stop(server)
	for p: Dictionary in [server, client]:
		var errors := log_errors(p)
		check("%s: no engine or script error in its console" % p.name, errors.is_empty(), str(errors.slice(0, 4)))

