class_name ShareCard
extends Control
# The share card (showpiece pillar 5, rubric D3; lane clip): the picture a shared Play of the Match travels with. It
# is cut from the Play of the Match's own replay as the gag flies (ShareCardMoment: the victim's body just out of the
# KO puff), through the card's own camera that frames the victim (MIN_VICTIM of the frame's height or more, inside the
# picture on both layouts) and the killer when it fits; the world's markers (enemy diamonds, the zone ring, spot rings,
# muzzle flashes and tracers) are left out of that picture. It carries the commander's portrait
# (assets/commanders/<id>.png, the painting the radio card shows), the commander's quip, the deed in words and one
# line that says where to play (the host is the project setting PLAY_HOST_SETTING).
#   Everything on it comes from the match's event ids: the quip is the bank line of the DEED event filled with its
#   closed facts (PlayOfMatch.line_text), the deed is DeedLines' word for its id, the name is the recorder's unit
#   name (a muted name stays hidden; the player is their callsign, never "You": the card goes to friends), and a bot
#   keeps the server's BOT tag (rubric D4). No free text reaches the card.
#   A moment without a commander line falls back to its title and the finder's caption, with the hero's commander.
# Two layouts: "wide" (16:9, a link preview or a desktop share) and "phone" (9:16, a story). The share link and the
# clip file are lane shareclip's; this builds the card and the picture it saves.

const SIZES := {"wide": Vector2i(1280, 720), "phone": Vector2i(720, 1280)}
const GAME_NAME := "TOON FRONT"
const INK := FlagBadge.BACK_COLOR
const CREAM := FlagBadge.LETTER_COLOR
const GOLD := KillFeed.GOLD
## The project setting that names the site the card sends people to (main's LOOK fix 3: one setting, no domain in code)
const PLAY_HOST_SETTING := "toon_front/front/public_host"
## The picture is rendered at this size whatever the screen (a phone held upright grabs the same 16:9 picture)
const GRAB_SIZE := Vector2i(1280, 720)
## The picture is taken when the victim's flying body is out of the KO puff: its bottom this far over the launch point
## (the puff's middle; the puff cloud reaches about 1.4 m over it, measured on the tiles3 sheet, 2026-11-26)
const CLEAR_M := 1.5
## ... or at the latest when the flight is this share of its way (KillGags.FLIGHT_S): later the body shrinks to the
## star's speck and cannot hold MIN_VICTIM of the frame with the ground still in it (scale 1.4 -> 0.3 over the flight)
const PEAK_U := 0.6
## The victim is at least this share of the frame's height on both layouts (main's LOOK fix 1); the camera aims for
## AIM_VICTIM so a tumbling body keeps the floor
const MIN_VICTIM := 0.10
const AIM_VICTIM := 0.16
## The card's camera does not draw this render layer; the world's markers sit on it for the two frames of the grab
## (the screen's camera draws every layer, so the screen does not change). own_view.gd has 1 << 19.
const HIDE_LAYER := 1 << 18
## Only the card's camera draws this render layer (layer 21: a Camera3D's default mask is layers 1-20, so no screen
## camera draws it): a hat shot's poster hat hangs on it (ShareCardMoment), and the clip on the screen keeps the live timing
const POSTER_LAYER := 1 << 20
## A hat shot's poster (main's hat-shot LOOK, 2026-11-27): victim and hat stand inside the middle POSTER_MIDDLE of both
## layouts' pictures (less POSTER_MARGIN a side), the hat POSTER_HAT_MIN of the frame high or more; the roll alone
## leaving it under POSTER_HAT_MIN, the card scales its hat (ShareCardMoment.POSTER_SCALE_MAX at most, ruling 1)
const POSTER_MIDDLE := 0.70
const POSTER_MARGIN := 0.01
const POSTER_HAT_MIN := 0.06
## 2026-11-27 11:12 and 11:29, a tight poster in the clear area: the victim+hat box fills POSTER_FILL of each
## layout's clear area (its height; clear_area: under the top strip, over the band or the phone's portrait) or more,
## keeps POSTER_GAP of that height free over the hat and under the feet, and its middle lies within POSTER_CENTRE of
## the area's middle. The camera aims at POSTER_FILL_AIM of the lower of the two areas (the wide's: 0.85 of it is 0.78
## of the phone's; both are cut from one grab, grab_cut). The eye keeps EYE_CLEAR_M from walls and bodies.
const POSTER_FILL := 0.60
const POSTER_FILL_AIM := 0.85
const POSTER_GAP := 0.03
const POSTER_CENTRE := 0.10
## The dark strip under the game's name, over the card's top (card pixels)
const TOP_STRIP := 64.0
## 2026-11-27 11:45 (the wide card): every card's victim is VICTIM_CLEAR_MIN of the wide clear area high or more.
## The place aim() finds leaving it smaller, the lens closes in on it to VICTIM_CLEAR_AIM (closer()).
const VICTIM_CLEAR_MIN := 0.30
const VICTIM_CLEAR_AIM := 0.36
const EYE_CLEAR_M := 0.4
const BODY_MASK := 2 | 4 # BaseCharacter.TEAM_LAYER, both teams
const POSTER_VICTIM_MIN := 0.25
## The physics layers that stop the camera (the map's static bodies)
const WALL_MASK := 1
## Clutter (aim's foreground penalty): meshes up to this size (m, the box's diagonal; bigger is the map or a merged
## kit) whose top stands this high over the killer's floor or more (the ground, low kerbs and crates under the view do not block it)
const CLUTTER_MAX_M := 14.0
const CLUTTER_MIN_TOP_M := 1.2
## The KO puff and the trail may cover this much of the picture's centre third (main's LOOK fix 3); the picture waits
## up to PUFF_WAIT_S for it to thin (the kick puff lives 0.3 s, a trail blob 0.27 s)
const PUFF_COVER_MAX := 0.15
const PUFF_WAIT_S := 0.35
const COVER_GRID := 16

var spec_data: Dictionary = {}
var layout: String = "wide"
var frame: Texture2D = null
var face: Texture2D = null

