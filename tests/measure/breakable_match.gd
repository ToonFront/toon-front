extends "res://tests/lib/test_case.gd"
# Lane breakable, a MEASURE (not a suite): one whole 5 v 5 bot match on the Cove with cover that breaks ON or OFF.
# Run: godot --headless --fixed-fps 60 --path . --script tests/measure/breakable_match.gd -- seed=N on=1
# Prints BREAK lines (second, prop, state) and one MATCH line: seconds, winner, tickets, flag seconds a team (each
# flag's owner sampled every 0.5 s), props broken, first break, bot recoveries (the stuck clock's count), and the
# bot-seconds in TAKE_COVER behind a gone prop (strict: the bot's ray to its target is clear of the world and passes
# through the place the prop stood; still: strict and the bot moves under 0.5 m/s, so it sits there; near: within
# 2.5 m of that place). Each strict sample prints a BEHIND line (how long the prop is gone, the bot's speed).

const CP_BLUE := 1
const CP_RED := 2

var breaks: Array = []
var frame := 0
var gone_at := {} # prop index -> second it went
var still_s := 0.0
var target_s := 0.0 # TAKE_COVER seconds with a live target
var seen_s := 0.0 # of those: the chest to chest ray to the target is clear of the world
var near_target_s := 0.0 # the same two within 2.5 m of a gone prop
var near_seen_s := 0.0
var seed_n := 0
# Ruling B-9 (no bot stuck > 8 s): a bot that wants to go somewhere (NAVIGATE or RETREAT_BANDAGE, alive) and stays
# within 1.5 m (the brain's LONG_STUCK_RADIUS) of where that began. Read only. A STUCK line each time one passes 8 s.
var stuck_anchor := {} # bot name -> where its clock began
var stuck_clock := {} # bot name -> seconds
var stuck_max_s := 0.0
var stuck_over8 := 0
var rounds_sec: Array = [] # rounds into props, each match second (Breakables.rounds_in): the hook's calls

func run() -> void:
	timeout_sec = 560.0
	var rng_seed: int = arg("seed", 1)
	seed_n = rng_seed
	var on: int = arg("on", 1)
	var max_minutes: float = arg("max_minutes", 20.0)
	(load("res://scripts/world/breakables.gd") as GDScript).set(&"enabled", on == 1)
	var power_scale: float = arg("power", 1.0) # the blast-power level (1.0 = the shipped 100 points a blast)
	(load("res://scripts/world/breakables.gd") as GDScript).set(&"power_scale", power_scale)
	await boot(rng_seed)
	await replace_player_with_bot()
	var b := get_first_node_in_group(&"breakables")
	if b:
		b.connect(&"broke", func(index: int, state: int, _at: Vector3) -> void:
			breaks.append([frame / 60.0, index, state])
			if bool(b.call(&"is_ruin", index)) and not gone_at.has(index):
				gone_at[index] = frame / 60.0
			print("BREAK seed=%d t=%.1f prop=%s state=%d radius=%.1f" % [rng_seed, frame / 60.0, b.get(&"props")[index].name, state, float(b.get(&"last_radius"))]))
	var flag_s := [0.0, 0.0]
	var strict_s := 0.0
	var near_s := 0.0
	var cover_s := 0.0
	var max_frames := int(max_minutes * 3600.0)
	# plant=1 (a fault for the B-9 measure only, never in the batch): the first bot is pinned where it stands at 5 s
	var plant: int = arg("plant", 0)
	var pinned: BaseCharacter = null
	var pin_at := Vector3.ZERO
	while not gm.is_game_over and frame < max_frames:
		if frame % 30 == 0:
			for cp in get_nodes_in_group("capture_points"):
				var who := int(cp.get(&"current_owner"))
				if who == CP_BLUE:
					flag_s[0] += 0.5
				elif who == CP_RED:
					flag_s[1] += 0.5
		if plant == 1 and frame >= 300:
			if pinned == null:
				pinned = characters()[0]
				pin_at = pinned.global_position
				print("PLANT pinned bot=%s at=%s" % [pinned.name, pin_at])
			pinned.global_position = pin_at
		if frame % 6 == 0:
			_watch_stuck(b)
			for u: BaseCharacter in characters():
				var brain := u.get_node_or_null("BotBrain") as BotBrain
				if brain == null or brain.current_state != BotBrain.State.TAKE_COVER or u.health_component.is_dead:
					continue
				cover_s += 0.1
				var seen := _seen_by_target(u, brain) # the base rate: a bot in cover its (moving) target can see, any cover
				target_s += 0.1 if seen >= 0 else 0.0
				seen_s += 0.1 if seen == 1 else 0.0
				if b == null:
					continue
				var hit := _behind_gone(b, u, brain)
				near_s += 0.1 if hit >= 1 else 0.0
				strict_s += 0.1 if hit == 2 else 0.0
				near_target_s += 0.1 if hit >= 1 and seen >= 0 else 0.0
				near_seen_s += 0.1 if hit >= 1 and seen == 1 else 0.0
		await physics_frame
		frame += 1
		if frame % 60 == 0:
			rounds_sec.append(int((load("res://scripts/world/breakables.gd") as GDScript).get(&"rounds_in")))
	var recoveries := 0
	for u: BaseCharacter in characters():
		var brain := u.get_node_or_null("BotBrain") as BotBrain
		recoveries += brain.recoveries if brain else 0
	var states := "off"
	var broken := 0
	var by_stage := [0, 0, 0, 0, 0, 0, 0, 0] # the steps into each stage (S1..), a match
	for step: Array in breaks:
		by_stage[mini(int(step[2]), 7)] += 1
	var first_ruin := -1.0
	for t: float in gone_at.values():
		first_ruin = t if first_ruin < 0.0 else minf(first_ruin, t)
	if b:
		states = str(Array(b.call(&"states")))
		for s: int in b.call(&"states"):
			broken += int(s > 0)
	var peak := 0
	for i in range(1, rounds_sec.size()):
		peak = maxi(peak, int(rounds_sec[i]) - int(rounds_sec[i - 1]))
	print("ROUNDS seed=%d rounds_into_props=%d peak_a_second=%d mean_a_second=%.1f" % [rng_seed, int(rounds_sec[-1]) if not rounds_sec.is_empty() else 0, peak,
		(float(rounds_sec[-1]) / rounds_sec.size()) if not rounds_sec.is_empty() else 0.0])
	print("MATCH seed=%d on=%d power=%.2f seconds=%.0f over=%s winner=%s blue_tickets=%d red_tickets=%d flag_s_blue=%.0f flag_s_red=%.0f breaks=%d props_broken=%d first_break_s=%.0f recoveries=%d cover_s=%.1f behind_gone_strict_s=%.1f behind_gone_still_s=%.1f behind_gone_near_s=%.1f ruins=%d first_ruin_s=%.0f by_stage=%s cover_target_s=%.1f cover_seen_s=%.1f near_target_s=%.1f near_seen_s=%.1f stuck_max_s=%.1f stuck_over8=%d states=%s" % [
		rng_seed, on, power_scale, frame / 60.0, gm.is_game_over, "draw" if gm.is_draw else ("blue" if gm.winner_is_blue else "red"), gm.blue_tickets, gm.red_tickets,
		flag_s[0], flag_s[1], breaks.size(), broken, breaks[0][0] if not breaks.is_empty() else -1.0, recoveries, cover_s, strict_s, still_s, near_s,
		gone_at.size(), first_ruin, ",".join(by_stage.slice(1, 5).map(func(n: int) -> String: return str(n))), target_s, seen_s, near_target_s, near_seen_s, stuck_max_s, stuck_over8, states])
	check("the match ran", frame > 600, "%d frames" % frame)

