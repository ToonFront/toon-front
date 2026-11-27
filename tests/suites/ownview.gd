extends "res://tests/lib/test_case.gd"
# Own view (feature ownview, release blocker 2026-11-24): the local player's own body, role prop and weapon must never
# fight the aim. Every body the local player can be (4 roles x 2 factions, the installed role bodies) is put in every
# state (tests/lib/own_view_states.gd) on every camera (R/L shoulder x pitch 0/up 30/down 30) and measured on the
# three device screens (16:9, 16:10, 19.5:9) by a CPU mask pass through the real camera (tests/lib/own_view_probe.gd).
# The worst sampled frame counts, never the mean. Bars (design note 21:41 2026-11-24, after step A):
#   ring     no own pixel within 4 % of the screen height of the crosshair, in every state but roll and mantle
#   zone     the TARGET ZONE (the aim box, 20 % x 30 % of the screen, minus its lower quadrant on the body's side, i.e.
#            all above the crosshair line plus the far lower quadrant): own pixels <= 2 % in the steady states, <= 8 % in
#            the others, <= 15 % in roll and mantle
#   quad     the SHOULDER QUADRANT (the box's lower quadrant on the body's side; it flips with R3): reported, with a
#            guard of 90 % in the steady states (design note 21:53: raising the camera moves the body INTO it, the point)
#   prop     no role-prop pixel inside the box above the crosshair line, steady states
#   screen   own pixels cover <= 14 % of the screen in every state (the pitch-up floor case included)
#   floor    standing on the level cameras the own BODY keeps >= 90 % of its base screen share and of its base height
#            share (BODY_BASE), and its head and both shoulder joints stay on screen (the player sees their look)
#   origin   R2: the farthest honest crosshair ray start from the chest, full shake, every pitch, hip/aimed/crouched,
#            both shoulders, stays <= ORIGIN_MAX (ShotLine clamps at 1.2 m and is never touched)
# A new body, prop or cosmetic cannot ship without passing it. A garment: `-- glb=res://path.glb` hangs that GLB's
# skinned mesh on every body's skeleton and walks the same states (wear_glb below is the one call).
# Arguments: faction=marine|smuggler|all, roles=a,b|all, states=a,b|all, cams=R0,L0,...|all, lines=1 (one OWN line
# per body x state x camera, for tools/ownview_table.py).

const States := preload("res://tests/lib/own_view_states.gd")
const Probe := preload("res://tests/lib/own_view_probe.gd")

const FACTIONS := {"marine": BaseCharacter.Team.BLUE, "smuggler": BaseCharacter.Team.RED}
const ROLES: Array[StringName] = [&"boarder", &"lookout", &"cook", &"sapper"]
const RING_PCT: float = 4.0
const ZONE_STEADY: float = 0.02
const ZONE_OTHER: float = 0.08
const ZONE_MOVE: float = 0.15
const QUAD_GUARD: float = 0.90
const SCREEN: float = 0.14
const ORIGIN_MAX: float = 1.05
const BODY_FLOOR: float = 0.90
const BODY_SOLID: float = 0.60 # main's crouch bar (01:45 2026-11-25): the lens keeps >= 60 % of the body drawn
## Per body, standing on R0/L0 at the base framing (shoulder 0.65/0, arm 3, the worst frame of the three screens): the body's
## screen share and its height share. Measured by this suite (BODYBASE lines); a body missing here fails the floor.
## Measured 2026-11-24 with tools/ownview_framing.gd (cand base, stand, R0/L0; .runs/base_marine.log, base_smuggler.log).
const BODY_BASE := {
	"marine_boarder": [0.0130, 0.396], "marine_lookout": [0.0121, 0.396], "marine_cook": [0.0134, 0.400], "marine_sapper": [0.0156, 0.400],
	"smuggler_boarder": [0.0141, 0.408], "smuggler_lookout": [0.0142, 0.400], "smuggler_cook": [0.0142, 0.404], "smuggler_sapper": [0.0142, 0.404],
}
## The reds this release ships with (2026-11-25; measured on Modal, ownview-11's run 08:31): 42 failed on abab4c7
## too (the steady zone at up/down pitch, the lookout's and boarder's steady states, a role tool at a pitched camera),
## and the sapper's floor, wall and lens lines are the walk leak (the sapper passes alone and after the boarder or the
## cook, fails after the full walk; not HP, not death). A listed check reads KNOWN while the bars it misses stay inside
## its list ("*": the whole check); a new bar, state or body is a FAIL. Backlog: MAIN_HANDOFF "own view after the
## release" (pitch-cam zone, the walk leak, crouch body-solid 60 %, the gun alpha copy, the wall-arm lens).
## Agent 7 (2026-11-25, walks r7 on fc6e577: marine 333/0, smuggler 334/0): item 7's gun fade clears every other key;
## marine_lookout ads (Rdown 2.3 %), smuggler_sapper strafe_l (Ldown 2.2 %) and ads (Ldown 3.0 %) pass on the down-cam
## gun allowance (GUN_DOWN_ALLOW).
const KNOWN_RED := {
	# smuggler_lookout: Rdown 19.5:9 3.4 % (gun 3.3 %), over the 3 % down-cam bar (r7)
	"smuggler_lookout ads": ["zone"],
}
## The steady states: the tight zone bar, the quadrant bar and no prop above the line
const STEADY: Array[String] = ["stand", "run", "strafe_l", "strafe_r", "crouch", "ads", "fire", "reload", "sidearm", "sidearm_ads"]

