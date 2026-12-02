extends "res://tests/lib/test_case.gd"
# Framing candidates (feature ownview, step C): the own-view numbers of tests/suites/ownview.gd for several CameraRig
# framings in one run, plus the crosshair ray's start distance from the chest (R2: the server clamps it at
# ShotLine.ORIGIN_RADIUS, so a framing must keep honest starts well inside it).
#
#   timeout 900 godot --headless --fixed-fps 60 --path . --script tools/ownview_framing.gd -- \
#     cands='base:0.65,0,3,0.48,0.04,2.1;high:0.45,0.3,3,0.5,0.3,2.1' faction=marine roles=cook,boarder states=stand,ads cams=R0,L0
#
# A candidate is name:shoulder_x,shoulder_y,arm,ads_shoulder_x,ads_shoulder_y,ads_arm[,crouch_dx,crouch_dy[,lean_deg,
# drop_m,prop_scale[,up_deg,up_pivot_m,up_drop_m[,crouch_dz[,crouch_lens_out]]]]] (OwnView's prop carry; the last three: upright props; OwnView dropped its upright carry and UP_* constants, so they default to 0).
# origin_shake = the farthest honest ray start with full shake, every pitch (States.honest_origin); body share/rows =
# the stand body on R0/L0 (the body floor). One FRAME line per candidate x
# body x state: the worst over the cameras and the three screens.

const States := preload("res://tests/lib/own_view_states.gd")
const Probe := preload("res://tests/lib/own_view_probe.gd")

func run() -> void:
	timeout_sec = float(arg("timeout", 3000.0))
	await boot(1)
	await freeze_ai()
	var st := States.new(self)
	st.build_stage()
	var team := BaseCharacter.Team.BLUE if str(arg("faction", "marine")) == "marine" else BaseCharacter.Team.RED
	var p: Player = await st.local_player(gm, team)
	var roles: Array = Array(str(arg("roles", "boarder,lookout,cook,sapper")).split(","))
	var states: Array = Array(str(arg("states", "stand,ads")).split(","))
	var cams: Array = Array(str(arg("cams", "R0,L0")).split(","))
	for cand in str(arg("cands", "base:0.65,0,3,0.48,0.04,2.1")).split(";", false):
		var name := cand.get_slice(":", 0)
		var v := Array(cand.get_slice(":", 1).split(",")).map(func(x): return float(x))
		st.framing = {"shoulder": Vector3(v[0], v[1], 0.0), "arm_length": v[2], "ads_shoulder": Vector3(v[3], v[4], 0.0), "ads_arm_length": v[5],
			"crouch_shoulder": Vector3(v[6], v[7], v[14] if v.size() >= 15 else 0.0) if v.size() >= 8 else Vector3.ZERO,
			"own_lean_deg": v[8] if v.size() >= 11 else 0.0, "own_drop_m": v[9] if v.size() >= 11 else 0.0, "own_prop_scale": v[10] if v.size() >= 11 else 1.0,
			"own_up_deg": v[11] if v.size() >= 14 else 0.0, "own_up_pivot_m": v[12] if v.size() >= 14 else 0.0,
			"own_up_drop_m": v[13] if v.size() >= 14 else 0.0,
			"own_crouch_lens_out": v[15] if v.size() >= 16 else OwnView.CROUCH_LENS_OUT}
		for k in st.framing:
			if not str(k).begins_with("own_"):
				p.camera_pivot.set(k, st.framing[k])
		var ho: Dictionary = await st.honest_origin(p)
		print("ORIGIN cand=%s max=%.3f (%s) by %s" % [name, ho.max, ho.what, str(ho.by.keys().map(func(k): return "%s %.2f" % [k, ho.by[k]]))])
		for role in roles:
			Roles.assign(p, StringName(role))
			await frames(3)
			for state in states:
				var w := {"bshare": 1.0, "brows": 1.0, "off": 0, "zone": 0.0, "quad": 0.0, "pa": 0, "ring": 100.0, "ring_all": 100.0, "ring_gun": 100.0, "screen": 0.0, "smin": 1.0, "origin": 0.0, "zb": 0.0, "zp": 0.0, "zg": 0.0}
				var at := ""
				for cam in cams:
					var r: Dictionary = await st.run_state(p, StringName(role), state, cam)
					w.origin = maxf(w.origin, r.origin)
					for a in Probe.ASPECTS:
						var n: Dictionary = r[a]
						if n.zone > w.zone or at == "":
							w.zone = n.zone
							w.zb = n.zone_body
							w.zp = n.zone_prop
							w.zg = n.zone_gun
							at = "%s/%s" % [cam, a]
						w.quad = maxf(w.quad, n.quad)
						w.bshare = minf(w.bshare, n.body_share)
						w.brows = minf(w.brows, n.body_rows)
						w.off += n.parts_off
						w.pa = maxi(w.pa, n.prop_above)
						w.ring = minf(w.ring, n.ring_pct)
						w.ring_all = minf(w.ring_all, n.ring_all)
						w.ring_gun = minf(w.ring_gun, n.ring_gun)
						w.screen = maxf(w.screen, n.screen)
						w.smin = minf(w.smin, n.screen_min)
				print("FRAME cand=%s body=%s_%s state=%s zone=%.1f [b%.1f p%.1f g%.1f @%s] quad=%.0f pa=%d ring=%.2f ring_all=%.2f ring_gun=%.2f screen=%.1f smin=%.2f origin=%.2f bshare=%.2f brows=%.1f off=%d" % [
					name, arg("faction", "marine"), role, state, w.zone * 100.0, w.zb * 100.0, w.zp * 100.0, w.zg * 100.0, at,
					w.quad * 100.0, w.pa, w.ring, w.ring_all, w.ring_gun, w.screen * 100.0, w.smin * 100.0, w.origin, w.bshare * 100.0, w.brows * 100.0, w.off])
	await unboot()