## The card's words and pictures for a Play of the Match (PlayOfMatch.choose), or {} for none:
## {title, who, bot, bot_tag, team, commander, commander_name, portrait, quip, deed, deed_words, headline, caption,
##  gag, yelp, line_id, key_time, fallback, award}
static func spec(potm: Dictionary) -> Dictionary:
	if potm.is_empty():
		return {}
	var commander := str(potm.get("commander", ""))
	if commander == "":
		commander = CommanderCast.of_team(int(potm.get("team", 0)))
	var quip := PlayOfMatch.line_text(potm.merged({"commander": commander}, true))
	var deed := str(potm.get("deed", "")) if quip != "" and DeedLines.DEEDS.has(str(potm.get("deed", ""))) else ""
	var bot: bool = potm.get("bot", true)
	var name := str(potm.get("hero_name", ""))
	if not bot and name == "Player" and PlayerNames.own_name != "":
		name = PlayerNames.own_name # an offline match records "Player": the card says the callsign
	var who: String = Moderation.shown_name(name)
	var path := "res://assets/commanders/%s.png" % commander
	var caption := str(potm.get("caption", ""))
	var deed_words := DeedLines.word(deed) if deed != "" else ""
	deed_words = deed_words.left(1).to_upper() + deed_words.substr(1)
	return {"title": str(potm.get("title", "")), "who": who, "bot": bot, "bot_tag": BotTag.TEXT if bot else "",
		"team": int(potm.get("team", 0)), "commander": commander, "commander_name": CommanderCast.display_name(commander),
		"portrait": path if ResourceLoader.exists(path) else "", "quip": quip, "deed": deed, "deed_words": deed_words,
		# no line: the caption tells it ("X sends Y packing"); the title stands once, in the byline (main's LOOK fix 4)
		"headline": quip if quip != "" else (caption if caption != "" else str(potm.get("title", ""))), "caption": caption,
		"gag": str(potm.get("gag", "")), "yelp": str(potm.get("yelp", "")), "line_id": str(potm.get("line_id", "")) if quip != "" else "",
		"key_time": float(potm.get("key_time", 0.0)), "fallback": quip == "",
		# lane finale: the hero's award line from closed facts (kind id + count; Finale puts them on the pick)
		"award": FinaleAwards.card_line(str(potm.get("award_kind", "")), int(potm.get("award_count", 0)), who, bot)}

## The line under the headline: "A double  -  Bright Raft 79", "Triple kill  -  Richter  [BOT]"
static func byline(s: Dictionary) -> String:
	var what: String = s["deed_words"] if s["deed_words"] != "" else s["title"]
	return "%s  -  %s%s" % [what, s["who"], ("  [%s]" % s["bot_tag"]) if s["bot"] else ""]

## "Play free in your browser  -  <host>": the card's last line (the host from PLAY_HOST_SETTING)
static func play_line() -> String:
	return "Play free in your browser  -  %s" % str(ProjectSettings.get_setting(PLAY_HOST_SETTING, ""))

# ---- the picture ---------------------------------------------------------------------------------

