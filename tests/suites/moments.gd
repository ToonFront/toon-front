extends "res://tests/lib/test_case.gd"
# Lane moments, stage 1: the Big Moment frame (scripts/roles/kit/big_moment.gd, moment_banner.gd) and the three Qs
# that go through it (Boarding Party, Pepper Pot, Blazing Barrel; the design owner's picks p1 p2, r1 r2, x1 x2).
#   part=frame|reach|party|pepper|barrel|wire|glow|bots (default: all). Every check prints what it measured.
#   plant=at_once: MomentBot fires a full Q on the first foe (the rule before this lane); the bots part must FAIL.
# The frame is looked up by path, so the suite runs (and fails, case by case) on a tree without it.

const BM_PATH := "res://scripts/roles/kit/big_moment.gd"
const BANNER_PATH := "res://scripts/roles/kit/moment_banner.gd"
## The Cove's clear strip along the south lane (MapDef.test_spots; kits_abilities uses it too)
const STRIP := Vector3(-25.0, 0.05, -26.0)
const EAST := Vector3(1.0, 0.0, 0.0)
const PARK := Vector3(0.0, -200.0, 0.0)
const BOT_PATH := "res://scripts/roles/kit/moment_bot.gd"

var BM: GDScript = null
var p: Player = null
var foe: BaseCharacter = null
var foe2: BaseCharacter = null
var mate: BaseCharacter = null
var mate2: BaseCharacter = null
var mate3: BaseCharacter = null
var foe3: BaseCharacter = null
var MB: GDScript = null
var banner: Control = null
var standing: Dictionary = {}

func run() -> void:
	timeout_sec = 560.0
	BM = load(BM_PATH) as GDScript if ResourceLoader.exists(BM_PATH) else null
	var part: String = arg("part", "all")
	await boot(3)
	await freeze_ai()
	physics_frame.connect(step_bodies)
	p = player()
	var mine: Array = team_units(p.team).filter(func(u: Node) -> bool: return u != p)
	var theirs: Array = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)
	mate = mine[0]; mate2 = mine[1]; mate3 = mine[2]; foe = theirs[0]; foe2 = theirs[1]; foe3 = theirs[2]
	MB = load(BOT_PATH) as GDScript if ResourceLoader.exists(BOT_PATH) else null
	banner = get_first_node_in_group(&"moment_banner") as Control
	if BM == null or banner == null:
		for label: String in ["frame: the call names the Q for the own crew and for the other crew, each with its sound",
				"frame: covers() and live()", "party: the wind-up, the ring, the numbers", "pepper: the wind-up, 8 s, the flag",
				"barrel: the wind-up, the reach, the fire on a flag ring", "wire: a call rides EV_PLACE with a named kind",
				"glow: a mate's full Q shows on the crew row", "frame: a staggered unit's Q press does nothing",
				"reach: the banner within 30 m, a small line for an own call farther away, nothing for an enemy call farther away",
				"bots: a bot keeps its full Q until a trigger", "bots: a bot mate answers the human's Q within 2 s",
				"bots: no bot holds a full Q longer than 90 s of fighting"]:
			check(label, false, "no BigMoment (%s) or no MomentBanner in the HUD on this tree" % BM_PATH)
		return
	banner.set(&"player", p)
	if part in ["all", "frame"]:
		await frame()
	if part in ["all", "reach"]:
		await reach()
	if part in ["all", "bots"]:
		await bots()
	if part in ["all", "party"]:
		await party()
	if part in ["all", "pepper"]:
		await pepper()
	if part in ["all", "barrel"]:
		await barrel()
	if part in ["all", "wire"]:
		await wire()
	if part in ["all", "glow"]:
		await glow()

# ---- helpers (as kits_abilities) ------------------------------------------------------------------------------

func everyone() -> Array:
	return [p, mate, mate2, mate3, foe, foe2, foe3]

func fresh(unit: BaseCharacter, role: StringName) -> RoleState:
	var i := 0
	for u: BaseCharacter in everyone():
		i += 1
		place(u, PARK + Vector3(i * 30.0, 0.0, 0.0))
		u.set_physics_process(false)
		standing.erase(u)
		u.health_component.current_hp = u.health_component.max_hp
		u.burn_ticks_remaining = 0
		var s := Roles.state(u)
		if s:
			s.party_left = 0.0
			s.pepper_left = 0.0
			s.knock_left = 0.0
	for node in get_nodes_in_group(BM.GROUP) + get_nodes_in_group(PepperCloud.GROUP) + get_nodes_in_group(BlazingBarrel.GROUP):
		node.get_parent().remove_child(node)
		node.queue_free()
	var st := Roles.assign(unit, role)
	st.moment_charge = st.role.moment.charge
	await frames(2)
	return st

func stand(u: BaseCharacter, at: Vector3) -> void:
	at = ground(at)
	place(u, at, rad_to_deg(yaw_towards(at, at + EAST)))
	u.velocity = Vector3.ZERO
	u.set_physics_process(true)
	if not (u is Player):
		standing[u] = true

func ground(at: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 5.0, 0.0), at - Vector3(0.0, 20.0, 0.0), 1)
	var hit := root.get_world_3d().direct_space_state.intersect_ray(q)
	return (hit.position as Vector3) + Vector3(0.0, 0.05, 0.0) if not hit.is_empty() else at

func step_bodies() -> void:
	for k in standing.keys(): # untyped: a freed body in a typed var is an error
		if is_instance_valid(k) and not (k as BaseCharacter).health_component.is_dead:
			(k as BaseCharacter).step_movement(Vector3.ZERO, 1.0 / 60.0)

func records(id: StringName) -> Array:
	return get_nodes_in_group(BM.GROUP).filter(func(m: Node) -> bool: return m.get(&"id") == id and not m.is_queued_for_deletion())

func left(u: BaseCharacter) -> float:
	return Roles.state(u).party_left

## A flag nobody stands on, made neutral at 0, where a lone unit of `team` moves the bar; null: none
func free_flag(team: int) -> CapturePoint:
	for f: CapturePoint in flags():
		if f.blue_occupants.is_empty() and f.red_occupants.is_empty() and f.team_can_capture[CapturePoint.owner_for_team(team)]:
			return f
	return null

