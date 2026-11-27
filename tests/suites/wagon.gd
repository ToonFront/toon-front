extends "res://tests/lib/test_case.gd"
# The comeback wagon (D22, part of M15 pulled before gate POP; feature escort): an armoured flagship wagon with 4 seats (a
# driver and 3 gunners) that the team behind earns once a Conquest match. It drives as the mule cart (MuleCart.drive,
# its prediction and rewind); the counter on foot is the keg mine (half its armour, and it stops) and focused fire on
# its plank hide. The arc in whole matches is tests/suites/wagon_sim.gd; staying upright is tests/suites/wagon_upright.gd.
# The scripts are read by path: on a build without them every check runs and fails.
#   -- part=all|rule|earn|seats|counter|look|net|report   (default all)

const WAGON := "res://scripts/vehicles/comeback_wagon.gd"
const COMEBACK := "res://scripts/vehicles/comeback.gd"
const WAGON_NET := "res://scripts/vehicles/wagon_net.gd"
const START := GameManager.STARTING_TICKETS
## The fire counter: three on foot at 15 m with their main guns (not the lobbed mortar) break the armour in this band
const FOCUS_TTK := Vector2(6.0, 15.0)

var W: Script = null
var C: Script = null
var N: Script = null

func run() -> void:
	timeout_sec = 400.0
	W = script_at(WAGON)
	C = script_at(COMEBACK)
	N = script_at(WAGON_NET)
	var part: String = arg("part", "all")
	if part in ["all", "rule"]:
		_rule()
	if part in ["all", "look"]:
		_look()
	if part in ["all", "earn"]:
		await _earn()
	if part in ["all", "seats"]:
		await _seats()
	if part in ["all", "counter"]:
		await _counter()
	if part in ["all", "net"]:
		await _net()
	if part in ["all", "report"]:
		await _report() # last: it ends the match

func script_at(path: String) -> Script:
	return load(path) if ResourceLoader.exists(path) else null

func missing(names: Array) -> bool:
	if W and C and N:
		return false
	for n: String in names:
		check(n, false, "no ComebackWagon / Comeback / WagonNet on this build")
	return true

func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func depot() -> CartDepot:
	return CartDepot.of()

func wagons() -> Array:
	return depot().carts.filter(func(c: MuleCart) -> bool: return is_instance_valid(c) and c.get_script() == W and not c.is_queued_for_deletion())

func boot_conquest(rng_seed: int) -> void:
	if main_node:
		await unboot()
	MapRegistry.reset()
	NetBoot.options.erase("mode")
	await boot(rng_seed)
	await freeze_ai()
	await frames(3)

# ---- the earn rule: pure ------------------------------------------------------------------------------

func _rule() -> void:
	var names := ["rule: behind = trailing by 25 % of the starting tickets or more after 2:00 of play; nobody before 2:00 or one ticket short"]
	if missing(names):
		return
	var need := ceili(START * float(C.get("BEHIND_SHARE")))
	var r := [C.call("behind_team", START, START - 60, START, 119.0), C.call("behind_team", START, START - need + 1, START, 121.0),
		C.call("behind_team", START, START - need, START, 121.0), C.call("behind_team", START - need - 5, START - 5, START, 400.0)]
	check(names[0] + " (%d of %d)" % [need, START], need == 42 and r == [-1, -1, 1, 0], "share %s, need %d, got %s (want [-1, -1, 1, 0])" % [C.get("BEHIND_SHARE"), need, r])

# ---- earned once, at the camp, conquest only ----------------------------------------------------------

func _earn() -> void:
	var names := ["earn: no wagon before 2:00 even 60 tickets behind", "earn: after 2:00 the team 45 behind gets the wagon within 1 s, by its camp pad, clear of its mule cart",
		"earn: the wagon is its team's first cart (the bots' CartBot takes it)", "earn: once a match: the other team falling 60 behind later gets none",
		"earn: wrecked, it never returns (its team's mule cart stays; no wagon 5 s after the depot's respawn time)"]
	if missing(names):
		return
	await boot_conquest(3)
	gm.match_time = 60.0
	gm.blue_tickets = START
	gm.red_tickets = START - 60
	await sim_seconds(1.0)
	check(names[0], wagons().is_empty(), "%d wagons at %.0f s" % [wagons().size(), gm.match_time])
	gm.match_time = 130.0
	gm.red_tickets = START - 45
	await sim_seconds(1.0)
	var ws := wagons()
	var w: MuleCart = ws[0] if ws.size() == 1 else null
	var pad := depot().camp_pad(1)
	var mule: MuleCart = null
	for c: MuleCart in depot().carts:
		if is_instance_valid(c) and c.team == 1 and c != w:
			mule = c
	var clear := w != null and (mule == null or flat(w.global_position, mule.global_position) >= 3.5)
	check(names[1], w != null and w.team == 1 and flat(w.global_position, pad.origin) <= 12.0 and clear,
		"%d wagons, team %s, %.1f m from Red's camp pad, %.1f m from Red's mule cart" % [ws.size(), w.team if w else -1,
		flat(w.global_position, pad.origin) if w else -1.0, flat(w.global_position, mule.global_position) if w and mule else -1.0])
	check(names[2], w != null and depot().cart_of_team(1) == w, "Red's first cart: %s" % depot().cart_of_team(1))
	gm.blue_tickets = gm.red_tickets - 60
	await sim_seconds(1.0)
	check(names[3], wagons().size() == 1 and wagons()[0].team == 1, "%d wagons" % wagons().size())
	if w:
		w.set("armour", 0.0)
		w.wreck(null)
	await sim_seconds(MuleCart.TUNING.respawn_seconds + 5.0)
	var red_carts := depot().carts.filter(func(c: MuleCart) -> bool: return is_instance_valid(c) and c.team == 1 and not c.wrecked)
	check(names[4], wagons().is_empty() and red_carts.size() >= 1, "%d wagons, %d Red carts" % [wagons().size(), red_carts.size()])

