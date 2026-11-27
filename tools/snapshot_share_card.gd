extends SceneTree
const CardSight := preload("res://tests/lib/card_sight.gd")
# The share card's tiles (lane clip; rubric D3), from real matches: each card is cut from its Play of the Match's own
# replay frame. A headless engine draws nothing: run it with a window (inside a headless mutter, as tools/snapshot.gd):
#
#   godot --display-driver x11 --path . --script tools/snapshot_share_card.gd -- out=/abs/dir
#
# Three matches, each 30 s of bots, then:
#   line     seed 11: the player sends a foe packing with a hat shot; the commander's deed line is the quip
#   bot      seed 23: the player does nothing; a bot's moment is the pick (the BOT tag on the card)
#   noline   seed 37, deed lines off: the player's hat shot without a line (the fallback: title and caption)
# Out: card_<case>_wide.png (1280 x 720), card_<case>_phone.png (720 x 1280), and the two sheets at half size:
# sheet_wide.png (3 across) and sheet_phone.png (3 across). Prints a CARD line per case.

# [tag, seed, deeds, a hat shot by the player, the shooter's distance (m), heading (deg about UP, 0 = +X), a wall within 1 m]
const CASES := [["line", 11, "on", true, 5.0, 0.0, false], ["bot", 23, "on", false, 0.0, 0.0, false],
	["noline", 37, "off", true, 30.0, 240.0, false], ["wall", 53, "on", true, 12.0, 60.0, true]]
var _place_row := ""

var _out := ""
var _failed := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("out="):
			_out = a.substr(4)
	GameSettings.config_path = ""
	DirAccess.make_dir_recursive_absolute(_out)
	_run()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	var wides: Array[Image] = []
	var phones: Array[Image] = []
	for c: Array in CASES:
		var imgs: Array = await _case(str(c[0]), int(c[1]), str(c[2]), bool(c[3]), float(c[4]), float(c[5]), bool(c[6]))
		wides.append(imgs[0])
		phones.append(imgs[1])
	_sheet(wides, "sheet_wide.png")
	_sheet(phones, "sheet_phone.png")
	print("CARD_CHECKS %d failed" % _failed)
	quit(1 if _failed > 0 else 0)

