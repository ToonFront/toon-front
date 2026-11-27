extends "res://tests/lib/test_case.gd"
# Lane portrait (showpiece pillar 1, rubric C5 "The commander is seen"): the living portrait on the radio card.
#   1. size     the portrait a speaking commander shows is at least 12 % of the screen height, at 16:9, 16:10, a
#               19.5:9 phone and a small phone (the 1.3 UI scale: 1200 x 554 canvas units), touch buttons on for phones
#   2. place    it never meets the aim box (20 % x 30 % round the crosshair), a HUD block, the minimap or a touch
#               button, and stays on the screen
#   3. sheet    the card (and so the portrait) sits under the score sheet in draw order, and is hidden while it is open
#   4. mouth    it flaps while the voice plays (in time with the gibberish: a letter opens it, a space closes it) and
#               rests once the voice has ended; the eyes blink
#   5. moods    6 moods a commander, each with its prop gag node that draws; every moment and deed maps to a mood
# Lookups go by name (scripts, nodes), so on the base (a still 84 px portrait, no puppet) every check FAILs cleanly.

const DIR := "res://scripts/commander_voice/"
const SHARE: float = 0.12
## [label, canvas size, touch buttons on]
const SCREENS := [["16:9", Vector2i(1280, 720), false], ["16:10", Vector2i(1280, 800), false],
	["phone 19.5:9", Vector2i(1560, 720), true], ["small phone (UI x1.3)", Vector2i(1200, 554), true]]
const BOX := Vector2(0.20, 0.30)
const MOODS := ["smug", "furious", "plotting", "panicking", "proud", "sulking"]
const COMMANDERS := ["puddifoot", "rook"]
const TALK := "Hello there, old friend: look at those bubbles go round and round!"

func sc(file: String) -> Script:
	var path := DIR + file + ".gd"
	return load(path) if ResourceLoader.exists(path) else null

func voice_node() -> Node:
	return main_node.get_node_or_null("CommanderVoice") if main_node else null

func _voice_on() -> void:
	var s := sc("commander_voice")
	if s:
		s.set("voice_override", "character")

func card_of() -> Control:
	var voice := voice_node()
	return voice.get("card") as Control if voice else null

## The portrait a viewer sees: the puppet when it is shown, else the slot
func shown_portrait(card: Control) -> Control:
	var slot: Control = card.get("portrait") as Control if card else null
	if slot == null:
		return null
	var puppet := slot.get_node_or_null("CommanderPuppet") as Control
	return puppet if puppet and puppet.is_visible_in_tree() else slot

func say(card: Control, commander: String, text: String, extra: Dictionary = {}) -> void:
	var entry := {"id": "portrait_test", "team": 0 if commander == "puddifoot" else 1, "commander": commander, "intercepted": commander == "rook",
		"announcer": false, "text": text, "audio_s": GibberishVoice.seconds_for(text), "priority": 2, "deed": "kill_head"}
	entry.merge(extra, true)
	card.call("enqueue", entry)

func run() -> void:
	timeout_sec = 600.0
	await _size_and_place()
	await _mouth_and_moods()

# ---- 1-3 size, place, the score sheet ------------------------------------------------------------------