## Stands `u` in the flag's ring at `at` and makes it an occupant (the ring's Area3D sees a teleported body late or
## not at all while the brains are frozen; the capture rules under test read the occupants)
func occupy(f: CapturePoint, u: BaseCharacter, at: Vector3) -> void:
	stand(u, at)
	var side := f.occupants_of(CapturePoint.owner_for_team(u.team))
	if not side.has(u):
		side.append(u)

func leave(f: CapturePoint) -> void:
	f.blue_occupants.clear()
	f.red_occupants.clear()

func neutral(f: CapturePoint) -> void:
	f.set_process(true) # freeze_ai() stops the flags
	f.current_owner = CapturePoint.OwnerTeam.NEUTRAL
	f.capture_progress = 0.0

## How far the flag's bar moves in `seconds` (signed: + blue, - red)
func moved(f: CapturePoint, seconds: float = 0.5) -> float:
	var before := f.capture_progress
	await sim_seconds(seconds)
	return f.capture_progress - before

# ---- the frame ------------------------------------------------------------------------------------------------

func frame() -> void:
	var st := await fresh(p, &"boarder")
	stand(p, STRIP)
	await frames(4)
	var calls_before: int = banner.get(&"calls")
	var used := st.use_moment(RoleTools.eye(p), EAST)
	await frames(2)
	var last: Dictionary = banner.get(&"last")
	check("frame: the call names the Q for the own crew: BOARDING PARTY, the cue, the bright sound (a file)",
		used and int(banner.get(&"calls")) == calls_before + 1 and last.get("title") == "BOARDING PARTY" and last.get("sub") == BM.DEFS[&"boarding_party"].cue
		and str(last.get("sound")).ends_with("call_boarding_party_own.ogg") and ResourceLoader.exists(str(last.get("sound"))) and banner.visible,
		"used %s, calls %d -> %d, last %s" % [used, calls_before, banner.get(&"calls"), last])
	var rec: Array = records(&"boarding_party")
	var m: Node3D = rec[0] if rec.size() == 1 else null
	var here := p.global_position
	check("frame: covers() from the call, live() only after the wind-up (0.8 s), in the ring (15 m) and not out of it",
		m != null and BM.covers(self, &"boarding_party", here + EAST * 14.0) and not BM.covers(self, &"boarding_party", here + EAST * 16.0)
		and not BM.live(self, &"boarding_party", here) and BM.covers(self, &"boarding_party", here, p.team) and not BM.covers(self, &"boarding_party", here, foe.team)
		and not BM.covers(self, &"pepper_pot", here),
		"records %d, covers 14 m %s, 16 m %s, live at the call %s" % [rec.size(), BM.covers(self, &"boarding_party", here + EAST * 14.0), BM.covers(self, &"boarding_party", here + EAST * 16.0), BM.live(self, &"boarding_party", here)])
	await sim_seconds(1.0)
	var live_1s: bool = BM.live(self, &"boarding_party", here)
	await sim_seconds(8.0)
	check("frame: live() 1 s after the call; covers() false after the end (0.8 + 8 s); the banner is 2 s",
		live_1s and not BM.covers(self, &"boarding_party", here) and not banner.visible, "live at 1 s %s, covers at 9 s %s, banner visible %s" % [live_1s, BM.covers(self, &"boarding_party", here), banner.visible])
	# the other crew's call: a foe Cook throws a pot
	var fs := await fresh(foe, &"cook")
	stand(foe, STRIP)
	stand(p, STRIP + EAST * 8.0) # M-10: the viewer is within 30 m of the pot's landing
	await frames(4)
	used = fs.use_moment(RoleTools.eye(foe), EAST)
	await frames(2)
	last = banner.get(&"last")
	check("frame: the other crew's call: ENEMY PEPPER POT, the counter (Leave the cloud), the dark sound (a file)",
		used and last.get("title") == "ENEMY PEPPER POT" and last.get("sub") == "Leave the cloud" and str(last.get("sound")).ends_with("call_pepper_pot_foe.ogg")
		and ResourceLoader.exists(str(last.get("sound"))), "used %s, last %s" % [used, last])
	# the table every client reads (R-8) is the table the abilities use
	var d: Dictionary = BM.DEFS
	check("frame: DEFS holds the picks' numbers: party 15 m / 0.8 s / 8 s, pepper 5 m / 1.3 s / 8 s, barrel 2 m / 0.8 s; the four ids in the wire order",
		d[&"boarding_party"].radius == KitAbilities.PARTY_RADIUS and KitAbilities.PARTY_RADIUS == 15.0 and d[&"boarding_party"].windup == 0.8 and d[&"boarding_party"].seconds == KitAbilities.PARTY_SECONDS
		and d[&"pepper_pot"].radius == KitAbilities.PEPPER_RADIUS and d[&"pepper_pot"].seconds == KitAbilities.PEPPER_SECONDS and KitAbilities.PEPPER_SECONDS == 8.0
		and absf(float(d[&"pepper_pot"].windup) - (PepperCloud.FLIGHT + 0.8)) < 0.001 and d[&"blazing_barrel"].radius == KitAbilities.BARREL_REACH and KitAbilities.BARREL_REACH == 2.0
		and d[&"blazing_barrel"].windup == 0.8 and float(d[&"flare"].windup) == 1.0 and float(d[&"flare"].radius) == 6.0 and float(d[&"flare"].seconds) == 6.0 and BM.IDS == [&"boarding_party", &"flare", &"pepper_pot", &"blazing_barrel"],
		"flare (M-28, the Cutlass Run) %s/%s/%s, party %s/%s/%s, pepper %s/%s/%s, barrel %s/%s, ids %s" % [d[&"flare"].radius, d[&"flare"].windup, d[&"flare"].seconds, d[&"boarding_party"].radius, d[&"boarding_party"].windup, d[&"boarding_party"].seconds,
			d[&"pepper_pot"].radius, d[&"pepper_pot"].windup, d[&"pepper_pot"].seconds, d[&"blazing_barrel"].radius, d[&"blazing_barrel"].windup, BM.IDS])
	# M-13: the Blackout (id flare): its names, and its smoke disc answers covers() whichever team asks
	var spot := STRIP + EAST * 60.0
	var smoke: Node = BM.call(&"open", foe, &"flare", spot, float(d[&"flare"].radius), float(d[&"flare"].windup), float(d[&"flare"].seconds), true)
	var by_caller: bool = BM.covers(self, &"flare", spot + EAST * 5.0, foe.team)
	var by_any: bool = BM.covers(self, &"flare", spot + EAST * 5.0)
	var by_other: bool = BM.covers(self, &"flare", spot + EAST * 5.0, p.team)
	var outside: bool = BM.covers(self, &"flare", spot + EAST * 7.0, foe.team)
	# the foe's question goes through call(): the suite must parse on the base (foe_covers is new)
	var foe_asks: bool = BM.has_method(&"foe_covers") and bool(BM.call(&"foe_covers", self, &"flare", spot + EAST * 5.0, p.team))
	var own_asks: bool = BM.has_method(&"foe_covers") and bool(BM.call(&"foe_covers", self, &"flare", spot + EAST * 5.0, foe.team))
	var foe_out: bool = BM.has_method(&"foe_covers") and bool(BM.call(&"foe_covers", self, &"flare", spot + EAST * 7.0, p.team))
	# foe_live: not in the wind-up (the record is fresh), after it yes
	var live_early: bool = BM.has_method(&"foe_live") and bool(BM.call(&"foe_live", self, &"flare", spot + EAST * 5.0, p.team))
	if smoke:
		smoke.set(&"age", float(d[&"flare"].windup) + 0.1)
	var live_late: bool = BM.has_method(&"foe_live") and bool(BM.call(&"foe_live", self, &"flare", spot + EAST * 5.0, p.team))
	var live_own: bool = BM.has_method(&"foe_live") and bool(BM.call(&"foe_live", self, &"flare", spot + EAST * 5.0, foe.team))
	check("frame M-13: the flare is shown CUTLASS RUN with the counter \"Face him. Stay together.\" (M-28); its 6 m disc answers covers() for the calling team and any team, and foe_covers() for a FOE team asking (not for the caller's own team), not at 7 m; foe_live() only after the wind-up",
		d[&"flare"].name == "CUTLASS RUN" and d[&"flare"].counter == "Face him. Stay together." and smoke != null and by_caller and by_any and not by_other and not outside and foe_asks and not own_asks and not foe_out and not live_early and live_late and not live_own,
		"name '%s', counter '%s', record %s, covers at 5 m: caller's team %s, any %s, the other team %s; at 7 m %s; foe_covers at 5 m: foe asks %s, caller's team asks %s; at 7 m %s; foe_live in the wind-up %s, after it %s, the caller's team %s" % [d[&"flare"].name, d[&"flare"].counter, smoke != null, by_caller, by_any, by_other, outside, foe_asks, own_asks, foe_out, live_early, live_late, live_own])
	if smoke:
		smoke.free()
	# main's ruling A2: a staggered unit cannot fire a Q
	st = await fresh(p, &"boarder")
	stand(p, STRIP)
	await frames(4)
	if &"stagger_left" in st:
		st.set(&"stagger_left", 1.0)
	else:
		st.set_meta(&"stagger_left", 1.0)
	used = st.use_moment(RoleTools.eye(p), EAST)
	var kept := st.moment_ready()
	if &"stagger_left" in st:
		st.set(&"stagger_left", 0.0)
	else:
		st.remove_meta(&"stagger_left")
	var after := st.use_moment(RoleTools.eye(p), EAST)
	check("frame: a staggered unit's Q press does nothing and keeps the charge; the press after the stagger fires", not used and kept and after, "staggered press %s, charge kept %s, press after %s" % [used, kept, after])