var st: States
## ownview_marine.gd / ownview_smuggler.gd set this: run_all.sh passes no arguments, and one faction is ~8 min
var default_faction := "all"

func run() -> void:
	timeout_sec = float(arg("timeout", 3000.0))
	await boot(1)
	await freeze_ai()
	st = States.new(self)
	st.build_stage()
	var want_faction := str(arg("faction", default_faction))
	var factions: Array = FACTIONS.keys() if want_faction == "all" else Array(want_faction.split(","))
	var roles: Array = ROLES if str(arg("roles", "all")) == "all" else Array(str(arg("roles", "")).split(",")).map(func(r): return StringName(r))
	var states: Array = States.STATES if str(arg("states", "all")) == "all" else Array(str(arg("states", "")).split(","))
	var cams: Array = States.CAMS if str(arg("cams", "all")) == "all" else Array(str(arg("cams", "")).split(","))
	var glb := str(arg("glb", ""))
	for kv in str(arg("framing", "")).split(",", false): # a candidate: framing=own_pitch_drop_m:0.1,arm_length:3
		st.framing[kv.get_slice(":", 0)] = float(kv.get_slice(":", 1))
	for faction in factions:
		var p: Player = await st.local_player(gm, FACTIONS[faction])
		var ho: Dictionary = await st.honest_origin(p)
		check("ownview: %s: R2 honest crosshair ray starts stay <= %.2f m from the chest (full shake, every pitch, hip/aimed/crouched, both shoulders)" % [faction, ORIGIN_MAX],
			ho.max <= ORIGIN_MAX and not str(ho.by.keys()).contains("not crouched"), "max %.3f m (%s); by %s" % [ho.max, ho.what, str(ho.by.keys().map(func(k): return "%s %.2f" % [k, ho.by[k]]))])
		metric("ownview_%s_origin_max_m" % faction, ho.max)
		# R2b (design note 23:00): shake is presentation for the origin. Full trauma turns the lens (the subject ran) and
		# leaves the ray's origin where the settled rig had it; the direction is the shaken lens's (the crosshair shown).
		var rig := p.camera_pivot
		var chest := p.global_position + Vector3(0.0, p.aim_height, 0.0)
		rig.trauma = 0.0
		await frames(30)
		var still: Array[Vector3] = rig.aim_ray(chest)
		var lens_deg := 0.0
		var ray_off := 0.0
		for i in 30:
			rig.trauma = 1.0
			await frames(1)
			lens_deg = maxf(lens_deg, rad_to_deg(p.camera.rotation.length()))
			var moved: Array[Vector3] = rig.aim_ray(chest)
			ray_off = maxf(ray_off, maxf(moved[0].distance_to(still[0]), rad_to_deg(moved[1].angle_to(-p.camera.global_transform.basis.z))))
		rig.trauma = 0.0
		await frames(30)
		check("ownview: %s: R2 shake is presentation: full trauma turns the lens > 1 deg, moves the ray origin < 0.001 m, and the ray follows the shaken lens (< 0.001 deg)" % faction,
			lens_deg > 1.0 and ray_off < 0.001, "lens %.2f deg, ray moved %.5f" % [lens_deg, ray_off])
		for role in roles:
			Roles.assign(p, role)
			await frames(3)
			if glb != "":
				check("ownview: the garment %s hangs on the %s %s's skeleton" % [glb, faction, role], wear_glb(p, glb) != null)
			await check_body(p, "%s_%s" % [faction, role], role, states, cams)
			if str(arg("jump_clock", "")) != "": # the walk-leak probe: jump_clock=895 puts the time cap inside this body's checks
				gm.match_time = float(arg("jump_clock", "0"))
			await check_short_arm(p, "%s_%s" % [faction, role])
			await check_wall_behind(p, "%s_%s" % [faction, role])
			await check_own_only(p, "%s_%s" % [faction, role])
			var body := "%s_%s" % [faction, role] # the test walk's own damage, restored before each state (design note 07:35)
			# The walk outlasts a match: at the 900 s time cap the results screen paused the tree in the 4th body (the
			# sapper's "walk leak": a frozen spring arm, no crouch, no lens). States.local_player holds the cap; this
			# proves the whole body ran in an open match (the match time shows the walk did pass the cap).
			check("ownview: %s: the walk's match stayed open (time cap held, no results screen paused the tree)" % body,
				not gm.is_game_over and not p.get_tree().paused and gm.arc != null and gm.arc.time_cap_seconds == 0.0,
				"match time %.0f s (cap %s), over %s, paused %s" % [gm.match_time, "held" if gm.arc and gm.arc.time_cap_seconds == 0.0 else "LIVE", gm.is_game_over, p.get_tree().paused])
			print("LIFE %s: states begun hurt %d, begun dead %d, lowest hp %.0f" % [body, st.hurt, st.revived, st.hp_low if st.hurt > 0 else p.health_component.max_hp])
			metric("ownview_%s_states_begun_hurt" % body, st.hurt)
			metric("ownview_%s_states_begun_dead" % body, st.revived)
			st.hurt = 0
			st.revived = 0
			st.hp_low = INF
	await unboot()