func _size_and_place() -> void:
	var was := root.size
	var small: Array = []
	var bad: Array = []
	var sheet_bad: Array = []
	var shares: Array = []
	_voice_on()
	await boot(4)
	await sim_seconds(0.5)
	var card := card_of()
	var hud := main_node.get_node_or_null("HUD")
	var touch := main_node.get_node_or_null("TouchControls") as TouchControls
	if card == null or hud == null:
		check("a card to measure", false, "no card or HUD")
		await unboot()
		return
	for s: Array in SCREENS:
		var label: String = s[0]
		root.size = s[1]
		if s[2] and touch:
			touch._activate()
			touch._relayout()
		await frames(3)
		for who: String in COMMANDERS:
			say(card, who, "The tide is ours, and the bath is warm: tell them nothing, %s!" % label)
			for f in 40:
				await frames(1)
				if card.is_visible_in_tree():
					break
			await frames(2)
			var canvas := root.get_visible_rect().size
			var p := shown_portrait(card)
			if p == null or not card.is_visible_in_tree():
				bad.append("%s %s: no portrait shown" % [label, who])
				continue
			var rect := p.get_global_rect()
			shares.append(rect.size.y / canvas.y)
			if rect.size.y < SHARE * canvas.y:
				small.append("%s %s: %.0f px of %.0f (%.1f %%)" % [label, who, rect.size.y, canvas.y, 100.0 * rect.size.y / canvas.y])
			var box := Rect2(canvas * 0.5 - canvas * BOX * 0.5, canvas * BOX)
			var hits: Array = []
			if rect.intersects(box):
				hits.append("aim box %s" % str(box))
			if not Rect2(Vector2.ZERO, canvas).encloses(rect):
				hits.append("off the screen")
			for b: Array in _blocks(hud, touch if s[2] else null):
				if (b[1] as Rect2).intersects(rect):
					hits.append(str(b[0]))
			if not hits.is_empty():
				bad.append("%s %s: portrait %s meets %s" % [label, who, str(rect), ", ".join(hits)])
			card.set("queue", [])
			card.set("current", {})
			card.visible = false
			await frames(2)
	# 3: the score sheet, at 16:9
	root.size = Vector2i(1280, 720)
	await frames(3)
	var board := hud.get("scoreboard") as Control
	if board == null:
		sheet_bad.append("no scoreboard")
	else:
		if card.get_parent() == board.get_parent() and card.get_index() > board.get_index():
			sheet_bad.append("the card (child %d) draws over the scoreboard (child %d)" % [card.get_index(), board.get_index()])
		say(card, "puddifoot", TALK)
		await frames(3)
		Input.action_press("scoreboard")
		for f in 6:
			await frames(1)
			var p := shown_portrait(card)
			if board.visible and p and p.is_visible_in_tree():
				sheet_bad.append("frame %d: the portrait shows on the open sheet" % f)
				break
		Input.action_release("scoreboard")
		await frames(3)
	root.size = was
	shares.sort()
	metric("portrait_min_share_of_height", shares[0] if not shares.is_empty() else 0.0)
	check("the speaking commander's portrait is at least %d %% of the screen height on every screen (%s); smallest %.1f %%" % [int(SHARE * 100.0),
		", ".join(SCREENS.map(func(s: Array) -> String: return s[0])), 100.0 * (shares[0] if not shares.is_empty() else 0.0)],
		small.is_empty() and shares.size() == SCREENS.size() * COMMANDERS.size(), str(small.slice(0, 3)))
	check("the portrait never meets the aim box (20 %% x 30 %%), a HUD block, the minimap or a touch button, and stays on the screen", bad.is_empty() and not shares.is_empty(),
		str(bad.slice(0, 3)))
	check("the card is drawn under the score sheet and the portrait is hidden while the sheet is open (the layering bug)", sheet_bad.is_empty(), str(sheet_bad))
	await unboot()

## Every rect the portrait must stay clear of (as tests/suites/commander_voice.gd _layout, plus the touch buttons when on)
func _blocks(hud: Node, touch: TouchControls) -> Array:
	var out: Array = []
	for path in ["TopBanner", "KillFeed", "BottomLeft", "BottomRight", "BottomCenter", "Announcer", "ZoneStatus", "RespawnLabel", "ReloadLabel", "SquadLine"]:
		var c := hud.get_node_or_null(path) as Control
		if c and c.is_visible_in_tree():
			out.append([path, c.get_global_rect()])
	var feel := main_node.get_node_or_null("FeelLayer")
	var minimap: Control = feel.get("minimap") as Control if feel else null
	if minimap and minimap.is_visible_in_tree():
		out.append(["Minimap", minimap.get_global_rect()])
	if touch and touch.active:
		for key: StringName in touch.controls:
			var centre: Vector2 = touch.controls[key]["centre"]
			var radius: float = touch.controls[key]["radius"]
			out.append(["touch " + key, Rect2(centre - Vector2(radius, radius), Vector2(radius, radius) * 2.0)])
	return out

# ---- 4-5 the mouth, the blink, the moods ---------------------------------------------------------------

