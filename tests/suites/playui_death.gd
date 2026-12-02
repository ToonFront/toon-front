extends "res://tests/lib/test_case.gd"
# Lane playui, item 1 (play-test 1, "major overlap in UI elements once you're dead and waiting to respawn"): in every
# frame from the player's death to its respawn no two panels on screen meet, and each stays on the screen. The panels
# are read from the live tree (tests/lib/ui_rects.gd), not from a list of names. Deaths: killed with the killcam run to
# its end, killed and the killcam skipped at once, a fall (no killer). Each with a busy screen: a flag line, the final
# stand line, a commander's card, a full kill feed, a reload in progress, a tool press refused, a streak banner up.
const Ui := preload("res://tests/lib/ui_rects.gd")

const Busy := preload("res://tests/lib/death_busy.gd")

var seen := {} # pair -> {frames, worst, phase}
var offs := {}
var undeclared := {}
var frames_looked := 0
var phases := {}
var tops_seen := {}
var line_bad := 0
var line_frames := 0
var heads_met := {} # P10: a roster head over a flag badge -> frames
var bad_texts := {} # P7: a countdown that prints inf, nan or a negative number
var bad_number: RegEx = RegEx.create_from_string("(?i)(\\binf\\b|\\bnan\\b|(^|\\s)-+\\d)")
# P5: the KO mark as the base tree draws it (ac27a6a, 1280x720, measured by this suite on it): place, size, colour, time
const KO_PLACE := Vector2(640.0, 360.0)
const KO_RING := [30.24, 5.4, 25.0] # radius, width, half angle
const KO_TICK := [30.24, 41.76, 6.48] # from, to, width
const KO_COLOUR := Color(1.0, 0.82, 0.25)
const KO_WORD := [46, 54.0] # type size, its left edge

func run() -> void:
	timeout_sec = 900.0
	var wide := Vector2i(1280, 720)
	for spec: Array in [["killcam", wide, ""], ["skip", wide, ""], ["fall", wide, ""], ["skip", Vector2i(1366, 768), ""],
			["skip", Vector2i(1024, 768), ""], ["killcam", Vector2i(1024, 768), ""], ["skip", wide, "beginner"], ["killcam", wide, "beginner"],
			["skip", wide, "escort"], ["fall", wide, "siege"], ["skip", wide, "siege"], ["killcam", wide, "siege"]]:
		seen = {}
		offs = {}
		undeclared = {}
		frames_looked = 0
		phases = {}
		tops_seen = {}
		line_bad = 0
		line_frames = 0
		bad_texts = {}
		heads_met = {}
		root.size = spec[1]
		await frames(2)
		await _death(spec[0], spec[2])
		var label := "%s%s at %dx%d" % [spec[2] + " " if spec[2] != "" else "", spec[0], spec[1].x, spec[1].y]
		for k in seen:
			print("  overlap ", k, "  frames %d  worst %s  first %s" % [seen[k].frames, seen[k].worst, seen[k].phase])
		for k in offs:
			print("  off screen ", k, "  frames %d  rect %s  first %s" % [offs[k].frames, offs[k].worst, offs[k].phase])
		for k in undeclared:
			print("  undeclared full-screen drawer ", k)
		print("  phases ", phases, "")
		for k in tops_seen:
			print("  top ", k, " ", tops_seen[k])
		# the subject ran: the role row and the respawn line showed, and the killcam did where it should
		check("death %s: the death screen ran (%d frames, row %d, killcam %d, KO mark %d)" % [label, frames_looked, phases.get("row", 0), phases.get("killcam", 0), phases.get("ko", 0)],
			frames_looked > 200 and phases.get("row", 0) > 60 and ((phases.get("killcam", 0) > 60) == (spec[0] == "killcam")) and phases.get("ko", 0) > 10)
		check("death %s: no two panels meet (%d pairs)" % [label, seen.size()], seen.is_empty(), str(seen.keys()).left(500))
		check("death %s: every panel stays on screen (%d off)" % [label, offs.size()], offs.is_empty(), str(offs.keys()).left(300))
		check("death %s: every full-screen drawer says where it draws (%d silent)" % [label, undeclared.size()], undeclared.is_empty(), str(undeclared.keys()).left(300))
		check("death %s: the line naming the killer %s (%d of %d frames wrong)" % [label, "never shows" if spec[0] == "fall" else "is up from 3 frames after the death to the respawn", line_bad, line_frames],
			line_bad == 0 and line_frames > 200)
		check("death %s: no roster head meets a flag badge (%d pairs)" % [label, heads_met.size()], heads_met.is_empty(), str(heads_met).left(300))
		check("death %s: no text prints inf, nan or a negative (%d)" % [label, bad_texts.size()], bad_texts.is_empty(), str(bad_texts.keys()).left(300))
	root.size = wide
	await frames(2)
	for left: float in [INF, -INF, NAN, -3.0]:
		var told := SiegeView.banner_text({"phase": 0, "wave": 1, "tier": 0, "left": left, "round": 1, "pot": 0, "revives": 0})
		check("the siege banner with %s s left prints no inf, nan or negative" % left, bad_number.search(told) == null, told)
	await _alive("escort")
	await _alive("siege")
	await _ko_same()