## The picture of the moment: `vp`'s world rendered once into a SubViewport of GRAB_SIZE (no HUD, no replay banner, no
## radio card; the screen does not flicker), through the card's own camera aimed at `target` (ShareCardMoment.target:
## {box, killer, exclude}; {}: the screen camera's view), without the world's markers. Await it. null when headless.
static func grab(vp: Viewport, target: Dictionary = {}) -> Texture2D:
	if vp == null or DisplayServer.get_name() == "headless":
		return null
	var st := stage(vp, target)
	if st.is_empty():
		return null
	(st["sub"] as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := (st["sub"] as SubViewport).get_texture().get_image()
	unstage(st)
	return ImageTexture.create_from_image(img) if img and not img.is_empty() else null

## Sets the grab up (no render: headless checks read it): {sub, cam, hidden, aim}; {} with no camera on `vp`.
## `hidden` is the markers moved onto HIDE_LAYER (or a light switched off) until unstage(); `aim` is aim()'s report.
static func stage(vp: Viewport, target: Dictionary = {}) -> Dictionary:
	var cam := vp.get_camera_3d() if vp else null
	if cam == null:
		return {}
	var sub := SubViewport.new()
	sub.name = "ShareCardGrab"
	sub.size = GRAB_SIZE
	sub.world_3d = vp.find_world_3d()
	sub.msaa_3d = vp.msaa_3d
	sub.screen_space_aa = vp.screen_space_aa
	sub.process_mode = Node.PROCESS_MODE_ALWAYS
	sub.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var c := Camera3D.new()
	for prop in [&"fov", &"near", &"far", &"keep_aspect", &"projection", &"size", &"environment", &"attributes"]:
		c.set(prop, cam.get(prop))
	c.cull_mask = (cam.cull_mask & ~HIDE_LAYER) | POSTER_LAYER
	sub.add_child(c)
	vp.add_child(sub)
	c.global_transform = cam.global_transform
	c.current = true
	var report := aim(c, target, sub.world_3d.direct_space_state) if target.has("box") else {}
	if report.get("poster", false):
		report["hat_scale"] = float(target.get("hat_scale", 1.0))
		report["sized_by"] = "the roll alone" if float(report["hat_scale"]) <= 1.0 else "scaled x%.2f earlier" % float(report["hat_scale"])
		if float(report["hat_share"]) < POSTER_HAT_MIN and target.get("scale_hat") is Callable and target.get("refresh") is Callable:
			# ruling 1: the roll alone misses the bar: the card's hat grows (in the card only), and the camera aims again
			var rolled := float(report["hat_share"])
			var grown: float = (target["scale_hat"] as Callable).call(float(report["hat_scale"]) * POSTER_HAT_MIN * 1.12 / maxf(rolled, 0.001))
			target = (target["refresh"] as Callable).call()
			report = aim(c, target, sub.world_3d.direct_space_state)
			report["hat_scale"] = grown
			report["sized_by"] = "scaled x%.2f (the roll alone gave %.3f)" % [grown, rolled]
	# the gag is drawn for this camera (its dust and body are sized for the lens they are seen through: sized for a far
	# screen camera, the KO puff was a wall over the picture's middle, LOOK fix 3), and the body, so drawn, measured again
	var gags: Node = target.get("gags") as Node if is_instance_valid(target.get("gags")) else null
	if gags:
		gags.call("draw_for", c)
		var again: Dictionary = (target["refresh"] as Callable).call() if target.get("refresh") is Callable else {}
		if again.has("box"):
			again["gags"] = null
			var ex: Array[RID] = []
			ex.assign(again.get("exclude", []))
			var r := _measure(c, again["box"], again.get("killer", Vector3.INF), sub.world_3d.direct_space_state, ex,
				again.get("points", []), again.get("subject", []))
			if not r["fits"]:
				report = aim(c, again, sub.world_3d.direct_space_state)
				gags.call("draw_for", c)
			report["redrawn"] = true
	if gags:
		report["puff"] = maxf(puff_cover(c, gags, "wide"), puff_cover(c, gags, "phone"))
	if target.has("box") and not report.is_empty() and not report.get("poster", false):
		report["closer"] = closer(c, target, sub.world_3d.direct_space_state)
	var hidden: Array = []
	# LOOK fix 1: the flying body in the unit's own material (no 40 m team rim: it washed a red body out to pale pink)
	var body := target.get("body") as MeshInstance3D if is_instance_valid(target.get("body")) else null
	var worn: Material = null
	if body and target.get("live_material") is Material:
		worn = body.get_surface_override_material(0)
		body.set_surface_override_material(0, target["live_material"])
	for n: VisualInstance3D in markers(vp.get_tree()):
		if n is GeometryInstance3D:
			hidden.append([n, n.layers])
			n.layers = HIDE_LAYER
		elif n.visible:
			hidden.append([n, -1])
			n.visible = false
	return {"sub": sub, "cam": c, "hidden": hidden, "aim": report, "gags": gags, "body": body, "worn": worn}

static func unstage(st: Dictionary) -> void:
	if is_instance_valid(st.get("body")) and st.get("worn") != null:
		(st["body"] as MeshInstance3D).set_surface_override_material(0, st["worn"])
	if is_instance_valid(st.get("gags")):
		(st["gags"] as Node).call("draw_for", null)
	for h: Array in st.get("hidden", []):
		if is_instance_valid(h[0]):
			if int(h[1]) < 0:
				(h[0] as VisualInstance3D).visible = true
			else:
				(h[0] as VisualInstance3D).layers = int(h[1])
	if st.has("sub") and is_instance_valid(st["sub"]):
		(st["sub"] as Node).queue_free()

## The world's markers, which say things to a player and are no part of the picture: the diamond or chevron over
## each unit (CharacterVisual's marker, EnemyCue), the capture zone's ring, the spot board's rings, the combat tracers
## and flashes, and each weapon's muzzle flash and its light
static func markers(tree: SceneTree) -> Array[VisualInstance3D]:
	var out: Array[VisualInstance3D] = []
	if tree == null:
		return out
	var add := func(n: Variant) -> void:
		if n is VisualInstance3D and is_instance_valid(n) and not out.has(n):
			out.append(n)
	for node: Node in tree.root.find_children("*", "", true, false):
		if node is CharacterVisual:
			add.call(node.get("_marker"))
		elif node is WeaponFX:
			add.call(node.get("_flash"))
			add.call(node.get("_light"))
		elif node is CapturePoint:
			add.call(node.get_node_or_null("ZoneRing"))
		elif node is CombatFX or node.is_in_group(SpotBoard.GROUP):
			for v: Node in node.find_children("*", "VisualInstance3D", true, false):
				add.call(v)
	return out

## The frame's part of a `card_layout` card that nothing covers (card pixels): under the top strip, over the text band
## (wide) or the portrait's top edge (phone)
static func clear_box(card_layout: String) -> Rect2:
	var b := boxes_of(card_layout, Vector2(SIZES[card_layout]))
	var fr: Rect2 = b["frame"]
	var bottom: float = (b["band"] as Rect2).position.y if card_layout == "wide" else (b["portrait"] as Rect2).position.y
	return Rect2(fr.position.x, fr.position.y + TOP_STRIP, fr.size.x, bottom - fr.position.y - TOP_STRIP)

## The part of a grabbed picture of `tex` pixels (pixels of it) that a `card_layout` card draws in its frame box: cut,
## not squeezed. The wide card keeps the picture's middle. The phone card cuts closer and from the top, so that the
## middle of its clear box shows the same row of the picture as the middle of the wide's: one camera aim then centres
## a subject on both cards (with the middle cut the two clear middles lay 0.106 of the picture apart, and no box that
## fills 0.60 of the phone's clear area lay within 10 % of both, main's ruling of 2026-11-27 11:29).
static func grab_cut(card_layout: String, tex: Vector2) -> Rect2:
	var fr: Rect2 = boxes_of(card_layout, Vector2(SIZES[card_layout]))["frame"]
	var scale_f := maxf(fr.size.x / tex.x, fr.size.y / tex.y)
	if card_layout == "wide":
		var cut := fr.size / scale_f
		return Rect2((tex - cut) * 0.5, cut)
	var wide := grab_cut("wide", tex)
	var wide_fr: Rect2 = boxes_of("wide", Vector2(SIZES["wide"]))["frame"]
	var row := wide.position.y + (clear_box("wide").get_center().y - wide_fr.position.y) * wide.size.y / wide_fr.size.y
	var mid := clear_box(card_layout).get_center().y - fr.position.y
	scale_f = maxf(scale_f, mid / row)
	var own := fr.size / scale_f
	return Rect2((tex.x - own.x) * 0.5, clampf(row - mid / scale_f, 0.0, tex.y - own.y), own.x, own.y)

## The part of the grabbed picture (shares of GRAB_SIZE) that shows on a `card_layout` card: its cut (grab_cut), above
## the text band (wide) or the portrait's top (phone)
static func picture_area(card_layout: String) -> Rect2:
	var b := boxes_of(card_layout, Vector2(SIZES[card_layout]))
	var fr: Rect2 = b["frame"]
	var tex := Vector2(GRAB_SIZE)
	var cut := grab_cut(card_layout, tex)
	var bottom: float = (b["band"] as Rect2).position.y if card_layout == "wide" else (b["portrait"] as Rect2).position.y
	return Rect2(cut.position / tex, Vector2(cut.size.x, (bottom - fr.position.y) * cut.size.y / fr.size.y) / tex)

## The picture area under the top strip (shares of GRAB_SIZE): what clear_box shows
static func clear_area(card_layout: String) -> Rect2:
	var fr: Rect2 = boxes_of(card_layout, Vector2(SIZES[card_layout]))["frame"]
	var a := picture_area(card_layout)
	var strip := TOP_STRIP * grab_cut(card_layout, Vector2(GRAB_SIZE)).size.y / fr.size.y / GRAB_SIZE.y
	return Rect2(a.position.x, a.position.y + strip, a.size.x, a.size.y - strip)

## The frame's height on a `card_layout` card, as a share of the grabbed picture's (the cut keeps a share of it)
static func frame_share(card_layout: String) -> float:
	return grab_cut(card_layout, Vector2(GRAB_SIZE)).size.y / GRAB_SIZE.y

## Where `box` shows through `cam`, in shares of its viewport; an empty rect when any corner is behind the lens
static func screen_rect(cam: Camera3D, box: AABB) -> Rect2:
	return points_rect(cam, corners(box))

## The screen rect (0..1) around world points; empty when one is behind the camera
static func points_rect(cam: Camera3D, pts: Array) -> Rect2:
	var view := Vector2(cam.get_viewport().get_visible_rect().size)
	var r := Rect2()
	for i in pts.size():
		var p: Vector3 = pts[i]
		if cam.is_position_behind(p):
			return Rect2()
		var q := cam.unproject_position(p) / view
		r = Rect2(q, Vector2.ZERO) if i == 0 else r.expand(q)
	return r

static func corners(box: AABB) -> Array:
	var out: Array = []
	for i in 8:
		out.append(box.get_endpoint(i))
	return out

## The victim's height on `card_layout`'s frame, as a share of it
static func victim_share(rect: Rect2, card_layout: String) -> float:
	return rect.size.y / frame_share(card_layout)

## The share of a `card_layout` picture's centre third (its middle column, the picture's whole height) that the gag's
## drawn dust covers, alpha-weighted (main's LOOK fix 3: at most PUFF_COVER_MAX). Read off the gag's drawn() list as
## drawn for `c` (each blob a camera-facing disc of its radius; the end star and the body are no puff and are left out;
## not the MultiMesh: a headless engine keeps no instance data), sampled on a COVER_GRID square grid. 0 with no gag.
static func puff_cover(c: Camera3D, gags: Node, card_layout: String) -> float:
	if not is_instance_valid(gags) or not gags.has_method("drawn"):
		return 0.0
	var view := Vector2(c.get_viewport().get_visible_rect().size)
	var discs: Array = []
	for d: Array in gags.call("drawn"):
		var p: Vector3 = d[0]
		if int(d[2]) != 0 or float(d[3]) <= 0.0 or c.is_position_behind(p):
			continue
		var at := c.unproject_position(p)
		discs.append([at, at.distance_to(c.unproject_position(p + c.global_basis.x * float(d[1]))), float(d[3])])
	if discs.is_empty():
		return 0.0
	var area := picture_area(card_layout)
	var cell := Rect2((area.position + Vector2(area.size.x / 3.0, 0.0)) * view, Vector2(area.size.x / 3.0, area.size.y) * view)
	var sum := 0.0
	for iy in COVER_GRID:
		for ix in COVER_GRID:
			var q := cell.position + cell.size * Vector2((ix + 0.5) / COVER_GRID, (iy + 0.5) / COVER_GRID)
			var top := 0.0
			for d: Array in discs:
				if q.distance_to(d[0]) <= float(d[1]):
					top = maxf(top, float(d[2]))
			sum += top
	return sum / float(COVER_GRID * COVER_GRID)

## A closer cut, drawn at full size: when the victim (target.points, else the box's corners) is under VICTIM_CLEAR_MIN of
## the wide card's clear area high through `c`, the lens narrows until it is VICTIM_CLEAR_AIM; a victim big enough but
## over the strip or the band turns onto the clear middle. Then card LOOK k (main's LOOK of tiles11, 2026-11-27: a
## narrow lens pulled a wall over half the picture and hid a third of the victim): SIGHT_SEEN_MIN of the victim in free
## sight (walls and units), SIGHT_NEAR_MAX or less of the clear area under a near wall, and the victim the largest unit
## in the picture. The eye steps aside or up (never through a wall) until a place passes k and j at the closer lens;
## none does: the best wide-lens place that passes k, "j waived: k". Returns the branch that decided, with the numbers.
static func closer(c: Camera3D, target: Dictionary, space: PhysicsDirectSpaceState3D = null) -> String:
	var pts: Array = target.get("points", corners(target["box"]))
	var clear := clear_area("wide")
	var r := points_rect(c, pts)
	if r.size.y <= 0.0:
		return "no victim rect"
	var fov := c.fov
	var eye := c.global_position
	var box: AABB = target["box"]
	var ex: Array[RID] = []
	ex.assign(target.get("exclude", []))
	var victim: Array[RID] = []
	if not ex.is_empty():
		victim.append(ex[0])
	var flat := Vector3(box.get_center().x - eye.x, 0.0, box.get_center().z - eye.z)
	var across := flat.cross(Vector3.UP).normalized() if flat.length() > 0.01 else Vector3.RIGHT
	var wide_k := {}
	var first := {}
	for step: Vector2 in [Vector2.ZERO, Vector2(0.8, 0), Vector2(-0.8, 0), Vector2(0.8, 1), Vector2(-0.8, 1), Vector2(1.6, 0),
			Vector2(-1.6, 0), Vector2(1.6, 1), Vector2(-1.6, 1), Vector2(2.4, 0), Vector2(-2.4, 0), Vector2(0, 1)]:
		var e := eye + across * step.x + Vector3.UP * step.y
		if step != Vector2.ZERO and space and _blocked(space, eye, e, ex):
			continue
		c.global_position = e
		c.fov = fov
		if step != Vector2.ZERO:
			c.look_at(box.get_center(), Vector3.UP)
		var f0 := points_rect(c, pts).size.y / clear.size.y
		if f0 <= 0.0:
			continue
		# the wide lens, as aimed (the aim's own place) or turned on the victim
		var wide := {"eye": e, "fov": c.fov, "basis": c.global_basis, "fill": f0}
		var turned := f0 < VICTIM_CLEAR_MIN or not clear.encloses(points_rect(c, pts))
		if turned:
			_narrow(c, target, f0)
		var f1 := points_rect(c, pts).size.y / clear.size.y
		var k := _k(c, box, victim, ex, space)
		var here := {"eye": e, "fov": c.fov, "basis": c.global_basis, "fill": f1, "k": k}
		if first.is_empty():
			first = here
		var j_ok := f1 >= VICTIM_CLEAR_MIN and clear.encloses(points_rect(c, pts).grow(-0.002))
		if bool(k["ok"]) and j_ok:
			return "%s%s: fov %.1f -> %.1f deg, victim %.3f -> %.3f of the wide clear area; %s" % [
				("the place alone" if not turned else ("closer" if f0 < VICTIM_CLEAR_MIN else "turned to the clear middle")),
				"" if step == Vector2.ZERO else " (stepped %.1f m aside, %.1f m up)" % [step.x, step.y], fov, c.fov, f0, f1, k["said"]]
		if wide_k.is_empty() and space:
			c.global_position = wide["eye"]
			c.fov = wide["fov"]
			c.global_basis = wide["basis"]
			var kw := _k(c, box, victim, ex, space)
			if bool(kw["ok"]):
				wide_k = wide.merged({"k": kw, "step": step})
	if not wide_k.is_empty():
		c.global_position = wide_k["eye"]
		c.fov = wide_k["fov"]
		c.global_basis = wide_k["basis"]
		return "j waived: k (no place passes k at the closer lens; the wide lens stepped %.1f m aside, %.1f m up): fov %.1f deg, victim %.3f of the wide clear area; %s" % [
			wide_k["step"].x, wide_k["step"].y, c.fov, wide_k["fill"], wide_k["k"]["said"]]
	c.global_position = first.get("eye", eye)
	c.fov = first.get("fov", fov)
	if first.has("basis"):
		c.global_basis = first["basis"]
	return "no place passes k: the first lens kept, fov %.1f -> %.1f deg, victim %.3f of the wide clear area; %s" % [fov, c.fov,
		float(first.get("fill", 0.0)), (first.get("k", {}) as Dictionary).get("said", "no sight measured")]

## Narrows `c` from a victim `fill` of the wide clear area to VICTIM_CLEAR_AIM (no wider) and centres it on the clear middle
static func _narrow(c: Camera3D, target: Dictionary, fill: float) -> void:
	var clear := clear_area("wide")
	var tan_v := tan(deg_to_rad(c.fov) * 0.5) * minf(fill / VICTIM_CLEAR_AIM, 1.0)
	c.fov = rad_to_deg(atan(tan_v)) * 2.0
	c.look_at((target["box"] as AABB).get_center(), Vector3.UP)
	c.rotate_object_local(Vector3.RIGHT, -atan((0.5 - clear.get_center().y) * 2.0 * tan_v))

## card LOOK k (2026-11-27): the victim SIGHT_SEEN_MIN or more in free sight (a SIGHT_X x SIGHT_Y grid on its box,
## square to the view; walls and units stop a ray, the victim's own body does not), a near wall over SIGHT_NEAR_MAX of the
## wide clear area or less (a 16x8 ray grid, walls nearer than half the way to the victim), and no unit in the picture
## drawn taller than the victim. The checks (tests/lib/card_sight.gd) hold 0.85 and 0.25; this aims with a margin.
const SIGHT_SEEN_MIN := 0.85
const SIGHT_NEAR_MAX := 0.25
const SIGHT_X := 7
const SIGHT_Y := 12
const UNIT_MASK := 2 | 4 # BaseCharacter.TEAM_LAYER
static func _k(c: Camera3D, box: AABB, victim: Array[RID], ex: Array[RID], space: PhysicsDirectSpaceState3D) -> Dictionary:
	if space == null:
		return {"ok": true, "said": "no sight measured"}
	var eye := c.global_position
	var mid := box.get_center()
	var flat := Vector3(mid.x - eye.x, 0.0, mid.z - eye.z)
	var across := flat.cross(Vector3.UP).normalized() if flat.length() > 0.01 else Vector3.RIGHT
	var half_w := 0.5 * maxf(absf(across.x) * box.size.x + absf(across.z) * box.size.z, 0.2)
	var seen := 0
	for iy in SIGHT_Y:
		for ix in SIGHT_X:
			var p := Vector3(mid.x, box.position.y + box.size.y * (iy + 0.5) / SIGHT_Y, mid.z) + across * half_w * ((ix + 0.5) / SIGHT_X * 2.0 - 1.0)
			var q := PhysicsRayQueryParameters3D.create(eye, p, WALL_MASK | UNIT_MASK, victim)
			q.collide_with_areas = false
			if space.intersect_ray(q).is_empty():
				seen += 1
	var view := Vector2(c.get_viewport().get_visible_rect().size)
	var clear := clear_area("wide")
	var reach := eye.distance_to(mid) * 0.5
	var near := 0
	for iy in 8:
		for ix in 16:
			var sq := (clear.position + clear.size * Vector2((ix + 0.5) / 16.0, (iy + 0.5) / 8.0)) * view
			var o := c.project_ray_origin(sq)
			if _blocked(space, o, o + c.project_ray_normal(sq) * reach, ex):
				near += 1
	var vr := points_rect(c, corners(box)).intersection(clear)
	var vh := vr.get_area()
	var tallest := 0.0
	for u: Node in c.get_tree().root.find_children("*", "CharacterBody3D", true, false):
		var b := u as Node3D
		if not (u is BaseCharacter) or not b.is_visible_in_tree() or Vector2(b.global_position.x - mid.x, b.global_position.z - mid.z).length() < 0.8:
			continue
		var ur := points_rect(c, corners(AABB(b.global_position - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 1.8, 0.6))))
		if ur.size.y > 0.0 and ur.intersects(clear):
			tallest = maxf(tallest, ur.intersection(clear).get_area()) # its drawn area in the clear area (a killer's head
			# over the shoulder, cut by the band, was 0.87 of the victim by height and about twice it by area: tiles14)
	var sv := float(seen) / (SIGHT_X * SIGHT_Y)
	var sn := float(near) / 128.0
	return {"ok": sv >= SIGHT_SEEN_MIN + 0.02 and sn <= SIGHT_NEAR_MAX - 0.03 and tallest <= vh, "seen": sv, "near": sn,
		"said": "sight %.2f seen, %.2f near, largest other unit by area %.2f of the victim" % [sv, sn, tallest / maxf(vh, 0.001)]}