func _case(tag: String, rng_seed: int, deeds: String, kill: bool, dist: float = 12.0, heading: float = 0.0, wall: bool = false) -> Array:
	_place_row = "the match's own moment"
	for child in root.get_children():
		if child.name == "Main":
			child.free()
	paused = false
	CommanderVoice.deeds_override = deeds
	seed(rng_seed)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(3)
	var gm := main.get_node("GameManager") as GameManager
	await _physics(30.0)
	var me: Player = null
	for u in get_nodes_in_group("characters"):
		if u is Player:
			me = u
	if kill:
		var waited := 0
		while me.health_component.is_dead and waited < 40:
			await _physics(0.5)
			waited += 1
		var foes := get_nodes_in_group("characters").filter(func(u: BaseCharacter) -> bool: return u.team != me.team and not u.health_component.is_dead)
		if not foes.is_empty():
			var victim: BaseCharacter = foes[0]
			victim.global_position = _place(me.global_position, dist, heading, wall)
			victim.velocity = Vector3.ZERO
			victim.health_component.take_damage(10000.0, true, me, victim.global_position + Vector3.UP * 1.6)
	await _physics(4.0)
	var rec := (main.get_node("ReplayRecorder") as ReplayRecorder).recording
	var potm := PlayOfMatch.choose(rec, [int(me.get_meta(UnitState.META_ID, -1))])
	paused = true
	var replay := main.get_node_or_null("MatchReplay") as MatchReplay
	var frame: Texture2D = null
	var measure := "no victim box"
	if PlayOfMatch.play(replay, potm):
		var moment := ShareCardMoment.of(replay)
		var guard := 0
		while replay.active and replay.replay and guard < 900 and not (moment.ready() if moment else replay.replay.time >= float(potm["key_time"])):
			await process_frame
			guard += 1
		var target: Dictionary = moment.target() if moment else {}
		var st := ShareCard.stage(root, target)
		var cam: Camera3D = st.get("cam")
		var box: AABB = target.get("box", AABB())
		if cam and box.size != Vector3.ZERO:
			var r := ShareCard.points_rect(cam, target.get("points", ShareCard.corners(box)))
			measure = "victim %.2f high (wide %.2f, phone %.2f) inside %s flight %d fallback %s cover %.2f by %s" % [r.size.y, ShareCard.victim_share(r, "wide"),
				ShareCard.victim_share(r, "phone"), str(ShareCard.in_picture(r)), int(moment.get("flight_id")) if moment else -1, str((st.get("aim", {}) as Dictionary).get("fallback", "?")), float((st.get("aim", {}) as Dictionary).get("cover", -1.0)), str(target.get("ready_by", "?"))]
			measure += "; " + _puffs_seen(cam)
			_hat_checks(tag, cam, target, st.get("aim", {}), moment, potm)
			_victim_check(tag, cam, target, st.get("aim", {}))
			_sight_check(tag, cam, target, st.get("aim", {}))
		ShareCard.unstage(st)
		frame = await ShareCard.grab(root, target)
		replay.finish(true)
	var spec := ShareCard.spec(potm)
	print("CARD_PLACE %s: %s" % [tag, _place_row])
	print("CARD %s seed=%d kind=%s tier=%d bot=%s fallback=%s gag=%s yelp=%s deed=%s line=%s frame=%s [%s] quip=\"%s\" byline=\"%s\"" % [tag, rng_seed,
		potm.get("kind", "none"), int(potm.get("tier", -1)), str(spec.get("bot", "?")), str(spec.get("fallback", "?")), potm.get("gag", ""),
		potm.get("yelp", ""), potm.get("deed", ""), potm.get("line_id", ""), str(frame != null), measure, spec.get("quip", ""), ShareCard.byline(spec) if not spec.is_empty() else ""])
	var out: Array = []
	for layout in ["wide", "phone"]:
		var img := await _render(ShareCard.make(spec, layout, frame))
		img.save_png("%s/card_%s_%s.png" % [_out, tag, layout])
		out.append(img)
	paused = false
	return out

func _hit(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	q.collide_with_areas = false
	return root.find_world_3d().direct_space_state.intersect_ray(q)

## The nearest static thing around a unit standing at `feet` (16 chest-high rays, 3 m), INF with none
func _wall_near(feet: Vector3) -> float:
	var best := INF
	for i in 16:
		var h := _hit(feet + Vector3.UP, feet + Vector3.UP + Vector3.RIGHT.rotated(Vector3.UP, TAU * float(i) / 16.0) * 3.0)
		if not h.is_empty():
			best = minf(best, (h["position"] as Vector3).distance_to(feet + Vector3.UP))
	return best

## Where a case's victim stands (the suite's place_victim, tests/suites/clip_moment.gd): `dist` m from the shooter at
## `heading` deg, on the ground, in sight, not inside a wall; the heading turns in 15 deg steps until a place is free.
## `wall`: 0.9 m in front of the first upright wall a chest-high ray from the shooter meets 6 m off or more.
func _place(from: Vector3, dist: float, heading: float, wall: bool) -> Vector3:
	for i in 24:
		var deg := heading + 15.0 * float(i)
		var d := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(deg))
		var p := from + d * dist
		if wall:
			var h := _hit(from + Vector3.UP, from + Vector3.UP + d * 45.0)
			if h.is_empty() or absf((h["normal"] as Vector3).y) > 0.3 or (h["position"] as Vector3).distance_to(from + Vector3.UP) < 6.9:
				continue
			p = (h["position"] as Vector3) + Vector3((h["normal"] as Vector3).x, 0.0, (h["normal"] as Vector3).z).normalized() * 0.9
		var g := _hit(Vector3(p.x, from.y + 3.0, p.z), Vector3(p.x, from.y - 30.0, p.z))
		if g.is_empty() or (g["normal"] as Vector3).y <= 0.7 or absf((g["position"] as Vector3).y - from.y) > 3.0:
			continue
		var at: Vector3 = g["position"]
		var near := _wall_near(at)
		if near < 0.5 or (wall and near > 1.0) or not _hit(from + Vector3.UP * 1.4, at + Vector3.UP * 1.6).is_empty():
			continue
		_place_row = "shooter %.1f m off at heading %.0f deg (asked %.0f m, %.0f deg), %s" % [Vector2(at.x - from.x, at.z - from.z).length(),
			fposmod(deg, 360.0), dist, heading, "a wall %.2f m from the victim" % near if near < INF else "no wall within 3 m"]
		return at
	_place_row = "NO free place %.0f m off (heading %.0f deg, wall %s): 12 m off along +X" % [dist, heading, wall]
	_failed += 1
	return from + Vector3(12.0, 0.0, 0.0)