# ---- Boarding Party (p1, p2, R5) ------------------------------------------------------------------------------

func party() -> void:
	var st := await fresh(p, &"boarder")
	stand(p, STRIP)
	stand(mate, STRIP + EAST * 5.0)
	stand(mate2, STRIP + EAST * 12.0)
	stand(mate3, STRIP + EAST * 19.0)
	await frames(4)
	var base_rate := Roles.capture_scale([mate])
	st.use_moment(RoleTools.eye(p), EAST)
	await sim_seconds(0.6)
	var early := [left(p), left(mate), mate.kit_move_scale]
	await sim_seconds(0.4)
	var hp0 := mate.health_component.current_hp
	mate.health_component.take_damage(20.0, false, foe)
	var lost := hp0 - mate.health_component.current_hp
	hp0 = mate3.health_component.current_hp
	mate3.health_component.take_damage(20.0, false, foe)
	var lost_out := hp0 - mate3.health_component.current_hp
	var rate := Roles.capture_scale([mate])
	check("party: the wind-up: nothing 0.6 s after the call, the party 1.0 s after it", early[0] == 0.0 and early[1] == 0.0 and early[2] == 1.0 and left(p) > 0.0 and left(mate) > 0.0,
		"at 0.6 s left %.2f/%.2f move %.2f; at 1.0 s left %.2f/%.2f" % [early[0], early[1], early[2], left(p), left(mate)])
	check("party p1: the mates within 15 m at the call (5 m, 12 m) are in, the one at 19 m is not", left(mate) > 0.0 and left(mate2) > 0.0 and left(mate3) == 0.0,
		"left 5 m %.2f, 12 m %.2f, 19 m %.2f" % [left(mate), left(mate2), left(mate3)])
	check("party p2 + R5: a member captures 1.5x, moves 1.25x and takes 30 % less damage (20 -> 14); a mate outside takes 20",
		absf(rate / base_rate - 1.5) < 0.001 and absf(mate.kit_move_scale - 1.25) < 0.001 and absf(lost - 14.0) < 0.01 and absf(lost_out - 20.0) < 0.01,
		"capture x%.2f, move x%.2f, damage %.1f, outside %.1f" % [rate / base_rate, mate.kit_move_scale, lost, lost_out])
	# a member is not slowed by a pepper cloud; a foe's pepper still slows a mate who is not in the party
	Roles.state(mate).pepper_left = 0.5
	Roles.state(mate3).pepper_left = 0.5
	await frames(2)
	check("party R5: a pepper cloud does not slow a member (move 1.25), it slows the mate outside (0.75)", absf(mate.kit_move_scale - 1.25) < 0.001 and absf(mate3.kit_move_scale - 0.75) < 0.001,
		"member x%.2f, outside x%.2f" % [mate.kit_move_scale, mate3.kit_move_scale])
	# p1: nobody joins later; a member who leaves the ring is out, and in again when back
	stand(mate3, STRIP + EAST * 3.0)
	stand(mate2, STRIP + EAST * 30.0)
	await sim_seconds(0.5)
	var joined := left(mate3)
	var gone := left(mate2)
	stand(mate2, STRIP + EAST * 10.0)
	await sim_seconds(0.3)
	check("party p1: a mate who walks in after the call does not join; a member out of the ring is out, back in the ring is in",
		joined == 0.0 and gone == 0.0 and left(mate2) > 0.0, "late mate %.2f, member at 30 m %.2f, back at 10 m %.2f" % [joined, gone, left(mate2)])
	# the ring follows the Boarder
	stand(p, STRIP + EAST * 8.0)
	await frames(3)
	var rec: Array = records(&"boarding_party")
	check("party: the ring follows the Boarder", rec.size() == 1 and (rec[0] as Node3D).global_position.distance_to(p.global_position) < 0.5,
		"records %d, ring to Boarder %.2f m" % [rec.size(), (rec[0] as Node3D).global_position.distance_to(p.global_position) if rec.size() > 0 else -1.0])
	await sim_seconds(7.6)
	check("party: over 8 s after the wind-up (capture x1, move x1)", left(p) == 0.0 and left(mate) == 0.0 and p.kit_move_scale == 1.0 and absf(Roles.capture_scale([mate]) - base_rate) < 0.001,
		"left %.2f/%.2f, move %.2f" % [left(p), left(mate), p.kit_move_scale])