## P4: alive, the escort clock and the siege banner meet no other panel, and the escort's flag badges are up
func _alive(room: String) -> void:
	var d := await Busy.start(self, room, 4)
	var p: Player = d.p
	var hud: HUD = main_node.get_node("HUD")
	var mode: Object = gm.mode
	var mine: Array = hud.find_children("Escort*", "Label", true, false)
	for view in main_node.find_children("*", "SiegeView", true, false):
		mine.append(view.get("_banner"))
	check("alive %s: its banner is there" % room, mine.size() >= 1, str(mine))
	for phase in (["setup", "push"] if room == "escort" else ["prep"]):
		if phase == "push":
			mode.set("phase_time", 1000.0)
			await sim_seconds(0.5)
		var met := {}
		var looked := 0
		var flags := 0
		var heads := {}
		var most := 0
		var told := {}
		for i in 240:
			if i % 120 == 0:
				Busy.busy(self, p, d.foe)
			await frames(1)
			if p.health_component.is_dead:
				break
			looked += 1
			told[" / ".join(mine.map(func(l: Label) -> String: return l.text.replace("\n", " / ")))] = true
			most = maxi(most, _heads(hud, heads))
			var badges := hud.get_node("TopBanner/FlagsContainer") as Control
			flags += 1 if badges.is_visible_in_tree() and not Ui.culled(badges) else 0
			var canvas := root.get_visible_rect().size
			var r := Ui.conflicts(Ui.visible_panels(main_node, canvas).items, canvas)
			for h: Dictionary in r.hit:
				if mine.has(h.a.node) or mine.has(h.b.node):
					var other: Node = h.b.node if mine.has(h.a.node) else h.a.node
					met[str(main_node.get_path_to(other))] = h.cut
			for o: Dictionary in r.off:
				if mine.has(o.node):
					met["the screen's edge"] = o.rect
		print("  alive %s %s: %s rect %s" % [room, phase, told.keys().slice(0, 2), mine.map(Ui.text_rect)])
		check("alive %s %s: its banner meets no panel (%d frames)" % [room, phase, looked], looked > 120 and met.is_empty(), str(met).left(400))
		check("alive %s %s: no roster head meets a flag badge (%d drawn at most)" % [room, phase, most], most > 0 and heads.is_empty(), str(heads).left(300))
		if room == "escort":
			check("alive %s %s: the flag badges are up (%d of %d frames)" % [room, phase, flags, looked], flags == looked and looked > 120)
	await Busy.stop(self)