## Both layouts show it: inside the two picture areas (with a small margin)
static func in_picture(rect: Rect2) -> bool:
	var both := picture_area("wide").intersection(picture_area("phone")).grow(-0.01)
	return rect.size.y > 0.0 and both.encloses(rect)

## Places `c` (in its SubViewport) to frame target.box (the victim) inside both layouts' pictures, MIN_VICTIM high or
## more, with nothing between, and target.killer in the picture when a place allows it. Candidates: over and beside
## the killer's shoulder at three distances and two heights, looking at the victim or between it and the killer; the
## best by a measured score (each one unprojected). None fits: the camera goes along the line of sight until the
## victim is AIM_VICTIM high. Returns {eye, victim (rect), share, killer_in, clear, candidates, fallback}.
static func aim(c: Camera3D, target: Dictionary, space: PhysicsDirectSpaceState3D) -> Dictionary:
	var box: AABB = target["box"]
	var v := box.get_center()
	var k: Vector3 = target.get("killer", Vector3.INF)
	var exclude: Array[RID] = []
	exclude.assign(target.get("exclude", []))
	var flat := Vector3(v.x - k.x, 0.0, v.z - k.z) if k.is_finite() else Vector3.ZERO
	if flat.length() < 0.5:
		flat = -c.global_basis.z
		flat.y = 0.0
	var d := flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD
	var pts: Array = target.get("points", corners(box))
	var subject: Array = target.get("subject", []) # a hat shot's hat: inside the picture too (LOOK fix 2)
	if target.get("poster", false) and not subject.is_empty():
		return aim_poster(c, target, space)
	var base := k if k.is_finite() else v - d * 8.0 - Vector3.UP * (v.y - box.position.y)
	# from behind the killer, and from halfway to the victim (a 12 m kill framed from behind the killer is small)
	var bases: Array = [base]
	if k.is_finite():
		bases.append(k.lerp(Vector3(v.x, k.y, v.z), 0.45))
	var clutter := _clutter(c, bases, v)
	var best := {}
	var best_score := -INF
	var n := 0
	for b: Vector3 in bases:
		for side: float in [0.0, 0.6, -0.6, 1.2, -1.2]:
			for back: float in [2.5, 5.0, 8.0]:
				for up: float in [1.7, 3.5]:
					var eye := b - d.rotated(Vector3.UP, side) * back + Vector3.UP * up
					if _blocked(space, b + Vector3.UP * 1.5, eye, exclude):
						continue # the eye would be in or behind a wall
					for w: float in [0.0, 0.3, 0.5]:
						var look := v.lerp(k, w) if k.is_finite() else v
						if (look - eye).normalized().cross(Vector3.UP).length() < 0.05:
							continue
						c.global_position = eye
						c.look_at(look, Vector3.UP)
						n += 1
						var r := _measure(c, box, k, space, exclude, pts, subject)
						var cover := _covered(c, clutter, eye.distance_to(v))
						var score := (100.0 if r["fits"] else 0.0) + (30.0 if r["clear"] else 0.0) + (20.0 if r["killer_in"] else 0.0) \
							+ minf(float(r["share"]), 0.3) * 50.0 - absf((r["victim"] as Rect2).get_center().x - 0.5) * 10.0 - cover * 60.0
						if score > best_score:
							best_score = score
							best = r.merged({"eye": eye, "look": look, "cover": cover})
	if best.is_empty() or not best["fits"] or not best["clear"]:
		# along the line of sight from the best place (or straight behind) until the victim is AIM_VICTIM high
		var from: Vector3 = best.get("eye", base - d * 5.0 + Vector3.UP * 1.7)
		var need := box.size.y / (2.0 * AIM_VICTIM * tan(deg_to_rad(c.fov) * 0.5) * frame_share("wide"))
		var eye := v + (from - v).normalized() * minf(need, from.distance_to(v))
		var hit := space.intersect_ray(_ray(v, eye, exclude)) if space else {}
		if not hit.is_empty():
			eye = (hit["position"] as Vector3).lerp(v, 0.1)
		c.global_position = eye
		c.look_at(v, Vector3.UP)
		best = _measure(c, box, k, space, exclude, pts, subject).merged({"eye": eye, "look": v, "fallback": true,
			"cover": _covered(c, clutter, eye.distance_to(v))})
	c.global_position = best["eye"]
	c.look_at(best["look"], Vector3.UP)
	best["candidates"] = n
	return best

