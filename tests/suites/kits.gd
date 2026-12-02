extends "res://tests/lib/test_case.gd"
# Feature kits (2026-11-25): every role gets its own three abilities, F tool, E gadget, Q big moment (GAME_DESIGN 5 "Kits").
#   part=why (default: all parts)
#     why: button 1 says why it did nothing (a reason over the tool cell for 1.5 s and a dull click), and while the
#          tool would work the crosshair shows the role's marker (hook, lens, wall, pot). The design owner, 2026-11-25: "F seems
#          broken for every role but the Cook" -- it was silent.
#     frame: (step 2) each role's own F E Q cells with names and bars, the old shared Bandage and Blazing cells gone
#          for a kit role, E and Q run the role's gadget and big moment (offline, and on the server from the KIT bits),
#          EV_KIT carries the cooldown and charge to a client, the touch buttons carry the role's icons and stay off the
#          open score sheet, and the readable reason (main's look, 2026-11-25): >= 18 px, contrast >= 4.5:1 on its
#          plate, inside the view, on no other HUD block and never under the commander's radio card; the hook >= 24 px,
#          the Sapper's wall a depth-tested ghost with a footprint.
# The role code is looked up by path, so the suite runs (and fails with numbers) on a tree without the kits.

const ROLES_PATH := "res://scripts/roles/roles.gd"
const KitLedge := preload("res://tests/lib/kit_ledge.gd")
## The Cove's clear strip along the south lane (MapDef.test_spots; the roles suite uses it too)
const STRIP := Vector3(-25.0, 0.05, -26.0)
const EAST := Vector3(1.0, 0.0, 0.0)

var R: GDScript = null

func run() -> void:
	timeout_sec = 600.0
	R = load(ROLES_PATH) as GDScript
	var part: String = arg("part", "all")
	var parts := part.split(",")
	if part == "all" or parts.has("frame"):
		await check_frame()
	if part == "all" or parts.has("why"):
		await check_why()
	if part == "all" or parts.has("frame"):
		await check_touch() # last: it boots with the touch screen forced on
	if part == "all" or parts.has("cells"):
		await check_cell_text()
	if part == "all" or parts.has("leak"):
		await check_spot_leak()
	if part == "all" or parts.has("replay"):
		await check_old_replay()
	if part == "all" or parts.has("net"):
		await check_kit_net()

