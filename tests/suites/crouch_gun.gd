extends "res://tests/lib/test_case.gd"
# Lane coverline C-13 (2026-12-03): a crouched body shoots from a lower point (scripts/moves/crouch_gun.gd).
#   1 the constant is the drawn pose: every unit's drawn gun (WeaponHolder/Carry, moved by the chest under CrouchPose)
#     sinks CrouchGun.DROP_M within 3 cm at full crouch, and ShotLine.gun_point sinks by DROP_M with it
#   2 (a) a crouched round behind a 1.1 m wall (the Sapper's sandbags; the kit's low wall) meets the wall; a standing
#     round from the same spot passes over it. FAILS on the old rule (crouch_gun=0: the gun stays 1.31 m crouched)
#   3 the bot rule: a crouched Lookout's line test (CrouchGun.line_clear) says "blocked" behind the wall, "clear" without,
#     and a crouched bot behind the wall holds fire (BotCrouch.may_fire), standing it fires
#   godot --headless --fixed-fps 60 --path . --script tests/suites/crouch_gun.gd [-- crouch_gun=0]
# The rays run 60 m over the map (nothing else is up there); the bodies are crouched on the ground first, then frozen.

const TOL_M: float = 0.03
const SKY: float = 60.0
const WALL_AHEAD: float = 0.9
const TARGET_AHEAD: float = 12.0
const TARGET_H: float = 1.2