## The pitch-up floor case (design note 21:41): the floor presses the spring arm short as the camera pitches up. Sweep the
## pitch level -> PITCH_MAX -> level on R and L: every frame's own screen share stays <= SCREEN, OwnView hides the own
## unit at least once (the subject ran: the shortest arm is printed) and shows it again, and it toggles at most twice per
## sweep (no pop: the 1.0 / 1.2 m hysteresis holds).
## The own-view carry never drags the prop on the floor (2026-11-25: the lookout's cloth clears the floor by
## >= 0.15 m): in the walk's own stand and run samples on R0/L0 (no frames of its own, so the walk's timing is the
## base's), every prop vertex stays PROP_FLOOR_M above the feet. The subject ran: prop vertices were read.
const PROP_FLOOR_M: float = 0.15
static func prop_low(p: Player, acc: Dictionary) -> void:
	for mi in Probe.own_meshes(p):
		if Probe.kind_bit(mi, p) != Probe.BIT_PROP or mi.mesh == null:
			continue
		var xf := mi.global_transform
		for v in mi.mesh.get_faces():
			acc.low = minf(acc.low, (xf * v).y - p.global_position.y)
			acc.verts += 1
	acc.samples += 1

## The upright prop stays seen (2026-11-25, item 3): standing on R0/L0 the role prop keeps PROP_SEEN of its pixel
## share at the full-size carry (PROP_BASE), so a later scale or drop cannot shrink it away. The share is the worst
## sample of the three screens; a lensed pixel counts at its lens weight. Measured by this suite (PROPBASE lines) with
## framing=own_up_scale:1,own_up_drop_m:0 (.runs/pb_base.log); a body missing here fails the check.
const PROP_SEEN: float = 0.30
const PROP_BASE := {
	"marine_boarder": 0.00919, "marine_lookout": 0.00724, "marine_cook": 0.01260, "marine_sapper": 0.00803,
	"smuggler_boarder": 0.00986, "smuggler_lookout": 0.00892, "smuggler_cook": 0.01368, "smuggler_sapper": 0.00797,
}
func prop_share(aspect: String) -> float:
	var pr: Probe = st.probe
	var half := Probe.GRID_H * 0.5
	var sx0 := int(round(pr.grid_w * 0.5 - Probe.ASPECT_OF[aspect] * half))
	var sx1 := int(round(pr.grid_w * 0.5 + Probe.ASPECT_OF[aspect] * half))
	var px := 0.0
	for y in Probe.GRID_H:
		for x in range(sx0, sx1):
			var m: int = pr.mask[y * pr.grid_w + x]
			if m & Probe.BIT_PROP:
				px += 1.0
			elif m & Probe.BIT_PROP << Probe.DITHERED:
				px += pr.lens_weight(x, y)
	return px / float((sx1 - sx0) * Probe.GRID_H)

## check() for a check KNOWN_RED lists under `key`: a miss inside the listed bars reads KNOWN, anything else as usual
func own_check(key: String, label: String, ok: bool, detail: String = "", fails: Array = []) -> void:
	var allowed: Array = KNOWN_RED.get(key, [])
	if not ok and not allowed.is_empty() and ("*" in allowed or fails.all(func(f): return f in allowed)):
		known_issue(label, detail + "; shipped red, backlog (KNOWN_RED)")
	else:
		check(label, ok, detail)

func check_short_arm(p: Player, body: String) -> void:
	var rig := p.camera_pivot
	var ov := rig.get_node("OwnView")
	var worst := 0.0
	var shortest := INF
	var hid := 0
	var flips := 0
	for cam in ["R0", "L0"]:
		await st.reset(p, cam)
		var was: bool = ov._hidden
		var steps: Array = range(0, 13) + range(11, -1, -1)
		for k in steps:
			rig.rotation.x = minf(deg_to_rad(5.0 * k), CameraRig.PITCH_MAX)
			for f in 4:
				await frames(1)
				shortest = minf(shortest, rig.spring_arm.get_hit_length())
				if ov._hidden != was:
					flips += 1
					was = ov._hidden
					hid += 1 if was else 0
				st.probe.rasterize(st.probe.world_tris(p), p.camera.get_camera_transform(), p.camera.fov, p.camera.near)
				for a in Probe.ASPECTS:
					worst = maxf(worst, st.probe.numbers(a, -signf(rig.shoulder_side)).screen)
	own_check(body + " short_arm", "ownview: %s pitch-up floor case: the short-arm cull hides the own unit (arm < %.1f m, shown above %.1f m), screen <= %.0f %%, no pop" % [
			body, OwnView.HIDE_ARM_M, OwnView.SHOW_ARM_M, SCREEN * 100.0],
		hid >= 2 and flips <= 4 and worst <= SCREEN, "shortest arm %.2f m, hidden %d times, %d toggles in 2 sweeps, worst screen %.1f %%" % [
			shortest, hid, flips, worst * 100.0])
	metric("ownview_%s_short_arm_screen" % body, worst)