# ---- Pepper Pot (r1, r2) --------------------------------------------------------------------------------------

func pepper() -> void:
	var st := await fresh(p, &"cook")
	stand(p, STRIP)
	stand(foe, STRIP + EAST * 19.0)
	stand(foe2, STRIP + EAST * 30.0)
	await frames(4)
	st.use_moment(RoleTools.eye(p), (foe.global_position + Vector3(0.0, 1.0, 0.0) - RoleTools.eye(p)).normalized())
	await frames(2)
	var clouds := get_nodes_in_group(PepperCloud.GROUP)
	var cloud: PepperCloud = clouds[0] if clouds.size() == 1 else null
	var throw_m: float = Vector2(cloud.land.x - p.global_position.x, cloud.land.z - p.global_position.z).length() if cloud else -1.0
	await sim_seconds(1.0)
	var early := Roles.state(foe).pepper_left
	await sim_seconds(0.5)
	var out := Roles.state(foe2).pepper_left
	check("pepper r2: thrown up to 20 m (here 19 m to the foe); the cloud comes 0.8 s after the pot lands (not at 1.0 s, there at 1.5 s)",
		cloud != null and throw_m > 17.5 and throw_m <= 20.5 and early == 0.0 and Roles.state(foe).pepper_left > 0.0 and out == 0.0 and KitAbilities.PEPPER_RANGE == 20.0,
		"clouds %d, throw %.1f m, foe at 1.0 s %.2f, at 1.5 s %.2f, a foe 11 m off %.2f" % [clouds.size(), throw_m, early, Roles.state(foe).pepper_left, out])
	await sim_seconds(7.5)
	var at_9 := Roles.state(foe).pepper_left
	await sim_seconds(0.8)
	check("pepper r1: the cloud is 8 s (on at 9.0 s after the throw, gone at 9.8 s)", at_9 > 0.0 and Roles.state(foe).pepper_left == 0.0 and get_nodes_in_group(PepperCloud.GROUP).is_empty(),
		"foe at 9.0 s %.2f, at 9.8 s %.2f, clouds %d" % [at_9, Roles.state(foe).pepper_left, get_nodes_in_group(PepperCloud.GROUP).size()])
	# the flag: a foe inside the cloud does not count on it
	st = await fresh(p, &"cook")
	var f := free_flag(foe.team)
	if f == null:
		check("pepper r1: a foe inside the cloud cannot capture", false, "no free flag on this map")
		return
	var c := f.global_position
	neutral(f)
	occupy(f, foe, c + EAST * 1.0)
	await sim_seconds(0.3)
	var alone := await moved(f)
	PepperCloud.throw(p, ground(c)) # as BigMoment.fire does, on the flag (the throw's aim is the case above)
	BM.start(p, &"pepper_pot", ground(c))
	await sim_seconds(1.6)
	clouds = get_nodes_in_group(PepperCloud.GROUP)
	var in_cloud := await moved(f)
	check("pepper r1: a foe alone on a flag moves its bar; inside the cloud he does not (he cannot capture)", absf(alone) > 2.0 and in_cloud == 0.0 and clouds.size() == 1,
		"bar in 0.5 s: alone %.2f, in the cloud %.2f; cloud %.1f m from the flag" % [alone, in_cloud, (clouds[0] as Node3D).global_position.distance_to(c) if clouds.size() > 0 else -1.0])
	# r2: the cloud on a flag the other team holds breaks the hold: the Cook's mate in the ring turns it through the defender
	f.current_owner = CapturePoint.owner_for_team(foe.team)
	f.capture_progress = -100.0 if foe.team == BaseCharacter.Team.RED else 100.0
	occupy(f, mate, c - EAST * 6.5) # in the flag ring (7.5 m), outside the cloud (5 m)
	await sim_seconds(0.3)
	var held := f.capture_progress
	var turn := await moved(f, 1.0)
	var toward := turn if p.team == BaseCharacter.Team.BLUE else -turn
	check("pepper r2: on a flag the other team holds, the defender in the cloud does not contest: the Cook's mate moves the bar through him (the hold breaks)",
		toward > 5.0 and not f.is_contested, "bar %.1f -> %.1f in 1 s (toward the Cook's team %.1f), contested %s, owner %d" % [held, f.capture_progress, toward, f.is_contested, f.current_owner])
	await sim_seconds(7.0) # the cloud is gone: the defender counts again
	var after := await moved(f)
	check("pepper: when the cloud is gone the defender contests again (the bar stops)", after == 0.0 and f.is_contested, "bar in 0.5 s %.2f, contested %s" % [after, f.is_contested])
	leave(f)

