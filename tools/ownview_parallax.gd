extends "res://tests/lib/test_case.gd"
# Parallax (feature ownview, design note 22:05 2026-11-24): with R1 the round leaves the gun (ShotLine.gun_point) toward
# the point the crosshair ray finds, so a framing change moves the angle between the two rays. Per framing, state
# (hip, aimed, crouch) and shoulder, at pitch 0 with no shake: off = the gun's distance from the crosshair ray (m), and
# the angle between the crosshair ray and the gun-to-aim-point ray for an aim point 5 m and 30 m past the chest (deg).
#
#   timeout 600 godot --headless --fixed-fps 60 --path . --script tools/ownview_parallax.gd -- \
#     cands='before:0.65,0,3,0.48,0.04,2.1,0,0;after:0.45,0.25,3,0.42,0.25,2.1,0,-0.15'
#
# A candidate is name:shoulder_x,shoulder_y,arm,ads_shoulder_x,ads_shoulder_y,ads_arm,crouch_dx,crouch_dy.

const States := preload("res://tests/lib/own_view_states.gd")

func run() -> void:
	timeout_sec = float(arg("timeout", 600.0))
	await boot(1)
	await freeze_ai()
	var st := States.new(self)
	st.build_stage()
	var p: Player = await st.local_player(gm, BaseCharacter.Team.BLUE)
	var rig := p.camera_pivot
	for cand in str(arg("cands", "")).split(";", false):
		var name := cand.get_slice(":", 0)
		var v := Array(cand.get_slice(":", 1).split(",")).map(func(x): return float(x))
		var framing := {"shoulder": Vector3(v[0], v[1], 0.0), "arm_length": v[2], "ads_shoulder": Vector3(v[3], v[4], 0.0),
			"ads_arm_length": v[5], "crouch_shoulder": Vector3(v[6], v[7], 0.0)}
		for k in framing:
			rig.set(k, framing[k])
		for state in ["hip", "aimed", "crouch"]:
			for side in [1.0, -1.0]:
				await st.reset(p, "R0" if side > 0.0 else "L0")
				if state == "crouch":
					Input.action_press(MoveInput.CROUCH)
				if state == "aimed":
					Input.action_press("aim") # the player writes is_aiming from the action every frame
				rig.shoulder_side = side
				rig.rotation.x = 0.0
				rig.trauma = 0.0
				await frames(40)
				var chest := p.global_position + Vector3(0.0, p.aim_height, 0.0)
				var ray: Array[Vector3] = rig.aim_ray(chest)
				var gun := ShotLine.gun_point(p)
				var to_gun := gun - ray[0]
				var off := (to_gun - ray[1] * to_gun.dot(ray[1])).length()
				var deg := []
				for d in [5.0, 30.0]:
					var aim: Vector3 = ray[0] + ray[1] * d # d metres past the chest plane (ray[0] sits on it)
					deg.append(rad_to_deg(ray[1].angle_to(aim - gun)))
				print("PARALLAX cand=%s state=%s side=%s off=%.3f m deg5=%.2f deg30=%.2f crouched=%s aim=%.2f" % [
					name, state, "R" if side > 0.0 else "L", off, deg[0], deg[1], p.crouching, rig.aim_blend])
				Input.action_release(MoveInput.CROUCH)
				Input.action_release("aim")
	await unboot()
