extends "res://tests/suites/cart.gd"
# Feature unstick, item 1 staged without seed history: quick_modes koth seed 1005 showed the blue driver stalled about
# 0.5 m off the camp pad, backing up and driving the same line 4 times (10 s on one spot, a STUCK sample). The plain drive
# from the pad does not stall (the blocker was dynamic); a Sapper's Sandbags wall 0.6 m ahead of the cart's nose stalls
# it the same way (feature unstick probe drive_wall: 3 back-ups, < 1 m in 8 s, then all off at 9.25 s). Here the drive
# must never stand 8 s on one spot (the quick_modes STUCK notion: < 1 m in 8 s) and must get the driver on toward the hill.

const RUN_S := 20.0
const WINDOW_S := 8.0
const STILL_M := 1.0
const GAIN_M := 6.0
const NOSE_GAP := 0.6

func run() -> void:
	timeout_sec = 240.0
	SquadCommand.mode_override = "off"
	var quick: Array = MatchModes.maps_for(&"koth")
	MatchModes.reset()
	NetBoot.options["mode"] = "koth"
	MapRegistry.select(quick[0])
	await boot(13)
	NetBoot.options.erase("mode")
	await park_all()
	var hill: CapturePoint = flags()[0]
	hill.global_position = Vector3(0.0, 0.0, -13.0)
	var cart := depot().cart_of_team(0)
	var pad: Transform3D = depot().camp_pad(0)
	var fwd := -cart.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var wall := Sandbags.new()
	wall.team = 0
	gm.add_child(wall)
	var centre: Vector3 = pad.origin + fwd * (MuleCart.BODY_LENGTH * 0.5 + NOSE_GAP + Sandbags.SIZE.z * 0.5)
	wall.global_transform = Transform3D(Basis(Vector3.UP, atan2(-fwd.x, -fwd.z)), Vector3(centre.x, pad.origin.y, centre.z))
	var drv: BaseCharacter = blue_bots()[0]
	place(drv, cart.global_position + Vector3(1.5, 0.0, 0.0))
	await frames(2)
	var seat := cart.board(drv, MuleCart.DRIVER)
	var brain := brain_of(drv)
	brain.reset()
	brain.target_flag = hill
	brain.current_state = BotBrain.State.NAVIGATE
	drv.set_physics_process(true)
	brain.set_physics_process(true)
	var start := drv.global_position
	var trail: Array[Vector3] = []
	var backs := 0
	var drove := 0.0
	for i in roundi(RUN_S / 0.25):
		await sim_seconds(0.25)
		trail.append(drv.global_position)
		if cart.driver() == drv:
			drove += 0.25
			backs = maxi(backs, int((brain.get_meta(CartBot.DRIVE, {}) as Dictionary).get("backs", 0)))
	var still_at := -1.0
	var w := roundi(WINDOW_S / 0.25)
	for i in range(w, trail.size()):
		if _flat(trail[i], hill.global_position) < CapturePoint.CAPTURE_RADIUS:
			continue # on the hill it holds the zone: quick_modes does not count a bot on a capture point either
		if still_at < 0.0 and Vector2(trail[i].x - trail[i - w].x, trail[i].z - trail[i - w].z).length() < STILL_M:
			still_at = (i + 1) * 0.25
	var gained := _flat(start, hill.global_position) - _flat(drv.global_position, hill.global_position)
	var rows := []
	for i in range(3, trail.size(), 4):
		rows.append("%.1f,%.1f" % [trail[i].x, trail[i].z])
	print("INFO  koth pad drive with a Sandbags wall %.1f m ahead: seat %d, back-ups %d, at the reins %.2f s, first still 8 s window ends at %.2f s, %.1f m nearer the hill, trail %s" % [
		NOSE_GAP, seat, backs, drove, still_at, gained, str(rows)])
	check("the wall stops the staged drive (the driver backs up at least once: the case is staged)", seat == MuleCart.DRIVER and backs >= 1)
	check("the driver never stands %.0f s on one spot (< %.0f m) behind a blocker by the pad" % [WINDOW_S, STILL_M], still_at < 0.0,
		"still from %.2f s to %.2f s" % [still_at - WINDOW_S, still_at])
	check("the driver gets at least %.0f m nearer the hill in %.0f s (round the wall, or on foot)" % [GAIN_M, RUN_S], gained >= GAIN_M, "%.1f m" % gained)
	wall.free()
	await unboot()
	MatchModes.reset()
	MapRegistry.reset()
	SquadCommand.mode_override = ""

func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