# ---- Blazing Barrel (x1, x2) ----------------------------------------------------------------------------------

func barrel() -> void:
	var st := await fresh(p, &"sapper")
	stand(p, STRIP)
	stand(foe, STRIP + EAST * 8.0 + Vector3(0.0, 0.0, 1.8))
	stand(foe2, STRIP + EAST * 12.0 - Vector3(0.0, 0.0, 2.6))
	await frames(4)
	st.use_moment(RoleTools.eye(p), EAST)
	await sim_seconds(0.6)
	var early := get_nodes_in_group(BlazingBarrel.GROUP).size()
	var rec: Array = records(&"blazing_barrel")
	await sim_seconds(0.4)
	var barrels := get_nodes_in_group(BlazingBarrel.GROUP)
	var b: BlazingBarrel = barrels[0] if barrels.size() == 1 else null
	check("barrel: the call first (a record, no barrel 0.6 s after it), the barrel rolls 0.8 s after the call, along the crosshair",
		early == 0 and rec.size() == 1 and b != null and b.dir.dot(EAST) > 0.99 and b.rolled < 3.0, "barrels at 0.6 s %d, records %d, at 1.0 s %d, rolled %.1f m" % [early, rec.size(), barrels.size(), b.rolled if b else -1.0])
	await sim_seconds(1.6)
	check("barrel x1: the reach is 2 m: a foe 1.8 m beside its path burns, one 2.6 m beside it does not", foe.burn_ticks_remaining > 0 and foe2.burn_ticks_remaining == 0 and KitAbilities.BARREL_REACH == 2.0,
		"burn ticks 1.8 m %d, 2.6 m %d" % [foe.burn_ticks_remaining, foe2.burn_ticks_remaining])
	# x2: the fire on a flag ring
	st = await fresh(p, &"sapper")
	var f := free_flag(foe.team)
	if f == null:
		check("barrel x2: 6 s of fire on the flag ring", false, "no free flag on this map")
		return
	var c := f.global_position
	neutral(f)
	occupy(f, foe, c - EAST * 3.0)
	stand(p, c + EAST * 12.0)
	await sim_seconds(0.3)
	var alone := await moved(f)
	# a barrel that rolls into the ring from just outside it (as BigMoment._begin rolls it); the first clear way in
	for way: Vector3 in [EAST, -EAST, Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, -1.0)]:
		(BlazingBarrel as GDScript).call(&"roll", p, -way, ground(c + way * 8.5)) # by call: the base's roll() takes two arguments, and the suite must parse there
		await sim_seconds(0.4)
		if BM.ring_burns(self, c, foe.team):
			break
	var burns: bool = BM.ring_burns(self, c, foe.team)
	var own_free: bool = not BM.ring_burns(self, c, p.team)
	var burning := await moved(f)
	var fires := get_nodes_in_group(BM.GROUP).filter(func(m: Node) -> bool: return m.get(&"quiet") == true)
	check("barrel x2: the barrel lights the flag ring it rolls into: the other team's bar stops (the Sapper's own team may capture)",
		absf(alone) > 2.0 and burns and own_free and burning == 0.0 and fires.size() == 1 and BM.covers(self, &"blazing_barrel", c + EAST * 7.0),
		"bar in 0.5 s: before %.2f, in the fire %.2f; burns for the foe %s, not for the own team %s, fire records %d" % [alone, burning, burns, own_free, fires.size()])
	var calls: int = banner.get(&"calls")
	await sim_seconds(5.8) # 6.3 to 6.7 s after the fire began
	var after := await moved(f)
	check("barrel x2: the ring burns 6 s, then the bar moves again; the fire makes no second call", absf(after) > 2.0 and not BM.ring_burns(self, c, foe.team) and int(banner.get(&"calls")) == calls,
		"bar in 0.5 s after the fire %.2f, burns %s, calls %d -> %d" % [after, BM.ring_burns(self, c, foe.team), calls, banner.get(&"calls")])

# ---- the wire (R-8) -------------------------------------------------------------------------------------------

