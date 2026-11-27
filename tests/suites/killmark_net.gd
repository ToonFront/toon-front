extends "res://tests/lib/net_case.gd"
# The kill confirm online (lane killmark, item 7): on a net client the killer is the server's word (EV_KILL), and the
# client's own unit is a Player made by NetClient, not the offline one. A real server and two real clients on
# localhost: a gunner (pilot=gunner) and a target that stands still (pilot=idle), 15 m apart on a clear firing line,
# bots idle. The gunner's probe (tests/lib/killmark_probe.gd) watches its HUD at each kill the server gives it and
# reports what the kill confirm showed: the ring (box share, time), the word, the sound and the feed row.

const PROBE := "probe=res://tests/lib/killmark_probe.gd"

func run() -> void:
	timeout_sec = 180.0
	net_setup("killmark")
	var spot := await _firing_line()
	if not check("a clear, flat 15 m firing line on the Cove", spot.is_finite()):
		return
	var port := free_port(Ports.at(9274), Ports.at(9279))
	var server := start_server(port, ["place_blue=%.1f,%.1f,-90" % [spot.x, spot.z], "place_red=%.1f,%.1f,90" % [spot.x + 15.0, spot.z], "bots=idle", "map=cove"])
	var up := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "listening", 60.0)
	if not check("the server listens", not up.is_empty()):
		return
	var gunner := start_client(port, ["name=Gunner", "team=blue", "pilot=gunner", "quit_after=90", PROBE], "gunner")
	var target := start_client(port, ["name=Target", "team=red", "pilot=idle", "quit_after=90"], "target")
	var ready := await wait_for(gunner, func(r: Dictionary) -> bool: return r.get("event") == "killmark_ready", 60.0)
	check("the gunner's probe watches its HUD", not ready.is_empty())
	var kill := await wait_for(gunner, func(r: Dictionary) -> bool: return r.get("event") == "killmark", 75.0)
	if not check("the server gives the gunner a kill, and its HUD is read for 1.5 s after it", not kill.is_empty(), "target alive: %s" % alive(target)):
		check_logs_clean()
		return
	print("killmark row: ", JSON.stringify(kill))
	check("7. the kill confirm shows on the net client (count, showing in the kill's frame)", int(kill.get("shown", 0)) >= 1 and bool(kill.get("showing", false)))
	check("7. item 1: its box is >= 8 % of the screen height", float(kill.get("box_share", 0.0)) >= 0.08, "%.1f %%" % (100.0 * float(kill.get("box_share", 0.0))))
	check("7. item 2: fully visible >= 0.5 s and gone by 1.2 s", float(kill.get("full_s", 0.0)) >= 0.5 and float(kill.get("gone_s", -1.0)) > 0.0 and float(kill.get("gone_s", -1.0)) <= 1.2,
		"full %.2f s, gone at %.2f s (real time)" % [float(kill.get("full_s", 0.0)), float(kill.get("gone_s", -1.0))])
	check("7. item 4: the pop word shows, its cap >= 4 % of the height", str(kill.get("word", "")) != "" and float(kill.get("word_cap_share", 0.0)) >= 0.04,
		"\"%s\", %.1f %%" % [kill.get("word", ""), 100.0 * float(kill.get("word_cap_share", 0.0))])
	check("7. item 5: the feed row of the kill is marked as the player's own", bool(kill.get("feed_row", false)) and bool(kill.get("feed_by_me", false)))
	check("7. item 6: the kill sound starts with it", int(kill.get("sounds_played", -1)) >= 1 and bool(kill.get("sound_playing", false)))
	check_logs_clean()

func _firing_line() -> Vector3:
	await boot(1)
	await freeze_ai()
	var space := root.get_world_3d().direct_space_state
	var found := Vector3.INF
	for z in range(-44, 45, 4):
		for x in range(-64, -14, 4):
			var ga := _ground(space, x, z)
			if ga < -1.0 or absf(_ground(space, x + 15, z) - ga) > 0.2:
				continue
			var open := true
			for side in [-3.0, 0.0, 3.0]:
				for h in [0.4, 1.2, 2.0]:
					if not space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, ga + h, z + side), Vector3(x + 15, ga + h, z + side), 1)).is_empty():
						open = false
				for step in 16:
					open = open and absf(_ground(space, x + step, z + side) - ga) < 0.3
			if open:
				found = Vector3(x, ga, z)
				break
		if found.is_finite():
			break
	await unboot()
	return found

func _ground(space: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
	var r := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, 40, z), Vector3(x, -10, z), 1))
	return (r.position as Vector3).y if not r.is_empty() else -99.0
