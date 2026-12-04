extends "res://tests/lib/test_case.gd"
# Lane camview (the design owner 2026-12-02): the CENTRED camera, an A/B against the shipped shoulder camera, behind a setting.
# Bars (BRIEF.md + team-lead's rulings 2026-12-02):
#   ships     CameraRig has the mode, and a new rig starts in SHOULDER (the shipped default does not change)
#   centre    CENTRED: the arm's root sits on the body's centre line (x = 0) at the hip, aimed and crouched, with a
#             wall at the right shoulder (the shoulder mode auto swaps there) and after the swap key: no swap, no slide
#   origin    R2: the farthest honest crosshair ray start, full shake, every pitch, hip/aimed/crouched, <= 1.05 m
#             (tests/suites/ownview.gd ORIGIN_MAX; ShotLine clamps at 1.2)
#   head      the own head top never rises above the crosshair: standing at the hip and aimed, every pitch from 60 down
#             to 50 up, the highest own body pixel near the centre stays >= HEAD_MIN_PCT of the screen height under it;
#             level at the hip it sits HEAD_LEVEL (BFH: about 10 %)
#   ring      the own-view rule: no solid own pixel within 5 % of the screen height of the crosshair, every role, both
#             factions, standing, aimed and crouched
#   orbit     the arm orbits with the pitch: aiming down the lens rises, aiming up it drops; steep up it comes closer
#   devkey    F9 flips SHOULDER and CENTRED in a desktop dev build, and the next rig keeps the choice
# Each check FAILS on the base (no CENTRED mode). Arguments: faction=marine|smuggler|all, roles=a,b|all.

const States := preload("res://tests/lib/own_view_states.gd")
const Probe := preload("res://tests/lib/own_view_probe.gd")
const FACTIONS := {"marine": BaseCharacter.Team.BLUE, "smuggler": BaseCharacter.Team.RED}
const ROLES: Array[StringName] = [&"boarder", &"lookout", &"cook", &"sapper"]
const ORIGIN_MAX: float = 1.05
const HEAD_MIN_PCT: float = 3.0
const HEAD_LEVEL := Vector2(6.0, 14.0)
const RING_MIN_PCT: float = 5.0
const CENTRED: int = 1
const ASPECT := "16:9"

var st: States

func run() -> void:
	timeout_sec = float(arg("timeout", 1500.0))
	await boot(1)
	await freeze_ai()
	st = States.new(self)
	st.build_stage()
	var factions: Array = FACTIONS.keys() if str(arg("faction", "all")) == "all" else Array(str(arg("faction", "")).split(","))
	var roles: Array = ROLES if str(arg("roles", "all")) == "all" else Array(str(arg("roles", "")).split(",")).map(func(r): return StringName(r))
	var p: Player = await st.local_player(gm, FACTIONS[factions[0]])
	var rig: Node3D = p.camera_pivot
	var has_mode := (rig.get_script() as Script).get_script_constant_map().has("Mode") and rig.get("mode") != null
	check("camview ships: CameraRig has a CENTRED mode and a new rig starts in SHOULDER", has_mode and int(rig.get("mode")) == 0,
		"mode %s" % str(rig.get("mode")))
	if not has_mode:
		for bar in ["centre", "origin", "head", "ring", "orbit", "devkey"]:
			check("camview %s: CENTRED framing" % bar, false, "no CENTRED mode in scripts/camera_rig.gd")
		await unboot()
		return
	st.framing = {"mode": CENTRED}
	await _centre(p)
	await _orbit(p)
	await _head(p)
	for faction in factions:
		if faction != factions[0]:
			p = await st.local_player(gm, FACTIONS[faction])
		await st.reset(p, "R0")
		var ho: Dictionary = await st.honest_origin(p)
		check("camview origin: %s CENTRED honest crosshair ray starts stay <= %.2f m from the chest (full shake, every pitch, hip/aimed/crouched)" % [faction, ORIGIN_MAX],
			ho.max <= ORIGIN_MAX and not str(ho.by.keys()).contains("not crouched"), "max %.3f m (%s)" % [ho.max, ho.what])
		var worst := 100.0
		var at := ""
		for role in roles:
			Roles.assign(p, role)
			await frames(3)
			for state in ["stand", "ads", "crouch"]:
				var w: Dictionary = await st.run_state(p, role, state, "R0")
				for a in Probe.ASPECTS:
					if w[a].ring_pct < worst:
						worst = w[a].ring_pct
						at = "%s %s %s" % [role, state, a]
		check("camview ring: %s CENTRED keeps solid own pixels >= %.0f %% of the screen height from the crosshair (every role, stand/ads/crouch, 3 screens)" % [faction, RING_MIN_PCT],
			worst >= RING_MIN_PCT, "nearest %.2f %% (%s)" % [worst, at])
	await _devkey(p)
	await unboot()

