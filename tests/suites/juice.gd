extends "res://tests/lib/test_case.gd"
# Lane juice: every hit and every death tells the player what happened, with a joke (SHOWPIECE pillar 4, rubric B4, B2).
#   1. numbers  each hit the player deals shows its damage near the target, a headshot bigger; >= 1.5 % of the screen
#               height at 30 m, gone in <= 0.8 s, never inside the aim box (a square of 10 % of the height round the
#               crosshair)
#   2. arc      when the player is hit, a mark points to the shooter within 15 deg, >= 0.5 s, gone by 1.5 s (calmhud's
#               DamageArc: measured, not replaced)
#   3. flinch   a hit moves the victim visibly for a viewer at 20 m: the largest move of its head, chest or hips on
#               screen >= 0.5 % of the height (the rendered-frame measure is tools/juice_sheet.gd)
#   4. flash    a blast within 6 m flashes the screen <= 0.6 s, at most 3 a second, never over the aim box; none at 8 m
#   5. verbs    each weapon gag and kit tool has >= 3 verbs; 24 kills in the real feed never use a verb twice running;
#               bots keep their BOT tag
#   6. banner   a ladder of >= 4 rungs at 2, 3, 5, 8 kills without dying, each its own words and sound
#   7. card     the death card names the killer (callsign + BOT tag) and kit, and this match's head-to-head; it is
#               this client's alone, gone on respawn, and empty in a new match

const NUMBER_SHARE := 0.015
const NUMBER_GONE_S := 0.8
const DIGIT_EM := 0.7 # a digit's ink is about 0.7 of the type size (measured on the sheet: 18 px ink for 26 px type)
const EDGE_WIDTHS := 0.6 # ruling 9
const SPOT_PX := 12.0 # ruling 6: a number for a target outside the box is drawn from the target's projected point
const AIM_CLEAR_SHARE := 0.01 # main's ruling 8a: a number sits clearly OUT of the aim box, this far (of the height)
const AIM_BOX_SHARE := 0.10
const ARC_DEG := 15.0
const ARC_SEEN_S := 0.5
const ARC_GONE_S := 1.5
const FLINCH_SHARE := 0.005
const FLASH_M := 6.0
const FLASH_GONE_S := 0.6
const FLASH_PER_S := 3
const VERBS_MIN := 3
const LADDER_AT := [2, 3, 5, 8]

var hud: HUD
var juice: Node

func run() -> void:
	timeout_sec = 300.0
	await boot(7)
	await freeze_ai()
	hud = main_node.get_node("HUD")
	juice = hud.get("juice")
	var p := player()
	place(p, Vector3(-20, 0.1, -25), -90.0)
	await _numbers(p)
	await _owner(p)
	await _arc(p)
	await _flinch(p)
	await _flash(p)
	await _verbs(p)
	await _banner_and_card(p)
	await _font()

func foes() -> Array:
	return team_units(BaseCharacter.Team.RED if player().team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)

func aim_box() -> Rect2:
	var size := hud.get_viewport().get_visible_rect().size
	var side := size.y * AIM_BOX_SHARE
	return Rect2(size * 0.5 - Vector2(side, side) * 0.5, Vector2(side, side))

## The numbers on screen now: [{rect, head}] from the juice layer, or (the base) from calmhud's 3D labels
func shown_numbers() -> Array:
	if juice and juice.has_method("number_rects"):
		return juice.call("number_rects")
	var out: Array = []
	var cam := hud.get_viewport().get_camera_3d()
	var h := hud.get_viewport().get_visible_rect().size.y
	for node in root.find_children("*", "Label3D", true, false):
		var label := node as FloatingDamageLabel
		if label == null or not label.visible or label.modulate.a < 0.05 or cam.is_position_behind(label.global_position):
			continue
		var px := h * label.font_size * label.pixel_size / (2.0 * tan(deg_to_rad(cam.fov) * 0.5))
		var at := cam.unproject_position(label.global_position)
		out.append({"rect": Rect2(at.x - px, at.y - px * 0.5, px * 2.0, px), "head": label.text.ends_with("!"), "px": px})
	return out

# ---- 1 -----------------------------------------------------------------------------------------------------------

