extends "res://tests/lib/test_case.gd"
# Lane moments, M-24 (2026-12-03): does a debuff reach a BOT victim? The paired duel: two real bots of one match
# (balance.gd's live 1 v 1: bodies held still, brains on), red is the victim. Every duel k reseeds the RNG with
# seed0 + k before it starts, so arm "none" and a debuff arm play the same duel; only the debuff differs.
#
#   godot --headless --fixed-fps 60 --path . --script tools/rolecheck/debuff_duel.gd -- arm=none|pepper role=cook dist=12 n=50 from=1
#
# arm=pepper: red stands peppered all duel (RoleState.pepper_left kept > 0 and kit_spread_scale = PEPPER_SPREAD, as a
# unit in a cloud has them). Bodies do not move here, so the pepper's slow is not in this measure; aim and fire are.
# Prints one line:
#   DUEL {"arm", "dist", "from", "res": [[seed, winner (0 blue, 1 red, -1 none or both), frames, red shots, red hits,
#          blue shots, blue hits, frames to red's first shot (-1 none)]]}

const DUEL_FRAMES := 600

func run() -> void:
	timeout_sec = 1800.0
	var arm := str(arg("arm", "none"))
	var dist := float(arg("dist", 15.0))
	var n := int(arg("n", 50))
	var from := int(arg("from", 1))
	await boot(88)
	if gm.arc:
		gm.arc.time_cap_seconds = 0.0
	await freeze_ai()
	var role := StringName(str(arg("role", "cook")))
	var blue: BaseCharacter = _of_role(BaseCharacter.Team.BLUE, role)
	var red: BaseCharacter = _of_role(BaseCharacter.Team.RED, role)
	if blue == null or red == null:
		print("DUEL_ERR no %s on both teams: %s" % [role, characters().map(func(c): return [c.team, Roles.state(c).role.id if Roles.state(c) else &"-"])])
		finish()
		return
	for c in characters():
		if c != blue and c != red:
			place(c, Vector3(-55 + randf() * 10, 0, 30))
	var bb := brain_of(blue)
	var rb := brain_of(red)
	var st := Roles.state(red)
	var tally := {"rs": 0, "rh": 0, "bs": 0, "bh": 0, "first": -1, "t": 0}
	for w in red.weapons:
		w.shot_fired.connect(func(_b) -> void:
			tally.rs += 1
			if tally.first < 0:
				tally.first = tally.t)
	for w in blue.weapons:
		w.shot_fired.connect(func(_b) -> void: tally.bs += 1)
	blue.health_component.damage_taken.connect(func(_a, _h, by) -> void:
		if by == red:
			tally.rh += 1)
	red.health_component.damage_taken.connect(func(_a, _h, by) -> void:
		if by == blue:
			tally.bh += 1)
	var res: Array = []
	for k in n:
		var s := from + k
		gm.blue_tickets = 9999
		gm.red_tickets = 9999
		blue.health_component.reset()
		red.health_component.reset()
		blue.reset_for_respawn()
		red.reset_for_respawn()
		if st:
			st.pepper_left = 0.0
		red.kit_spread_scale = 1.0
		blue.collision_layer = 2
		red.collision_layer = 4
		place(blue, Vector3(-dist * 0.5, 0, -25), -90.0)
		place(red, Vector3(dist * 0.5, 0, -25), 90.0)
		await frames(3)
		seed(s)
		bb.reset()
		rb.reset()
		tally.rs = 0
		tally.rh = 0
		tally.bs = 0
		tally.bh = 0
		tally.first = -1
		tally.t = 0
		bb.set_physics_process(true)
		rb.set_physics_process(true)
		while not (blue.health_component.is_dead or red.health_component.is_dead) and tally.t < DUEL_FRAMES:
			if arm == "pepper":
				if st:
					st.pepper_left = 1.0
				red.kit_spread_scale = KitAbilities.PEPPER_SPREAD
			await physics_frame
			tally.t += 1
			if int(arg("debug", 0)) and tally.t % 60 == 1:
				print("DBG k=%d t=%d red st=%d tgt=%s los=%s pos=%s blue st=%d tgt=%s pos=%s w=%s ammo=%d" % [k, tally.t, rb.current_state, rb.current_target, rb.has_line_of_sight(blue), red.global_position, bb.current_state, bb.current_target, blue.global_position, red.current_weapon.weapon_name if red.current_weapon else "-", red.current_weapon.current_ammo if red.current_weapon else -1])
		bb.set_physics_process(false)
		rb.set_physics_process(false)
		var win := -1
		if blue.health_component.is_dead != red.health_component.is_dead:
			win = 1 if blue.health_component.is_dead else 0
		res.append([s, win, tally.t, tally.rs, tally.rh, tally.bs, tally.bh, tally.first])
		await frames(2)
	print("DUEL ", JSON.stringify({"arm": arm, "role": role, "dist": dist, "from": from, "res": res}))
	finish()

## The first bot (never the player) of `team` whose role is `role`
func _of_role(team: BaseCharacter.Team, role: StringName) -> BaseCharacter:
	for c in team_units(team):
		var st := Roles.state(c)
		if brain_of(c) and st and st.role and st.role.id == role:
			return c
	return null