func stage_box(center: Vector3, box_size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = box_size
	shape.shape = box
	body.add_child(shape)
	main_node.add_child(body)
	body.global_position = center
	return body

## One press of button 1 (F) as the player makes it
func press_tool() -> void:
	Input.action_press(&"role_tool")
	await frames(2)
	Input.action_release(&"role_tool")
	await frames(2)

## Stands the player on the strip as `role`, facing east, its tool ready; `aim` is the point the crosshair is on
func stand(p: Player, role: StringName, at: Vector3, aim: Vector3) -> Node:
	var state: Node = R.assign(p, role)
	place(p, at)
	p.rotation.y = yaw_towards(at, Vector3(aim.x, at.y, aim.z))
	await frames(8) # landed: is_on_floor() is fresh
	state.tool_cooldown = 0.0
	await aim_at(p, aim)
	return state

## What the screen shows now: [the reason text or "", is it shown, the marker kind, the clicks so far]
func screen(layer: Node) -> Array:
	var why := layer.get("why_label") as Label if layer else null
	var mark := layer.get("mark") as Control if layer else null
	var deny := layer.get("deny") as AudioStreamPlayer if layer else null
	return [why.text if why else "", why != null and why.visible, mark.get("mark") if mark else &"", int(layer.get("denies")) if layer and layer.get("denies") != null else -1, deny != null and deny.stream != null]

var ledge_misses: Array = [] ## what the camera ray struck at each refused candidate

## Stands the Boarder on the first real ledge whose grapnel the shoulder camera's ray takes: [feet, aim] or []
func stand_on_ledge(p: Player) -> Array:
	for c: Array in KitLedge.candidates(p, flags()):
		await stand(p, &"boarder", c[0], c[1])
		for i in 6:
			KitLedge.steer(p, c[1])
			await frames(1)
		if KitLedge.camera_takes(p):
			return c
		ledge_misses.append(KitLedge.camera_hit(p))
	return []

func check_why() -> void:
	await boot(5)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true) # the player stands and lands; the bots stand still
	p.force_mouse_focus = true
	var layer := main_node.get_node_or_null("RoleLayer")
	var enemy: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	place(enemy, STRIP + Vector3(30.0, 0.0, 0.0))
	var sky := STRIP + Vector3(20.0, 40.0, 0.0)

	# ---- a press that does nothing: every role says why, and clicks ----
	var fails := {}
	# Boarder: the sky holds no ledge
	var st: Node = await stand(p, &"boarder", STRIP, sky)
	await press_tool()
	fails["boarder"] = screen(layer) + [st.tool_uses]
	# Lookout: no enemy in the cone (the enemy stands east; the glass looks north)
	st = await stand(p, &"lookout", STRIP, STRIP + Vector3(0.0, 1.5, -30.0))
	await press_tool()
	fails["lookout"] = screen(layer) + [st.tool_uses]
	# Sapper: a crate stands where the wall would go
	var crate := stage_box(STRIP + Vector3(1.4, 0.6, 0.0), Vector3(1.0, 1.2, 1.0))
	st = await stand(p, &"sapper", STRIP, STRIP + Vector3(10.0, 0.5, 0.0))
	await press_tool()
	fails["sapper"] = screen(layer) + [st.tool_uses]
	crate.queue_free()
	# Cook: in the air (no ground for the pot)
	st = await stand(p, &"cook", STRIP, STRIP + Vector3(10.0, 0.5, 0.0))
	place(p, STRIP + Vector3(0.0, 4.0, 0.0))
	await frames(1)
	await press_tool()
	fails["cook"] = screen(layer) + [st.tool_uses]
	var want := {"boarder": "No ledge in reach", "lookout": "No enemy in the glass", "sapper": "No room for sandbags", "cook": "No ground for the pot"}
	var said := 0
	var clicks := 0
	var last_clicks := 0
	var lines: Array = []
	for role: String in want:
		var f: Array = fails[role]
		if f[0] == want[role] and f[1] and f[5] == 0:
			said += 1
		if f[3] > last_clicks and f[4]:
			clicks += 1
		last_clicks = f[3]
		lines.append("%s: '%s' shown %s, clicks %d, uses %d" % [role, f[0], f[1], f[3], f[5]])
	check("F refused: every role's press that does nothing shows its reason over the tool cell (and uses nothing)", said == want.size(), "; ".join(lines))
	check("... and each refused press plays the dull click (a sound file, one play a press)", clicks == want.size(), "clicks %d of %d" % [clicks, want.size()])
	# the reason goes after 1.5 s
	await sim_seconds(1.7)
	var gone := screen(layer)
	check("... and the reason is gone after 1.5 s", not gone[1], "shown %s" % gone[1])

	# ---- while the tool would work, the crosshair shows the role's marker; the press then works ----
	var marks := {}
	# a real ledge of the map (a pull lands only on the navmesh, so a staged box does not do): searched near the flags
	var found := await stand_on_ledge(p)
	if found.is_empty():
		marks["boarder"] = ["no ledge the shoulder camera's ray takes: %s" % str(ledge_misses.slice(0, 6)), "hook"]
	else:
		await frames(2)
		marks["boarder"] = [screen(layer)[2], "hook"]
		print("  ledge at %s, aim %s" % [str(found[0].snapped(Vector3.ONE * 0.1)), str(found[1].snapped(Vector3.ONE * 0.1))])
	st = await stand(p, &"lookout", STRIP, enemy.global_position + Vector3(0.0, 1.1, 0.0))
	await frames(2)
	marks["lookout"] = [screen(layer)[2], "lens"]
	var idle_marks := {}
	for placed: Array in [[&"sapper", "wall"], [&"cook", "pot"]]: # play-test 2 (b): a placement tool shows while F is held
		st = await stand(p, placed[0], STRIP, STRIP + Vector3(10.0, 0.5, 0.0))
		var lm: Object = layer.get("mark") if layer else null
		var g := lm.get("ghost") as Node3D if lm else null
		var fp := lm.get("footprint") as Node3D if lm else null
		idle_marks[String(placed[0])] = [screen(layer)[2], g != null and g.is_visible_in_tree(), fp != null and fp.is_visible_in_tree(), int(st.tool_cooldown * 10.0) == 0]
		Input.action_press(&"role_tool")
		await frames(2)
		marks[String(placed[0])] = [screen(layer)[2], placed[1]]
		ToolHold.clear() # cancelled: the release places nothing
		Input.action_release(&"role_tool")
		await frames(2)
	print("  placement tools, F not held: %s" % str(idle_marks))
	check("play-test 2 (b): F not held, tool ready, room in front: NO ghost wall and NO pot ring (Sapper, Cook)",
		idle_marks.size() == 2 and idle_marks.values().all(func(v: Array) -> bool: return v[0] == &"" and not v[1] and not v[2] and v[3]), str(idle_marks))
	var shown := 0
	for role: String in marks:
		if String(marks[role][0]) == marks[role][1]:
			shown += 1
	check("F aimed where it works: the crosshair shows each role's marker (hook, lens, wall, pot)", shown == marks.size(), str(marks))
	# the Cook's press works now and no reason shows; a second press says it cools down
	var before: int = st.tool_uses
	await press_tool()
	var ok_screen := screen(layer)
	check("... the press then works and says nothing", st.tool_uses == before + 1 and not ok_screen[1], "uses %d -> %d, reason '%s' shown %s" % [before, st.tool_uses, ok_screen[0], ok_screen[1]])
	await sim_seconds(1.0)
	await press_tool()
	var cool := screen(layer)
	check("... and a second press during the cooldown says so (\"Cooling down N s\")", String(cool[0]).begins_with("Cooling down ") and cool[1] and st.tool_uses == before + 1,
		"'%s' shown %s" % [cool[0], cool[1]])
	await frames(2)
	check("... and no marker while it cools down", screen(layer)[2] == &"", str(screen(layer)[2]))
	await unboot()