func wire() -> void:
	var st := await fresh(p, &"cook")
	stand(p, STRIP)
	await frames(4)
	var kinds: Dictionary = (RoleNet as GDScript).get_script_constant_map()
	var base: int = kinds.get("KIND_MOMENT", -1)
	RoleNet.server_events([p], 100, 6) # what was placed before: sent
	st.use_moment(RoleTools.eye(p), EAST)
	await frames(1)
	var events := RoleNet.server_events([p], 101, 6).map(func(pair: Array) -> Dictionary: return pair[1])
	var calls := events.filter(func(e: Dictionary) -> bool: return int(e.type) == RoleNet.EV_PLACE and int(e.kind) >= base)
	var again := RoleNet.server_events([p], 102, 6).filter(func(pair: Array) -> bool: return int(pair[1].type) == RoleNet.EV_PLACE)
	var e: Dictionary = calls[0] if calls.size() == 1 else {}
	var want_kind: int = base + (BM.IDS as Array).find(&"pepper_pot")
	check("wire: a call is ONE EV_PLACE event with kind KIND_MOMENT + the Q's index (kinds 6-9), the user and the place; no numbers in the yaw; sent once",
		base == 6 and not e.is_empty() and int(e.kind) == want_kind and int(e.unit) == 0 and float(e.yaw) == 0.0 and again.is_empty() and base + (BM.IDS as Array).size() - 1 == 9,
		"KIND_MOMENT %d, call events %d, event %s, sent again %d" % [base, calls.size(), e, again.size()])
	if e.is_empty():
		return
	# through the bytes, then on a client: the record with DEFS' numbers, the banner, and no effect of its own
	var buf := StreamPeerBuffer.new()
	RoleNet.put_event(buf, e)
	buf.seek(0)
	var got := {"type": RoleNet.EV_PLACE}
	RoleNet.get_event(buf, got)
	st = await fresh(p, &"boarder")
	stand(p, STRIP)
	stand(mate, STRIP + EAST * 3.0)
	await frames(4)
	var calls_before: int = banner.get(&"calls")
	got["id"] = 900001
	got["kind"] = base + (BM.IDS as Array).find(&"boarding_party")
	got["pos"] = p.global_position
	RoleNet.on_event({0: p}, got)
	RoleNet.on_event({0: p}, got) # the reliable event rides several snapshots: applied once
	await sim_seconds(1.2)
	var rec: Array = records(&"boarding_party")
	var m: Node = rec[0] if rec.size() == 1 else null
	check("wire: a client builds the record from the kind alone with DEFS' numbers (15 m, 0.8 s, 8 s), shows the banner once and runs no effect of its own",
		int(got.kind) == base and m != null and m.get(&"radius") == 15.0 and m.get(&"windup") == 0.8 and m.get(&"seconds") == 8.0 and m.get(&"shown_only") == true
		and int(banner.get(&"calls")) == calls_before + 1 and left(p) == 0.0 and left(mate) == 0.0 and BM.live(self, &"boarding_party", p.global_position),
		"records %d, radius %s, windup %s, seconds %s, calls %d -> %d, party_left %.2f" % [rec.size(), m.get(&"radius") if m else "-", m.get(&"windup") if m else "-", m.get(&"seconds") if m else "-",
			calls_before, banner.get(&"calls"), left(p)])

# ---- M-10: banners are rare, sounds are not -------------------------------------------------------------------

## One call of `role`'s Q by `caller` at STRIP with the viewer `metres` east of the Q's place: the banner's `last`
func call_at(caller: BaseCharacter, role: StringName, metres: float) -> Dictionary:
	var st := await fresh(caller, role)
	stand(caller, STRIP)
	stand(p, STRIP + EAST * metres)
	await frames(4)
	banner.set(&"left", 0.0)
	banner.set(&"note_left", 0.0)
	banner.visible = false
	if banner.get(&"note") is Label: # the timers hide both in the game; a case starts from a clean banner
		(banner.get(&"note") as Label).visible = false
		(banner.get(&"title") as Label).visible = false
	var calls_before: int = banner.get(&"calls")
	var used := st.use_moment(RoleTools.eye(caller), Vector3(0.0, 0.0, 1.0)) # a barrel rolls north, not at the viewer
	await frames(2)
	var out: Dictionary = (banner.get(&"last") as Dictionary).duplicate()
	var note := banner.get(&"note") as Label
	var title := banner.get(&"title") as Label
	out["used"] = used
	out["heard"] = int(banner.get(&"calls")) - calls_before
	out["banner_on"] = banner.visible and title != null and title.visible
	out["note_on"] = banner.visible and note != null and note.visible
	out["at_q"] = out.get("sound_at") is Vector3 and (out.sound_at as Vector3).distance_to(caller.global_position) < 2.5
	out["note_rect"] = note.get_global_rect() if note else Rect2()
	return out

func reach() -> void:
	var near_m: float = float((banner.get_script() as GDScript).get_script_constant_map().get("NEAR_M", -1.0))
	var rows := []
	var ok := near_m == 30.0
	# [caller, role, metres, want show, want title, want sound suffix]
	for row: Array in [[mate, &"boarder", 25.0, &"banner", "BOARDING PARTY", "own"], [mate, &"boarder", 35.0, &"note", "", "own"],
			[foe, &"sapper", 25.0, &"banner", "ENEMY BLAZING BARREL", "foe"], [foe, &"sapper", 35.0, &"none", "", "foe"]]:
		var got := await call_at(row[0], row[1], row[2])
		var good: bool = got.used and got.heard == 1 and got.get("show") == row[3] and got.get("title") == row[4] and got.at_q \
			and str(got.get("sound")).ends_with("_%s.ogg" % row[5]) and got.banner_on == (row[3] == &"banner") and got.note_on == (row[3] == &"note")
		ok = ok and good
		rows.append("%s %s at %.0f m: show %s, title '%s', note '%s', heard %d, sound from the Q's place %s (%s)" % ["own" if row[0] == mate else "enemy", row[1], row[2],
			got.get("show"), got.get("title"), got.get("note"), got.heard, got.at_q, "ok" if good else "WRONG"])
	check("reach: the banner within 30 m, a small line for an own call farther away, nothing for an enemy call farther away; the sound always, from the Q's place",
		ok, "NEAR_M %.0f; %s" % [near_m, "; ".join(rows)])
	# the small line: who and which Q, under the crew row, 2 s
	var far := await call_at(mate, &"boarder", 35.0)
	var top := main_node.get_node_or_null("HUD/TopBanner") as Control
	var r: Rect2 = far.note_rect
	var under: bool = top != null and r.position.y >= top.get_global_rect().end.y and r.end.y <= root.get_visible_rect().size.y * 0.2
	var mini := main_node.find_child("Minimap", true, false) as Control
	var clear: bool = mini != null and not r.intersects(mini.get_global_rect())
	await sim_seconds(1.5)
	var on_15: bool = (banner.get(&"note") as Label).visible if banner.get(&"note") else false
	await sim_seconds(0.7)
	var on_22: bool = (banner.get(&"note") as Label).visible if banner.get(&"note") else true
	check("reach: the small line names who and which Q (\"<name>: BOARDING PARTY\"), stands under the crew row above the banner's place and clear of the minimap, and is gone after 2 s",
		far.get("note") == "%s: BOARDING PARTY" % mate.character_name and mate.character_name != "" and under and clear and on_15 and not on_22 and not banner.visible,
		"note '%s', rect %s, top banner ends %.0f, on at 1.5 s %s, at 2.2 s %s" % [far.get("note"), r, top.get_global_rect().end.y if top else -1.0, on_15, on_22])

