extends "res://tests/suites/moments.gd"
# Lane moments: the LOOK frames of the Big Moment frame (BRIEF "Done"). Staged like the suite `moments` (its helpers),
# drawn: run it inside a headless mutter, like tools/rolecheck/look_spot.gd:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1486x868 --wayland-display moments-look -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 600 godot --display-driver x11 --audio-driver Dummy \
#       --resolution 1366x768 --fixed-fps 60 --path . --script tools/rolecheck/look_moments.gd -- out=/abs/dir'
#
# Frames: the crew row with ready Qs, the own banner and the party ring, the enemy banner and the pepper cloud, the
# small line of a far own call (M-10), the pepper cloud on a flag, the barrel's fire on a flag ring.

var out_dir := ""
var shots := 0

func run() -> void:
	timeout_sec = 560.0
	out_dir = str(arg("out", ""))
	BM = load(BM_PATH) as GDScript
	MB = load(BOT_PATH) as GDScript
	await boot(3)
	await freeze_ai()
	physics_frame.connect(step_bodies)
	p = player()
	var mine: Array = team_units(p.team).filter(func(u: Node) -> bool: return u != p)
	var theirs: Array = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)
	mate = mine[0]; mate2 = mine[1]; mate3 = mine[2]; foe = theirs[0]; foe2 = theirs[1]; foe3 = theirs[2]
	banner = get_first_node_in_group(&"moment_banner") as Control
	banner.set(&"player", p)
	# 1. the crew row: two mates with a full Q (gold rim and the Q's tag), the player's own not full
	var st := await fresh(p, &"boarder")
	st.moment_charge = 0.0
	stand(p, STRIP)
	for pair: Array in [[mate, &"cook", 4.0], [mate2, &"sapper", 7.0]]:
		var ms := Roles.assign(pair[0], pair[1])
		ms.moment_charge = ms.role.moment.charge
		face(pair[0], STRIP + EAST * float(pair[2]) + Vector3(0.0, 0.0, 2.0), STRIP)
	await sim_seconds(1.0)
	await shoot("01_crew_row_two_ready")
	# 2. the own call: the banner and the ring in the wind-up, then the party running
	st.moment_charge = st.role.moment.charge
	await sim_seconds(1.0)
	await shoot("02_own_q_full_cell")
	st.use_moment(RoleTools.eye(p), EAST)
	await sim_seconds(0.5)
	await shoot("03_banner_own_boarding_party")
	await sim_seconds(1.2)
	await shoot("04_party_ring_running")
	await sim_seconds(2.0)
	# 3. the enemy call within 30 m: the banner with the counter, then the cloud
	var fs := await fresh(foe, &"cook")
	stand(p, STRIP)
	face(foe, STRIP + EAST * 30.0, STRIP)
	await frames(6)
	fs.use_moment(RoleTools.eye(foe), -EAST)
	await sim_seconds(0.7)
	await shoot("05_banner_enemy_pepper_pot")
	await sim_seconds(PepperCloud.FLIGHT + 0.8)
	await shoot("06_pepper_cloud_burst")
	await sim_seconds(1.5)
	# 4. an own call 35 m away: the small line under the crew row, no banner
	var fb := await fresh(mate, &"boarder")
	stand(p, STRIP)
	stand(mate, STRIP + EAST * 35.0)
	await frames(6)
	fb.use_moment(RoleTools.eye(mate), EAST)
	await sim_seconds(0.5)
	await shoot("07_far_own_call_small_line")
	await sim_seconds(2.0)
	# 5. the pepper cloud on a flag the other team stands on
	var f := free_flag(p.team)
	var c := f.global_position
	var from := c - EAST * 12.0
	var cs := await fresh(p, &"cook")
	face(p, from, c)
	occupy(f, foe, c + EAST * 2.0)
	await frames(6)
	var eye := RoleTools.eye(p)
	cs.use_moment(eye, (c + Vector3(0.0, 1.0, 0.0) - eye).normalized())
	await sim_seconds(PepperCloud.FLIGHT + 0.8 + 0.8)
	await shoot("08_pepper_cloud_on_flag")
	leave(f)
	await sim_seconds(1.0)
	# 6. the barrel's fire on a flag ring
	var ss := await fresh(p, &"sapper")
	face(p, from, c)
	await frames(6)
	eye = RoleTools.eye(p)
	ss.use_moment(eye, (c + Vector3(0.0, 1.0, 0.0) - eye).normalized())
	await sim_seconds(0.6)
	await shoot("09_banner_own_blazing_barrel")
	for i in 20: # until the ring burns (the barrel rolls 0.8 s after the call)
		await sim_seconds(0.1)
		if BM.ring_burns(self, c, foe.team):
			break
	if not BM.ring_burns(self, c, foe.team): # a wall stopped the called barrel on this flag: roll one in as the suite does
		for way: Vector3 in [EAST, -EAST, Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, -1.0)]:
			(BlazingBarrel as GDScript).call(&"roll", p, -way, ground(c + way * 8.5))
			await sim_seconds(0.4)
			if BM.ring_burns(self, c, foe.team):
				break
	await sim_seconds(0.6)
	await shoot("10_barrel_fire_on_flag_ring")
	print("LOOKMOMENTS frames %d, ring burns %s" % [shots, BM.ring_burns(self, c, foe.team)])
	check("the LOOK frames are written", shots == 10, "%d frames in %s" % [shots, out_dir])

func face(u: BaseCharacter, at: Vector3, to: Vector3) -> void:
	at = ground(at)
	place(u, at, rad_to_deg(yaw_towards(at, to)))
	u.velocity = Vector3.ZERO
	u.set_physics_process(true)
	if not (u is Player):
		standing[u] = true

func shoot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out_dir.path_join(name + ".png"))
	shots += 1
	print("FRAME ", out_dir.path_join(name + ".png"), " ", img.get_size())