# ---- step 2: the kit frame ------------------------------------------------------------------------------------

func press(action: StringName) -> void:
	Input.action_press(action)
	await frames(2)
	Input.action_release(action)
	await frames(2)

## [text, visible] of a RoleLayer label by name, "" on a tree without it
func cell(layer: Node, field: String) -> Array:
	var label := layer.get(field) as Label if layer else null
	return [label.text if label else "", label != null and label.is_visible_in_tree()]

## Visible top blocks of the HUD (a rect smaller than half the view), but the given ones
func hud_rects(hud: Node, skip: Array) -> Dictionary:
	var out := {}
	var view := main_node.get_viewport().get_visible_rect()
	for child in hud.get_children():
		var c := child as Control
		if c == null or skip.has(c) or not c.is_visible_in_tree():
			continue
		var r := c.get_global_rect()
		var text := c as Label
		if text and text.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT and not text.autowrap_mode:
			r.size.x = minf(r.size.x, text.get_minimum_size().x) # a label's drawn text, not its layout box
		if r.get_area() > 0.0 and r.get_area() < view.get_area() * 0.5:
			out[String(c.name)] = r
	return out

func check_frame() -> void:
	await boot(5)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	var layer := main_node.get_node_or_null("RoleLayer")
	var hud: Node = main_node.get("hud")
	var bottom := hud.get_node_or_null("BottomCenter") as Control
	var ids := {}
	var cells_ok: Array = []
	var uses: Array = []
	for id: StringName in R.get_script_constant_map()["ORDER"]:
		var def: Resource = R.call("def", id)
		var gadget: Resource = def.get("gadget")
		var moment: Resource = def.get("moment")
		if gadget == null or moment == null:
			cells_ok.append("%s: no gadget or moment" % id)
			continue
		ids[gadget.get("id")] = true
		ids[moment.get("id")] = true
		var st: Node = await stand(p, id, STRIP, STRIP + Vector3(10.0, 0.6, 0.0))
		p.health_component.current_hp = 40.0 # the Cook's bandage needs a hurt body
		st.set("moment_charge", 0.0)
		st.set("gadget_cooldown", 0.0)
		await frames(3)
		var f := cell(layer, "tool_label")
		var e := cell(layer, "gadget_label")
		var q := cell(layer, "moment_label")
		var old_shown := 0
		for old_name in ["Bandage", "Blazing"]:
			var old := bottom.get_node_or_null(old_name) as Control if bottom else null
			if old and old.is_visible_in_tree():
				old_shown += 1
		var good: bool = f[1] and e[1] and q[1] and String(f[0]).contains(def.get("tool_name")) and String(e[0]).contains(gadget.get("display_name")) \
			and String(q[0]).contains("0 %") and not String(q[0]).contains(moment.get("display_name")) and old_shown == 0
		st.set("moment_charge", moment.get("charge"))
		await frames(2)
		var lit := cell(layer, "moment_label")
		good = good and String(lit[0]).contains(moment.get("display_name"))
		cells_ok.append("%s %s: F '%s' E '%s' Q '%s' -> '%s', old cells shown %d" % [id, "ok" if good else "BAD", f[0], e[0], q[0], lit[0], old_shown])
		# E and Q run the role's own gadget and big moment
		var g0: int = int(st.get("gadget_uses")) if st.get("gadget_uses") != null else 0
		var m0: int = int(st.get("moment_uses")) if st.get("moment_uses") != null else 0
		await press(&"ability_bandage")
		await press(&"ability_blazing")
		var g1: int = int(st.get("gadget_uses")) if st.get("gadget_uses") != null else 0
		var m1: int = int(st.get("moment_uses")) if st.get("moment_uses") != null else 0
		await press(&"ability_bandage") # again at once: cooling down, said over the E cell
		var why := screen(layer)
		var over_e := false
		var plate := layer.get("why_plate") as Control if layer else null
		var ebox := layer.get("gadget_box") as Control if layer else null
		if plate and ebox:
			over_e = absf(plate.get_global_rect().get_center().x - ebox.get_global_rect().get_center().x) < 2.0 and plate.get_global_rect().end.y <= ebox.get_global_rect().position.y
		uses.append("%s %s: E %d->%d, Q %d->%d, again '%s' over E %s" % [id, "ok" if g1 == g0 + 1 and m1 == m0 + 1 and String(why[0]).begins_with("Cooling down") and over_e else "BAD", g0, g1, m0, m1, why[0], over_e])
		await sim_seconds(1.6)
	check("kit frame: every role has its own gadget (E) and big moment (Q), none shared (8 ids)", ids.size() == 8, str(ids.keys()))
	check("HUD: each role shows its F, E and Q cells by name, Q a charge bar (\"0 %\") until full and then its name lit; the shared Bandage and Blazing cells are gone", cells_ok.all(func(l: String) -> bool: return l.contains(" ok:")), "; ".join(cells_ok))
	check("E runs the role's gadget and Q (full) its big moment; E again at once says \"Cooling down\" over the E cell", uses.size() == 4 and uses.all(func(l: String) -> bool: return l.contains(" ok:")), "; ".join(uses))

	# ---- the reason reads (main's look): size, contrast, place ----
	var st2: Node = await stand(p, &"boarder", STRIP, STRIP + Vector3(20.0, 40.0, 0.0))
	await press_tool()
	await frames(2)
	var plate := layer.get("why_plate") as Control if layer else null
	var label := layer.get("why_label") as Label if layer else null
	var font_px := label.get_theme_font_size("font_size") if label else 0
	var contrast: float = layer.call("why_contrast") if layer and layer.has_method("why_contrast") else 0.0
	check("the reason is >= 18 px and its text has >= 4.5:1 contrast on its plate (worst case: the plate over white)", font_px >= 18 and contrast >= 4.5, "font %d px, contrast %.1f" % [font_px, contrast])
	var view := main_node.get_viewport().get_visible_rect()
	var pr := plate.get_global_rect() if plate else Rect2()
	var hits: Array = []
	var blocks := hud_rects(hud, [plate])
	for block: String in blocks:
		if blocks[block].intersects(pr) and block != "BottomCenter":
			hits.append(block)
	var cells_rect: Rect2 = bottom.get_global_rect() if bottom else Rect2()
	check("... inside the view, above the F E Q cells and on no other HUD block", plate != null and plate.visible and view.encloses(pr) and pr.end.y <= cells_rect.position.y and hits.is_empty(),
		"plate %s view %s cells %s on %s" % [pr, view, cells_rect, hits])
	# the commander's card up: the reason moves above it; the cells never sit under it
	var card: Control = null
	for c in main_node.get_tree().root.find_children("*", "RadioCard", true, false):
		card = c
	if card:
		card.visible = true
		card.reset_size()
		await press_tool()
		await frames(2)
	var cr := card.get_global_rect() if card else Rect2()
	pr = plate.get_global_rect() if plate else Rect2()
	var under: Array = []
	for f in ["tool_box", "gadget_box", "moment_box"]:
		var b := layer.get(f) as Control if layer else null
		if b == null or b.get_global_rect().intersects(cr):
			under.append(f)
	check("hud_layout: with the commander's card up, the reason sits above it and no F/E/Q cell is under it", card != null and plate != null and not pr.intersects(cr) and under.is_empty(), "card %s plate %s cells under %s" % [cr, pr, under])
	if card:
		card.visible = false

	# ---- the marks read (main's look) ----
	var mark: Object = layer.get("mark") if layer else null
	var hook_px: float = float(mark.get_script().get_script_constant_map().get("HOOK_PX", 0.0)) if mark else 0.0
	await stand(p, &"sapper", STRIP, STRIP + Vector3(10.0, 0.3, 0.0))
	Input.action_press(&"role_tool") # play-test 2 (b): the ghost shows while F is held
	await frames(3)
	var ghost := mark.get("ghost") as MeshInstance3D if mark else null
	var foot := mark.get("footprint") as Node3D if mark else null
	var mat := ghost.material_override as BaseMaterial3D if ghost else null
	check("the hook is >= 24 px tall; the Sapper's wall is a depth-tested ghost in the world with a footprint on the ground", hook_px >= 24.0 and ghost != null and ghost.is_visible_in_tree() and mat != null and not mat.no_depth_test and foot != null and foot.is_visible_in_tree(),
		"hook %.0f px, ghost %s, depth-tested %s, footprint %s" % [hook_px, ghost != null and ghost.is_visible_in_tree(), mat != null and not mat.no_depth_test, foot != null and foot.is_visible_in_tree()])
	ToolHold.clear()
	Input.action_release(&"role_tool")

	# ---- online: the server runs E from the KIT bit; EV_KIT carries cooldown and charge ----
	var net: GDScript = load("res://scripts/roles/role_net.gd")
	var consts := net.get_script_constant_map()
	var ev_kit: int = consts.get("EV_KIT", -1)
	var st3: Node = await stand(p, &"lookout", STRIP, STRIP + Vector3(10.0, 0.6, 0.0))
	st3.set("gadget_cooldown", 0.0)
	var g0: int = int(st3.get("gadget_uses")) if st3.get("gadget_uses") != null else 0
	var cmd := NetCmd.new()
	cmd.actions = int((load("res://scripts/net/net_cmd.gd") as GDScript).get_script_constant_map().get("KIT_2", 0))
	if net.has_method("use_gadget"):
		net.call("use_gadget", p, cmd)
	var g1: int = int(st3.get("gadget_uses")) if st3.get("gadget_uses") != null else 0
	var round_trip := {}
	if ev_kit >= 0:
		var buf := StreamPeerBuffer.new()
		net.call("put_event", buf, {"type": ev_kit, "unit": 3, "cd": 87, "charge": 45})
		buf.seek(0)
		round_trip = {"type": ev_kit}
		net.call("get_event", buf, round_trip)
		st3.set("gadget_cooldown", 0.0)
		st3.set("moment_charge", 0.0)
		net.call("on_event", {3: p}, {"type": ev_kit, "unit": 3, "cd": 87, "charge": 45})
	var moment: Resource = (R.call("def", &"lookout") as Resource).get("moment")
	var applied: bool = absf(float(st3.get("gadget_cooldown")) - 8.7) < 0.01 and moment != null and absf(float(st3.get("moment_charge")) - 0.45 * float(moment.get("charge"))) < 0.01
	check("online: the server runs E from the KIT_2 bit, and EV_KIT carries the gadget cooldown and the moment charge to a client", g1 == g0 + 1 and round_trip.get("cd") == 87 and round_trip.get("charge") == 45 and applied,
		"uses %d->%d, round trip %s, applied %s" % [g0, g1, round_trip, applied])
	await unboot()