func run() -> void:
	timeout_sec = 240.0
	print("CROUCH_GUN enabled %s bot_rule %s DROP_M %.3f" % [CrouchGun.enabled, CrouchGun.bot_rule, CrouchGun.DROP_M])
	await boot(1)
	await freeze_ai()
	var units := characters()
	var stand := {}
	for u: BaseCharacter in units:
		stand[u] = [u.weapon_carry.position.y if u.weapon_carry else NAN, (ShotLine.gun_point(u) - u.global_position).y]
	for i in Crouch.TICKS + 18:
		for u: BaseCharacter in units:
			Moves.step(u, Vector3.ZERO, 1.0 / 60.0, false, true)
		await frames(1)
	await frames(10)
	# ---- 1. the constant is the drawn pose
	var drawn_lo := INF
	var drawn_hi := -INF
	var gun_off := 0.0
	var down := 0
	for u: BaseCharacter in units:
		if Crouch.amount_of(u) < 1.0 or not u.weapon_carry:
			continue
		down += 1
		var s: Array = stand[u]
		var drawn: float = s[0] - u.weapon_carry.position.y
		drawn_lo = minf(drawn_lo, drawn)
		drawn_hi = maxf(drawn_hi, drawn)
		var sunk: float = s[1] - (ShotLine.gun_point(u) - u.global_position).y
		gun_off = maxf(gun_off, absf(sunk - (CrouchGun.DROP_M if CrouchGun.enabled else 0.0)))
	print("DRAWN gun drop at full crouch over %d units: %.3f .. %.3f m (constant %.3f)" % [down, drawn_lo, drawn_hi, CrouchGun.DROP_M])
	check("the drawn gun sinks CrouchGun.DROP_M (%.2f m) within %.0f cm at full crouch, every unit (%d of %d down)" % [CrouchGun.DROP_M, TOL_M * 100.0, down, units.size()],
		down == units.size() and down > 0 and absf(drawn_lo - CrouchGun.DROP_M) <= TOL_M and absf(drawn_hi - CrouchGun.DROP_M) <= TOL_M, "drawn %.3f .. %.3f m" % [drawn_lo, drawn_hi])
	var p := player()
	var crouched_gun := (ShotLine.gun_point(p) - p.global_position).y
	check("crouched, the round starts at the drawn gun's height: ShotLine.gun_point %.2f m over the feet (standing %.2f m less %.2f)" % [crouched_gun, stand[p][1], CrouchGun.DROP_M],
		absf(crouched_gun - (stand[p][1] - CrouchGun.DROP_M)) <= 0.005, "gun point %.3f m, every unit within %.3f m of its standing point less DROP_M" % [crouched_gun, gun_off])
	# ---- 2. (a) behind a 1.1 m wall
	var bot: BaseCharacter = null
	for u: BaseCharacter in units:
		if u != p and u.team != p.team:
			bot = u
			break
	p.global_position = Vector3(0.0, SKY, 0.0)
	p.rotation.y = 0.0
	var fwd := -p.global_transform.basis.z
	var feet := p.global_position
	var target := feet + fwd * TARGET_AHEAD + Vector3(0.0, TARGET_H, 0.0)
	bot.global_position = feet + fwd * TARGET_AHEAD
	var shooter: BaseCharacter = null # a bot of the player's team, crouched like every unit: BotCrouch.may_fire
	for u: BaseCharacter in units:
		if u != p and u.team == p.team and brain_of(u):
			shooter = u
			break
	var brain := brain_of(shooter)
	brain.current_target = bot
	var walls := {}
	var sapper := Sandbags.new()
	walls["sapper sandbags 1.1 m"] = sapper
	var low := (load("res://scenes/kit/low_wall.tscn") as PackedScene).instantiate() as Node3D
	walls["kit low_wall"] = low
	var results := {}
	for name: String in walls:
		var wall: Node3D = walls[name]
		main_node.add_child(wall)
		wall.global_position = feet + fwd * WALL_AHEAD
		wall.rotation.y = 0.0
		await frames(3)
		var top := _top(wall)
		var crouched := ShotLine.through_gun(p, {}, target)
		var line := CrouchGun.line_clear(p, bot)
		Crouch.apply(p, _stand(p))
		var standing := ShotLine.through_gun(p, {}, target)
		Crouch.apply(p, _down(p))
		p.global_position = feet + Vector3(40.0, 0.0, 0.0)
		shooter.global_position = feet
		shooter.rotation.y = 0.0
		var held := not BotCrouch.may_fire(brain)
		Crouch.apply(shooter, _stand(shooter))
		var fires_standing := BotCrouch.may_fire(brain)
		Crouch.apply(shooter, _down(shooter))
		shooter.global_position = feet + Vector3(-40.0, 0.0, 0.0)
		p.global_position = feet
		results[name] = [crouched.is_empty(), standing.is_empty(), line, top, held, fires_standing]
		print("WALL %s top %.2f m: crouched round %s, standing round %s, bot line_clear %s" % [name, top, "passes over" if crouched.is_empty() else "meets the wall", "passes over" if standing.is_empty() else "meets the wall", line])
		wall.free()
		await frames(2)
	var open_line := CrouchGun.line_clear(p, bot)
	shooter.global_position = feet
	var open_fire := BotCrouch.may_fire(brain)
	for name: String in results:
		var r: Array = results[name]
		check("(a) %s (top %.2f m): a crouched round meets the wall, a standing one passes over it" % [name, r[3]], not r[0] and r[1],
			"crouched %s, standing %s" % ["passes over" if r[0] else "meets the wall", "passes over" if r[1] else "meets the wall"])
	check("the bot rule: a crouched Lookout's line test is blocked behind both walls and clear without one",
		not results.values().any(func(r: Array) -> bool: return r[2]) and open_line,
		"behind %s, open %s" % [results.values().map(func(r: Array) -> bool: return r[2]), open_line])
	check("the bot holds fire: crouched behind both walls it holds, standing there it fires, crouched in the open it fires",
		results.values().all(func(r: Array) -> bool: return r[4] and r[5]) and open_fire,
		"held behind %s, standing fires %s, open fires %s" % [results.values().map(func(r: Array) -> bool: return r[4]), results.values().map(func(r: Array) -> bool: return r[5]), open_fire])
	await unboot()

## The highest point of a wall's layer-1 shapes over its origin (a ray down through its middle)
func _top(wall: Node3D) -> float:
	var at := wall.global_position
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 5.0, at, ShotLine.ENV_MASK)
	var hit := wall.get_world_3d().direct_space_state.intersect_ray(q)
	return hit.position.y - at.y if not hit.is_empty() else NAN

func _stand(u: BaseCharacter) -> Moves:
	var m := u.get_meta(Moves.META) as Moves
	m.crouch_ticks = 0
	return m

func _down(u: BaseCharacter) -> Moves:
	var m := u.get_meta(Moves.META) as Moves
	m.crouch_ticks = Crouch.TICKS
	return m