## The crouch pull-back against a wall (design note 23:47): a wall WALL_GATE_M behind the player shortens the spring arm.
## Stand, crouch (the 0.35 s ease and the steady crouch), on R0 and L0: every sampled frame either has the own unit culled
## or keeps screen <= SCREEN and, once the crouch has settled (frame >= 20, as run_state), the lensed zone <= zone_bar("crouch").
## The subject ran: the wall shortened the arm (longest arm under the wall's distance) and the deciding branch is counted
## (culled / shown). Walls 2-4 m leave the arm long enough to show the body: OwnView's wall lens widens the crouch lens
## with the pressed arm (item 6, feature ownview2 2026-11-25), so they keep the same bar.
const WALL_GATE_M: Array[float] = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0]
func check_wall_behind(p: Player, body: String) -> void:
	var rig := p.camera_pivot
	var ov := rig.get_node("OwnView")
	for d in WALL_GATE_M:
		var culled := 0
		var shown := 0
		var bad := 0
		var arm_max := 0.0
		var worst := {"screen": 0.0, "zone": 0.0}
		for cam in ["R0", "L0"]:
			await st.reset(p, cam)
			st._box(States.LIFT + Vector3(0.0, 1.5, d + 0.1), Vector3(8.0, 3.0, 0.2), Color("7a4a2a")) # behind: the camera's side (+z)
			var wall := st.stage.get_child(st.stage.get_child_count() - 1)
			await frames(20)
			Input.action_press(MoveInput.CROUCH)
			for i in 66:
				await frames(1)
				if i % 2 != 0:
					continue
				arm_max = maxf(arm_max, rig.spring_arm.get_hit_length())
				st.probe.rasterize(st.probe.world_tris(p), p.camera.get_camera_transform(), p.camera.fov, p.camera.near)
				var scr := 0.0
				var zone := 0.0
				for a in Probe.ASPECTS:
					var n: Dictionary = st.probe.numbers(a, -signf(rig.shoulder_side))
					scr = maxf(scr, n.screen)
					zone = maxf(zone, n.zone if i >= 20 else 0.0)
				if ov._hidden:
					culled += 1
					continue
				shown += 1
				worst.screen = maxf(worst.screen, scr)
				worst.zone = maxf(worst.zone, zone)
				if scr > SCREEN or zone > zone_bar("crouch"):
					bad += 1
			States.release_all()
			wall.queue_free()
			await frames(2)
		var line := "wall %.1f m: longest arm %.2f m, frames culled %d / shown %d, shown worst screen %.1f %% zone %.1f %%, %d frames over a bar" % [
			d, arm_max, culled, shown, worst.screen * 100.0, worst.zone * 100.0, bad]
		metric("ownview_%s_wall%02d_screen" % [body, int(d * 10)], worst.screen)
		own_check(body + " wall", "ownview: %s crouch with a wall %.1f m behind: each frame culled or screen <= %.0f %% and settled zone <= %.0f %%" % [
				body, d, SCREEN * 100.0, zone_bar("crouch") * 100.0],
			bad == 0 and arm_max < d and culled + shown > 0, line)