## The touch screen: the role's icons on the F, E and Q buttons, and no button over the open score sheet
func check_touch() -> void:
	TouchControls.force_on = true
	await boot(5)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true)
	var touch: Node = main_node.get("touch_controls")
	var labels: Array = []
	for id: StringName in R.get_script_constant_map()["ORDER"]:
		R.call("assign", p, id)
		await frames(3)
		var def: Resource = R.call("def", id)
		var want := [def.call("tool_icon") if def.has_method("tool_icon") else "?", (def.get("gadget") as Resource).get("icon_text") if def.get("gadget") else "?", (def.get("moment") as Resource).get("icon_text") if def.get("moment") else "?"]
		var got := [touch.call("label_of", &"tool"), touch.call("label_of", &"bandage"), touch.call("label_of", &"blazing")] if touch and touch.has_method("label_of") else []
		labels.append("%s %s: %s want %s" % [id, "ok" if got == want else "BAD", got, want])
	check("touch: the TOOL, + and B buttons carry the role's F, E and Q icons", labels.all(func(l: String) -> bool: return l.contains(" ok:")), "; ".join(labels))
	var sheet := (main_node.get("hud") as Node).get_node_or_null("Scoreboard") as Control
	Input.action_press(&"scoreboard") # held, as the player does: the HUD closes a sheet no key holds open
	await frames(3)
	var rect: Rect2 = sheet.call("sheet_rect") if sheet.has_method("sheet_rect") else Rect2(sheet.get_global_rect().position + (sheet.size - Vector2(820.0, 330.0)) * 0.5, Vector2(820.0, 330.0))
	var covered: Array = touch.call("covered") if touch and touch.has_method("covered") else []
	var over: Array = []
	var controls: Dictionary = touch.get("controls") if touch else {}
	for key in controls:
		if covered.has(key):
			continue
		var c: Vector2 = controls[key]["centre"]
		var nearest := Vector2(clampf(c.x, rect.position.x, rect.end.x), clampf(c.y, rect.position.y, rect.end.y))
		if c.distance_to(nearest) < float(controls[key]["radius"]):
			over.append(key)
	check("touch: with the score sheet open no touch button is drawn or pressable over it", sheet.is_visible_in_tree() and not controls.is_empty() and over.is_empty() and not covered.is_empty(), "open %s, over %s, hidden %s, sheet %s" % [sheet.is_visible_in_tree(), over, covered, rect])
	Input.action_release(&"scoreboard")
	TouchControls.force_on = false
	await unboot()

