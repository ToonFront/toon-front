extends SceneTree
# Windowed look shots of feature charm's world features, as the player sees them at spawn. Needs a window: run it in a
# headless mutter with your own display name (tools/map_kit/map_shots.gd shows the line).
#
#   godot --display-driver x11 --path . --script tools/snapshot_charm.gd -- map=<id> out=/abs/dir [shots=spawn,tax,radio,vfx]
#
# Shots (one PNG each, <out>/<shot>_<map>.png):
#   spawn  the player's first view at spawn (the board must not block the view toward the flags)
#   tax    the player at spawn, turned to the camp's Tax Notice board (the notice must read, nothing clipped)
#   radio, vfx  the painted portrait on the radio card; a keg blast and three pistol shots (step 6)
#   packing  an enemy and a crewmate 6 m ahead go in a puff and leaves its hat; gull: the hat gull at that hat (steps 1-2)
#   chant  two crewmates 5 m ahead and the player: the cues and the bunting (step 4)
#   parrot the player 11 m from the lighthouse perch: the parrot's subtitle after a radio line (step 5; lighthouse only)

var _args := {}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		if kv.size() == 2:
			_args[kv[0]] = kv[1]
	GameSettings.config_path = ""
	_run()

func _player() -> Player:
	for c in get_nodes_in_group("characters"):
		if c is Player:
			return c
	return null

func _shoot(out: String, shot: String) -> void:
	await RenderingServer.frame_post_draw
	var path := "%s/%s_%s.png" % [out, shot, MapRegistry.active().id]
	root.get_texture().get_image().save_png(path)
	print("SHOT ", path)