## P5: the KO mark of a kill scored while dead: the numbers of the base, frame by frame, and the same as alive
func _ko_same() -> void:
	var d := await Busy.start(self, "", 4)
	var p: Player = d.p
	var mark: KillMarker = (main_node.get_node("HUD") as HUD).kill_marker
	var curves := []
	for dead in [false, true]:
		if dead:
			p.health_component.take_damage(1000.0, false, null, body_point(p))
			await frames(20)
		check("KO mark: the player is %s" % ("dead" if dead else "alive"), p.health_component.is_dead == dead)
		mark.flash()
		var curve := []
		for i in 70:
			var at := mark.get_global_transform().origin
			curve.append([snappedf(mark.modulate.a, 0.01) if mark.is_showing() else 0.0, snappedf(mark.scale.x, 0.01), at, Ui.alpha_of(mark) == mark.modulate.a and mark.is_visible_in_tree() and not Ui.culled(mark)])
			await frames(1)
		curves.append(curve)
		var who := "dead" if dead else "alive"
		var h := mark.get_viewport_rect().size.y
		var g := KillMarker.geometry(h)
		var up := curve.filter(func(c: Array) -> bool: return c[0] > 0.0).size()
		var full := curve.filter(func(c: Array) -> bool: return c[0] >= 0.99).size()
		print("  KO mark %s: at %s up %d full %d scale0 %s scale10 %s ring %s tick %s word %d %s" % [who, curve[0][2], up, full, curve[0][1], curve[10][1], g.arcs[0], g.ticks[0], mark.word_px(h), mark.word_rect(h)])
		check("KO mark %s: its place is the base's in every frame" % who, curve.all(func(c: Array) -> bool: return (c[2] as Vector2).is_equal_approx(KO_PLACE) and c[3]), str(curve[0]))
		check("KO mark %s: its size is the base's" % who, g.arcs.size() == 4 and g.ticks.size() == 4
			and is_equal_approx(g.arcs[0][2], KO_RING[0]) and is_equal_approx(g.arcs[0][3], KO_RING[1]) and is_equal_approx(g.arcs[0][1], KO_RING[2])
			and is_equal_approx((g.ticks[0][0] as Vector2).length(), KO_TICK[0]) and is_equal_approx((g.ticks[0][1] as Vector2).length(), KO_TICK[1]) and is_equal_approx(g.ticks[0][2], KO_TICK[2])
			and mark.word_px(h) == KO_WORD[0] and is_equal_approx(mark.word_rect(h).position.x, KO_WORD[1]) and mark.word == "KO!"
			and is_equal_approx(curve[0][1], 1.45) and is_equal_approx(curve[10][1], 1.0), str(g))
		check("KO mark %s: its colour is the base's" % who, KillMarker.COLOR.is_equal_approx(KO_COLOUR) and KillMarker.OUTLINE_COLOR.is_equal_approx(Color(0, 0, 0, 0.6))
			and Color(mark.modulate, 1.0).is_equal_approx(Color.WHITE) and mark.self_modulate.is_equal_approx(Color.WHITE))
		check("KO mark %s: its time is the base's (full %d, up %d frames)" % [who, full, up], absi(full - 37) <= 2 and absi(up - 57) <= 2)
		await frames(10)
	var same := true
	for i in 70:
		same = same and curves[0][i][0] == curves[1][i][0] and curves[0][i][1] == curves[1][i][1] and curves[0][i][2] == curves[1][i][2]
	check("KO mark: dead and alive are the same frame by frame", same)
	await Busy.stop(self)

func _death(kind: String, room: String) -> void:
	var d := await Busy.start(self, room, 4)
	var p: Player = d.p
	var foe: BaseCharacter = d.foe
	var hud: HUD = main_node.get_node("HUD")
	Busy.busy(self, p, foe)
	await frames(2)
	if room == "siege" and kind == "killcam": # before its horde: the killcam is the same for a crew mate's shot
		foe = team_units(p.team).filter(func(u: BaseCharacter) -> bool: return u != p)[0]
		place(foe, p.global_position - p.global_transform.basis.z * 12.0, rad_to_deg(p.rotation.y) + 180.0)
		await sim_seconds(1.0)
	var killer: BaseCharacter = foe if kind != "fall" else null
	p.health_component.take_damage(1000.0, false, killer, body_point(p))
	var killcam := Busy.killcam(self)
	var busied := 0.0
	var t := 0.0
	var kos := [0.5, 1.6, 3.4, 6.0] # s after the death: a kill of the dead player's comes in
	var seen_safety := false
	for i in 60 * (6 if room == "siege" and kind != "killcam" else 12):
		await frames(1)
		if not p.health_component.is_dead:
			break
		t += TICK
		if kind == "skip" and killcam and killcam.active:
			killcam.finish(true)
			await frames(1)
			if not p.health_component.is_dead: break
		if kind == "killcam" and killcam and killcam.active and not seen_safety and t > 1.4:
			seen_safety = true
			Busy.safety(self, foe)
		busied += TICK
		if busied > 2.6: # the fight goes on while the player is down
			busied = 0.0
			Busy.busy(self, p, foe)
		if not kos.is_empty() and t > kos[0]:
			kos.pop_front()
			Busy.ko(self, p, 1)
			await frames(1)
			Busy.ko(self, p, 1) # the second of a pair: the streak banner, over the KO mark
			await frames(1) # a kill made here falls between the frame's _process and its drawing; in play it is in the physics step
			if not p.health_component.is_dead: break
		if i >= 3:
			_look(killcam, p, hud)
			_line(hud, p, killer)
	await Busy.stop(self)