## An old replay (recorded on the base build, before the kits, with the shared E and Q in use) parses and plays.
## What it does now: a replay holds unit states and events, not commands, so the new meaning of the E and Q bits
## never enters it; it plays as recorded (its Blazing shots stay Blazing shots). Not a fail-first check: it says
## what a pre-kits replay does, so a change to the replay path that breaks it fails here.
const OLD_REPLAY := "res://tests/fixtures/kits_prekits_replay.tfr"

func check_old_replay() -> void:
	var rec := ReplayRecording.load_file(ProjectSettings.globalize_path(OLD_REPLAY))
	if not check("replay: a pre-kits replay file parses", rec != null and rec.times.size() > 100, OLD_REPLAY):
		return
	var blazing := rec.events_of(ReplayRecording.Kind.SHOT).filter(func(e: Array) -> bool: return bool(e[7])).size()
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
	check("replay: it plays as recorded (states, not commands: the E/Q bits' new meaning does not enter it)", ended[0] and replay.puppets.size() == rec.units.size() and in_span > 0 and fired[0] >= in_span,
		"%d puppets of %d units, %d fired of %d events in its span (%d in all), %d old Blazing shots, ended %s after %.1f s" % [replay.puppets.size(), rec.units.size(), fired[0], in_span, rec.events.size(), blazing, ended[0], waited])
	await unboot() # the replay stage holds the Cove's nav regions: a later boot() beside it merges two maps' navmeshes