func _mouth_and_moods() -> void:
	_voice_on()
	await boot(5)
	await sim_seconds(0.5)
	var card := card_of()
	var slot: Control = card.get("portrait") as Control if card else null
	var puppet := slot.get_node_or_null("CommanderPuppet") as Control if slot else null
	if puppet == null:
		check("the mouth flaps while the voice plays and rests when it stops", false, "no puppet on the card")
		check("the eyes blink", false, "no puppet")
		check("6 moods a commander, each with its prop gag node that draws", false, "no puppet")
		check("every moment and every deed maps to one of the 6 moods (one table)", false, "no portrait_moods.gd")
		await unboot()
		return
	var voice := voice_node()
	var player: AudioStreamPlayer = voice.get("audio") as AudioStreamPlayer if voice else null
	say(card, "puddifoot", TALK)
	for f in 40:
		await frames(1)
		if card.is_visible_in_tree():
			break
	var audio_s := GibberishVoice.seconds_for(TALK)
	var line: Dictionary = card.get("current")
	var hold_s := float(line.get("hold_s", 0.0))
	var open_while := 0
	var frames_while := 0
	var open_after := 0
	var frames_after := 0
	var played := 0
	var spaces_shut := 0
	var spaces := 0
	var changes0 := int(puppet.get("mouth_changes"))
	var blinks0 := int(puppet.get("blinks"))
	while not line.is_empty() and float(line.get("seen_s", 0.0)) < hold_s - 0.05:
		await frames(1)
		var t := float(line.seen_s)
		var mouth := int(puppet.get("mouth"))
		if t < audio_s - 0.05:
			frames_while += 1
			open_while += int(mouth > 0)
			played += int(player != null and player.playing)
			var i := clampi(int(t / audio_s * TALK.length()), 0, TALK.length() - 1)
			if TALK[i] == " ":
				spaces += 1
				spaces_shut += int(mouth == 0)
		elif t > audio_s + 0.05:
			frames_after += 1
			open_after += int(mouth > 0)
	var changes := int(puppet.get("mouth_changes")) - changes0
	print("INFO  mouth: audio %.2f s, hold %.2f s; open %d of %d frames while the voice plays (player playing %d), %d changes; open %d of %d after; shut on %d of %d space frames" % [
		audio_s, hold_s, open_while, frames_while, played, changes, open_after, frames_after, spaces_shut, spaces])
	metric("mouth_open_share_while_voice", float(open_while) / maxf(1.0, frames_while))
	check("the mouth flaps while the voice plays (open %d of %d frames, %d shape changes for %d characters) and rests once it has ended (open %d of %d frames after)" % [
		open_while, frames_while, changes, TALK.length(), open_after, frames_after],
		frames_while > 60 and open_while > frames_while * 0.4 and open_while < frames_while * 0.95 and changes >= TALK.length() / 4
		and frames_after > 5 and open_after == 0 and spaces > 0 and spaces_shut == spaces,
		"spaces shut %d of %d" % [spaces_shut, spaces])
	var blinks := int(puppet.get("blinks")) - blinks0
	check("the eyes blink while the commander speaks (%d blinks in %.1f s)" % [blinks, hold_s], blinks >= 1 and hold_s > 4.0)
	# 5: the moods and their gags
	var moods_script := sc("portrait_moods")
	var gag_table: Dictionary = moods_script.get_script_constant_map().get("GAG", {}) if moods_script else {}
	var bad: Array = []
	var squeaks := 0
	for who: String in COMMANDERS:
		say(card, who, TALK + " " + TALK)
		for f in 30:
			await frames(1)
		for mood: String in MOODS:
			slot.call("show_speaker", who, 0 if who == "puddifoot" else 1, mood)
			await frames(20)
			var gag := puppet.get_node_or_null("Gag_" + mood) as Control
			var want := str((gag_table.get(who, {}) as Dictionary).get(mood, ""))
			if gag == null or not gag.is_visible_in_tree() or want == "" or str(gag.get("kind")) != want or int(gag.get("drawn")) < 5:
				bad.append("%s %s: gag %s kind %s drawn %s" % [who, mood, gag != null and gag.is_visible_in_tree(), gag.get("kind") if gag else "-", gag.get("drawn") if gag else "-"])
			var others := 0
			for m: String in MOODS:
				var g := puppet.get_node_or_null("Gag_" + m) as Control
				others += int(m != mood and g != null and g.visible)
			if others > 0:
				bad.append("%s %s: %d other gags shown" % [who, mood, others])
			if who == "puddifoot" and mood == "smug":
				await frames(60)
				squeaks = int(gag.get("squeaks")) if gag else 0
		card.set("queue", [])
	check("6 moods a commander, each with its own prop gag node that draws while its mood is up (12 gags; the duck squeaked %d times)" % squeaks,
		bad.is_empty() and squeaks >= 1, str(bad.slice(0, 3)))
	var unmapped: Array = []
	var table := moods_script.get_script_constant_map() if moods_script else {}
	for moment: String in CommanderLines.MOMENTS:
		if not (table.get("MOMENT_MOOD", {}) as Dictionary).get(moment, "") in MOODS:
			unmapped.append(moment)
	for deed: String in DeedLines.DEEDS:
		if not (table.get("DEED_MOOD", {}) as Dictionary).get(deed, "") in MOODS:
			unmapped.append(deed)
	for moment: String in [DeedLines.FEUD_GLOAT, DeedLines.FEUD_GRUMBLE]:
		if not (table.get("MOMENT_MOOD", {}) as Dictionary).get(moment, "") in MOODS:
			unmapped.append(moment)
	var used := {}
	for d: String in ["MOMENT_MOOD", "DEED_MOOD"]:
		for k: String in (table.get(d, {}) as Dictionary):
			used[table[d][k]] = true
	check("every moment and every deed maps to one of the 6 moods in one table, and every mood is used (%d of 6)" % used.size(),
		moods_script != null and unmapped.is_empty() and used.size() == 6, str(unmapped.slice(0, 5)))
	await _mood_reads(slot, puppet)
	await unboot()