func _centre(p: Player) -> void:
	var rig := p.camera_pivot
	await st.reset(p, "R0")
	st._box(States.LIFT + Vector3(0.55, 1.5, 0.0), Vector3(0.2, 3.0, 2.0), Color("7a4a2a")) # a wall at the right shoulder
	var wall := st.stage.get_child(st.stage.get_child_count() - 1)
	await frames(30)
	var worst := 0.0
	var side := rig.shoulder_side
	for state in ["hip", "aimed", "crouch", "swap"]:
		rig.is_aiming = state == "aimed"
		if state == "crouch":
			Input.action_press(MoveInput.CROUCH)
		if state == "swap":
			rig.swap_shoulder()
		await frames(40)
		worst = maxf(worst, absf(p.spring_arm.position.x))
		Input.action_release(MoveInput.CROUCH)
	rig.is_aiming = false
	wall.queue_free()
	check("camview centre: CENTRED arm root stays on the centre line at the hip, aimed, crouched, by a wall and after the swap key",
		worst < 0.001 and rig.shoulder_side == side, "max |x| %.3f m, side %.0f -> %.0f" % [worst, side, rig.shoulder_side])

func _orbit(p: Player) -> void:
	var rig := p.camera_pivot
	await st.reset(p, "R0")
	var ys := {}
	var dist := {}
	for deg in [-40, 0, 30, 55]:
		rig.rotation.x = deg_to_rad(deg)
		await frames(20)
		ys[deg] = p.camera.global_position.y
		dist[deg] = p.camera.global_position.distance_to(rig.global_position)
	rig.rotation.x = 0.0
	check("camview orbit: CENTRED lens rises aiming down and drops aiming up; steep up it comes closer",
		ys[-40] > ys[0] and ys[0] > ys[30] and ys[30] > ys[55] and dist[55] < dist[0] - 0.3,
		"lens y down40 %.2f level %.2f up30 %.2f up55 %.2f; lens-pivot level %.2f up55 %.2f m" % [ys[-40], ys[0], ys[30], ys[55], dist[0], dist[55]])

func _head(p: Player) -> void:
	var rig := p.camera_pivot
	var worst := 100.0
	var at := ""
	var level := NAN
	for aimed in [false, true]:
		await st.reset(p, "R0")
		rig.is_aiming = aimed
		await frames(30)
		var deg := -60
		while deg <= 50:
			rig.rotation.x = deg_to_rad(deg)
			await frames(12)
			var h := _head_pct(p)
			if h < worst:
				worst = h
				at = "%s pitch %d" % ["aimed" if aimed else "hip", deg]
			if deg == 0 and not aimed:
				level = h
			deg += 10
		rig.is_aiming = false
	rig.rotation.x = 0.0
	check("camview head: CENTRED own head top stays >= %.0f %% of the screen height under the crosshair (hip and aimed, pitch 60 down..50 up); level hip %.0f..%.0f %%" % [HEAD_MIN_PCT, HEAD_LEVEL.x, HEAD_LEVEL.y],
		worst >= HEAD_MIN_PCT and level >= HEAD_LEVEL.x and level <= HEAD_LEVEL.y, "level hip %.2f %%, lowest %.2f %% (%s)" % [level, worst, at])

## The highest own body pixel inside the aim box's width, in % of the screen height under the crosshair (100: none)
func _head_pct(p: Player) -> float:
	var pr: Probe = st.probe
	pr.rasterize(pr.world_tris(p), p.camera.get_camera_transform(), p.camera.fov, p.camera.near)
	var half := Probe.GRID_H * 0.5
	var cx := pr.grid_w * 0.5
	var bw := Probe.BOX_W * Probe.ASPECT_OF[ASPECT] * half
	for y in Probe.GRID_H:
		var row := y * pr.grid_w
		for x in range(int(cx - bw), int(cx + bw)):
			if pr.mask[row + x] & (Probe.BIT_BODY | Probe.BIT_BODY << Probe.DITHERED):
				return (y + 0.5 - half) / Probe.GRID_H * 100.0
	return 100.0

func _devkey(p: Player) -> void:
	var rig := p.camera_pivot
	st.framing = {}
	await st.reset(p, "R0")
	rig.set("mode", 0)
	var allowed: bool = rig.call("dev_toggle_allowed")
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_F9
	ev.pressed = true
	Input.parse_input_event(ev)
	var up := InputEventKey.new()
	up.physical_keycode = KEY_F9
	Input.parse_input_event(up)
	await frames(3)
	var after := int(rig.get("mode"))
	var next := int((rig.get_script() as Script).get("default_mode"))
	Input.parse_input_event(ev)
	Input.parse_input_event(up)
	await frames(3)
	var back := int(rig.get("mode"))
	check("camview devkey: F9 flips SHOULDER -> CENTRED -> SHOULDER in a desktop dev build; the next rig keeps the choice",
		allowed and after == CENTRED and next == CENTRED and back == 0, "allowed %s, after 1st %d, default %d, after 2nd %d" % [allowed, after, next, back])
	rig.set("mode", 0)
	(rig.get_script() as Script).set("default_mode", 0)