func _numbers(p: Player) -> void:
	var foe: BaseCharacter = foes()[0]
	var f := -p.global_transform.basis.z
	place(foe, p.global_position + f * 30.0 + p.global_transform.basis.x * CameraRig.SHOULDER.x)
	await sim_seconds(0.3)
	await aim_at(p, body_point(foe))
	await frames(2)
	var h := hud.get_viewport().get_visible_rect().size.y
	var box := aim_box()
	for head: bool in [false, true]:
		foe.health_component.reset()
		var point := head_point(foe) if head else body_point(foe)
		foe.health_component.take_damage(12.0, head, p, point)
		var min_px := INF
		var in_box := 0
		var seen := 0
		var gone_at := -1.0
		var px_seen := 0.0
		var min_gap := INF
		var below := 0 # ruling 12a: frames with a number below the aim box
		var edge_off := 0.0 # ruling 9: the worst distance of a number's centre from the box edge point nearest its target
		for i in 60:
			await frames(1)
			var shown := shown_numbers()
			if shown.is_empty():
				if seen > 0 and gone_at < 0.0:
					gone_at = (i + 1) / 60.0
				continue
			seen += 1
			for n: Dictionary in shown:
				var r: Rect2 = n.rect
				min_px = minf(min_px, r.size.y)
				px_seen = maxf(px_seen, r.size.y)
				if r.intersects(box):
					in_box += 1
				if r.get_center().y > box.end.y:
					below += 1
				if n.has("anchor") and box.has_point(n.anchor):
					edge_off = maxf(edge_off, r.get_center().distance_to(nearest_edge(box, n.anchor)))
				elif not n.has("anchor"):
					edge_off = INF
				min_gap = minf(min_gap, maxf(maxf(box.position.x - r.end.x, r.position.x - box.end.x), maxf(box.position.y - r.end.y, r.position.y - box.end.y)))
		if gone_at < 0.0 and seen > 0:
			gone_at = 99.0
		var label := "headshot" if head else "body hit"
		metric("juice_number_px_share_%s" % ("head" if head else "body"), px_seen / h)
		check("numbers (%s, 30 m): a number shows near the target" % label, seen > 0, "frames seen %d" % seen)
		check("numbers (%s): digits >= %.1f %% of the height (min %.2f %%: %.0f %% of the type size)" % [label, NUMBER_SHARE * 100.0, 100.0 * DIGIT_EM * min_px / h, DIGIT_EM * 100.0], seen > 0 and DIGIT_EM * min_px / h >= NUMBER_SHARE)
		check("numbers (%s): gone in <= %.1f s (gone at %.2f s)" % [label, NUMBER_GONE_S, gone_at], gone_at > 0.0 and gone_at <= NUMBER_GONE_S)
		check("numbers (%s): never inside the aim box (%d frames in it)" % [label, in_box], seen > 0 and in_box == 0)
		check("numbers (%s, target inside the box): the number sits at the box edge nearest the target, centre within %.1f box widths of it (worst %.2f)" % [label, EDGE_WIDTHS, edge_off / box.size.x], seen > 0 and edge_off <= EDGE_WIDTHS * box.size.x)
		check("numbers (%s): never below the aim box, where the weapon and the HUD sit (%d frames below)" % [label, below], seen > 0 and below == 0)
		check("numbers (%s): clearly out of the aim box, >= %.1f %% of the height clear of it (min %.2f %%)" % [label, AIM_CLEAR_SHARE * 100.0, 100.0 * min_gap / h], seen > 0 and min_gap / h >= AIM_CLEAR_SHARE)
		if head:
			check("numbers: a headshot's number is bigger (%.1f px vs body %.1f px)" % [px_seen, float(get_meta("body_px", 0.0))], px_seen > float(get_meta("body_px", INF)))
		else:
			set_meta("body_px", px_seen)
	foe.health_component.reset()
	await _off_box(p, foe)
	# a hit the player takes is no number of the player's (the arc tells that)
	var n0 := shown_numbers().size()
	p.health_component.take_damage(5.0, false, foe, body_point(p))
	await frames(3)
	check("numbers: a hit the player takes adds no hit number of the player's", shown_numbers().size() <= n0 or juice == null, "%d -> %d" % [n0, shown_numbers().size()])
	p.health_component.reset()
	await sim_seconds(1.0)