# ---- four seats -----------------------------------------------------------------------------------------

func _seats() -> void:
	var names := ["seats: 4 seats (a driver and 3 gunners); a fifth unit cannot board", "seats: the driver cannot fire, the 3 gunners can",
		"seats: the gunners ride on their seats while the driver drives 2 s"]
	if missing(names):
		return
	await boot_conquest(4)
	var w: MuleCart = W.call("create", 1, false)
	w.cart_id = 200
	depot().adopt(w)
	var pad := depot().camp_pad(1)
	w.reset_at(pad * Vector3(6.0, 0.0, 0.0), pad.basis.get_euler().y)
	await frames(2)
	var reds: Array = characters().filter(func(c: BaseCharacter) -> bool: return c.team == 1)
	var got := []
	for i in 5:
		got.append(w.board(reds[i]))
	check(names[0], w.seats.size() == 4 and got == [0, 1, 2, 3, -1], "seats %d, boards %s" % [w.seats.size(), got])
	var fire := [w.blocks_fire(reds[0]), w.blocks_fire(reds[1]), w.blocks_fire(reds[2]), w.blocks_fire(reds[3])]
	check(names[1], fire == [true, false, false, false], str(fire))
	var off := 0.0
	for k in 120:
		w.drive(1.0, 0.3, 1.0 / 60.0)
		for i in range(1, 4):
			off = maxf(off, reds[i].global_position.distance_to(w.seat_position(i)))
		await physics_frame
	check(names[2], off <= 0.05 and flat(w.global_position, pad * Vector3(6.0, 0.0, 0.0)) >= 2.0, "worst seat gap %.2f m" % off)

# ---- the counter on foot: the keg and focused fire ------------------------------------------------------