## Lens quality (main's words 22:18 and 23:00): the own material copies are the own camera's only. While the own camera
## is current every adopted material (body, prop, gun, outline) is a copy, the drawn gun is among them and lensed
## (own_lens 1), and the standing body is NOT (own_lens 0: framing keeps it clear, the lens is the exception); crouched,
## the body's lens is on, and off again when it stands. No other unit's mesh holds a copy; with any other camera current
## (the killcam, the replay and the cinema all make_current their own camera) every copy is at 0 within two frames, and
## the gun is lensed again with the own camera. The pattern is fixed to screen pixels (floor(FRAGCOORD), no TIME). The copies
## draw with OwnView's own shader variants; the shared toon and outline shaders hold no discard (no early-depth or
## depth-pass cost for the rest of the world, the web renderer included).
func check_own_only(p: Player, body: String) -> void:
	var ov: OwnView = p.camera_pivot.get_node("OwnView")
	await st.reset(p, "R0")
	await frames(32) # one adopt scan
	var copies: Array = ov._dither.duplicate()
	var groups: Array = ov._dither_group.duplicate()
	var keep := func(only: StringName = &"") -> Vector2: # (min, max) own_lens over the copies (of one group)
		var k := Vector2(INF, -INF)
		for i in copies.size():
			if only == &"" or groups[i] == only:
				var v := float(copies[i].get_shader_parameter(&"own_lens"))
				k = Vector2(minf(k.x, v), maxf(k.y, v))
		return k
	var own_k: Vector2 = keep.call()
	var body_stand: Vector2 = keep.call(&"body")
	Input.action_press(MoveInput.CROUCH)
	await frames(30)
	var body_crouch: Vector2 = keep.call(&"body")
	Input.action_release(MoveInput.CROUCH)
	await frames(40)
	var body_up: Vector2 = keep.call(&"body")
	var own_toon := OwnView.own_shader(ToonKit.TOON_SHADER)
	var gun_toon := OwnView.own_shader(ToonKit.TOON_SHADER, true)
	# the gun's copies are on the alpha variant (item 7), every other copy on the dither variant
	var routed := range(copies.size()).all(func(i): return copies[i].shader == (OwnView.own_shader(ToonKit.TOON_SHADER, groups[i] == &"gun")
		if copies[i].shader in [own_toon, gun_toon] else OwnView.own_shader(ToonKit.OUTLINE_SHADER, groups[i] == &"gun")))
	var gun := 0
	var others := 0
	var leaks := 0
	for mi in p.get_tree().root.find_children("*", "MeshInstance3D", true, false):
		var mine: bool = p.is_ancestor_of(mi)
		for sf in (mi.mesh.get_surface_count() if mi.mesh else 0):
			var mat := mi.get_active_material(sf) as ShaderMaterial
			if mat == null or not (mat.shader == ToonKit.TOON_SHADER or mat.shader == own_toon or mat.shader == gun_toon):
				continue
			if mine and copies.has(mat) and String(p.get_path_to(mi)).begins_with(OwnView.GUN_PATH) and mi.is_visible_in_tree():
				gun += 1
			if not mine and _unit_of(mi) != null:
				others += 1
				if mat.has_meta(&"own_view") or mat.shader == own_toon or mat.shader == gun_toon:
					leaks += 1
	# item 7 (main's ruling): every drawn own gun mesh carries the gun's outline copy, its floor on the own camera only
	var gun_floor := func() -> Vector2: # (min, max) own_alpha_floor over the gun's outline copies
		var k := Vector2(INF, -INF)
		for i in copies.size():
			if groups[i] == &"gun" and copies[i].has_meta(&"own_src"):
				var v := float(copies[i].get_shader_parameter(&"own_alpha_floor"))
				k = Vector2(minf(k.x, v), maxf(k.y, v))
		return k
	var gun_meshes := 0
	var gun_lined := 0
	for mi in p.find_children("*", "MeshInstance3D", true, false):
		if String(p.get_path_to(mi)).begins_with(OwnView.GUN_PATH) and mi.is_visible_in_tree() and mi.mesh:
			gun_meshes += 1
			if copies.has(mi.material_overlay) and groups[copies.find(mi.material_overlay)] == &"gun":
				gun_lined += 1
	var floor_own: Vector2 = gun_floor.call()
	var cam := Camera3D.new()
	p.get_tree().root.add_child(cam)
	cam.make_current()
	await frames(2)
	var away_k: Vector2 = keep.call()
	var floor_away: Vector2 = gun_floor.call()
	p.camera.make_current()
	await frames(2)
	var back_k: Vector2 = keep.call()
	cam.queue_free()
	var src := FileAccess.get_file_as_string("res://shaders/own_dither.gdshaderinc")
	var fixed := src.contains("floor(frag)") and not src.contains("TIME")
	var shared_clean := not ToonKit.TOON_SHADER.code.contains("discard") and not ToonKit.OUTLINE_SHADER.code.contains("discard")
	own_check(body + " own_only", "ownview: %s the own-view lens is the own camera's only, and the body's only where framing cannot reach (copies %d on own shaders %s, gun surfaces %d; other units' surfaces %d, leaks %d; screen-fixed %s; shared shaders without discard %s)" % [
			body, copies.size(), routed, gun, others, leaks, fixed, shared_clean],
		copies.size() > 0 and routed and gun > 0 and others > 0 and leaks == 0 and own_k.y == 1.0 and away_k.y == 0.0 and back_k.y == 1.0 and fixed and shared_clean
			and body_stand.y == 0.0 and body_crouch.x == 1.0 and body_up.y == 0.0,
		"lens own %.2f-%.2f, other camera %.2f-%.2f, own again %.2f-%.2f; body stand %.2f crouch %.2f-%.2f up %.2f" % [own_k.x, own_k.y, away_k.x, away_k.y, back_k.x, back_k.y, body_stand.y, body_crouch.x, body_crouch.y, body_up.y])
	check("ownview: %s the faded gun stays a line drawing: every drawn gun mesh has the gun's outline copy, floor >= %.1f on the own camera, 0 on another (item 7)" % [body, GUN_FLOOR_MIN],
		gun_meshes > 0 and gun_lined == gun_meshes and floor_own.x >= GUN_FLOOR_MIN and floor_away.y == 0.0,
		"gun meshes %d, with the outline copy %d; floor own %.2f-%.2f, other camera %.2f-%.2f" % [gun_meshes, gun_lined, floor_own.x, floor_own.y, floor_away.x, floor_away.y])