## The box a poster's victim+hat box is aimed at (shares of the grabbed picture): POSTER_FILL_AIM of the lower clear
## area high, at the middle of the room
static func poster_band() -> Rect2:
	var room := poster_room()
	var low := INF
	for layout: String in SIZES:
		low = minf(low, clear_area(layout).size.y)
	var h := minf(low * POSTER_FILL_AIM, room.size.y)
	return Rect2(room.position.x, room.get_center().y - h * 0.5, room.size.x, h)

## Where a poster's victim+hat box may be: inside both layouts' clear areas, POSTER_GAP of each one's height (and a
## margin) from its top and bottom, in their middle 70 % across
static func poster_room() -> Rect2:
	var x0 := -INF
	var x1 := INF
	var y0 := -INF
	var y1 := INF
	for layout: String in SIZES:
		var a := clear_area(layout)
		x0 = maxf(x0, a.position.x + a.size.x * (1.0 - POSTER_MIDDLE) * 0.5)
		x1 = minf(x1, a.end.x - a.size.x * (1.0 - POSTER_MIDDLE) * 0.5)
		y0 = maxf(y0, a.position.y + a.size.y * POSTER_GAP + POSTER_MARGIN)
		y1 = minf(y1, a.end.y - a.size.y * POSTER_GAP - POSTER_MARGIN)
	return Rect2(x0, y0, x1 - x0, y1 - y0)