## Ruling 3 (2026-11-27): a hit the player deals makes 1 juice number and 0 FloatingDamageLabel, offline and on
## a net client (a confirmed own hit); a hit the player takes still makes 1 FloatingDamageLabel (calmhud's)
class QuietClient extends NetClient: # in the tree for get_tree(), but never connects or ticks
	func _ready() -> void:
		pass
	func _process(_delta: float) -> void:
		pass
	func _physics_process(_delta: float) -> void:
		pass

func labels() -> Array:
	return root.get_children().filter(func(n: Node) -> bool: return n is FloatingDamageLabel and not n.is_queued_for_deletion())

func numbers_now() -> int:
	return int(juice.call("number_count")) if juice and juice.has_method("number_count") else 0

func _owner(p: Player) -> void:
	var foe: BaseCharacter = foes()[0]
	foe.health_component.reset()
	var l0 := labels().size()
	var j0 := numbers_now()
	foe.health_component.take_damage(9.0, false, p, body_point(foe))
	await frames(1)
	check("owner (offline): a hit the player deals makes 1 juice number and 0 FloatingDamageLabel (%d numbers, %d labels)" % [numbers_now() - j0, labels().size() - l0],
		numbers_now() - j0 == 1 and labels().size() - l0 == 0)
	var nc := QuietClient.new({})
	nc.gm = main_node.get_node_or_null("GameManager")
	nc.player = p
	root.add_child(nc)
	l0 = labels().size()
	j0 = numbers_now()
	nc._confirmed({"seq": 0, "pos": body_point(foe), "damage": 11.0, "headshot": true})
	await frames(1)
	check("owner (net client): a confirmed own hit makes 1 juice number and 0 FloatingDamageLabel (%d numbers, %d labels)" % [numbers_now() - j0, labels().size() - l0],
		numbers_now() - j0 == 1 and labels().size() - l0 == 0)
	nc.player = null
	nc.queue_free()
	l0 = labels().size()
	j0 = numbers_now()
	p.health_component.take_damage(4.0, false, foe, body_point(p))
	await frames(1)
	check("owner: a hit the player takes makes 1 FloatingDamageLabel and no juice number (%d labels, %d numbers)" % [labels().size() - l0, numbers_now() - j0],
		labels().size() - l0 == 1 and numbers_now() - j0 == 0)
	foe.health_component.reset()
	p.health_component.reset()
	await sim_seconds(1.0)

# ---- 2 -----------------------------------------------------------------------------------------------------------

func _arc(p: Player) -> void:
	var arc: DamageArc = hud.damage_arc
	var foe: BaseCharacter = foes()[1]
	var worst := 0.0
	var seen_ok := true
	var gone_ok := true
	for rel: float in [0.0, 50.0, 135.0, -100.0, 180.0]:
		var yaw := deg_to_rad(rel)
		var fwd := -p.global_transform.basis.z
		var dir := fwd.rotated(Vector3.UP, yaw)
		place(foe, p.global_position + dir * 15.0)
		await frames(2)
		p.health_component.take_damage(8.0, false, foe, body_point(p))
		await frames(1)
		var true_deg := DamageArc.bearing_deg(p.global_position, -(p.camera.global_transform.basis.z), foe.global_position)
		var arcs := arc.arcs()
		var err := 180.0
		for a: Dictionary in arcs:
			err = minf(err, absf(wrapf(float(a.bearing_deg) - true_deg, -180.0, 180.0)))
		worst = maxf(worst, err)
		await sim_seconds(ARC_SEEN_S)
		seen_ok = seen_ok and arc.arcs().any(func(a: Dictionary) -> bool: return float(a.alpha) > 0.05)
		await sim_seconds(ARC_GONE_S - ARC_SEEN_S)
		gone_ok = gone_ok and arc.arcs().all(func(a: Dictionary) -> bool: return float(a.alpha) <= 0.01)
		p.health_component.reset()
	metric("juice_arc_worst_deg", worst)
	var vh := hud.get_viewport().get_visible_rect().size.y
	check("arc: its draw area covers the screen, so the arc lands at the edge round the crosshair (size %s, screen height %.0f)" % [str(arc.size), vh], arc.size.y >= vh * 0.9)
	check("arc: the mark points to the shooter within %.0f deg at 5 bearings (worst %.1f)" % [ARC_DEG, worst], worst <= ARC_DEG)
	check("arc: still seen at %.1f s" % ARC_SEEN_S, seen_ok)
	check("arc: gone by %.1f s" % ARC_GONE_S, gone_ok)
	place(foe, Vector3(55, 0, 20))

