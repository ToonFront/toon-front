extends "res://tests/lib/test_case.gd"
# The hero mule carts (feature rides, 2026-11-23): each team's cart wears its faction's hero parts (blue the marine's, red
# the smuggler's), visual only: the body, the ground contacts, the seats and the tuning stay MuleCart's.
#   part=all (default) | parts | match | hitch | size | drive | silhouette (a comma list runs several)
# The hero code is looked up by path, not by class name, so the suite also runs (and fails with numbers) on a tree
# that has none yet. Every band is a choice; its reason is written next to it.

const HERO_DIR := "res://assets/vehicles/hero/"
const HERO_RIDE := "res://scripts/vehicles/hero_ride.gd"
const FACTIONS: Array[String] = ["marine", "smuggler"] # by BaseCharacter.Team
## A full hero cart: the cart, its 2 wheels and the mule (one file: its body and its 4 legs as nodes, one texture set;
## 2026-11-23)
const HERO_PARTS: Array[String] = ["cart", "mule", "wheel", "wheel"]
const STAND_INS: Array[String] = ["cart_wheel", "cart_wheel", "mule_body", "mule_leg", "mule_leg", "mule_leg", "mule_leg"]
## The mule's box clears the cart's (with its wheels) by this much along the shafts. 5 cm: under one pixel at 30 m
## (15.6 px a metre on a 720p phone) a touch would not show, but a re-baked mule that grows 5 cm is caught.
const GAP_BAR_M: float = 0.05
## The mule's feet at rest: within 3 cm of the ground the wheels stand on (the fit gate's own feet bar is 2 cm; 1 cm
## for the cut)
const FEET_REST_M: float = 0.03
## Walking, the lowest foot never lifts more than this off the ground (the stand-in's 1 m leg at the 0.55 rad swing
## and the 6 cm bob lifts its feet 0.21 m; a 0.55 m hero leg lifts 0.14 m) and never sinks more than 5 cm into it
const FEET_LIFT_M: float = 0.15
const FEET_SINK_M: float = 0.05
## A rider (its root: riders stand, MuleCart.SEAT_OFFSETS is "at its feet") within 10 cm of its seat marker while the
## cart drives and turns on level ground (the brief's bar); the markers themselves sit on the seats within 1 cm
const SEAT_M: float = 0.10
const MARKER_M: float = 0.01
## Each leg swings through 0.5 rad or more at a trot (the gait's full swing is 2 x 0.55 rad at pace 1)
const LEG_SWING_RAD: float = 0.5
## The wheels' turned arc (angle x the hero wheel's 0.49 m radius) within 10 % of the road the cart covered: they
## roll, not skid (MuleCart turns them by its 0.48 m stand-in radius: 2 % fast)
const WHEEL_TOL: float = 0.10
const HERO_WHEEL_R: float = 0.49
## The vehicle reads per faction: at 30 m on a 720p phone (28 px a 1.8 m figure: roles.gd FIG_PX) the two carts in solid
## black share under 90 % of their dark area in every view, the bar of the role figures (roles.gd ALIKE_IOU: a pair at
## 0.90 or more differs by less than a role mark). Grid: 6.4 x 2.8 m round the vehicle's middle.
const PX_PER_M: float = 28.0 / 1.8
const GRID := Vector2i(100, 44)
const SIL_CENTRE := Vector3(0.0, 0.0, -1.0)
const ALIKE_IOU: float = 0.90
const VIEWS := {"front": 0.0, "side": PI / 2.0, "back": PI}
## The mule's size (2026-11-23): hitched, the hero mule's nose is at or behind the front end of the cart's body
## capsule (z -2.90; 5 mm for float error), or its look is held at 80 % of the stand-in's height and a rider on the
## front dismount spot (MuleCart.RIDER_RADIUS round it) clears the head by 0.3 m. The stand-in's height is measured here
## and must be HeroRide.STAND_IN_TOP within 1 cm.
const NOSE_EPS_M: float = 0.005
const FLOOR_EPS: float = 0.005

const SilProbe := preload("res://tests/lib/silhouette_probe.gd")