## The smaller share of a layout's clear area (its height) that `rect` fills
static func poster_fill(rect: Rect2) -> float:
	var out := INF
	for layout: String in SIZES:
		out = minf(out, rect.size.y / clear_area(layout).size.y)
	return out

## The larger distance, up-down, of `rect`'s middle from a layout's clear area's (a share of that area's height)
static func poster_off(rect: Rect2) -> float:
	var out := 0.0
	for layout: String in SIZES:
		var a := clear_area(layout)
		out = maxf(out, absf(rect.get_center().y - a.get_center().y) / a.size.y)
	return out

## Nothing solid (the world, a unit's body) within EYE_CLEAR_M of `eye`: the lens never cuts into a wall or a body
static func eye_free(space: PhysicsDirectSpaceState3D, eye: Vector3) -> bool:
	if space == null:
		return true
	var ball := SphereShape3D.new()
	ball.radius = EYE_CLEAR_M
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = ball
	q.transform = Transform3D(Basis.IDENTITY, eye)
	q.collision_mask = WALL_MASK | BODY_MASK
	q.collide_with_areas = false
	return space.intersect_shape(q, 1).is_empty()

## A hat shot's poster: places `c` so victim (target.box) and hat (target.subject, its vertices) together fill the
## poster band's height, centred in it. Places: around the victim from the killer's side (7 bearings, 3 eye heights), each
## solved by measure (distance from the union's height, pitch from its middle; 6 rounds); the best by score: both in
## the band, nothing between (walls, and the killer's body when it is nearer than the victim), little clutter, near the
## shot's line. Returns aim()'s report plus {poster, hat_share, victim_share, hat (rect), side, up}.
static func aim_poster(c: Camera3D, target: Dictionary, space: PhysicsDirectSpaceState3D) -> Dictionary:
	var box: AABB = target["box"]
	var subject: Array = target["subject"]
	var pts: Array = corners(box) + subject
	var v := box.get_center()
	var feet := Vector3(v.x, box.position.y, v.z)
	var k: Vector3 = target.get("killer", Vector3.INF)
	var exclude: Array[RID] = []
	exclude.assign(target.get("exclude", []))
	var flat := Vector3(v.x - k.x, 0.0, v.z - k.z) if k.is_finite() else Vector3.ZERO
	if flat.length() < 0.5:
		flat = -c.global_basis.z
		flat.y = 0.0
	var d := flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD
	var top := box.end.y
	var hat_mid := Vector3.ZERO
	for p: Vector3 in subject:
		top = maxf(top, p.y)
		hat_mid += p / float(subject.size())
	var mid := Vector3(v.x, (feet.y + top) * 0.5, v.z)
	var band := poster_band()
	var room := poster_room()
	var tan_v := tan(deg_to_rad(c.fov) * 0.5)
	var clutter := _clutter(c, [feet - d * 6.0 + Vector3.UP * 1.2], v)
	var best := {}
	var best_score := -INF
	var n := 0
	# the far bearings are the open side when a wall stands on the killer's (the tight camera is 3 m from the victim)
	for side: float in [0.0, 0.5, -0.5, 1.0, -1.0, 1.5, -1.5, 2.1, -2.1, 2.7, -2.7, PI]:
		for up: float in [1.5, 2.4, 0.9]:
			var out_dir := -d.rotated(Vector3.UP, side)
			var dist := (top - feet.y) / (2.0 * tan_v * band.size.y)
			var pitch := 0.0
			var r := Rect2()
			for i in 6:
				c.global_position = feet + out_dir * dist + Vector3.UP * up
				c.look_at(mid, Vector3.UP)
				c.rotate_object_local(Vector3.RIGHT, pitch)
				r = points_rect(c, pts)
				if r.size.y <= 0.0 or i == 5:
					break
				dist *= maxf(r.size.y / band.size.y, r.size.x / band.size.x)
				pitch -= atan((r.get_center().y - band.get_center().y) * 2.0 * tan_v)
			if r.size.y <= 0.0:
				continue
			n += 1
			var eye := c.global_position
			var vr := points_rect(c, corners(box))
			var hr := points_rect(c, subject)
			var fill := poster_fill(r)
			var off := poster_off(r)
			var fits := room.encloses(r) and fill >= POSTER_FILL and off <= POSTER_CENTRE
			# both ways: a ray that starts inside a wall does not hit it
			var free := eye_free(space, eye)
			var clear := free and not _blocked(space, eye, v, exclude) and not _blocked(space, eye, hat_mid, exclude) \
				and not _blocked(space, v, eye, exclude) and not _blocked(space, hat_mid, eye, exclude)
			var k_in := false
			var k_over := false
			if k.is_finite():
				var kb := AABB(k - Vector3(0.3, 1.2, 0.3), Vector3(0.6, 1.8, 0.6))
				var kr := screen_rect(c, kb)
				k_in = in_picture(kr)
				# a killer wholly behind the lens covers nothing (the 5 m shot: the eye stands between the two)
				var back := 0
				for q: Vector3 in corners(kb):
					back += 1 if c.is_position_behind(q) else 0
				k_over = eye.distance_to(k) < eye.distance_to(v) and back < 8 and (kr.size.y <= 0.0 or kr.intersects(r))
			var cover := _covered(c, clutter, eye.distance_to(v))
			var score := (100.0 if fits else 0.0) + (40.0 if clear else 0.0) - (40.0 if k_over else 0.0) - cover * 60.0 \
				- absf(side) * 4.0 - absf(up - 1.5) * 2.0
			if score > best_score:
				best_score = score
				best = {"victim": vr, "hat": hr, "subject": hr, "share": minf(victim_share(vr, "wide"), victim_share(vr, "phone")),
					"victim_share": minf(victim_share(vr, "wide"), victim_share(vr, "phone")),
					"hat_share": minf(victim_share(hr, "wide"), victim_share(hr, "phone")), "fits": fits, "killer_in": k_in,
					"killer_over": k_over, "clear": clear, "fallback": false, "eye": eye, "basis": c.global_basis, "look": mid,
					"cover": cover, "side": side, "up": up, "poster": true, "fill": fill, "off": off, "union": r, "eye_free": free}
	if best.is_empty():
		return _measure(c, box, k, space, exclude, corners(box), subject).merged({"eye": c.global_position, "look": v,
			"fallback": true, "cover": 0.0, "candidates": 0, "poster": true, "hat_share": 0.0, "victim_share": 0.0})
	c.global_transform = Transform3D(best["basis"], best["eye"])
	best["candidates"] = n
	return best