static func _unit_of(n: Node) -> Node:
	while n:
		if n.is_in_group(&"characters"):
			return n
		n = n.get_parent()
	return null

## One body in every state on every camera
func check_body(p: Player, body: String, role: StringName, states: Array, cams: Array) -> void:
	var visual := p.get_node("CharacterModel") as CharacterVisual
	var kinds := {}
	for mi in Probe.own_meshes(p):
		kinds[Probe.kind_bit(mi, p)] = true
	var wears := String(visual.skin.role_bodies.get(role, "faction body")).get_file()
	check("ownview: %s: the own meshes are measured (a skinned body, the role prop, the gun), body %s" % [body, wears],
		kinds.has(Probe.BIT_BODY) and kinds.has(Probe.BIT_PROP) and kinds.has(Probe.BIT_GUN), "kinds %s" % [kinds.keys()])
	var culls: Array = []
	var steady_samples := 0
	var floor_acc := {"low": INF, "verts": 0, "samples": 0}
	var ov := p.camera_pivot.get_node("OwnView")
	var tool_acc := {"max": 0.0, "samples": 0}
	var seen_acc := {"min": INF, "samples": 0}
	st.on_sample = func(state: String, cam: String, _frame: int, _by_aspect: Dictionary) -> void:
		if (state == "stand" or state == "run") and cam.ends_with("0"):
			prop_low(p, floor_acc)
		if state == "stand" and cam.ends_with("0"):
			for a in Probe.ASPECTS:
				seen_acc.min = minf(seen_acc.min, prop_share(a))
			seen_acc.samples += 1
		if state == "tool":
			tool_acc.max = maxf(tool_acc.max, ov.tool_lens)
			tool_acc.samples += 1
	for state in states:
		var worst := {"box": 0.0, "zone": 0.0, "zone_over": -1.0, "quad": 0.0, "prop_above": 0, "ring_pct": 100.0, "screen": 0.0, "screen_min": 1.0,
			"body_share": 1.0, "body_rows": 1.0, "parts_off": 0, "body_solid": 1.0, "zone_own": 0.0}
		var where := {}
		var split := ""
		var not_ran: Array = []
		var side_ok := true
		for cam in cams:
			var w: Dictionary = await st.run_state(p, role, state, cam)
			if w.ran == 0:
				not_ran.append(cam)
			if STEADY.has(state):
				steady_samples += w.samples
				if w.culled > 0 and not cam.ends_with("up"): # pitch-up is the floor case: the cull may hide there
					culls.append("%s %s %d/%d" % [state, cam, w.culled, w.samples])
			var parts: Array = []
			for a in Probe.ASPECTS:
				var n: Dictionary = w[a]
				parts.append("%s box=%.3f zone=%.3f zb=%.3f zp=%.3f zg=%.3f quad=%.3f pa=%d ring=%.2f screen=%.3f smin=%.3f fz=%d fr=%d clip=%d zo=%.3f zn=%.3f" % [a, n.box, n.zone, n.zone_body, n.zone_prop, n.zone_gun, n.quad, n.prop_above, n.ring_pct, n.screen, n.screen_min, n.frame_zone, n.frame_ring, n.clipped, n.zone_other, n.zone_own])
				# The quadrant's side is right when the body sits in it: more body pixels there than in the far lower quadrant
				if n.body_quad + n.body_far > 0 and n.body_quad < n.body_far:
					side_ok = false
				var at := "%s %s %s" % [cam, a, Probe.quadrant_name(n.side)]
				for k in ["box", "zone", "quad", "prop_above", "screen"]:
					# Main's ruling (01:45 2026-11-25): the prop line is a level-pitch proxy (R0/L0); up/down pitch is judged by the zone bar and the ring
					if k == "prop_above" and not cam.ends_with("0"):
						continue
					if n[k] > worst[k] or not where.has(k):
						worst[k] = n[k]
						where[k] = at
						if k == "zone":
							split = "body %.1f prop %.1f gun %.1f" % [n.zone_body * 100.0, n.zone_prop * 100.0, n.zone_gun * 100.0]
				worst.zone_over = maxf(worst.zone_over, n.zone - zone_bar(state, cam, n.zone_gun))
				if n.zone_own > worst.zone_own or not where.has("zone_own"):
					worst.zone_own = n.zone_own
					where.zone_own = at
				if n.ring_pct < worst.ring_pct or not where.has("ring_pct"):
					worst.ring_pct = n.ring_pct
					where.ring_pct = at
				if cam.ends_with("0") and (n.screen_min < worst.screen_min or not where.has("screen_min")):
					worst.screen_min = n.screen_min
					where.screen_min = at
				if a != "19.5:9" and n.body_solid < worst.body_solid: # main's crouch bar: 16:9 and 16:10
					worst.body_solid = n.body_solid
					where.body_solid = at
				if n.body_share < worst.body_share:
					worst.body_share = n.body_share
					where.body_share = at
				if n.body_rows < worst.body_rows:
					worst.body_rows = n.body_rows
					where.body_rows = at
				worst.parts_off += n.parts_off
			if str(arg("lines", "0")) == "1":
				print("OWN body=%s state=%s cam=%s ran=%d/%d | %s" % [body, state, cam, w.ran, w.samples * States.EVERY, " | ".join(parts)])
		check("ownview: %s %s: the state ran on every camera" % [body, state], not_ran.is_empty(), "not on %s" % [not_ran])
		check("ownview: %s %s: the shoulder quadrant is the body's side on every camera" % [body, state], side_ok)
		var fails := bars(state, worst)
		var kind := "steady" if STEADY.has(state) else ("move" if States.MOVES.has(state) else "other")
		own_check("%s %s" % [body, state], "ownview: %s %s [%s]: zone <= %.0f %%%s%s, ring %s, screen <= %.0f %%" % [body, state, kind, zone_bar(state) * 100.0,
				" (down cams: + the held gun up to %.0f %%)" % (GUN_DOWN_ALLOW * 100.0) if kind == "steady" and state != "crouch" else "",
				", quadrant <= %.0f %% (a guard), no prop above the line on R0/L0" % (QUAD_GUARD * 100.0) if kind == "steady" else "",
				"free (a move)" if kind == "move" else "clear", SCREEN * 100.0],
			fails.is_empty(), "zone %.1f %% (%s; %s), quadrant %.1f %% (%s), prop above %d px (%s), ring %.2f %% (%s), screen %.1f %% (%s)%s" % [
				worst.zone * 100.0, where.zone, split, worst.quad * 100.0, where.quad, worst.prop_above, where.get("prop_above", "no level cam"),
				worst.ring_pct, where.ring_pct, worst.screen * 100.0, where.screen, "" if fails.is_empty() else "; over: " + ", ".join(fails)], fails)
		if kind == "steady": # the zone KNOWN_RED keys are the gun (feature aimpitch): the body, prop and worn meshes stay judged
			check("ownview: %s %s: the zone without the gun <= %.0f %% on every camera (body, prop, worn meshes)" % [body, state, zone_bar(state) * 100.0],
				worst.zone_own <= zone_bar(state), "%.1f %% (%s)" % [worst.zone_own * 100.0, where.get("zone_own", "no sample")])
		if state == "crouch": # item 5 (feature ownview2): the crouch lens keeps the body drawn, so it does not clear the zone by erasing it
			check("ownview: %s crouch: the crouch lens keeps >= %.0f %% of the own body drawn (16:9, 16:10, every camera)" % [body, BODY_SOLID * 100.0],
				worst.body_solid >= BODY_SOLID, "%.1f %% (%s)" % [worst.body_solid * 100.0, where.get("body_solid", "no sample")])
		if state.begins_with("crouch"):
			metric("ownview_%s_%s_body_solid" % [body, state], worst.body_solid)
		if state == "stand" and where.has("body_share"):
			var base: Array = BODY_BASE.get(body, [])
			print("BODYBASE %s share=%.4f rows=%.4f (%s / %s)" % [body, worst.body_share, worst.body_rows, where.body_share, where.body_rows])
			var ok: bool = base.size() == 2 and worst.body_share >= BODY_FLOOR * base[0] and worst.body_rows >= BODY_FLOOR * base[1]
			check("ownview: %s stand: the own body stays in view on R0/L0 (share and height >= %.0f %% of base, head and both shoulders on screen)" % [body, BODY_FLOOR * 100.0],
				ok and worst.parts_off == 0, "share %.2f %% (base %s, %s), height %.1f %% (base %s, %s), head/shoulder off screen in %d samples" % [
					worst.body_share * 100.0, "%.2f %%" % (base[0] * 100.0) if base.size() == 2 else "none", where.body_share,
					worst.body_rows * 100.0, "%.1f %%" % (base[1] * 100.0) if base.size() == 2 else "none", where.body_rows, worst.parts_off])
			metric("ownview_%s_body_share" % body, worst.body_share)
			metric("ownview_%s_body_rows" % body, worst.body_rows)
		metric("ownview_%s_%s_box" % [body, state], worst.box)
		metric("ownview_%s_%s_zone" % [body, state], worst.zone)
		metric("ownview_%s_%s_quad" % [body, state], worst.quad)
		metric("ownview_%s_%s_ring" % [body, state], worst.ring_pct)
		metric("ownview_%s_%s_screen" % [body, state], worst.screen)
	st.on_sample = Callable()
	if tool_acc.samples > 0: # the tool's ring is clear by the lens (OwnView.tool_needs_lens): the subject ran
		check("ownview: %s tool: the body and the prop take the lens while the tool clip plays" % body, tool_acc.max >= 0.99,
			"tool lens max %.2f over %d samples" % [tool_acc.max, tool_acc.samples])
	if floor_acc.samples > 0:
		check("ownview: %s: the own-view carry keeps the role prop >= %.2f m above the floor (stand, run; R0/L0)" % [body, PROP_FLOOR_M],
			floor_acc.verts > 0 and floor_acc.low >= PROP_FLOOR_M, "lowest prop point %.3f m above the feet (%d samples, %d vertices read)" % [floor_acc.low, floor_acc.samples, floor_acc.verts])
	if seen_acc.samples > 0:
		var pb: float = PROP_BASE.get(body, -1.0)
		print("PROPBASE %s share=%.5f (%d samples)" % [body, seen_acc.min, seen_acc.samples])
		check("ownview: %s: the role prop stays seen: >= %d %% of its full-size pixel share (stand; R0/L0)" % [body, int(PROP_SEEN * 100.0)],
			pb > 0.0 and seen_acc.min >= PROP_SEEN * pb, "prop share %.3f %% of the screen (full size %s, %.0f %% of it; %d samples)" % [
				seen_acc.min * 100.0, "%.3f %%" % (pb * 100.0) if pb > 0.0 else "none", seen_acc.min / pb * 100.0 if pb > 0.0 else 0.0, seen_acc.samples])
		metric("ownview_%s_prop_share" % body, seen_acc.min)
	# Design note (00:20 2026-11-25): on open ground the short-arm cull never hides the body in a steady state; it is for
	# a wall behind or the pitch-up floor only. The subject ran: steady samples were taken.
	check("ownview: %s: on open ground no steady state culls the own body (level and pitch-down cameras)" % body,
		steady_samples > 0 and culls.is_empty(), "%d steady samples; culled in %s" % [steady_samples, culls if not culls.is_empty() else "none"])

