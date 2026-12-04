extends "res://tests/lib/test_case.gd"
# Lane camview (team-lead's rulings 2026-12-02): does the own body hide a near foe below the crosshair?
# The shooter stands on a block `h` m high (0, 0.5, 1, 1.5, 2), the foe on the floor `d` m ahead (3, 5, 8). For both
# camera modes, and for the crosshair on the foe's chest ("chest") and aimed level ("level"), the own-view probe
# (tests/lib/own_view_probe.gd: the real camera, the skinned pose, a CPU raster) draws the foe alone and the own unit
# alone; the own SOLID pixels in front of the foe hide him (the own body is always nearer the lens than a foe 3 m out).
#   NEAR mode=<m> aim=<chest|level> d=<m> h=<m> chest_hidden=<0|1> shown=<% of the foe's pixels not hidden> foe_px=<n>
# Bars (team-lead): aiming at him, the chest point is never hidden and >= 50 % of the foe shows. "level" is reported.
#   godot --headless --fixed-fps 60 --path . --script tools/camview_nearfoe.gd -- [faction=marine] [dump=/abs/dir]

const States := preload("res://tests/lib/own_view_states.gd")
const Probe := preload("res://tests/lib/own_view_probe.gd")
const DISTS: Array[float] = [3.0, 5.0, 8.0]
const HEIGHTS: Array[float] = [0.0, 0.5, 1.0, 1.5, 2.0]
const MODES := {"shoulder": 0, "centred": 1}

var st: States

func run() -> void:
	timeout_sec = float(arg("timeout", 1200.0))
	await boot(1)
	await freeze_ai()
	st = States.new(self)
	st.build_stage()
	var team := BaseCharacter.Team.RED if str(arg("faction", "marine")) == "smuggler" else BaseCharacter.Team.BLUE
	var p: Player = await st.local_player(gm, team)
	var foe := gm.player_scene.instantiate() as Player
	foe.character_name = "NearFoe"
	gm._enter_match(foe, BaseCharacter.Team.RED if team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE, States.LIFT + Vector3(0, 0.05, -60))
	await frames(3)
	foe.set_physics_process(false)
	foe.set_process_input(false)
	foe.set_process_unhandled_input(false)
	for i in HEIGHTS.size():
		if HEIGHTS[i] > 0.0:
			st._box(States.LIFT + Vector3(10.0 * i, HEIGHTS[i] * 0.5, 0.0), Vector3(1.2, HEIGHTS[i], 1.2), Color("7a4a2a"))
	var fails := {}
	for m in MODES:
		fails[m] = 0
		st.framing = {"mode": MODES[m]}
		for i in HEIGHTS.size():
			for d in DISTS:
				await st.reset(p, "R0", States.LIFT + Vector3(10.0 * i, HEIGHTS[i], 0.0))
				foe.global_position = States.LIFT + Vector3(10.0 * i, 0.0, -d)
				foe.rotation.y = 0.0
				await frames(5)
				for aim in ["chest", "level"]:
					var chest := foe.global_position + Vector3(0.0, foe.aim_height, 0.0)
					if aim == "chest":
						for k in 6: # the arm orbits with the pitch: solve the pitch that puts the lens axis on the chest
							var to := chest - p.camera.global_position
							var fwd := -p.camera.global_transform.basis.z
							var want := asin(clampf(to.normalized().y, -1.0, 1.0))
							var have := asin(clampf(fwd.y, -1.0, 1.0))
							p.camera_pivot.rotation.x = clampf(p.camera_pivot.rotation.x + want - have, CameraRig.PITCH_MIN, CameraRig.PITCH_MAX)
							await frames(4)
					else:
						p.camera_pivot.rotation.x = 0.0
						await frames(12)
					var r := _measure(p, foe, chest, "%s_%s_d%d_h%.1f" % [m, aim, d, HEIGHTS[i]])
					var bad: bool = aim == "chest" and (r.chest_hidden or r.shown < 50.0)
					fails[m] += int(bad)
					print("NEAR mode=%s aim=%s d=%.0f h=%.1f chest_hidden=%d shown=%.1f foe_px=%d pitch=%.1f%s" % [
						m, aim, d, HEIGHTS[i], int(r.chest_hidden), r.shown, r.foe_px, rad_to_deg(p.camera_pivot.rotation.x), "  MISS" if bad else ""])
	for m in MODES:
		check("camview nearfoe: %s: a foe 3/5/8 m ahead and 0-2 m lower, crosshair on his chest: the chest never hidden by the own body and >= 50 %% of him shows" % m,
			fails[m] == 0, "misses %d of %d" % [fails[m], HEIGHTS.size() * DISTS.size()])
	await unboot()

func _measure(p: Player, foe: Player, chest: Vector3, tag: String) -> Dictionary:
	var pr: Probe = st.probe
	var xf := p.camera.get_camera_transform()
	pr.rasterize(pr.world_tris(foe), xf, p.camera.fov, p.camera.near)
	var fm := pr.mask.duplicate()
	pr.rasterize(pr.world_tris(p), xf, p.camera.fov, p.camera.near)
	var om := pr.mask
	var foe_px := 0
	var hidden := 0
	for i in fm.size():
		if fm[i] != 0:
			foe_px += 1
			if om[i] & 15:
				hidden += 1
	var loc := xf.affine_inverse() * chest
	var t := tan(deg_to_rad(p.camera.fov) * 0.5)
	var half := Probe.GRID_H * 0.5
	var col := int(pr.grid_w * 0.5 + loc.x / -loc.z / t * half)
	var row := int(half - loc.y / -loc.z / t * half)
	var ch := loc.z < 0.0 and col >= 0 and col < pr.grid_w and row >= 0 and row < Probe.GRID_H and (om[row * pr.grid_w + col] & 15) != 0
	if str(arg("dump", "")) != "":
		var f := FileAccess.open("%s/%s.pgm" % [arg("dump", ""), tag], FileAccess.WRITE)
		f.store_string("P5 %d %d 255\n" % [pr.grid_w, Probe.GRID_H])
		var px := PackedByteArray()
		px.resize(fm.size())
		for i in px.size():
			px[i] = 255 if om[i] & 15 else 120 if fm[i] != 0 else 70 if om[i] != 0 else 0
		f.store_buffer(px)
		f.close()
	return {"chest_hidden": ch, "shown": 100.0 * (foe_px - hidden) / maxf(1.0, foe_px), "foe_px": foe_px}