var H: GDScript = null

func run() -> void:
	timeout_sec = 400.0
	H = load(HERO_RIDE) if ResourceLoader.exists(HERO_RIDE) else null
	var part: String = arg("part", "all")
	var parts := part.split(",")
	var t0 := Time.get_ticks_msec()
	if part == "all" or parts.has("parts"):
		await _parts()
	if part == "all" or parts.has("match"):
		await _match()
	if part == "all" or parts.has("hitch"):
		await _hitch()
	if part == "all" or parts.has("size"):
		await _size()
	if part == "all" or parts.has("drive"):
		await _drive()
	if part == "all" or parts.has("silhouette"):
		await _silhouette()
	metric("wall_s", (Time.get_ticks_msec() - t0) / 1000.0)

# ---- helpers ---------------------------------------------------------------------------------

## The model files the cart's Look wears (scene_file_path of each instanced part), sorted
func worn_files(cart: MuleCart) -> Array:
	var out := []
	var look := cart.get_node_or_null("Look")
	if look:
		for n in look.find_children("*", "", true, false):
			if n.scene_file_path != "":
				out.append(n.scene_file_path)
	out.sort()
	return out

func want_files(team: int) -> Array:
	var out := []
	for p in HERO_PARTS:
		out.append(HERO_DIR + FACTIONS[team] + "_" + p + ".glb")
	out.sort()
	return out

func is_hero(cart: MuleCart) -> bool:
	return worn_files(cart) == want_files(cart.team)

func short(files: Array) -> String:
	return ", ".join(files.map(func(f: String) -> String: return f.get_file().get_basename())) if not files.is_empty() else "none"