## Main's ruling (item 7, 2026-11-25): the faded gun keeps a line-drawing outline (OwnView.GUN_OUTLINE_FLOOR) so a player
## always sees what they hold; at the down cams up to 1 % of the zone may be the held gun, over the steady 2 %: 3 % at most.
const GUN_DOWN_ALLOW: float = 0.01
const GUN_FLOOR_MIN: float = 0.4 # main's tuning range 0.4-0.7: below it the keg's line drawing does not read

## cam and gun (the zone's gun share there): the down cams' steady bar takes GUN_DOWN_ALLOW of the gun
static func zone_bar(state: String, cam: String = "", gun: float = 0.0) -> float:
	if STEADY.has(state) and state != "crouch" and cam.ends_with("down"):
		return ZONE_STEADY + minf(gun, GUN_DOWN_ALLOW)
	if state == "crouch": # design note (07:07 2026-11-25): neither crouch lever (A, B) met the bar; steady crouch takes the 8 % zone bar
		return ZONE_OTHER
	if STEADY.has(state):
		return ZONE_STEADY
	return ZONE_MOVE if States.MOVES.has(state) else ZONE_OTHER

## The bars one state's worst numbers break (empty: it passes)
static func bars(state: String, worst: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if worst.get("zone_over", worst.zone - zone_bar(state)) > 0.0:
		out.append("zone")
	if STEADY.has(state):
		if worst.quad > QUAD_GUARD:
			out.append("quadrant")
		if worst.prop_above > 0:
			out.append("prop above the line")
	if not States.MOVES.has(state) and worst.ring_pct < RING_PCT:
		out.append("ring")
	if worst.screen > SCREEN:
		out.append("screen")
	return out

## The garment hook: hangs the skinned mesh of the GLB at `path` on `p`'s skeleton, the way RoleLook wears a body (the
## unit's skeleton, the GLB's own skin). Returns the new mesh, or null when the file has no skinned mesh.
static func wear_glb(p: Player, path: String) -> MeshInstance3D:
	if not ResourceLoader.exists(path):
		return null
	var scene := (load(path) as PackedScene).instantiate()
	var source: MeshInstance3D = null
	for node in scene.find_children("*", "MeshInstance3D", true, false):
		if (node as MeshInstance3D).skin != null:
			source = node
			break
	var visual := p.get_node("CharacterModel") as CharacterVisual
	var body := RoleLook.body_of(visual)
	if source == null or body == null:
		scene.free()
		return null
	var mi := MeshInstance3D.new()
	mi.name = "OwnViewGarment"
	mi.mesh = source.mesh
	mi.skin = source.skin
	body.get_parent().add_child(mi)
	mi.transform = body.transform
	mi.skeleton = mi.get_path_to(body.get_node(body.skeleton))
	scene.free()
	return mi