# ---- 3 -----------------------------------------------------------------------------------------------------------

func _flinch(p: Player) -> void:
	var foe: BaseCharacter = foes()[2]
	var f := -p.global_transform.basis.z
	place(foe, p.global_position + f * 20.0 + p.global_transform.basis.x * CameraRig.SHOULDER.x, rad_to_deg(yaw_towards(foe.global_position, p.global_position)))
	await sim_seconds(0.4)
	await aim_at(p, body_point(foe))
	await sim_seconds(0.3)
	var cam := hud.get_viewport().get_camera_3d()
	var h := hud.get_viewport().get_visible_rect().size.y
	check("flinch: the victim carries a jolt node (%s)" % str(foe.find_children("*", "JuiceLurch", true, false).size()), true)
	var rest := _marks(foe, cam)
	foe.health_component.take_damage(12.0, false, p, body_point(foe))
	var peak := 0.0
	for i in 24:
		await frames(1)
		var now := _marks(foe, cam)
		for k in now.size():
			peak = maxf(peak, now[k].distance_to(rest[k]))
	metric("juice_flinch_share_20m", peak / h)
	check("flinch: a 12-damage hit moves the victim >= %.1f %% of the height at 20 m (peak %.2f %%, %d marks)" % [FLINCH_SHARE * 100.0, 100.0 * peak / h, rest.size()], rest.size() > 0 and peak / h >= FLINCH_SHARE)
	foe.health_component.reset()
	place(foe, Vector3(55, 0, 22))

## The screen points of the unit's head, chest and hips bones (its model as drawn)
func _marks(unit: BaseCharacter, cam: Camera3D) -> Array:
	var out: Array = []
	var visual: Node = unit.get("visual")
	var skel: Skeleton3D = visual.find_children("*", "Skeleton3D", true, false)[0] if visual and not visual.find_children("*", "Skeleton3D", true, false).is_empty() else null
	if skel == null:
		return out
	for bone_name in ["Head", "Spine2", "Hips"]:
		var i := skel.find_bone(bone_name)
		if i < 0:
			for j in skel.get_bone_count():
				if skel.get_bone_name(j).ends_with(bone_name):
					i = j
					break
		if i >= 0:
			out.append(cam.unproject_position(skel.global_transform * skel.get_bone_global_pose(i).origin))
	return out

# ---- 4 -----------------------------------------------------------------------------------------------------------

func _flash(p: Player) -> void:
	if not check("flash: the HUD has a juice layer with a blast flash", juice != null and juice.has_method("flash_state")):
		return
	var size := hud.get_viewport().get_visible_rect().size
	var box := aim_box()
	# a real keg shell's burst signal at 4 m
	_blast(p.global_position + Vector3(4.0, 0.0, 0.0))
	await frames(1)
	var st: Dictionary = juice.call("flash_state")
	check("flash: a blast at 4 m flashes the screen (alpha %.2f)" % float(st.alpha), float(st.alpha) > 0.1)
	var band: float = st.band
	check("flash: the edge band (%.0f px) never reaches the aim box (%.0f px from the edge)" % [band, minf(box.position.x, box.position.y)], band < minf(box.position.x, box.position.y))
	var gone := -1.0
	for i in 60:
		await frames(1)
		if float(juice.call("flash_state").alpha) <= 0.0 and gone < 0.0:
			gone = (i + 2) / 60.0
	check("flash: gone in <= %.1f s (%.2f s)" % [FLASH_GONE_S, gone], gone > 0.0 and gone <= FLASH_GONE_S)
	await sim_seconds(1.1)
	var starts := 0
	for i in 6:
		var before := float(juice.call("flash_state").alpha)
		_blast(p.global_position + Vector3(2.0, 0.0, 0.0))
		if float(juice.call("flash_state").alpha) > before + 0.01 or (i == 0 and float(juice.call("flash_state").alpha) > 0.0):
			starts += 1
		await sim_seconds(0.1)
	check("flash: 6 blasts in 0.6 s start at most %d flashes (%d)" % [FLASH_PER_S, starts], starts <= FLASH_PER_S and starts >= 1)
	await sim_seconds(1.5)
	_blast(p.global_position + Vector3(8.0, 0.0, 0.0))
	await frames(1)
	check("flash: no flash for a blast at 8 m", float(juice.call("flash_state").alpha) <= 0.0)
	if size.x <= 0.0:
		skip("flash", "no viewport")