# ---- 7-8 a mood reads from the corner of the eye: a big gag and its own head motion (2026-11-26) -------------
# The pixel bar (any two moods of one commander differ in >= 15 % of the portrait's pixels) needs a GPU:
# tools/portrait_mood_diff.gd checks it in a headless mutter.

## The gag of each mood covers >= GAG_SHARE of the portrait's height in its still pose (t = STILL_T s after it popped in)
const GAG_SHARE: float = 0.25
const STILL_T: float = 1.0

func _mood_reads(slot: Control, puppet: Control) -> void:
	var small: Array = []
	var smallest := INF
	var smallest_at := ""
	var off_card: Array = []
	var motion_bad: Array = []
	for who: String in COMMANDERS:
		for mood: String in MOODS:
			slot.call("show_speaker", who, 0 if who == "puddifoot" else 1, mood)
			if puppet.has_method("pose_still"):
				puppet.call("pose_still", STILL_T)
			await frames(2)
			var gag := puppet.get_node_or_null("Gag_" + mood) as Control
			var ext: Rect2 = gag.call("extent") if gag and gag.has_method("extent") else Rect2()
			var card := Rect2(Vector2.ZERO, puppet.size).grow(ON_CARD_SLACK)
			if ext.has_area() and not card.encloses(ext):
				off_card.append("%s %s %s" % [who, mood, str(ext)])
			var share := ext.size.y / maxf(puppet.size.y, 1.0)
			if share < smallest:
				smallest_at = "%s %s" % [who, mood]
			smallest = minf(smallest, share)
			if share < GAG_SHARE:
				small.append("%s %s %.0f %%" % [who, mood, share * 100.0])
			var why := _motion_miss(puppet, who, mood)
			if why != "":
				motion_bad.append("%s %s: %s" % [who, mood, why])
	print("INFO  gag height share: smallest %.1f %% (%s)" % [smallest * 100.0, smallest_at])
	metric("gag_min_share_of_height", smallest)
	check("each mood's prop gag covers at least %d %% of the portrait's height (smallest %.1f %%)" % [int(GAG_SHARE * 100.0), smallest * 100.0],
		small.is_empty(), str(small.slice(0, 4)))
	check("each mood moves its own way: furious shakes, panicking wobbles, plotting leans in, proud bounces, sulking sags",
		motion_bad.is_empty(), str(motion_bad.slice(0, 4)))
	check("each mood's prop gag stays on the card (inside the portrait's rect + %.0f px)" % ON_CARD_SLACK,
		off_card.is_empty(), str(off_card.slice(0, 4)))
	_backdrop_on_card()
	_mask_edges(puppet)
	if puppet.has_method("release_still"):
		puppet.call("release_still")

## Agent 5 (r2 sheets): plotting's telescope ran off the card's top-right corner, and the backdrop showed under the
## card's bottom edge (the rig oval runs past the crop). A gag's drawn extent and the backdrop's outline stay on the card.
const ON_CARD_SLACK: float = 1.0
func _backdrop_on_card() -> void:
	var bd: Script = load(DIR + "portrait_backdrop.gd")
	var out: Array = []
	for who: String in COMMANDERS:
		var ov: PackedVector2Array = bd.call("oval", PortraitPuppet.RIG[who])
		var box := Rect2(ov[0], Vector2.ZERO)
		for p in ov:
			box = box.expand(p)
		print("INFO  %s backdrop outline %s, crop %s" % [who, str(box), str(PortraitPuppet.CROP_SIZE)])
		if ov.size() < 8 or not Rect2(Vector2.ZERO, PortraitPuppet.CROP_SIZE).grow(0.01).encloses(box):
			out.append("%s %s" % [who, str(box)])
	check("the mood backdrop stays inside the portrait's crop (none under the card's frame)", out.is_empty(), str(out))

