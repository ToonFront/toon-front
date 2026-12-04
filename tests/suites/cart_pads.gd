extends "res://tests/suites/cart.gd"
# Every pad leaves a walker a way round the parked cart (feature intfix4, 2026-11-24). quick_modes' koth stuck samples
# came from camp pads by cover: on the Arena the pads stand 0.41 m from the sack piles (camps swapped, (+-17, 11)) and
# about 1 m from the anchor piles (camps as the data has them, (+-17, 17)). The navmesh knows nothing of a parked cart,
# and CartBot's skirt walks a walker round a box SKIRT_SIDE (1.9 m) off the cart's axis, corner to corner. Cover inside
# that box leaves a slot the walker presses into and corners it cannot reach (tests/suites/cart_cover.gd): no change of
# the skirt's corner order got round cover that near (PROGRESS.md, session 5), so the pads must not stand there.
# Here: every map (MapRegistry.all_ids; a Quick map in king of the hill), both camp layouts (swapped as quick_modes
# swaps them), every pad CartDepot picks at boot (the two camp pads and every flag pad). Each pad must give:
# 1. every static collider either touches the parked body (a gap under TOUCH_M: no slot a walker gets into) or stays
#    ROOM_M or more off it. ROOM_M = the skirt box past the body (SKIRT_SIDE - BODY_RADIUS = 1.22 m) + a walker's
#    radius (0.4 m) + a margin (0.2 m) = 1.82 m. Measured with level rays out of the body's axis at three heights; the
#    ground (a hit facing up) is no cover.
# 2. a way round: at one end of the cart at least, both skirt corners on the navmesh (within SKIRT_OFF_MESH) and a
#    walker's capsule sweeps from one to the other touching nothing of the map.
# The rules above refuse most listed pads, so CartDepot searches wider; three checks keep the wider search honest:
# 3. a camp pad stands within REACH_M (20 m, cart.gd's bound) of its own camp;
# 4. the two teams' carts can stand at the same time on any blue pad and any red pad (two pads at one flag, the two
#    camp pads): their bodies stay ROOM_M or more apart, as from any other cover (c2063f3 put the Arena's two camp
#    pads at (+-1, -17), bodies overlapping; 4b9340c put Fog Harbour's two pads at each side flag 0.7 m apart);
# 5. a camp pad's body stays out of every capture ring (each flag, each hill spot, CapturePoint.CAPTURE_RADIUS): a cart
#    parked on an objective is cover on it (4b9340c put the Arena's camp pads at (+-5, -5), in the hill's first ring);
# 6. every side flag (SIDE_X_M or more off the middle line) keeps a pad for each team within FLAG_REACH_M (16 m, the cart
#    suite's bound for a cart back at a held flag): 06dc452 kept Fog Harbour's two pads at one flag apart by dropping
#    blue's pad at charlie and red's at alpha (a team holding that flag got its cart back at the camp).

const TOUCH_M := 0.1
const ROOM_M := CartBot.SKIRT_SIDE - MuleCart.BODY_RADIUS + 0.4 + 0.2
const HEIGHTS := [0.4, 0.9, 1.5]
const WALKER_RADIUS := 0.4
const WALKER_HEIGHT := 1.8
const REACH_M := 20.0
const SIDE_X_M := 5.0
const FLAG_REACH_M := 16.0