func _counter() -> void:
	var names := ["counter: a keg (wreck) takes half the armour and stops the wagon dead; its riders stay on",
		"counter: a second keg breaks it: wrecked, its riders thrown off", "counter: a round's ray (the weapons' mask) at the body from 15 m meets the wagon's hide",
		"counter: rounds on the hide wear the armour, an own-team round does nothing, the riders lose no health",
		"counter: at 0 armour it is wrecked", "counter: three on foot at 15 m with main guns break it in %.0f-%.0f s (sustained fire)" % [FOCUS_TTK.x, FOCUS_TTK.y]]
	if missing(names):
		return
	await boot_conquest(5)
	var blues: Array = characters().filter(func(c: BaseCharacter) -> bool: return c.team == 0)
	var reds: Array = characters().filter(func(c: BaseCharacter) -> bool: return c.team == 1)
	var pad := depot().camp_pad(1)
	var w: MuleCart = W.call("create", 1, false)
	w.cart_id = 201
	depot().adopt(w)
	w.reset_at(pad * Vector3(6.0, 0.0, 0.0), pad.basis.get_euler().y)
	await frames(2)
	var full := float(W.get("ARMOUR"))
	w.board(reds[1])
	w.board(reds[2])
	w.speed = 5.0
	w.wreck(blues[0])
	check(names[0], not w.wrecked and absf(float(w.get("armour")) - full * 0.5) < 0.01 and absf(w.speed) < 0.01 and w.riders().size() == 2,
		"armour %.0f of %.0f, speed %.1f, wrecked %s, riders %d" % [float(w.get("armour")), full, w.speed, w.wrecked, w.riders().size()])
	w.wreck(blues[0])
	check(names[1], w.wrecked and w.riders().is_empty(), "wrecked %s, riders %d" % [w.wrecked, w.riders().size()])
	# a fresh wagon for the fire
	var w2: MuleCart = W.call("create", 1, false)
	w2.cart_id = 202
	depot().adopt(w2)
	var at := pad * Vector3(-6.0, 0.0, 0.0)
	w2.reset_at(at, pad.basis.get_euler().y)
	w2.board(reds[3])
	await frames(2)
	var centre := w2.global_transform * MuleCart.BODY_CENTER
	var side := w2.global_transform.basis.x.normalized()
	var query := PhysicsRayQueryParameters3D.create(centre + side * 15.0, centre, WeaponBase.RAY_MASK)
	query.collide_with_areas = true
	# the first (wrecked) wagon and Red's mule cart stand on the ray's line (12 m and 6 m to that side): only this
	# wagon is measured, so every other cart and its hit boxes are out of the query
	var others: Array[RID] = []
	for c in depot().carts + [w]:
		if c != w2 and is_instance_valid(c):
			others.append((c as CollisionObject3D).get_rid())
			for box in (c as Node).find_children("*", "CollisionObject3D", true, false):
				others.append((box as CollisionObject3D).get_rid())
	query.exclude = others
	var hit := w2.get_world_3d().direct_space_state.intersect_ray(query)
	var hide: Node = hit.get("collider")
	check(names[2], hide is HitBox and hide.get_parent() == w2, "the ray met %s" % hide)
	var a0 := float(w2.get("armour"))
	var hp0: float = reds[3].health_component.current_hp
	if hide is HitBox:
		(hide as HitBox).receive_damage(40.0, blues[1], centre)
		(hide as HitBox).receive_damage(40.0, reds[4], centre)
	var a1 := float(w2.get("armour"))
	check(names[3], absf(a0 - a1 - 40.0) < 0.01 and reds[3].health_component.current_hp == hp0, "armour %.0f -> %.0f (want -40), rider hp %.0f -> %.0f" % [a0, a1, hp0, reds[3].health_component.current_hp])
	if hide is HitBox:
		(hide as HitBox).receive_damage(a1 + 1.0, blues[1], centre)
	check(names[4], w2.wrecked, "armour %.0f, wrecked %s" % [float(w2.get("armour")), w2.wrecked])
	# the balance: ARMOUR over three times the mean sustained damage a second at 15 m of the main guns that fire rounds
	var dps := []
	for role: StringName in RoleCombat.TABLE:
		var stats := RoleCombat.weapon_or_null(RoleCombat.of(role).primary) as WeaponStats
		if stats == null or stats.lobbed:
			continue
		var per := stats.damage_torso * maxi(1, stats.pellets) * ArmsRules.falloff(stats, 15.0)
		var cycle := stats.magazine_size / stats.fire_rate + stats.reload_time
		dps.append(per * stats.magazine_size / cycle)
	var mean := 0.0
	for d: float in dps:
		mean += d / dps.size()
	var ttk := full / (3.0 * mean) if mean > 0.0 else INF
	metric("wagon_focus_ttk_s", ttk)
	check(names[5], ttk >= FOCUS_TTK.x and ttk <= FOCUS_TTK.y, "armour %.0f, main dps at 15 m %s, three of them: %.1f s" % [full, dps.map(func(d: float) -> float: return snappedf(d, 0.1)), ttk])

# ---- the look: the kit's parts and the node names in one place ------------------------------------------

func _look() -> void:
	var names := ["look: the node names (body, hide, look, wheels, seats) sit in one table, ComebackWagon.NODES, and the built wagon has each",
		"look: the kit's wagon has a prow, plank skirts, a short mast and a pennant", "look: the plank skirts hide the wheels (their lower edge below the wheel hubs)"]
	if missing(names):
		return
	var w: MuleCart = W.call("create", 0, true)
	var nodes: Dictionary = W.get("NODES")
	var lost := []
	for key: String in ["body", "hide", "look", "wheels", "seats"]:
		var v = nodes.get(key)
		for n: String in (v if v is Array else [v]):
			if n == null or w.find_child(n, true, false) == null:
				lost.append("%s:%s" % [key, n])
	check(names[0], nodes.size() >= 5 and lost.is_empty() and (nodes.get("seats", []) as Array).size() == 4, "missing %s" % [lost])
	var look := w.find_child(str(nodes.get("look", "Look")), true, false) as Node3D
	# each part: a node of that name under the look AND the kit's GLB behind it (a fallback block named SkirtR must not pass)
	var files: Dictionary = W.get("PARTS") if W.get("PARTS") is Dictionary else {}
	var parts := []
	for want: String in ["Prow", "Skirt", "Mast", "Pennant"]:
		var found := look != null and not look.find_children("*%s*" % want, "", true, false).is_empty()
		var baked := false
		for key: String in files:
			if key.contains(want):
				var file: String = files[key]
				baked = ResourceLoader.exists(MuleCart.MODELS + (file % "blue" if file.contains("%s") else file) + ".glb")
		parts.append("%s %s glb %s" % [want, found, baked])
	check(names[1], not parts.any(func(p: String) -> bool: return p.contains("false")), str(parts))
	# the skirts' meshes in the wagon's frame: the wagon is not in the tree, so compose the parents' transforms up to it
	var skirt_low := INF
	if look:
		for part: Node in look.find_children("*Skirt*", "", true, false):
			var meshes: Array = part.find_children("*", "MeshInstance3D", true, false)
			if part is MeshInstance3D:
				meshes.append(part)
			for mi: MeshInstance3D in meshes:
				var t := Transform3D.IDENTITY
				var up: Node = mi
				while up != null and up != w:
					if up is Node3D:
						t = (up as Node3D).transform * t
					up = up.get_parent()
				skirt_low = minf(skirt_low, (t * mi.get_aabb()).position.y)
	var hub := MuleCart.WHEEL_RADIUS
	check(names[2], skirt_low < hub, "skirts' lower edge %.2f m, wheel hubs %.2f m" % [skirt_low, hub])
	w.free()