## Main's leak audit (2026-11-25): the server's record of the spots it sent (RoleNet._spots_sent) kept an entry for
## every unit ever spotted, for the server's whole life. After 3 matches with joins and leaves it must hold no entry
## for a gone peer or an ended match. Fails on the base (the record only grew).
func check_spot_leak() -> void:
	var lines: Array = []
	var stale_total := 0
	var resent_total := 0
	var peak := 0
	for m in 3:
		await boot(11 + m)
		await freeze_ai()
		var seats: Array = characters() # the joins: every seat of this match
		var board := SpotBoard.of(self)
		for u: BaseCharacter in seats:
			board.spot(u, 1 if int(u.team) == 0 else 0, 30.0)
		RoleNet.server_events(seats, 100, 10)
		var sent := RoleNet._spots_sent.size()
		peak = maxi(peak, sent)
		# two peers leave
		for k in 2:
			var gone: BaseCharacter = seats.pop_back()
			gone.queue_free()
		await frames(2)
		var resent := RoleNet.server_events(seats, 101, 10).filter(func(e: Array) -> bool: return int(e[1].type) == RoleNet.EV_SPOT).size()
		var stale := 0
		for key: Array in RoleNet._spots_sent.keys():
			var unit = key[0]
			if not is_instance_valid(unit) or not seats.has(unit) or not board.spots.has(unit):
				stale += 1
		stale_total += stale
		resent_total += resent
		lines.append("match %d: %d sent, %d resent after 2 left, %d kept of gone peers or old matches" % [m + 1, sent, resent, stale])
		await unboot()
	RoleNet.server_events([], 200, 10) # nobody seated: the match is over
	var left := RoleNet._spots_sent.size()
	check("leak: the server's sent-spot record holds no entry for a gone peer or an ended match (3 matches, joins and leaves)", peak >= 8 and stale_total == 0 and resent_total == 0 and left == 0,
		"%s; after the last match %d entries (peak %d)" % ["; ".join(lines), left, peak])