func run() -> void:
	timeout_sec = 900.0
	SquadCommand.mode_override = "off"
	var rotation := MapRegistry.ids()
	var bad := []
	var far := []
	var close := []
	var ringed := []
	var lost := []
	var pads := 0
	for id: StringName in MapRegistry.all_ids():
		var def := MapRegistry.get_def(id)
		var camps := [def.blue_camp, def.red_camp]
		for swapped: bool in [false, true]:
			def.blue_camp = camps[1] if swapped else camps[0]
			def.red_camp = camps[0] if swapped else camps[1]
			MatchModes.reset()
			if not id in rotation:
				NetBoot.options["mode"] = "koth"
			MapRegistry.select(id)
			await boot(13)
			NetBoot.options.erase("mode")
			var d := depot()
			for i in 300:
				if d.ready_for_play:
					break
				await physics_frame
			await park_all()
			var named := {"camp 0": d.camp_pad(0), "camp 1": d.camp_pad(1)}
			for key: String in d._flag_pads:
				named["flag " + key] = d._flag_pads[key]
			var layout := "swapped" if swapped else "as data"
			print("PADS %s %s: %d (%s)" % [id, layout, named.size(), ", ".join(named.keys())])
			for pad_name: String in named:
				pads += 1
				var why := _trouble(named[pad_name])
				var at: Vector3 = (named[pad_name] as Transform3D).origin
				print("PAD %s %s %s at (%.1f, %.1f): %s" % [id, layout, pad_name, at.x, at.z, why if why != "" else "ok"])
				if why != "":
					bad.append("%s %s %s at (%.1f, %.1f): %s" % [id, layout, pad_name, at.x, at.z, why])
			var rings: Array[Vector3] = []
			var spots: Variant = def.get("hill_spots")
			if spots is Array:
				for spot: Vector3 in spots:
					rings.append(spot)
			for f in CartDepot.flags_in_order(main_node.get_tree()):
				var at: Vector3 = (f as Node3D).global_position
				if not rings.any(func(r: Vector3) -> bool: return flat(r, at) < 0.5):
					rings.append(at)
			for f in CartDepot.flags_in_order(main_node.get_tree()):
				var at: Vector3 = (f as Node3D).global_position
				if absf(at.x) < SIDE_X_M:
					continue
				for team: int in [0, 1]:
					var key := "%s/%d" % [(f as CapturePoint).point_id, team]
					if not d._flag_pads.has(key):
						lost.append("%s %s %s: no pad" % [id, layout, key])
					elif flat((d._flag_pads[key] as Transform3D).origin, at) > FLAG_REACH_M:
						lost.append("%s %s %s: %.1f m from its flag" % [id, layout, key, flat((d._flag_pads[key] as Transform3D).origin, at)])
			for team: int in [0, 1]:
				var pad := d.camp_pad(team)
				var camp: Vector3 = d.gm.base_position(team as BaseCharacter.Team)
				if flat(pad.origin, camp) > REACH_M:
					far.append("%s %s camp %d at (%.1f, %.1f): %.1f m from its camp" % [id, layout, team, pad.origin.x, pad.origin.z, flat(pad.origin, camp)])
				var body := _body(pad)
				for r: Vector3 in rings:
					var p := Geometry3D.get_closest_point_to_segment(Vector3(r.x, 0.0, r.z), body[0], body[1])
					var inside := CapturePoint.CAPTURE_RADIUS - (flat(p, r) - MuleCart.BODY_RADIUS)
					if inside > 0.0:
						ringed.append("%s %s camp %d at (%.1f, %.1f): %.1f m into the ring at (%.1f, %.1f)" % [id, layout, team, pad.origin.x, pad.origin.z, inside, r.x, r.z])
			for blue: String in named:
				if not (blue == "camp 0" or blue.ends_with("/0")):
					continue
				for red: String in named:
					if not (red == "camp 1" or red.ends_with("/1")):
						continue
					var gap := _bodies_gap(named[blue], named[red])
					if gap < ROOM_M:
						close.append("%s %s %s and %s: bodies %.2f m apart" % [id, layout, blue, red, gap])
			def.blue_camp = camps[0]
			def.red_camp = camps[1]
			await unboot()
	check("every pad a cart parks on at boot leaves cover touching it or %.2f m off it, and a way round one end (every map, both camp layouts, %d pads)" % [ROOM_M, pads],
		pads > 0 and bad.is_empty(), str(bad))
	check("every camp pad stands within %.0f m of its camp (every map, both camp layouts)" % REACH_M, pads > 0 and far.is_empty(), str(far))
	check("a blue cart and a red cart parked at the same time on any two pads stand %.2f m or more apart" % ROOM_M, pads > 0 and close.is_empty(), str(close))
	check("a camp pad's cart stands out of every capture ring (each flag, each hill spot)", pads > 0 and ringed.is_empty(), str(ringed))
	check("every side flag keeps a pad for each team within %.0f m of it (every map, both camp layouts)" % FLAG_REACH_M, pads > 0 and lost.is_empty(), str(lost))
	MatchModes.reset()
	MapRegistry.reset()
	SquadCommand.mode_override = ""