## P1: the line that names the killer is on screen from 3 frames after the death to the respawn; none for a fall
func _line(hud: HUD, p: Player, killer: BaseCharacter) -> void:
	var row := hud.get_node_or_null("RoleRow") as RoleRow
	var line: Label = row.killer_line if row else null
	var on := line != null and line.is_visible_in_tree() and not Ui.culled(line) and Ui.alpha_of(line) > 0.9 and line.text.contains("Their kit: ") \
		and (killer == null or not line.text.contains(killer.character_name))
	if on != (killer != null):
		line_bad += 1
	line_frames += 1

## P10: what the heads row draws never meets a flag badge on screen; what is on screen is read, not a list
func _heads(hud: HUD, into: Dictionary) -> int:
	var row := hud.get_node("TopBanner/RosterHeads") as Control
	var flags := hud.get_node("TopBanner/FlagsContainer") as Control
	if not row.is_visible_in_tree() or Ui.culled(row) or not flags.is_visible_in_tree() or Ui.culled(flags):
		return 0
	var rects: Array = row.call("drawn_rects")
	for badge: Control in flags.get_children():
		for r: Rect2 in rects:
			if badge.is_visible_in_tree() and r.intersects(badge.get_global_rect()):
				var key := "head %s x %s %s" % [r, badge.name, badge.get_global_rect()]
				into[key] = into.get(key, 0) + 1
	return rects.size()

func _look(killcam: Killcam, p: Player, hud: HUD) -> void:
	frames_looked += 1
	var canvas := root.get_visible_rect().size
	var got := Ui.visible_panels(main_node, canvas)
	for it: Dictionary in got.items:
		if it.node is Label and bad_number.search((it.node as Label).text) != null:
			bad_texts["%s: %s" % [main_node.get_path_to(it.node), (it.node as Label).text]] = true
	var phase := "killcam" if killcam and killcam.active else "down"
	phases[phase] = phases.get(phase, 0) + 1
	_heads(hud, heads_met)
	var row := hud.get_node_or_null("RoleRow") as Control
	if row and row.is_visible_in_tree():
		phases["row"] = phases.get("row", 0) + 1
	if hud.kill_marker.is_showing() and hud.visible:
		phases["ko"] = phases.get("ko", 0) + 1
	var at := "%s %.1f s left" % [phase, gm.respawn_time_left(p)]
	for it: Dictionary in got.items:
		var name := str(main_node.get_path_to(it.top))
		tops_seen[name] = (tops_seen[name] as Rect2).merge(it.rect) if tops_seen.has(name) else it.rect
	for c: Node in got.undeclared:
		undeclared[str(main_node.get_path_to(c))] = true
	var r := Ui.conflicts(got.items, canvas)
	for h: Dictionary in r.hit:
		var key := "%s x %s" % [main_node.get_path_to(h.a.top), main_node.get_path_to(h.b.top)] # one line a pair of owners
		if h.a.top == h.b.top:
			key = "%s x %s" % [main_node.get_path_to(h.a.node), main_node.get_path_to(h.b.node)]
		if not seen.has(key):
			seen[key] = {"frames": 0, "worst": h.cut.size, "phase": at}
		seen[key].frames += 1
	for o: Dictionary in r.off:
		var key := str(main_node.get_path_to(o.node))
		if not offs.has(key):
			offs[key] = {"frames": 0, "worst": o.rect, "phase": at}
		offs[key].frames += 1