# ---- on the wire: packet 151 ----------------------------------------------------------------------------

func _net() -> void:
	var names := ["net: packet 151 round trip: cart id, team, the 4th seat's unit id, the armour (to 1)",
		"net: a client holding a plain puppet cart of that id gets a wagon in its place, same id and pose, the armour set"]
	if missing(names):
		return
	if main_node == null:
		await boot_conquest(6)
	var w: MuleCart = W.call("create", 1, false)
	w.cart_id = 203
	depot().adopt(w)
	w.reset_at(depot().camp_pad(1) * Vector3(6.0, 0.0, 0.0), 0.3)
	w.set("armour", 333.4)
	var reds: Array = characters().filter(func(c: BaseCharacter) -> bool: return c.team == 1)
	w.board(reds[0])
	w.board(reds[1])
	w.board(reds[2])
	w.board(reds[3])
	var bytes: PackedByteArray = N.call("encode", w, 9, 7) # the server passes the 4th rider's seat id (NetServer.seats)
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	var kind := buf.get_u8()
	var d: Dictionary = N.call("decode", buf)
	check(names[0], kind == 151 and int(d.get("id", -1)) == 203 and int(d.get("team", -1)) == 1 and int(d.get("match_id", -1)) == 9 and absf(float(d.get("armour", 0)) - 333.4) <= 1.0 and int(d.get("seat3", -2)) == 7,
		"kind %d, %s" % [kind, d])
	var p := MuleCart.create(1, false)
	p.cart_id = 204
	p.puppet = true
	depot().adopt(p)
	p.reset_at(depot().camp_pad(1) * Vector3(-6.0, 0.0, 3.0), 1.1)
	await frames(1)
	var pos := p.global_position
	d["id"] = 204
	N.call("apply", depot(), d, {})
	await frames(1)
	var got := depot().cart_by_id(204)
	check(names[1], got != null and got.get_script() == W and got.global_position.distance_to(pos) < 0.05 and absf(float(got.get("armour")) - 333.4) <= 1.0 and got.puppet,
		"cart 204: %s at %.2f m, armour %s" % [got, got.global_position.distance_to(pos) if got else -1.0, got.get("armour") if got else null])

# ---- the sim's WAGON line ---------------------------------------------------------------------------------
# wagon_sim's kill share and earn data come from the WAGON line of each sim match. Game code does not print
# (static_lint): sim_match.gd prints Comeback.sim_line() after its MATCH line, when the game over screen has paused the
# tree (arc_a / arc_b, session 8: a report that waited for its own physics frame gave 0 WAGON lines in 72 matches).

func _report() -> void:
	var names := ["report: a sim match (wagon= given) that ends gives its WAGON line with the kill and earn data; a game without wagon= gives none"]
	if missing(names):
		return
	await boot_conquest(7)
	var c: Node = main_node.get_node_or_null("Comeback")
	if c == null:
		check(names[0], false, "no Comeback node under main")
		await unboot()
		return
	var plain: String = Comeback.sim_line(main_node)
	c.set("_sim", true)
	gm.end_match(true)
	await frames(3)
	var line: String = Comeback.sim_line(main_node)
	var row: Variant = JSON.parse_string(line.substr(6)) if line.begins_with("WAGON ") else null
	var keys := ["on", "earned_team", "earned_at", "kills", "vehicle_kills", "wagon_kills", "armour_left"]
	var ok: bool = plain == "" and row is Dictionary and keys.all(func(k: String) -> bool: return (row as Dictionary).has(k))
	check(names[0], ok, "without wagon=: \"%s\"; tree paused %s; line %s" % [plain, str(paused), line.left(120)])
	paused = false
	await unboot()