## "" when a cart parked on this pad leaves a walker its way round; else what is wrong
func _trouble(pad: Transform3D) -> String:
	var space := main_node.get_viewport().world_3d.direct_space_state
	var skip: Array[RID] = []
	for cart in depot().carts:
		if is_instance_valid(cart):
			skip.append(cart.get_rid())
	var along := pad.basis * Vector3(0.0, 0.0, MuleCart.BODY_LENGTH * 0.5 - MuleCart.BODY_RADIUS)
	along.y = 0.0
	var centre := pad * Vector3(MuleCart.BODY_CENTER.x, 0.0, MuleCart.BODY_CENTER.z)
	var a := centre - along
	var b := centre + along
	var dir := along.normalized()
	var side := Vector3(-dir.z, 0.0, dir.x)
	# 1. the gap to each collider: rays square off the sides every 0.25 m and fanned round the ends every 7.5 degrees
	var rays := []
	var steps := ceili(a.distance_to(b) / 0.25)
	for k in steps + 1:
		var p := a.lerp(b, float(k) / steps)
		rays.append([p, side])
		rays.append([p, -side])
	for k in 25:
		var turn := deg_to_rad(-90.0 + k * 7.5)
		rays.append([b, dir.rotated(Vector3.UP, turn)])
		rays.append([a, -dir.rotated(Vector3.UP, turn)])
	var gaps := {}
	for h: float in HEIGHTS:
		for ray: Array in rays:
			var from: Vector3 = ray[0] + Vector3.UP * h
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + (ray[1] as Vector3) * (MuleCart.BODY_RADIUS + ROOM_M), ShotSkin.unit_mask(), skip))
			if hit.is_empty() or hit.normal.y > 0.7:
				continue
			var key: String = String((hit.collider as Node).name) if hit.collider is Node else str(hit.rid)
			gaps[key] = minf(gaps.get(key, INF), maxf(0.0, flat(from, hit.position) - MuleCart.BODY_RADIUS))
	var out := []
	for key: String in gaps:
		if gaps[key] >= TOUCH_M and gaps[key] < ROOM_M:
			out.append("%s %.2f m off the body" % [key, gaps[key]])
	# 2. a way round one end
	var nav_map := main_node.get_viewport().world_3d.navigation_map
	var s := CartBot.SKIRT_SIDE
	var ends := [[a - dir * s + side * s, a - dir * s - side * s], [b + dir * s + side * s, b + dir * s - side * s]]
	var round_ends := []
	for e: Array in ends:
		var on := []
		for c: Vector3 in e:
			var m := NavigationServer3D.map_get_closest_point(nav_map, c)
			if flat(m, c) <= CartBot.SKIRT_OFF_MESH:
				on.append(m)
		var why := "off the navmesh"
		if on.size() == 2:
			why = "" if _sweep_open(space, on[0], on[1], skip) else "cover between its corners"
		round_ends.append(why)
	if round_ends[0] != "" and round_ends[1] != "":
		out.append("no way round (front end: %s; back end: %s)" % round_ends)
	return "; ".join(out)

## The parked body's axis on the ground plane: [back end, front end]
func _body(pad: Transform3D) -> Array[Vector3]:
	var along := pad.basis * Vector3(0.0, 0.0, MuleCart.BODY_LENGTH * 0.5 - MuleCart.BODY_RADIUS)
	var centre := pad * Vector3(MuleCart.BODY_CENTER.x, 0.0, MuleCart.BODY_CENTER.z)
	along.y = 0.0
	centre.y = 0.0
	return [centre - along, centre + along]

## The gap between two parked bodies (capsules) on the ground plane
func _bodies_gap(p: Transform3D, q: Transform3D) -> float:
	var a := _body(p)
	var b := _body(q)
	var near := Geometry3D.get_closest_points_between_segments(a[0], a[1], b[0], b[1])
	return flat(near[0], near[1]) - 2.0 * MuleCart.BODY_RADIUS

## A walker's capsule (its lowest CartBot.SKIRT_LIFT left out, as the skirt's own sweep does) moves from `from` to
## `to` touching nothing of the map
func _sweep_open(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, skip: Array[RID]) -> bool:
	var capsule := CapsuleShape3D.new()
	capsule.radius = WALKER_RADIUS
	capsule.height = WALKER_HEIGHT - CartBot.SKIRT_LIFT
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = capsule
	var low := maxf(from.y, to.y) + CartBot.SKIRT_LIFT + capsule.height * 0.5
	q.transform = Transform3D(Basis.IDENTITY, Vector3(from.x, low, from.z))
	q.motion = Vector3(to.x - from.x, 0.0, to.z - from.z)
	q.collision_mask = 1
	q.exclude = skip
	return space.cast_motion(q)[0] >= 0.999