func _physics(seconds: float) -> void:
	for i in roundi(seconds * 60.0):
		await physics_frame

func _render(card: ShareCard) -> Image:
	var vp := SubViewport.new()
	vp.size = Vector2i(card.size)
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.process_mode = Node.PROCESS_MODE_ALWAYS
	vp.add_child(card)
	root.add_child(vp)
	await _frames(4)
	var img := vp.get_texture().get_image()
	vp.queue_free()
	return img

func _sheet(imgs: Array[Image], file: String) -> void:
	var w := imgs[0].get_width() / 2
	var h := imgs[0].get_height() / 2
	var sheet := Image.create(w * imgs.size() + 8 * (imgs.size() - 1), h, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(1, 1, 1))
	for i in imgs.size():
		var small := imgs[i].duplicate() as Image
		small.convert(Image.FORMAT_RGBA8)
		small.resize(w, h, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(small, Rect2i(0, 0, w, h), Vector2i(i * (w + 8), 0))
	sheet.save_png("%s/%s" % [_out, file])
	print("SHEET %s/%s" % [_out, file])

## What puffs the card's camera sees (LOOK fix 3): the gags' drawn dust (radius px, alpha) and SentPacking's live KO puffs
## (emitter place in px, age s), so the CARD line can be held against the picture
func _puffs_seen(cam: Camera3D) -> String:
	var parts: Array[String] = []
	var gags := get_first_node_in_group(KillGags.GROUP)
	if gags:
		for d: Array in gags.call("drawn"):
			var p: Vector3 = d[0]
			if int(d[2]) == 2 or cam.is_position_behind(p):
				continue
			var c := cam.unproject_position(p)
			var rr := c.distance_to(cam.unproject_position(p + cam.global_basis.x * float(d[1])))
			parts.append("dust s%d r%.0f@(%.0f,%.0f)a%.2f" % [int(d[2]), rr, c.x, c.y, float(d[3])])
	var sp := get_first_node_in_group(SentPacking.GROUP)
	if sp:
		var until: Array = sp.get("_puff_until")
		var now := float(sp.get("_time"))
		var pool: Array = sp.get("_puffs")
		for i in pool.size():
			var p := pool[i] as GPUParticles3D
			var age := now - (float(until[i]) - SentPacking.PUFF_SECONDS)
			if age < 0.0 or age > 2.0 or cam.is_position_behind(p.global_position):
				continue
			var c := cam.unproject_position(p.global_position)
			parts.append("ko(%.0f,%.0f) age %.2f emit %s" % [c.x, c.y, age, str(p.emitting)])
	return "puffs: " + (", ".join(parts) if not parts.is_empty() else "none")

## main's hat-shot LOOK (2026-11-27) held against the real picture's camera, in the tool's own scene (the test's scene
## has no stray star; this one had: tiles7, "dust s1 r81@(907,252)"). Prints a CARD_CHECK line per check; a FAIL makes
## the tool exit 1. A moment that is no hat shot gets check d only (no star off the victim).
func _hat_checks(tag: String, cam: Camera3D, target: Dictionary, aim: Dictionary, moment: Node, potm: Dictionary) -> void:
	var view := Vector2(cam.get_viewport().get_visible_rect().size)
	var box: AABB = target.get("box", AABB())
	var vr := ShareCard.points_rect(cam, ShareCard.corners(box))
	var subj: Array = target.get("subject", [])
	var hr := ShareCard.points_rect(cam, subj) if not subj.is_empty() else Rect2()
	var discs: Array = []
	var stray: Array[String] = []
	var gags := get_first_node_in_group(KillGags.GROUP)
	for d: Array in (gags.call("drawn") if gags else []):
		var p: Vector3 = d[0]
		if int(d[2]) == 2 or float(d[3]) <= 0.0 or cam.is_position_behind(p):
			continue
		var c := cam.unproject_position(p)
		var rad := c.distance_to(cam.unproject_position(p + cam.global_basis.x * float(d[1])))
		discs.append([c, rad, float(d[3])])
		if int(d[2]) == 1 and not Rect2(vr.position * view, vr.size * view).grow(rad).has_point(c):
			stray.append("r%.0f@(%.0f,%.0f)" % [rad, c.x, c.y])
	_check(tag, "d the gag's end star is on the victim's box or not drawn", stray.is_empty(), "stray stars: %s" % (", ".join(stray) if not stray.is_empty() else "none"))
	if moment == null or not (bool(potm.get("head", false)) or str(potm.get("deed", "")) == "kill_head"):
		return
	var hat: Node3D = moment.call("card_hat") if moment.has_method("card_hat") else moment.get("hat")
	var hat_y := INF
	var hat_mid := Vector3.ZERO
	for q: Vector3 in subj:
		hat_y = minf(hat_y, q.y)
		hat_mid += q / float(subj.size())
	var across := Vector2(hat_mid.x - box.get_center().x, hat_mid.z - box.get_center().z).length()
	var above := hat.global_position.y - float(moment.get("_hat_ground")) if hat else -1.0
	_check(tag, "a the hat is in the air over the head", not subj.is_empty() and hat_y > box.end.y and across <= 1.0 and above > 0.3,
		"hat bottom %.2f m vs victim top %.2f m, %.2f m across, %.2f m over its ground" % [hat_y, box.end.y, across, above])
	var framed := vr.size.y > 0.0 and hr.size.y > 0.0
	var shares: Array[String] = []
	var fill := INF
	for layout in ["wide", "phone"]:
		var a := ShareCard.picture_area(layout)
		var mid := Rect2(a.position.x + a.size.x * 0.15, a.position.y, a.size.x * 0.70, a.size.y) # the middle 70 % across (2026-11-27 11:12)
		var f := ShareCard.frame_share(layout)
		framed = framed and mid.encloses(vr) and mid.encloses(hr) and vr.size.y / f >= 0.25 and hr.size.y / f >= 0.06
		fill = minf(fill, vr.merge(hr).size.y / a.size.y)
		shares.append("%s victim %.3f hat %.3f, victim+hat %.3f of the picture area" % [layout, vr.size.y / f, hr.size.y / f, vr.merge(hr).size.y / a.size.y])
	_check(tag, "f the victim+hat box is 0.60 of the picture area's height or more on both layouts", framed and fill >= 0.60, "the smaller fill %.3f; eye %.1f m from the victim" % [fill, cam.global_position.distance_to(box.get_center())])
	# main's ruling of 2026-11-27 11:29, in the card's own pixels: nothing of the two boxes under the card's furniture
	var fit_ok := framed
	var fits: Array[String] = []
	for layout in ["wide", "phone"]:
		var b := ShareCard.boxes_of(layout, Vector2(ShareCard.SIZES[layout]))
		var fr: Rect2 = b["frame"]
		var cut := ShareCard.grab_cut(layout, view)
		var sc := fr.size.y / cut.size.y
		var clear := ShareCard.clear_box(layout)
		var under := 0.0
		var on_card: Array[Rect2] = []
		for r: Rect2 in [vr, hr]:
			var c := Rect2(fr.position + (r.position * view - cut.position) * sc, r.size * view * sc)
			on_card.append(c)
			under += c.get_area() - c.intersection(fr).get_area()
			for cover: Rect2 in [Rect2(0, 0, fr.size.x, ShareCard.TOP_STRIP), b["portrait"], b["band"]]:
				under += c.intersection(cover).get_area()
		var u := on_card[0].merge(on_card[1])
		var gaps := [(u.position.y - clear.position.y) / clear.size.y, (clear.end.y - u.end.y) / clear.size.y]
		var off := absf(u.get_center().y - clear.get_center().y) / clear.size.y
		fit_ok = fit_ok and under < 0.5 and float(gaps.min()) >= 0.03 and off <= 0.10 and u.size.y / clear.size.y >= 0.60
		fits.append("%s: %.0f px2 under, gaps %.3f / %.3f, %.3f off the middle, fill %.3f, box y %.0f..%.0f of clear %.0f..%.0f" % [
			layout, under, gaps[0], gaps[1], off, u.size.y / clear.size.y, u.position.y, u.end.y, clear.position.y, clear.end.y])
	_check(tag, "i 0 px of hat or victim under the strip, the portrait or the band; 3 % gaps, middle within 10 %, 0.60 of the clear area, both layouts", fit_ok, "; ".join(fits))
	var packing := get_first_node_in_group(&"sent_packing")
	var loose: int = ((packing.get("hats") as Array).size() + (packing.get("carried") as Array).size()) if packing else -1
	_check(tag, "h no loose hat in the world but the card's own", loose == 0, "%d fallen or carried hats at the picture" % loose)
	_check(tag, "b hat 0.06 and victim 0.25 of the frame or more, inside both pictures, in their middle 70 % across", framed, "%s; victim rect %s, hat rect %s; sized by %s, side %s up %s, clear %s" % [
		", ".join(shares), str(vr), str(hr), str(aim.get("sized_by", "?")), str(aim.get("side", "?")), str(aim.get("up", "?")), str(aim.get("clear", "?"))])
	var covers: Array[float] = []
	for r: Rect2 in [hr, vr]:
		var px := Rect2(r.position * view, r.size * view)
		var sum := 0.0
		for iy in 16:
			for ix in 16:
				var q := px.position + px.size * Vector2((ix + 0.5) / 16.0, (iy + 0.5) / 16.0)
				var top := 0.0
				for d: Array in discs:
					if q.distance_to(d[0]) <= float(d[1]):
						top = maxf(top, float(d[2]))
				sum += top
		covers.append(sum / 256.0)
	_check(tag, "c dust and star cover 10 % or less of the hat, 25 % or less of the victim", framed and covers[0] <= 0.10 and covers[1] <= 0.25,
		"cover hat %.2f victim %.2f (%d blobs and stars drawn)" % [covers[0], covers[1], discs.size()])
	var screen_cam := root.get_camera_3d()
	var layers: int = (hat as VisualInstance3D).layers if hat is VisualInstance3D else 0
	_check(tag, "e the screen's camera does not draw the card's hat, the card's camera does", hat != null and screen_cam != null
		and (layers & screen_cam.cull_mask) == 0 and (layers & cam.cull_mask) != 0, "hat layers %d, screen mask %d, card mask %d" % [layers, screen_cam.cull_mask if screen_cam else 0, cam.cull_mask])

## main's ruling of 2026-11-27 11:45 (the wide card only, every case): the victim's box lies fully inside the wide card's
## clear area (under the top strip, over the band, off the portrait) and is 0.30 of that area's height or more
func _victim_check(tag: String, cam: Camera3D, target: Dictionary, aim: Dictionary) -> void:
	var view := Vector2(cam.get_viewport().get_visible_rect().size)
	var r := ShareCard.points_rect(cam, target.get("points", ShareCard.corners(target.get("box", AABB()))))
	var jb: Variant = target.get("body") # a flying stand-in: its drawn vertices (its turned box is half again its size)
	if jb is MeshInstance3D and (jb as MeshInstance3D).visible and (jb as MeshInstance3D).mesh:
		var wp: Array = []
		for q: Vector3 in (jb as MeshInstance3D).mesh.get_faces():
			wp.append((jb as MeshInstance3D).global_transform * q)
		r = ShareCard.points_rect(cam, wp)
	var b := ShareCard.boxes_of("wide", Vector2(ShareCard.SIZES["wide"]))
	var fr: Rect2 = b["frame"]
	var cut := ShareCard.grab_cut("wide", view)
	var sc := fr.size.y / cut.size.y
	var clear := ShareCard.clear_box("wide")
	var c := Rect2(fr.position + (r.position * view - cut.position) * sc, r.size * view * sc)
	var under := c.get_area() - c.intersection(fr).get_area()
	for cover: Rect2 in [Rect2(0, 0, fr.size.x, ShareCard.TOP_STRIP), b["portrait"], b["band"]]:
		under += c.intersection(cover).get_area()
	var fill := c.size.y / clear.size.y
	var waived := str(aim.get("closer", "")).begins_with("j waived: k") # 2026-11-27: no place passes k at the closer lens
	if waived:
		print("CARD_J_WAIVED %s: j waived: k (victim %.3f of the clear area's height, %.0f px2 under)" % [tag, fill, under])
	_check(tag, "j the victim lies fully inside the wide card's clear area, 0.30 of its height or more (or j waived: k)", waived or (r.size.y > 0.0 and under < 0.5 and fill >= 0.30),
		"victim %.3f of the clear area's height, %.0f px2 under the strip, the portrait or the band, box y %.0f..%.0f of clear %.0f..%.0f, flight %d, by %s; lens: %s" % [
		fill, under, c.position.y, c.end.y, clear.position.y, clear.end.y, int(target.get("flight", -1)), str(target.get("ready_by", "?")),
		str(aim.get("closer", "the poster aim"))])

## card LOOK k (main's LOOK of tiles11, 2026-11-27: the closer lens pulled a wall over half the picture and over a third
## of the victim): SIGHT_SEEN_MIN of the victim in free sight, SIGHT_NEAR_MAX of the clear area or less under a wall
## nearer than half the way to the victim, no other unit drawn taller than the victim
const SIGHT_SEEN_MIN := 0.85
const SIGHT_NEAR_MAX := 0.25
func _sight_check(tag: String, cam: Camera3D, target: Dictionary, aim: Dictionary) -> void:
	var m: Dictionary = CardSight.measure(cam, target.get("box", AABB()), target.get("exclude", []))
	_check(tag, "k the victim is in free sight and no near wall covers the picture", float(m["seen"]) >= SIGHT_SEEN_MIN and float(m["near"]) <= SIGHT_NEAR_MAX and float(m["tallest"]) <= 1.0,
		"seen %.2f of the victim (bar %.2f), near wall %.2f of the wide clear area (bar %.2f), largest other unit by area %.2f of the victim (bar 1.00), %.1f m to the victim; lens: %s" % [
		m["seen"], SIGHT_SEEN_MIN, m["near"], SIGHT_NEAR_MAX, m["tallest"], m["dist"], str(aim.get("closer", "the poster aim"))])

func _check(tag: String, what: String, ok: bool, detail: String) -> void:
	_failed += 0 if ok else 1
	print("CARD_CHECK %s %s: hat LOOK %s [%s]" % ["PASS" if ok else "FAIL", tag, what, detail])