## The box round every mesh under `node`, in the cart's Look frame
func box(node: Node3D, look: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var nodes: Array = node.find_children("*", "MeshInstance3D", true, false)
	nodes.append(node)
	for n in nodes:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var b: AABB = SilProbe.relative(mi, look) * mi.mesh.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out

## The cart's own parts under Look (the cart model and the wheels): everything but the mule
func cart_box(cart: MuleCart) -> AABB:
	var out := AABB()
	var first := true
	for child in cart._look.get_children():
		if child == cart._mule:
			continue
		var b := box(child, cart._look)
		out = b if first else out.merge(b)
		first = false
	return out

## The lowest point of the mule's legs (with their swing and the bob), in the Look frame
func lowest_foot(cart: MuleCart) -> float:
	var low := INF
	for leg: Node3D in cart._legs:
		low = minf(low, box(leg, cart._look).position.y)
	return low

func flat_world() -> Node3D:
	var flat_def := MapDef.new()
	flat_def.play_half_x = 400.0
	flat_def.play_north = -400.0
	flat_def.play_south = 400.0
	MapRegistry.use(flat_def)
	var world := Node3D.new()
	root.add_child(world)
	var slab := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(800.0, 1.0, 800.0)
	shape.shape = box_shape
	shape.position = Vector3(0.0, -0.5, 0.0)
	slab.add_child(shape)
	world.add_child(slab)
	return world

# ---- parts: each team's cart wears its faction's hero parts; a missing file keeps the stand-in ---------------

func _parts() -> void:
	for team in [0, 1]:
		var cart := MuleCart.create(team, true)
		var files := worn_files(cart)
		var legs := ", ".join(cart._legs.map(func(n: Node3D) -> String: return String(n.name)))
		var want_legs := ", ".join(range(4).map(func(i: int) -> String: return "%s_mule_leg%d" % [FACTIONS[team], i]))
		check("the %s cart (MuleCart.create: the depot's offline and CartNet's online) wears the %s hero parts: the cart, 2 wheels and the mule, whose 4 leg nodes are the legs that swing" % [["blue", "red"][team], FACTIONS[team]],
			files == want_files(team) and legs == want_legs, "wears %s; legs %s" % [short(files), legs])
		cart.free()
	if H:
		H.dir = "res://assets/vehicles/hero_missing/"
	var bare := MuleCart.create(0, true)
	var bare_files := worn_files(bare)
	var stand := bare_files.map(func(f: String) -> String: return f.get_file().get_basename()).filter(func(n: String) -> bool: return n in STAND_INS or n == "cart_body_blue")
	check("with the hero files missing the cart wears the kit stand-ins (cart, 2 wheels, the mule's body and 4 legs) and no hero part, the mule where the kit put it",
		stand.size() == 8 and bare_files.filter(func(f: String) -> bool: return f.begins_with(HERO_DIR)).is_empty() and bare._mule.position.is_zero_approx() and bare._mule.scale.is_equal_approx(Vector3.ONE),
		"wears %s; mule at %s" % [short(bare_files), bare._mule.position])
	bare.free()
	if H:
		H.dir = H.DIR

# ---- match: the depot of a booted match (offline) stands the dressed carts --------------------------------

func _match() -> void:
	MapRegistry.select(&"cove")
	await boot(7)
	var d := CartDepot.of(main_node)
	var detail := []
	var ok := d != null
	for team in [0, 1]:
		var cart: MuleCart = d.cart_of_team(team) if d else null
		ok = ok and cart != null and is_hero(cart)
		detail.append("%s: %s" % [["blue", "red"][team], short(worn_files(cart)) if cart else "no cart"])
	check("in an offline match the depot's blue cart wears the marine parts, the red one the smuggler's", ok, "; ".join(detail))
	await unboot()
	MapRegistry.reset()

# ---- hitch: no hero part intersects another; the mule's feet on the ground; the seat markers on the seats ---------

func _hitch() -> void:
	for team in [0, 1]:
		var cart := MuleCart.create(team, true)
		var hero := is_hero(cart)
		var label: String = FACTIONS[team]
		var c_box := cart_box(cart)
		var worst_gap := INF
		var overlap := false
		for swing: float in [0.0, 0.55, -0.55]: # rest, and the gait's full swing both ways
			for i in cart._legs.size():
				cart._legs[i].rotation.x = swing * (1.0 if i in [0, 3] else -1.0)
			var m_box := box(cart._mule, cart._look)
			worst_gap = minf(worst_gap, c_box.position.z - m_box.end.z)
			overlap = overlap or c_box.intersects(m_box)
		for leg: Node3D in cart._legs:
			leg.rotation.x = 0.0
		metric("hitch_gap_%s_m" % label, worst_gap)
		check("%s: no hero part intersects another: the mule's box clears the cart's (wheels in) by %.0f cm or more, legs at rest and at full swing" % [label, GAP_BAR_M * 100.0],
			hero and worst_gap >= GAP_BAR_M and not overlap, "hero parts %s; gap %.3f m%s" % [hero, worst_gap, ", boxes overlap" if overlap else ""])
		var feet := box(cart._mule, cart._look).position.y
		metric("feet_rest_%s_m" % label, feet)
		check("%s: the hero mule's feet stand on the ground at rest (lowest point within %.0f cm of the wheels' ground)" % [label, FEET_REST_M * 100.0],
			hero and absf(feet) <= FEET_REST_M, "hero parts %s; lowest point %.3f m" % [hero, feet])
		var marker_worst := 0.0
		for s in MuleCart.SEAT_COUNT:
			var marker := cart._look.find_child("Seat%d" % s, true, false) as Node3D
			if marker == null:
				marker_worst = INF
				break
			marker_worst = maxf(marker_worst, SilProbe.relative(marker, cart).origin.distance_to(MuleCart.SEAT_OFFSETS[s]))
		check("%s: the hero cart's Seat0-2 markers are the seats the riders are put on (MuleCart.SEAT_OFFSETS) within %.0f cm" % [label, MARKER_M * 100.0],
			marker_worst <= MARKER_M, "worst %.3f m" % marker_worst if marker_worst < INF else "no Seat markers")
		cart.free()

# ---- size: the hero mule's head stays inside the cart's body capsule (or, held at 80 %, the front dismount clears it) --

func _size() -> void:
	if H:
		H.dir = "res://assets/vehicles/hero_missing/"
	var bare := MuleCart.create(0, true)
	var stand_top := box(bare._mule, bare._look).end.y
	bare.free()
	if H:
		H.dir = H.DIR
	metric("stand_in_mule_top_m", stand_top)
	check("the stand-in mule's height (its top over the ground) is HeroRide.STAND_IN_TOP within 1 cm",
		H != null and absf(stand_top - float(H.STAND_IN_TOP)) <= 0.01, "stand-in top %.3f m" % stand_top)
	var capsule_front := MuleCart.BODY_CENTER.z - MuleCart.BODY_LENGTH * 0.5
	var front_spot := Vector3(0.0, 0.0, INF)
	for spot: Vector3 in MuleCart.DISMOUNT_SPOTS:
		if spot.z < front_spot.z:
			front_spot = spot
	for team in [0, 1]:
		var label: String = FACTIONS[team]
		var cart := MuleCart.create(team, true)
		var hero := is_hero(cart)
		var m_box := box(cart._mule, cart._look)
		var share := m_box.end.y / maxf(0.01, stand_top)
		var clear := m_box.position.z - (front_spot.z + MuleCart.RIDER_RADIUS)
		metric("mule_height_share_%s" % label, share)
		metric("mule_nose_z_%s_m" % label, m_box.position.z)
		metric("front_dismount_clear_%s_m" % label, clear)
		var inside := m_box.position.z >= capsule_front - NOSE_EPS_M
		var held := share >= 0.8 - FLOOR_EPS and share <= 0.8 + FLOOR_EPS and clear >= 0.3
		check("%s: the hero mule's head stays inside the cart's body capsule (nose at or behind z %.2f), or its look is held at 80 %% of the stand-in's height and the front dismount spot clears its head by 0.3 m; never under 80 %%" % [label, capsule_front],
			hero and (inside or held) and share >= 0.8 - FLOOR_EPS,
			"hero parts %s; nose z %.3f, height %.1f %% of the stand-in, front dismount clears the head by %.3f m" % [hero, m_box.position.z, share * 100.0, clear])
		cart.free()

# ---- drive: the wheels roll, the legs swing, the feet stay down, the riders stay on their markers ---------------

func _drive() -> void:
	var world := flat_world()
	for team in [0, 1]:
		var label: String = FACTIONS[team]
		var cart := MuleCart.create(team, true)
		world.add_child(cart)
		cart.reset_at(Vector3(team * 40.0, 0.05, 0.0), 0.0)
		var riders: Array = []
		for s in MuleCart.SEAT_COUNT:
			var unit := lone_character(BaseCharacter.Team.BLUE if team == 0 else BaseCharacter.Team.RED, cart.global_position + Vector3(3.0, 0.0, 0.0))
			cart.board(unit, s)
			riders.append(unit)
		var markers: Array = []
		for s in MuleCart.SEAT_COUNT:
			markers.append(cart._look.find_child("Seat%d" % s, true, false))
		await frames(3)
		var hero := is_hero(cart)
		var seat_worst := 0.0
		var road := 0.0
		var turned := []
		var prev_wheel := []
		for w: Node3D in cart._wheels:
			turned.append(0.0)
			prev_wheel.append(w.rotation.x)
		var leg_lo := []
		var leg_hi := []
		for leg: Node3D in cart._legs:
			leg_lo.append(INF)
			leg_hi.append(-INF)
		var lift_worst := -INF
		var sink_worst := INF
		var last := cart.global_position
		for i in 360: # 3 s straight at 0.7 throttle, then 3 s at full throttle and full right lock
			await physics_frame
			cart.drive(0.7 if i < 180 else 1.0, 0.0 if i < 180 else 1.0, TICK)
			road += Vector2(cart.global_position.x - last.x, cart.global_position.z - last.z).length()
			last = cart.global_position
			for s in MuleCart.SEAT_COUNT:
				var m := markers[s] as Node3D
				seat_worst = maxf(seat_worst, (riders[s] as Node3D).global_position.distance_to(m.global_position) if m else INF)
			for k in cart._wheels.size():
				var r: float = cart._wheels[k].rotation.x
				turned[k] += absf(angle_difference(prev_wheel[k], r))
				prev_wheel[k] = r
			for k in cart._legs.size():
				leg_lo[k] = minf(leg_lo[k], cart._legs[k].rotation.x)
				leg_hi[k] = maxf(leg_hi[k], cart._legs[k].rotation.x)
			if i >= 30: # after the start (the first steps from standing still)
				var foot := lowest_foot(cart)
				lift_worst = maxf(lift_worst, foot)
				sink_worst = minf(sink_worst, foot)
		# the frame that rolled the wheels is one frame behind the road (the look follows in _process)
		var arc_err := 0.0
		for t: float in turned:
			arc_err = maxf(arc_err, absf(t * HERO_WHEEL_R - road) / maxf(1e-3, road))
		var swing_min := INF
		for k in leg_lo.size():
			swing_min = minf(swing_min, leg_hi[k] - leg_lo[k])
		metric("road_%s_m" % label, road)
		metric("wheel_arc_err_%s" % label, arc_err)
		metric("leg_swing_min_%s_rad" % label, swing_min)
		metric("feet_lift_max_%s_m" % label, lift_worst)
		metric("feet_sink_max_%s_m" % label, -sink_worst)
		metric("seat_worst_%s_m" % label, seat_worst)
		check("%s: the hero wheels turn with the speed: their arc is within %.0f %% of the %.0f m the cart covered" % [label, WHEEL_TOL * 100.0, road],
			hero and road > 20.0 and arc_err <= WHEEL_TOL, "hero parts %s; arc off by %.1f %%" % [hero, arc_err * 100.0])
		check("%s: the hero mule's legs swing as it trots (each through %.1f rad or more)" % [label, LEG_SWING_RAD],
			hero and swing_min >= LEG_SWING_RAD, "hero parts %s; least swing %.2f rad" % [hero, swing_min])
		check("%s: walking, the hero mule's feet stay on the ground (the lowest foot lifts %.0f cm at most and sinks %.0f cm at most)" % [label, FEET_LIFT_M * 100.0, FEET_SINK_M * 100.0],
			hero and lift_worst <= FEET_LIFT_M and sink_worst >= -FEET_SINK_M, "hero parts %s; lift %.3f m, sink %.3f m" % [hero, lift_worst, -sink_worst])
		check("%s: each rider stays within %.0f cm of its hero seat marker while the cart drives and turns" % [label, SEAT_M * 100.0],
			hero and seat_worst <= SEAT_M, "hero parts %s; worst %s" % [hero, "%.3f m" % seat_worst if seat_worst < INF else "no Seat markers"])
		for unit in riders:
			cart.leave(unit)
			unit.queue_free()
		cart.queue_free()
	world.queue_free()
	MapRegistry.reset()
	await frames(2)

# ---- silhouette: the vehicle reads per faction -----------------------------------------------------------

func _silhouette() -> void:
	var probe := SilProbe.new()
	var carts := [MuleCart.create(0, true), MuleCart.create(1, true)]
	var hero: bool = is_hero(carts[0]) and is_hero(carts[1])
	var areas := []
	for view: String in VIEWS:
		var a := probe.silhouette(carts[0], SIL_CENTRE, VIEWS[view], GRID, PX_PER_M)
		var b := probe.silhouette(carts[1], SIL_CENTRE, VIEWS[view], GRID, PX_PER_M)
		var iou := SilProbe.soft_iou(a, b)
		areas.append("%s %.0f/%.0f px" % [view, SilProbe.area(a), SilProbe.area(b)])
		metric("silhouette_iou_" + view, iou)
		check("the vehicle reads per faction, %s view: the marine and the smuggler cart in solid black at 30 m share under %.0f %% (soft IoU)" % [view, ALIKE_IOU * 100.0],
			hero and iou < ALIKE_IOU, "hero parts %s; IoU %.3f" % [hero, iou])
	print("INFO  vehicle areas (marine/smuggler): %s" % ", ".join(areas))
	for c in carts:
		c.free()