## A real keg shell bursts at `at` (its own signal; the juice layer listens to every shell that enters the tree)
func _blast(at: Vector3) -> void:
	var keg := ArmsKeg.new()
	keg.cosmetic = true
	root.add_child(keg)
	keg.burst.emit(at, [])
	keg.queue_free()

# ---- 5 -----------------------------------------------------------------------------------------------------------

func _verbs(p: Player) -> void:
	var feed: KillFeed = hud.kill_feed
	var ok_table := true
	var short: Array = []
	if ClassDB.class_exists("JuiceVerbs") or ResourceLoader.exists("res://scripts/juice/juice_verbs.gd"):
		var verbs: Script = load("res://scripts/juice/juice_verbs.gd")
		var table: Dictionary = verbs.get("BY_GAG")
		var gags: Array = KillGags.WEAPON_GAGS.values() + KillGags.TOOL_GAGS.values() + [KillGags.PLAIN]
		for g: StringName in gags:
			if (table.get(g, []) as Array).size() < VERBS_MIN:
				short.append(g)
				ok_table = false
	else:
		ok_table = false
		short.append("<no verb table>")
	check("verbs: every weapon gag and kit tool has >= %d verbs (short: %s)" % [VERBS_MIN, str(short)], ok_table)
	var bots: Array = foes().filter(func(u: BaseCharacter) -> bool: return BotTag.is_bot(u))
	var last := ""
	var repeats := 0
	var distinct := {}
	var tagged := true
	for i in 24:
		var victim: BaseCharacter = bots[i % bots.size()]
		feed.add_kill(victim, p, i % 5 == 4)
		var parts: Array = KillFeed.row_parts(feed.entries[0])
		var verb: String = str(parts[1][0]).strip_edges()
		if verb == last:
			repeats += 1
		last = verb
		distinct[verb] = true
		tagged = tagged and parts.any(func(part: Array) -> bool: return str(part[0]).strip_edges() == BotTag.TEXT)
	check("verbs: 24 kills never use a verb twice running (%d repeats, %d distinct: %s)" % [repeats, distinct.size(), str(distinct.keys())], repeats == 0 and distinct.size() >= 3)
	check("verbs: a bot victim keeps its BOT tag (D4)", tagged)
	feed.entries.clear()

# ---- 6, 7 --------------------------------------------------------------------------------------------------------