## Main's LOOK item 3 (r1): the backdrop showed 5 px stair steps round the hat, where the figure's mask meets it. The
## mask's visible edge (its 0.5 alpha line) may stray from the figure outline by at most MASK_STEP screen px on the
## sheet at 2x (the card's own scale x 2). Precondition: the mask has an edge (crossings > 0) for both commanders.
const MASK_STEP: float = 2.0
func _mask_edges(puppet: Control) -> void:
	var bd: Script = load(DIR + "portrait_backdrop.gd")
	if bd == null or not bd.has_method("mask_edge_error") or not puppet.has_method("crop_xf"):
		check("the figure mask's edge strays at most %.0f px from the outline at 2x (no stair steps)" % MASK_STEP, false,
			"no mask_edge_error in portrait_backdrop.gd")
		return
	var px: float = (puppet.call("crop_xf") as Transform2D).get_scale().x * puppet.get_global_transform_with_canvas().get_scale().x * 2.0
	var worst := 0.0
	var notes: Array = []
	for who: String in COMMANDERS:
		var rig: Dictionary = PortraitPuppet.RIG[who]
		var tex := (load(rig.body) as Texture2D).get_size()
		var err: float = bd.call("mask_edge_error", who, rig, tex)
		worst = maxf(worst, err * px)
		notes.append("%s %.2f src px = %.2f px at 2x" % [who, err, err * px])
	print("INFO  mask edge: %s (2x px per source px %.2f)" % [", ".join(notes), px])
	metric("mask_edge_px_2x", worst)
	check("the figure mask's edge strays at most %.0f px from the outline at 2x (no stair steps; worst %.2f px)" % [MASK_STEP, worst],
		worst > 0.0 and worst <= MASK_STEP, str(notes))

## Samples the head's transform over 2.5 s of the mood (the puppet's own clocks, set directly) and returns why the
## mood's motion is missing, or "". Units are source pixels of the 230 x 307 painting (the puppet shows ~0.47 px each).
func _motion_miss(puppet: Control, who: String, mood: String) -> String:
	var rig: Dictionary = PortraitPuppet.RIG[who]
	var top: Vector2 = rig.hat_top
	var xs: Array = []
	var ys: Array = []
	var rots: Array = []
	var scales: Array = []
	for i in 151:
		var t := 0.05 + i / 60.0
		puppet.set("_clock", t)
		puppet.set("_mood_t", t)
		var xf: Transform2D = puppet.call("head_xf")
		var p := xf * top
		xs.append(p.x)
		ys.append(p.y)
		rots.append(rad_to_deg(xf.get_rotation()))
		scales.append(xf.get_scale().x)
	var turns := func(a: Array) -> int: # direction changes of a sampled curve (a step under 0.01 px is flat)
		var n := 0
		var last := 0.0
		for i in range(1, a.size()):
			var d: float = a[i] - a[i - 1]
			if absf(d) < 0.01:
				continue
			if last != 0.0 and signf(d) != signf(last):
				n += 1
			last = d
		return n
	var p2p := func(a: Array) -> float: return float(a.max()) - float(a.min())
	match mood:
		"furious": # a head shake: side to side >= 10 px, >= 3 times a second
			if p2p.call(xs) < 10.0 or turns.call(xs) < 14:
				return "shake x %.1f px, %d turns" % [p2p.call(xs), turns.call(xs)]
		"panicking": # a wobble: the head rocks >= 12 degrees, >= 2 times a second
			if p2p.call(rots) < 12.0 or turns.call(rots) < 9:
				return "wobble %.1f deg, %d turns" % [p2p.call(rots), turns.call(rots)]
		"plotting": # a slow lean in: the head grows >= 8 % over the first 1.5 s and keeps it
			var grow := float(scales[90]) / float(scales[0])
			if grow < 1.08 or float(scales[150]) < float(scales[90]) - 0.01:
				return "lean %.3f" % grow
		"proud": # a bounce: up and down >= 10 px, >= 4 bounces in 2.5 s
			if p2p.call(ys) < 10.0 or turns.call(ys) < 8:
				return "bounce y %.1f px, %d turns" % [p2p.call(ys), turns.call(ys)]
		"sulking": # a sag: the head ends >= 12 px lower than it starts and does not bounce back
			if float(ys[150]) - float(ys[0]) < 12.0 or turns.call(ys) > 3:
				return "sag %.1f px, %d turns" % [float(ys[150]) - float(ys[0]), turns.call(ys)]
	return ""