## Main's reviewed on the step 2 tiles: the F/E/Q cell labels were about 8 px at 720p. Bar: the cap height of a cell
## label is >= 1.8 % of the screen height at 720p (13 px; 16:9 and the phone frame), and at 16:9, 4:3 and the phone
## frame no name is clipped, every cell is inside the view and no cell is over the HP bar or the ammo count.
## 4:3 (2026-11-26): on a 1024x768 window with "expand" the cap is at least 11 px of real output (1.4 %).
## The cap height is the rendered glyph "H" of the label's own font and size (TextServer), times the canvas scale.
const CELL_SCREENS := [[Vector2i(1280, 720), false, "16:9"], [Vector2i(1024, 768), false, "4:3"], [Vector2i(1560, 720), true, "phone"]]

static func cap_px(label: Label) -> float:
	var font := label.get_theme_font(&"font")
	var size := label.get_theme_font_size(&"font_size")
	var ts := TextServerManager.get_primary_interface()
	var rid: RID = font.get_rids()[0]
	var glyph := ts.font_get_glyph_index(rid, size, 72, 0) # "H"
	var at := Vector2i(size, 0)
	ts.font_render_glyph(rid, at, glyph)
	# the inked rows of the glyph's bitmap (the glyph size alone counts the texture padding: 12 px for a 10 px cap)
	var img := ts.font_get_texture_image(rid, at, ts.font_get_glyph_texture_idx(rid, at, glyph))
	var uv := Rect2i(ts.font_get_glyph_uv_rect(rid, at, glyph))
	if img == null or uv.size.y <= 0:
		return 0.0
	if img.is_compressed():
		img.decompress()
	var rows := 0
	for y in range(uv.position.y, uv.end.y):
		for x in range(uv.position.x, uv.end.x):
			var c := img.get_pixel(x, y)
			if maxf(c.a if img.detect_alpha() != Image.ALPHA_NONE else 0.0, 0.0) > 0.5 or (img.detect_alpha() == Image.ALPHA_NONE and c.r > 0.5):
				rows += 1
				break
	return float(rows)

func check_cell_text() -> void:
	var lines: Array = []
	var all_ok := true
	for screen: Array in CELL_SCREENS:
		root.size = screen[0]
		TouchControls.force_on = screen[1]
		await boot(5)
		await freeze_ai()
		var p := player()
		var layer := main_node.get_node_or_null("RoleLayer")
		var hud := main_node.get("hud") as Node
		var keep: Array[Rect2] = []
		for n in ["BottomLeft/HPLabel", "BottomLeft/HPBar", "BottomRight/AmmoLabel"]:
			var c := hud.get_node_or_null(n) as Control
			if c and c.is_visible_in_tree():
				keep.append(c.get_global_rect())
		var view := root.get_visible_rect()
		var scale := float(screen[0].y) / view.size.y
		for id: StringName in R.get_script_constant_map()["ORDER"]:
			R.call("assign", p, id)
			var st: Node = R.call("state", p)
			var moment: Resource = (st.get("role") as Resource).get("moment") if st else null
			if moment:
				st.set("moment_charge", moment.get("charge")) # the lit name is the longest text
			await frames(3)
			for field in ["tool_label", "gadget_label", "moment_label"]:
				var label := layer.get(field) as Label if layer else null
				if label == null or not label.is_visible_in_tree():
					all_ok = false
					lines.append("%s %s %s: missing" % [screen[2], id, field])
					continue
				var cap := cap_px(label) * scale
				var box := (label.get_parent() as Control).get_global_rect()
				var clipped := label.get_minimum_size().x > label.size.x + 0.5 or not view.encloses(box)
				var over := keep.any(func(r: Rect2) -> bool: return r.intersects(box))
				var cap_ok: bool = cap >= (11.0 if screen[2] == "4:3" else 0.018 * screen[0].y)
				if not cap_ok or clipped or over:
					all_ok = false
					lines.append("%s %s '%s': cap %.1f px (%.2f %%), clipped %s, over HP/ammo %s" % [screen[2], id, label.text, cap, cap / screen[0].y * 100.0, clipped, over])
				elif id == &"boarder" and field in ["gadget_label", "moment_label"]:
					lines.append("%s ok: cap %.1f px (%.2f %%)" % [screen[2], cap, cap / screen[0].y * 100.0])
		await unboot()
	TouchControls.force_on = false
	root.size = Vector2i(1280, 720)
	check("cells: the F/E/Q labels are readable (cap >= 1.8 % of the screen at 720p, >= 11 px on a 1024x768 window), never clipped, never over HP or ammo (16:9, 4:3, phone)", all_ok, "; ".join(lines))