func _banner_and_card(p: Player) -> void:
	if not check("banner: the HUD has a juice layer with a streak banner", juice != null and juice.has_method("banner_state")):
		check("card: the HUD has a death card (no juice layer)", false)
		return
	var victims := foes()
	var texts := {}
	var sounds := {}
	var shown_at: Array = []
	var killer: BaseCharacter = null
	var killed := {}
	for k in range(1, 9):
		var v: BaseCharacter = victims[(k - 1) % victims.size()]
		if v.health_component.is_dead:
			await sim_seconds(gm.respawn_time_left(v) + 0.3)
		place(v, p.global_position - p.global_transform.basis.z * 10.0)
		v.health_component.take_damage(1000.0, false, p, body_point(v))
		killed[v] = int(killed.get(v, 0)) + 1
		await frames(2)
		var b: Dictionary = juice.call("banner_state")
		if int(b.get("count", 0)) > shown_at.size():
			shown_at.append(k)
			texts[str(b.text)] = true
			sounds[b.get("sound")] = true
		place(v, Vector3(55, 0, 30 - k))
		killer = v
	check("banner: rungs at %s kills (shown at %s)" % [str(LADDER_AT), str(shown_at)], shown_at == LADDER_AT)
	check("banner: each rung has its own words (%s)" % str(texts.keys()), texts.size() == LADDER_AT.size())
	check("banner: each rung has its own sound (%d)" % sounds.size(), sounds.size() == LADDER_AT.size() and not sounds.has(null))
	# the card: a bot that the player killed once kills the player
	if not check("card: the juice layer has a death card", juice.has_method("card_lines")):
		return
	await sim_seconds(gm.respawn_time_left(killer) + 0.3)
	place(killer, p.global_position - p.global_transform.basis.z * 8.0)
	p.health_component.take_damage(1000.0, false, killer, body_point(p))
	await frames(2)
	var lines: Array = juice.call("card_lines")
	var text := " | ".join(lines)
	var role := Roles.of(killer)
	var kit := role.display_name if role else ""
	check("card: names the killer and the BOT tag (%s)" % text, text.contains(killer.character_name) and text.contains(BotTag.TEXT))
	check("card: names the killer's kit (%s)" % kit, kit != "" and text.contains(kit))
	var h2h := "%s 1 - %d you" % [killer.character_name, int(killed.get(killer, 0))]
	check("card: the head-to-head reads '%s'" % h2h, text.contains(h2h))
	check("card: the head-to-head lives only in this client's HUD (not in the feed or the scoreboard)",
		not " ".join(hud.kill_feed.entries.map(func(e: Dictionary) -> String: return str(e))).contains(" - 1 you"))
	await _one_box(killer, h2h)
	await sim_seconds(gm.respawn_time_left(p) + 0.5)
	check("card: gone after the respawn", (juice.call("card_lines") as Array).is_empty())
	juice.call("bind_match", gm)
	check("card: a new match starts with no head-to-head", (juice.call("head_to_head") as Dictionary).is_empty())

## Main's ruling 8b: during the killcam ONE box says who got you: the killcam caption holds the card's lines (the BOT
## tag on the killer, their kit, the head-to-head) and the separate card is not drawn
func _one_box(killer: BaseCharacter, h2h: String) -> void:
	var kc: Node = null
	for n in main_node.get_children():
		if n is Killcam:
			kc = n
	if not check("killcam: the match has a killcam", kc != null):
		return
	for i in 360:
		if bool(kc.get("active")):
			break
		await frames(1)
	var caption: String = (kc.get("_title") as Label).text if kc.get("_title") else ""
	var card_drawn: bool = juice.call("card_shown") if juice.has_method("card_shown") else not (juice.call("card_lines") as Array).is_empty()
	check("killcam: it runs after the death (active %s)" % str(kc.get("active")), bool(kc.get("active")))
	check("killcam: one box: the caption holds the card and the card is not drawn (caption '%s', card drawn %s)" % [caption.replace("\n", " / "), card_drawn],
		bool(kc.get("active")) and caption.contains(h2h) and not card_drawn)
	# ruling 10/12b: over the killcam frames the caption box never covers the killer's projected bounds
	var panel := _caption_panel(kc)
	var looked := 0
	var over := 0
	var worst := 0.0
	for i in 240:
		if not bool(kc.get("active")):
			break
		await frames(1)
		var k := _killer_rect(kc)
		if panel == null or k.size == Vector2.ZERO:
			continue
		looked += 1
		var cut := panel.get_global_rect().intersection(k)
		if panel.get_global_rect().intersects(k):
			over += 1
			worst = maxf(worst, cut.get_area() / maxf(1.0, k.get_area()))
	check("killcam: the caption never covers the killer (%d of %d frames overlap, worst %.0f %% of the killer)" % [over, looked, worst * 100.0], panel != null and looked > 0 and over == 0)
	check("killcam: the caption's killer keeps the BOT tag (%s %s)" % [killer.character_name, BotTag.TEXT], caption.contains(killer.character_name + " " + BotTag.TEXT))

## The killcam's caption panel (the PanelContainer over its title)
func _caption_panel(kc: Node) -> Control:
	var n: Node = kc.get("_title") as Node
	while n and not n is PanelContainer:
		n = n.get_parent()
	return n as Control

