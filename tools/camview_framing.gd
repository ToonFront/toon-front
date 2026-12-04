extends "res://tests/lib/test_case.gd"
# Lane camview (2026-12-02): the CENTRED camera's framing, measured on every body through the own-view probe
# (tests/lib/own_view_probe.gd: the real camera, the skinned pose, a CPU raster). Per body, state and pitch it prints
#   FRAME body=<faction_role> state=<s> cam=<c> head=<% of the screen height the highest own body pixel near the centre
#         sits UNDER the crosshair (min over the samples)> ring=<solid own pixel nearest the crosshair, %> box=<own share
#         of the aim box> screen=<own share of the screen>
# and per faction the R2 honest crosshair ray start (ShotLine.ORIGIN_RADIUS 1.2 m is the server's clamp).
#
#   godot --headless --fixed-fps 60 --path . --script tools/camview_framing.gd -- mode=centred \
#     [framing=shoulder:0/0.85/0,arm_length:3] [states=stand,ads,crouch] [cams=R0,Rup,Rdown] [faction=marine] [roles=..]
# mode=shoulder measures the shipped camera the same way (the A side).

const States := preload("res://tests/lib/own_view_states.gd")
const Probe := preload("res://tests/lib/own_view_probe.gd")
const FACTIONS := {"marine": BaseCharacter.Team.BLUE, "smuggler": BaseCharacter.Team.RED}
const ROLES: Array[StringName] = [&"boarder", &"lookout", &"cook", &"sapper"]
const ASPECT := "16:9"

var st: States
var _head := 100.0

func run() -> void:
	timeout_sec = float(arg("timeout", 2400.0))
	await boot(1)
	await freeze_ai()
	st = States.new(self)
	st.build_stage()
	st.on_sample = _on_sample
	st.framing["mode"] = CameraRig.Mode.CENTRED if str(arg("mode", "centred")) == "centred" else CameraRig.Mode.SHOULDER
	for kv in str(arg("framing", "")).split(",", false):
		var v := kv.get_slice(":", 1)
		st.framing[kv.get_slice(":", 0)] = Vector3(float(v.get_slice("/", 0)), float(v.get_slice("/", 1)), float(v.get_slice("/", 2))) if v.contains("/") else float(v)
	print("FRAMING %s" % str(st.framing))
	var factions: Array = FACTIONS.keys() if str(arg("faction", "all")) == "all" else Array(str(arg("faction", "")).split(","))
	var roles: Array = ROLES if str(arg("roles", "all")) == "all" else Array(str(arg("roles", "")).split(",")).map(func(r): return StringName(r))
	var states: Array = Array(str(arg("states", "stand,ads,crouch,fire,run")).split(","))
	var cams: Array = Array(str(arg("cams", "R0,Rup,Rdown")).split(","))
	for faction in factions:
		var p: Player = await st.local_player(gm, FACTIONS[faction])
		await st.reset(p, "R0")
		if str(arg("origin", "1")) == "1":
			var ho: Dictionary = await st.honest_origin(p)
			print("ORIGIN faction=%s max=%.3f what=%s" % [faction, ho.max, ho.what])
		for role in roles:
			Roles.assign(p, role)
			await frames(3)
			for state in states:
				for cam in cams:
					_head = 100.0
					var w: Dictionary = await st.run_state(p, role, state, cam)
					var a: Dictionary = w[ASPECT]
					print("FRAME body=%s_%s state=%s cam=%s head=%.2f ring=%.2f box=%.4f screen=%.4f origin=%.3f" % [
						faction, role, state, cam, _head, a.ring_pct, a.box, a.screen, w.origin])
	await unboot()

## The highest own body pixel (solid or under the lens) inside the aim box's width, in % of the screen height under the
## crosshair (negative: above it). The head top in a standing frame.
func _on_sample(state: String, cam: String, frame: int, _by: Dictionary) -> void:
	var pr: Probe = st.probe
	if str(arg("dump", "")) != "" and frame == 0: # dump=<dir>: the mask as a PGM (body 255, dithered body 140, gun 80, prop 60)
		var f := FileAccess.open("%s/%s_%s.pgm" % [arg("dump", ""), state, cam], FileAccess.WRITE)
		f.store_string("P5 %d %d 255\n" % [pr.grid_w, Probe.GRID_H])
		var px := PackedByteArray()
		px.resize(pr.grid_w * Probe.GRID_H)
		for i in px.size():
			var m: int = pr.mask[i]
			px[i] = 255 if m & Probe.BIT_BODY else 140 if m & (Probe.BIT_BODY << Probe.DITHERED) else 80 if m & (Probe.BIT_GUN | Probe.BIT_GUN << Probe.DITHERED) else 60 if m else 0
		f.store_buffer(px)
		f.close()
	var half := Probe.GRID_H * 0.5
	var cx := pr.grid_w * 0.5
	var bw := Probe.BOX_W * Probe.ASPECT_OF[ASPECT] * half
	for y in Probe.GRID_H:
		var row := y * pr.grid_w
		for x in range(int(cx - bw), int(cx + bw)):
			if pr.mask[row + x] & (Probe.BIT_BODY | Probe.BIT_BODY << Probe.DITHERED):
				_head = minf(_head, (y + 0.5 - half) / Probe.GRID_H * 100.0)
				return