func _run() -> void:
	var out: String = _args.get("out", "user://")
	var wanted: PackedStringArray = String(_args.get("shots", "spawn,tax")).split(",", false)
	DirAccess.make_dir_recursive_absolute(out)
	await process_frame
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for i in 45:
		await process_frame
	var p := _player()
	if p == null:
		push_error("no player")
		quit(1)
		return
	p.set_physics_process(false) # the player stays where it spawned
	if wanted.has("spawn"):
		await _shoot(out, "spawn")
	var board: Node3D = null
	var notices := main.find_child("TaxNotices", true, false)
	for b in (notices.get_children() if notices else []):
		if b is TaxBoard and (board == null or (b as Node3D).global_position.distance_to(p.global_position) < board.global_position.distance_to(p.global_position)):
			board = b
	if wanted.has("tax") and board:
		var d := board.global_position - p.global_position
		# turn left of the board by 16 deg: the third-person body stands at the screen's centre and would cover it
		p.rotation.y = atan2(-d.x, -d.z) + deg_to_rad(16.0)
		p.camera_pivot.rotation.x = 0.0
		for i in 8:
			await process_frame
		print("TAXLOOK map=%s team=%d board_dist=%.2f" % [MapRegistry.active().id, p.team, Vector2(d.x, d.z).length()])
		await _shoot(out, "tax")
	if wanted.has("radio"): # step 6: the painted portrait on the radio card
		var card := main.find_child("RadioCard", true, false)
		if card:
			card.call("enqueue", {"id": "look", "team": 0, "commander": "puddifoot", "intercepted": false, "announcer": false,
				"text": "Somebody has borrowed my bath plug again.", "audio_s": 3.0})
			for i in 20:
				await process_frame
			await _shoot(out, "radio")
	if wanted.has("vfx"): # step 6: the sheets - a keg 7 m ahead, three pistol shots across the view
		var ahead := -p.global_transform.basis.z
		var side := p.global_transform.basis.x
		var muzzle := p.global_position + Vector3.UP * 1.5 + side * 0.4
		VfxSheets.on_keg(self, p.global_position + ahead * 7.0 + side * 1.5)
		for k in 3:
			VfxSheets.on_shot(self, muzzle + ahead * (2.0 + k) - side * (1.2 + k * 0.6), muzzle + ahead * 20.0, 1, load("res://data/weapons/pug_pistol.tres"))
		for i in 24: # the particles' shaders compile on first use
			await process_frame
		await _shoot(out, "vfx")
	if wanted.has("packing") or wanted.has("gull"): # steps 1-2: an enemy 5 m ahead goes in a puff, its hat rests
		var packing := get_first_node_in_group(SentPacking.GROUP) as SentPacking
		var foes := _others(p, false, 1)
		if packing and foes.size() == 1:
			var foe: BaseCharacter = foes[0]
			foe.set_physics_process(false)
			foe.global_position = p.global_position - p.global_transform.basis.z * 6.0 + p.global_transform.basis.x * 3.0
			var hat_at := foe.global_position
			packing.send_packing(foe) # a Smuggler: a burst of tea leaves
			var foe_hat := int(packing.hats.back().id) if packing.hats.size() > 0 else -1
			for mate in _others(p, true, 1): # a Marine 5 m ahead on the left: a puff of starch
				mate.set_physics_process(false)
				mate.global_position = p.global_position - p.global_transform.basis.z * 6.0 - p.global_transform.basis.x * 3.0
				packing.send_packing(mate)
			await _wait_ms(300) # mid-puff (0.7 s); wall time, as frames run unthrottled without vsync
			if wanted.has("packing"):
				await _shoot(out, "packing")
			var gull := get_first_node_in_group(HatGull.GROUP) as HatGull
			if wanted.has("gull") and gull:
				gull.chance = 1.0 # the hat rests 6 s, the gull tries every 5 s, then swoops
				for c in get_nodes_in_group("characters"): # a packed toon lives on unseen: a real KO would drop a 2nd hat
					if c != p:
						c.process_mode = Node.PROCESS_MODE_DISABLED
				packing.hats.assign(packing.hats.filter(func(h: Dictionary) -> bool: return int(h.id) == foe_hat)) # the hat in view
				packing.redraw()
				var t0 := Time.get_ticks_msec()
				var d := INF
				var seen := ""
				while Time.get_ticks_msec() - t0 < 30000:
					await process_frame
					d = gull.position_now().distance_to(hat_at)
					if gull.state != seen:
						seen = gull.state
						print("GULLSTATE %s dist=%.2f at=%d ms" % [seen, d, Time.get_ticks_msec() - t0])
					if not (gull.get("_carried") as Dictionary).is_empty(): # the grab: the hat is in its feet
						await _wait_ms(700) # the climb out: the gull and the hat against the sky
						break
				var to := gull.position_now() - p.global_position # turn to the gull: the body at the centre, the gull right of it
				p.rotation.y = atan2(-to.x, -to.z) + deg_to_rad(12.0)
				p.camera_pivot.rotation.x = clampf(atan2(to.y - 1.5, Vector2(to.x, to.z).length()), -0.6, 0.9)
				print("GULLLOOK state=%s dist=%.2f after=%d ms carried=%s hats=%s" % [gull.state, d, Time.get_ticks_msec() - t0,
					str((gull.get("_carried") as Dictionary).get("id", -1)), str(packing.hats.map(func(h: Dictionary) -> int: return int(h.id)))])
				await _shoot(out, "gull")
	if wanted.has("chant"): # step 4: two crewmates 4.5 m ahead and the player - three voices, one chant
		var shouts := get_first_node_in_group(Shouts.GROUP) as Shouts
		var mates := _others(p, true, 2)
		if shouts and mates.size() == 2:
			var ahead := -p.global_transform.basis.z
			for k in 2:
				mates[k].process_mode = Node.PROCESS_MODE_DISABLED # a bot's brain moves it even with physics off
				mates[k].global_position = p.global_position + ahead * 5.0 + p.global_transform.basis.x * (2.6 if k == 0 else -2.6)
			var units := {0: p, 1: mates[0], 2: mates[1]}
			var chant := {"type": CharmNet.EV_CHANT, "id": 9001, "voices": [0, 1, 2], "at": p.global_position + ahead * 5.0}
			shouts.show_event(chant, units) # a warm-up: the bunting's shaders compile on first use
			await _wait_ms(2600) # past the chant's label and its 1.2 s burst
			chant.id = 9002
			var shown := shouts.show_event(chant, units)
			await _wait_ms(350)
			print("CHANTLOOK shown=%s" % shown)
			await _shoot(out, "chant")
	if wanted.has("parrot"): # step 5: the player 11 m from the perch; the parrot repeats a radio line, badly
		var parrot := get_first_node_in_group(Parrot.GROUP) as Parrot
		var card := main.find_child("RadioCard", true, false)
		if parrot and card:
			var flat := Vector3(p.global_position.x - parrot.perch.x, 0.0, p.global_position.z - parrot.perch.z).normalized()
			var spot := parrot.perch + flat * 11.0
			var hit := p.get_world_3d().direct_space_state.intersect_ray(
				PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 30.0, spot + Vector3.DOWN * 60.0, 1))
			if hit:
				spot = hit.position
			p.global_position = spot
			var d := parrot.perch - spot
			p.rotation.y = atan2(-d.x, -d.z) + deg_to_rad(12.0)
			p.camera_pivot.rotation.x = clampf(atan2(d.y - 1.5, Vector2(d.x, d.z).length()), -0.6, 0.9)
			var n0 := parrot.said.size()
			card.line_shown.emit({"text": "Hold the lighthouse, you salted herrings!", "announcer": true, "commander": "",
				"team": 0, "intercepted": false})
			var t0 := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t0 < 9000 and parrot.said.size() == n0:
				await process_frame
			for i in 6:
				await process_frame
			print("PARROTLOOK dist=%.1f said=%s" % [spot.distance_to(parrot.perch), str(parrot.said.back() if parrot.said.size() > n0 else "")])
			await _shoot(out, "parrot")
	quit(0)

func _wait_ms(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		await process_frame

## Up to n living characters other than the player, of its crew or of the other
func _others(p: Player, same_team: bool, n: int) -> Array:
	var found := []
	for c in get_nodes_in_group("characters"):
		if c != p and c is BaseCharacter and (int(c.team) == int(p.team)) == same_team and found.size() < n:
			found.append(c)
	return found