static func _measure(c: Camera3D, box: AABB, killer: Vector3, space: PhysicsDirectSpaceState3D, exclude: Array[RID],
		pts: Array = [], subject: Array = []) -> Dictionary:
	var r := points_rect(c, pts if not pts.is_empty() else corners(box))
	var share := minf(victim_share(r, "wide"), victim_share(r, "phone"))
	var sr := points_rect(c, subject) if not subject.is_empty() else Rect2()
	var subject_in := subject.is_empty() or (sr.size.y > 0.0 and in_picture(sr))
	var k_in := false
	if killer.is_finite():
		var kr := screen_rect(c, AABB(killer - Vector3(0.3, 1.2, 0.3), Vector3(0.6, 1.8, 0.6)))
		k_in = in_picture(kr)
	return {"victim": r, "share": share, "fits": in_picture(r) and share >= MIN_VICTIM * 1.2 and subject_in, "killer_in": k_in,
		"subject": sr,
		"clear": not _blocked(space, c.global_position, box.get_center(), exclude), "fallback": false}

## Foreground clutter: drawn meshes near the candidate eyes that stand above the ground (a sign, a wall, a crate stack)
## and are no bigger than a house. A collider-free prop (the Tax Notice board) stops no ray, so this reads the meshes.
## Each as {box, mid}; the victim's flying body and the puppets are far from the eyes or small and drop out.
static func _clutter(c: Camera3D, bases: Array, v: Vector3) -> Array:
	var out: Array = []
	var reach := 0.0
	for b: Vector3 in bases:
		reach = maxf(reach, b.distance_to(v))
	var floor_y: float = (bases[0] as Vector3).y - 1.2 # the bases stand at the killer's chest
	for n: Node in c.get_tree().root.find_children("*", "GeometryInstance3D", true, false):
		var g := n as GeometryInstance3D
		if g == null or not g.is_visible_in_tree() or (g.layers & c.cull_mask) == 0 or g is MultiMeshInstance3D:
			continue
		var box := g.global_transform * g.get_aabb()
		if box.size.length() < 0.8 or box.size.length() > CLUTTER_MAX_M or box.end.y < floor_y + CLUTTER_MIN_TOP_M or _on_unit(g):
			continue
		var mid := box.get_center()
		for b: Vector3 in bases:
			if mid.distance_to(b) < reach * 0.8:
				out.append({"box": box, "mid": mid})
				break
	return out

## Part of a unit (a puppet's body, hat, weapon): units are the picture, not clutter
static func _on_unit(n: Node) -> bool:
	var p := n.get_parent()
	for i in 8:
		if p == null:
			return false
		if p is BaseCharacter:
			return true
		p = p.get_parent()
	return false

## The share of the picture (both layouts) covered by clutter nearer the eye than half the way to the victim
static func _covered(c: Camera3D, clutter: Array, to_victim: float) -> float:
	var both := picture_area("wide").intersection(picture_area("phone"))
	var area := both.get_area()
	var sum := 0.0
	for cl: Dictionary in clutter:
		var box: AABB = cl["box"]
		var near := Vector3(clampf(c.global_position.x, box.position.x, box.end.x), clampf(c.global_position.y, box.position.y,
			box.end.y), clampf(c.global_position.z, box.position.z, box.end.z))
		if c.global_position.distance_to(near) > to_victim * 0.5:
			continue
		var r := points_rect(c, corners(box))
		if r.size == Vector2.ZERO: # it reaches behind the eye: the eye stands at it
			sum += 0.5
			continue
		sum += r.intersection(both).get_area() / area
	return minf(sum, 1.0)

static func _ray(from: Vector3, to: Vector3, exclude: Array[RID]) -> PhysicsRayQueryParameters3D:
	var q := PhysicsRayQueryParameters3D.create(from, to, WALL_MASK, exclude)
	q.collide_with_areas = false
	return q