# ---- bots keep a Q for the right time (BRIEF item 4) ------------------------------------------------------------

## A bot with a full Q of `role`, standing at `at`, thinking only about its Q (tool and gadget cool down)
func bot_with(unit: BaseCharacter, role: StringName, at: Vector3, state: int, target: BaseCharacter = null, flag: CapturePoint = null) -> RoleState:
	var st := Roles.assign(unit, role)
	st.moment_charge = st.role.moment.charge
	st.tool_cooldown = 99.0
	st.gadget_cooldown = 99.0
	st.kit_think = 0.0
	stand(unit, at)
	var brain := brain_of(unit)
	brain.current_state = state
	brain.current_target = target
	brain.target_flag = flag
	(MB.get(&"held") as Dictionary).erase(st)
	return st

## Lets the bot think (RoleBot.tick each physics frame) for `seconds`: the seconds until its Q fired, -1.0: kept
func think(unit: BaseCharacter, st: RoleState, seconds: float) -> float:
	var t := 0.0
	while t < seconds:
		RoleBot.tick(brain_of(unit), 1.0 / 60.0)
		if not st.moment_ready():
			return t
		await frames(1)
		t += 1.0 / 60.0
	return -1.0

func reasons() -> Dictionary:
	return (MB.get(&"fired") as Dictionary).duplicate()

func bots() -> void:
	if MB == null:
		for label: String in ["bots: a bot keeps its full Q until a trigger", "bots: a bot mate answers the human's Q within 2 s", "bots: no bot holds a full Q longer than 90 s of fighting"]:
			check(label, false, "no MomentBot (%s) on this tree" % BOT_PATH)
		return
	var S := BotBrain.State
	MB.set(&"plant", StringName(str(arg("plant", ""))))
	# no trigger: one foe in a fight, no flag, no call
	await fresh(mate, &"cook")
	var st := bot_with(mate, &"cook", STRIP, S.COMBAT, foe)
	stand(foe, STRIP + EAST * 10.0)
	await frames(4)
	var kept := await think(mate, st, 10.0)
	check("bots: one foe in a fight, no flag turning, no call: the bot keeps its full Q through 10 s of thinking (plant=at_once: it fires at once)",
		kept < 0.0, "plant '%s': %s" % [MB.get(&"plant"), "kept" if kept < 0.0 else "fired after %.2f s" % kept])
	MB.set(&"plant", &"")
	# crowd: three foes within 15 m
	var before := reasons()
	await fresh(mate, &"cook")
	st = bot_with(mate, &"cook", STRIP, S.COMBAT, foe)
	stand(foe, STRIP + EAST * 10.0)
	stand(foe2, STRIP + EAST * 11.0 + Vector3(0.0, 0.0, 2.0))
	stand(foe3, STRIP + EAST * 12.0 + Vector3(0.0, 0.0, -2.0))
	await frames(4)
	var crowd := await think(mate, st, 3.0)
	var by_crowd: int = int(reasons().get(&"crowd", 0)) - int(before.get(&"crowd", 0))
	check("bots: three foes within 15 m: the Q fires within 0.5 s (reason: crowd)", crowd >= 0.0 and crowd <= 0.5 and by_crowd == 1, "fired after %.2f s, crowd count +%d" % [crowd, by_crowd])
	# flag: the flag it stands at is contested (no foe in sight: the Boarder's party wants a mate in the ring)
	var f := free_flag(mate.team)
	before = reasons()
	await fresh(mate, &"boarder")
	st = bot_with(mate, &"boarder", STRIP, S.HOLD_ZONE, null, f)
	stand(mate2, STRIP + EAST * 6.0)
	await frames(4)
	var calm := await think(mate, st, 3.0)
	f.is_contested = true
	var flag_t := await think(mate, st, 3.0)
	f.is_contested = false
	var by_flag: int = int(reasons().get(&"flag", 0)) - int(before.get(&"flag", 0))
	check("bots: on a quiet flag the Q is kept (3 s); the flag turns contested: it fires within 0.5 s (reason: flag)",
		f != null and calm < 0.0 and flag_t >= 0.0 and flag_t <= 0.5 and by_flag == 1, "quiet flag %s, contested: fired after %.2f s, flag count +%d" % ["kept" if calm < 0.0 else "fired", flag_t, by_flag])
	# the answer to the HUMAN's Q: a bot Cook 10 m from the player with a foe to land on answers within 2 s; one whose
	# Q does not fit (a Sapper with no foe in sight and no flag) and one 25 m away keep theirs
	before = reasons()
	var ps := await fresh(p, &"boarder")
	stand(p, STRIP)
	st = bot_with(mate, &"cook", STRIP + EAST * 10.0, S.NAVIGATE, foe)
	var st_far := bot_with(mate2, &"cook", STRIP + Vector3(0.0, 0.0, 25.0), S.NAVIGATE, foe2) # with a foe of its own 8 m off
	var st_unfit := bot_with(mate3, &"sapper", STRIP + Vector3(0.0, 0.0, 10.0), S.NAVIGATE)
	stand(foe, STRIP + EAST * 18.0)
	stand(foe2, STRIP + Vector3(0.0, 0.0, 33.0))
	await frames(4)
	var quiet := await think(mate, st, 3.0)
	var called := ps.use_moment(RoleTools.eye(p), EAST)
	var answer := -1.0
	var far_fired := false
	var unfit_fired := false
	var t := 0.0
	while t < 3.0:
		for pair: Array in [[mate, st], [mate2, st_far], [mate3, st_unfit]]:
			if (pair[1] as RoleState).moment_ready():
				RoleBot.tick(brain_of(pair[0]), 1.0 / 60.0)
		if answer < 0.0 and not st.moment_ready():
			answer = t
		far_fired = far_fired or not st_far.moment_ready()
		unfit_fired = unfit_fired or not st_unfit.moment_ready()
		await frames(1)
		t += 1.0 / 60.0
	var by_answer: int = int(reasons().get(&"answer", 0)) - int(before.get(&"answer", 0))
	check("bots: the human calls a Q: a bot mate within 20 m whose Q fits answers within 2 s (reason: answer); it kept the Q before the call; a mate 25 m away and one whose Q does not fit keep theirs",
		called and quiet < 0.0 and answer >= 0.0 and answer <= 2.0 and by_answer == 1 and not far_fired and not unfit_fired,
		"before the call %s; answered after %.2f s, answer count +%d; the mate at 25 m fired %s; the Sapper with no foe fired %s" % ["kept" if quiet < 0.0 else "fired", answer, by_answer, far_fired, unfit_fired])
	# held: 90 s of fighting with a full Q, then the next fight takes it (the hold clock counts think steps of COMBAT only)
	before = reasons()
	await fresh(mate, &"boarder")
	st = bot_with(mate, &"boarder", STRIP, S.NAVIGATE, foe)
	stand(foe, STRIP + EAST * 10.0)
	await frames(4)
	var brain := brain_of(mate)
	var idle_fired := false
	for i in 400: # 100 s of thinking outside a fight: the clock stands
		idle_fired = idle_fired or MB.aim(brain, st, RoleBot.THINK_SECONDS) != null
	brain.current_state = S.COMBAT
	var held_at := -1.0
	for i in 400:
		if MB.aim(brain, st, RoleBot.THINK_SECONDS) != null:
			held_at = (i + 1) * RoleBot.THINK_SECONDS
			break
	var by_held: int = int(reasons().get(&"held", 0)) - int(before.get(&"held", 0))
	var hold: float = float(MB.get_script_constant_map().get(&"HOLD_SECONDS", 0.0))
	check("bots: no bot holds a full Q longer than 90 s of fighting: a Boarder alone with one foe fires at HOLD_SECONDS of COMBAT (reason: held; the constant is at most 90), not sooner, and 100 s outside a fight do not count",
		not idle_fired and hold > 0.0 and hold <= 90.0 and held_at >= hold and held_at <= hold + 0.5 and by_held == 1, "fired outside a fight %s; HOLD_SECONDS %.0f; fired after %.2f s of fighting, held count +%d" % [idle_fired, hold, held_at, by_held])
	for u: BaseCharacter in [mate, mate2, mate3]:
		brain_of(u).current_target = null
		brain_of(u).target_flag = null