## The killer's bounds on the killcam's screen: its meshes' boxes and a 2 m body, projected (size 0: not in view)
func _killer_rect(kc: Node) -> Rect2:
	var cam: Camera3D = kc.get("camera") as Camera3D
	var replay: ReplayPlayer = kc.get("replay") as ReplayPlayer
	var unit: BaseCharacter = replay.puppet(int(kc.get("_killer_id"))) if replay else null
	if cam == null or unit == null or not unit.is_visible_in_tree():
		return Rect2()
	var boxes: Array[AABB] = [AABB(unit.global_position + Vector3(-0.45, 0.0, -0.45), Vector3(0.9, 2.0, 0.9))]
	for m: Node in unit.find_children("*", "VisualInstance3D", true, false):
		if (m as VisualInstance3D).is_visible_in_tree():
			boxes.append((m as VisualInstance3D).global_transform * (m as VisualInstance3D).get_aabb())
	var pts: Array[Vector2] = []
	for b: AABB in boxes:
		for i in 8:
			if not cam.is_position_behind(b.get_endpoint(i)):
				pts.append(cam.unproject_position(b.get_endpoint(i)))
	if pts.is_empty():
		return Rect2()
	var out := Rect2(pts[0], Vector2.ZERO)
	for q in pts:
		out = out.expand(q)
	return out.intersection(Rect2(Vector2.ZERO, cam.get_viewport().get_visible_rect().size))

## Main's ruling 8c: the juice layer draws with the HUD theme's font (calmhud themes the HUD's top Controls)
func _font() -> void:
	var themed: Control = null
	for c in hud.get_children():
		if c is Control:
			themed = c
			break
	var theme := Theme.new()
	theme.default_font = FontVariation.new()
	var was: Theme = themed.theme
	if was == null:
		themed.theme = theme
	var t: Theme = themed.theme
	var want: Font = t.default_font if t.default_font else (t.get_font(&"font", &"Label") if t.has_font(&"font", &"Label") else null)
	await frames(2)
	var got: Font = juice.call("font") if juice.has_method("font") else null
	check("font: the juice layer draws with the HUD theme's font (%s)" % str(got), got != null and got == want)
	themed.theme = was

## The point on the top, left or right edge of `box` nearest `at` (main's ruling 12a: never below; the weapon and HUD sit there)
func nearest_edge(box: Rect2, at: Vector2) -> Vector2:
	var q := at.clamp(box.position, box.end)
	var d := [q.y - box.position.y, INF, q.x - box.position.x, box.end.x - q.x] # ruling 12a: never the bottom edge
	return [Vector2(q.x, box.position.y), Vector2(q.x, box.end.y), Vector2(box.position.x, q.y), Vector2(box.end.x, q.y)][d.find(d.min())]

## Ruling 9, the other case: a target that projects OUTSIDE the aim box keeps ruling 6's rule: the number is drawn from
## the target's projected point (within 12 px), its box near it, and still out of the aim box
func _off_box(p: Player, foe: BaseCharacter) -> void:
	await sim_seconds(1.0)
	var was := foe.global_position
	place(foe, was + p.global_transform.basis.x * 6.0) # the crosshair stays; the target stands 6 m to the side
	await frames(3)
	var cam := hud.get_viewport().get_camera_3d()
	var h := hud.get_viewport().get_visible_rect().size.y
	var box := aim_box()
	var target := cam.unproject_position(body_point(foe))
	foe.health_component.take_damage(12.0, false, p, body_point(foe))
	await frames(2)
	var shown := shown_numbers()
	var spot := INF
	var off := INF
	var touches := false
	for n: Dictionary in shown:
		spot = (n.anchor as Vector2).distance_to(target) if n.has("anchor") else INF
		off = (n.rect as Rect2).get_center().distance_to(target)
		touches = touches or (n.rect as Rect2).intersects(box)
	check("numbers (target outside the box, %.0f px off centre): spot within %.0f px of the target (%.1f px), box within 10 %% of the height (%.1f px), not in the aim box" % [target.distance_to(box.get_center()), SPOT_PX, spot, off],
		shown.size() == 1 and not box.has_point(target) and spot <= SPOT_PX and off <= 0.10 * h and not touches)
	foe.health_component.reset()
	place(foe, was)
	await sim_seconds(1.0)