func _watch_stuck(b: Node) -> void:
	for u: BaseCharacter in characters():
		var brain := u.get_node_or_null("BotBrain") as BotBrain
		if brain == null:
			continue
		var key := str(u.name)
		var moving := not u.health_component.is_dead and brain.current_state in [BotBrain.State.NAVIGATE, BotBrain.State.RETREAT_BANDAGE]
		var here := u.global_position
		if not moving or not stuck_anchor.has(key) or here.distance_to(stuck_anchor[key]) > 1.5:
			stuck_anchor[key] = here
			stuck_clock[key] = 0.0
			continue
		var before: float = stuck_clock[key]
		stuck_clock[key] = before + 0.1
		stuck_max_s = maxf(stuck_max_s, before + 0.1)
		if before < 8.0 and before + 0.1 >= 8.0:
			stuck_over8 += 1
			var near := "-"
			if b:
				for prop: RefCounted in b.get(&"props"):
					if float(b.call(&"distance_to", prop, here)) <= 3.0:
						near = "%s(state %d)" % [prop.get(&"name"), int(prop.get(&"state"))]
			print("STUCK seed=%d t=%.1f bot=%s at=(%.1f, %.1f, %.1f) state=%s near_prop=%s" % [seed_n, frame / 60.0, key, here.x, here.y, here.z,
				BotBrain.State.keys()[brain.current_state], near])

## -1: the bot has no live target. 1: the ray from its chest to the target's is clear of the world. 0: it is blocked.
## Reads only (no sim state changes), so a match gives the same MATCH line with and without it.
func _seen_by_target(u: BaseCharacter, brain: BotBrain) -> int:
	var target := brain.current_target
	if target == null or not is_instance_valid(target):
		return -1
	var query := PhysicsRayQueryParameters3D.create(u.global_position + Vector3(0.0, 0.9, 0.0), target.global_position + Vector3(0.0, 0.9, 0.0), 1)
	return int(u.get_world_3d().direct_space_state.intersect_ray(query).is_empty())

## 0: not near a gone prop. 1: within 2.5 m of one. 2: and the ray from the bot's chest to its target is clear of
## the world and runs through the place the prop stood (the bot trusts cover that is not there).
func _behind_gone(b: Node, u: BaseCharacter, brain: BotBrain) -> int:
	var best := 0
	for prop: RefCounted in b.get(&"props"):
		if not bool(b.call(&"is_ruin", int(prop.get(&"index")))):
			continue
		var body := prop.get(&"body") as Node3D
		var box := prop.get(&"box") as AABB
		if float(b.call(&"distance_to", prop, u.global_position)) > 2.5:
			continue
		best = maxi(best, 1)
		var target := brain.current_target
		if target == null or not is_instance_valid(target):
			continue
		var from := u.global_position + Vector3(0.0, 0.9, 0.0)
		var to := target.global_position + Vector3(0.0, 0.9, 0.0)
		var inv := body.global_transform.affine_inverse()
		if not box.intersects_segment(inv * from, inv * to):
			continue
		var query := PhysicsRayQueryParameters3D.create(from, to, 1)
		if u.get_world_3d().direct_space_state.intersect_ray(query).is_empty():
			var speed := Vector2(u.velocity.x, u.velocity.z).length()
			still_s += 0.1 if speed < 0.5 else 0.0
			print("BEHIND seed=%d t=%.1f bot=%s prop=%s gone_for=%.1f speed=%.1f cover_timer=%.2f" % [seed_n, frame / 60.0, u.name, prop.get(&"name"),
				frame / 60.0 - float(gone_at.get(int(prop.get(&"index")), 0.0)), speed, brain._cover_timer])
			return 2
	return best