# ---- the ready glow on the crew row (M-2) and the Q cell's one pulse and sound -----------------------------------

func glow() -> void:
	var st := await fresh(p, &"boarder")
	stand(p, STRIP)
	var heads := main_node.get_node_or_null("HUD/TopBanner/RosterHeads") as Control
	var layer := main_node.get_node_or_null("RoleLayer")
	if heads == null or layer == null:
		check("glow: a mate's full Q shows on the crew row", false, "no HUD/TopBanner/RosterHeads or no RoleLayer")
		return
	for u: BaseCharacter in characters():
		var s := Roles.state(u)
		if s:
			s.moment_charge = 0.0
	await sim_seconds(0.5)
	var none: Array = (heads.get(&"slots") as Array).filter(func(s: Dictionary) -> bool: return str(s.get("ready", "")) != "")
	var sounds_before: int = banner.get(&"ready_sounds")
	var ms := Roles.assign(mate, &"cook")
	ms.moment_charge = ms.role.moment.charge
	var fs := Roles.assign(foe, &"sapper")
	fs.moment_charge = fs.role.moment.charge
	st.moment_charge = st.role.moment.charge
	await sim_seconds(0.5)
	var lit: Array = (heads.get(&"slots") as Array).filter(func(s: Dictionary) -> bool: return str(s.get("ready", "")) != "")
	var tags := lit.map(func(s: Dictionary) -> String: return str(s.ready))
	tags.sort()
	check("glow: the own side's heads with a full Q carry the gold rim and the Q's icon text (the Boarder BP, the Cook PEP); an enemy with a full Q shows nothing",
		none.is_empty() and lit.size() == 2 and tags == ["BP", "PEP"] and lit.all(func(s: Dictionary) -> bool: return int(s.team) == p.team), "lit before %d, lit now %d, tags %s, teams %s (own %d)" % [none.size(), lit.size(), tags, lit.map(func(s: Dictionary) -> int: return int(s.team)), p.team])
	check("glow: the own Q cell sounds once when it fills (and pulses once: moment_ring_left)", int(banner.get(&"ready_sounds")) == sounds_before + 1 and float(layer.get(&"moment_ring_left")) > 0.0 and ResourceLoader.exists(str(banner.READY_SOUND)),
		"ready sounds %d -> %d, ring left %.2f" % [sounds_before, banner.get(&"ready_sounds"), float(layer.get(&"moment_ring_left"))])
	await sim_seconds(1.0)
	check("glow: no second sound while the Q stays full", int(banner.get(&"ready_sounds")) == sounds_before + 1, "ready sounds %d" % int(banner.get(&"ready_sounds")))
	# the tag stands under its head and inside the top banner
	var top := main_node.get_node_or_null("HUD/TopBanner") as Control
	var worst := 0.0
	for pair: Array in heads.call(&"head_rects"):
		if str((pair[0] as Dictionary).get("ready", "")) != "":
			var r: Rect2 = heads.get_global_transform() * banner.get_script().tag_rect((pair[1] as Rect2).get_center(), (pair[1] as Rect2).size.x * 0.5)
			worst = maxf(worst, r.end.y - top.get_global_rect().end.y)
	check("glow: the tag stays inside the top banner", worst <= 0.0, "the lowest tag ends %.1f px past the banner's lower edge" % worst)
	mate.health_component.take_damage(1000.0, false, foe)
	await sim_seconds(0.5)
	lit = (heads.get(&"slots") as Array).filter(func(s: Dictionary) -> bool: return str(s.get("ready", "")) != "")
	check("glow: a fallen mate's head does not glow", lit.size() == 1, "lit %d" % lit.size())