## Online, the effect on the body hit and the kit props show on a client too: the server's KitFx mark becomes an
## EV_FX event (fx_events), it survives the wire (put/get) and on_event shows the effect node on the client's copy of
## the unit; EV_PLACE kinds 2-5 (bell, pepper, barrel, flare) make a shown-only prop on the client. Fails on the base
## (no EV_FX, no prop kinds past the stew pot).
const KIT_FX_PATH := "res://scripts/roles/kit/kit_fx.gd"
func check_kit_net() -> void:
	var consts := (RoleNet as GDScript).get_script_constant_map()
	var fx_script := load(KIT_FX_PATH) as GDScript if ResourceLoader.exists(KIT_FX_PATH) else null
	if not check("net: EV_FX and KitFx exist", consts.has("EV_FX") and fx_script != null, "EV_FX %s, KitFx %s" % [consts.has("EV_FX"), fx_script != null]):
		return
	await boot(21)
	await freeze_ai()
	var seats: Array = characters()
	var server_unit: BaseCharacter = seats[1]
	var client_unit: BaseCharacter = seats[2] # stands in for the client's copy of seat 1
	var lines: Array = []
	var ok := true
	var marks: Dictionary = fx_script.get("server_marks")
	for kind: StringName in consts["FX_KINDS"]:
		marks.clear()
		marks[[server_unit, kind]] = Engine.get_physics_frames() + 120 # the server marked it for 2 s
		var sent: Array = RoleNet.fx_events(seats, 500).filter(func(e: Array) -> bool: return int(e[1].type) == int(consts["EV_FX"]))
		if sent.size() != 1:
			ok = false
			lines.append("%s: %d EV_FX sent" % [kind, sent.size()])
			continue
		var got := _wire(sent[0][1])
		RoleNet.on_event({1: client_unit}, got)
		await frames(2)
		# drawn: the node and word; headless (this run): the client's timers, and no node built (KitFx.draws)
		var draws: bool = fx_script.call("draws")
		var shown: Array = fx_script.call("showing" if draws else "live", client_unit, kind)
		if not draws and int(fx_script.call("drawn", client_unit)) != 0:
			shown = [false, false]
			lines.append("%s: headless client built %d effect nodes" % [kind, int(fx_script.call("drawn", client_unit))])
		var worded: bool = String(fx_script.get_script_constant_map()["KINDS"][kind][0]) != "" # the dash is a trail, no word
		if not (int(got.unit) == 1 and float(got.seconds) > 1.5 and shown[0] and shown[1] == worded):
			ok = false
			lines.append("%s: unit %d, %.1f s, node %s, word %s" % [kind, int(got.unit), float(got.seconds), shown[0], shown[1]])
	marks.clear()
	print("FXBRANCH net ", "drawn" if fx_script.call("draws") else "headless: timers only")
	check("net: every effect kind rides EV_FX to a client and runs there (drawn: node and word where it has one; headless: its timers, no node)", ok, "; ".join(lines) if lines else "%d kinds" % (consts["FX_KINDS"] as Array).size())
	lines.clear()
	ok = true
	var at := client_unit.global_position + Vector3(3.0, 0.0, 0.0)
	for kind in [consts["KIND_BELL"], consts["KIND_PEPPER"], consts["KIND_BARREL"], consts["KIND_FLARE"]]:
		var before := _shown_props()
		var e := {"type": RoleNet.EV_PLACE, "id": 9000 + int(kind), "kind": kind, "unit": 1, "pos": at, "yaw": 0.0}
		RoleNet.on_event({1: client_unit}, _wire(e))
		await frames(2)
		var made := _shown_props() - before
		if made < 1:
			ok = false
		lines.append("kind %d: %d shown-only props" % [kind, made])
	check("net: the bell, pepper pot, barrel and flare a server places show on a client (EV_PLACE kinds 2-5, shown only)", ok, "; ".join(lines))
	await unboot()

## Writes event `e` to a buffer and reads it back, as the client gets it
func _wire(e: Dictionary) -> Dictionary:
	var buf := StreamPeerBuffer.new()
	RoleNet.put_event(buf, e)
	buf.seek(0)
	var got := {"type": e.type}
	RoleNet.get_event(buf, got)
	return got

func _shown_props() -> int:
	var n := 0
	for node in main_node.find_children("*", "Node3D", true, false):
		if node.get(&"shown_only") == true:
			n += 1
	return n