static func _blocked(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, exclude: Array[RID]) -> bool:
	return space != null and not space.intersect_ray(_ray(from, to, exclude)).is_empty()

# ---- the card ------------------------------------------------------------------------------------

## A card node of `layout` ("wide" or "phone") at its full size; scale it to show it smaller
static func make(card_spec: Dictionary, card_layout: String = "wide", card_frame: Texture2D = null) -> ShareCard:
	var card := ShareCard.new()
	card.name = "ShareCard"
	card.spec_data = card_spec
	card.layout = card_layout if SIZES.has(card_layout) else "wide"
	card.frame = card_frame
	card.size = Vector2(SIZES[card.layout])
	card.custom_minimum_size = card.size
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.clip_contents = true
	var path := str(card_spec.get("portrait", ""))
	card.face = load(path) as Texture2D if path != "" else null
	card._build()
	return card

## The rectangles of the card's parts in its own pixels: {frame, band, portrait, headline, byline, top, play}
func boxes() -> Dictionary:
	return boxes_of(layout, size)

static func boxes_of(card_layout: String, s: Vector2) -> Dictionary:
	if card_layout == "phone":
		var band_top := s.y * 0.6
		var p := s.x * 0.34
		var head_top := band_top + p * 0.6 + 56
		return {"frame": Rect2(0, 0, s.x, band_top), "band": Rect2(0, band_top, s.x, s.y - band_top),
			"portrait": Rect2(s.x * 0.5 - p * 0.5, band_top - p * 0.45, p, p),
			"byline": Rect2(40, band_top + p * 0.6, s.x - 80, 44), "headline": Rect2(40, head_top, s.x - 80, s.y - head_top - 96),
			"play": Rect2(40, s.y - 72, s.x - 80, 40), "top": Rect2(28, 24, s.x - 56, 40)}
	var band_h := s.y * 0.36
	var pad := 24.0
	var p2 := band_h - pad
	var x := p2 + pad * 3.0
	return {"frame": Rect2(0, 0, s.x, s.y), "band": Rect2(0, s.y - band_h, s.x, band_h),
		"portrait": Rect2(pad, s.y - band_h - pad * 1.5, p2 + pad * 0.5, p2 + pad * 0.5),
		"byline": Rect2(x, s.y - band_h + 16, s.x - x - pad, 40),
		"headline": Rect2(x, s.y - band_h + 62, s.x - x - pad, band_h - 62 - 52), "play": Rect2(x, s.y - 44, s.x - x - pad, 32),
		"top": Rect2(28, 22, s.x - 56, 40)}

func _label(node_name: String, text: String, font_size: int, colour: Color, box: Rect2, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.name = node_name
	l.text = text
	var ls := LabelSettings.new()
	ls.font_size = font_size
	ls.font_color = colour
	ls.outline_size = maxi(4, font_size / 6)
	ls.outline_color = INK
	l.label_settings = ls
	# wrap first, then the box: a label sized while it does not wrap grows to its one-line width and keeps it
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	l.position = box.position
	l.size = box.size
	return l

func _build() -> void:
	var b := boxes()
	var s := spec_data
	if s.is_empty():
		return
	var phone := layout == "phone"
	var centre := HORIZONTAL_ALIGNMENT_CENTER if phone else HORIZONTAL_ALIGNMENT_LEFT
	var long := str(s["headline"]).length() > 70
	_label("Top", "%s  -  %s" % [GAME_NAME, PlayOfMatch.SCREEN_NAME.to_upper()], 24 if phone else 22, CREAM, b["top"], HORIZONTAL_ALIGNMENT_LEFT)
	_label("Byline", byline(s), 30 if phone else 28, GOLD, b["byline"], centre)
	var hb: Rect2 = b["headline"]
	if award_fits(str(s.get("award", ""))): # lane finale (main's ruling 2): the hero's award, one line under the byline
		var by: Rect2 = b["byline"]
		_label("Award", str(s["award"]), AWARD_SIZE, CREAM, Rect2(by.position.x, by.end.y, by.size.x, AWARD_SIZE + 8), centre)
		hb = Rect2(hb.position.x, hb.position.y + AWARD_SIZE + 8, hb.size.x, hb.size.y - AWARD_SIZE - 8)
	_label("Headline", ("\"%s\"" % s["headline"]) if not s["fallback"] else str(s["headline"]),
		(40 if long else 52) if phone else (32 if long else 40), CREAM, hb, centre)
	_label("Play", play_line(), 26 if phone else 22, GOLD, b["play"], centre)

## Lane finale: the award line's font size; it shows only when it fits on one line in both layouts' byline width
const AWARD_SIZE := 20

func award_fits(text: String) -> bool:
	if text == "":
		return false
	var w := get_theme_default_font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, AWARD_SIZE).x + 8.0
	return SIZES.keys().all(func(l: String) -> bool: return w <= (boxes_of(l, Vector2(SIZES[l]))["byline"] as Rect2).size.x)

## The smallest headline size: a longer quip than fits at this size is cut with an ellipsis
const HEADLINE_MIN := 22

func _ready() -> void:
	fit_headline()

## Shrinks the headline until all its lines show in its box (a label measures its lines only inside the tree)
func fit_headline() -> void:
	var h := get_node_or_null("Headline") as Label
	if h == null:
		return
	while h.get_line_count() > h.get_visible_line_count() and h.label_settings.font_size > HEADLINE_MIN:
		h.label_settings.font_size -= 2
		h.label_settings.outline_size = maxi(4, h.label_settings.font_size / 6)

## The headline's real bottom in card pixels: its top plus its shown lines' height
func headline_bottom() -> float:
	var h := get_node_or_null("Headline") as Label
	if h == null:
		return 0.0
	return h.position.y + h.get_visible_line_count() * (h.get_line_height() + h.label_settings.line_spacing)

func _draw() -> void:
	var b := boxes()
	var fr: Rect2 = b["frame"]
	if frame:
		draw_texture_rect_region(frame, fr, grab_cut(layout, Vector2(frame.get_size()))) # cut, not squeezed
	else:
		draw_rect(fr, CommanderCast.colour(int(spec_data.get("team", 0))).darkened(0.35))
	draw_rect(b["band"], Color(INK, 0.92))
	draw_rect(Rect2(0, 0, size.x, TOP_STRIP), Color(INK, 0.55)) # the top strip under the game's name
	var p: Rect2 = b["portrait"]
	draw_rect(p, CREAM)
	var inner := p.grow(-6.0)
	draw_rect(inner, CommanderCast.colour(int(spec_data.get("team", 0))))
	if face:
		draw_texture_rect_region(face, inner, Rect2(0, face.get_height() * 0.085, face.get_width(), face.get_width())) # the head and the tub, as the radio card
