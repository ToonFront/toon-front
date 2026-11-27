extends "res://tests/lib/test_case.gd"
# Feature charm, step 2: the hat gull (GAME_DESIGN 4.1): sometimes a gull swoops to a resting hat and flies off the map
# with it.
#   1 a theft: the gull reaches the hat (its body passes within 0.6 m of it), the hat hangs under it from the snatch to
#     the end, the flight ends outside the map's mesh and the hat is gone from the ground for good; it dives (a swoop)
#   2 at most one thief at a time (every frame), and no two flights overlap in the log
#   3 seeded: the same seed and the same hats give the same theft log; another seed gives another log
#   4 reduced motion: no swoop and no sway (no frame moves both level and up or down, past the corners; no roll), and
#     the hat still goes
#   5 the frame cost while it flies through a KO storm stays inside the packing budgets per device class
#   6 the match is the same with the jokes on (the gull flying as often as it can) and off: kill log and tickets, 60 s
# The feature is found by its group (duck-typed), so on a build without it every check FAILs with a number.
# The chance of a flight is set to 1 in the staged sections: the checks test the flight, not the dice.

const GULL_PATH := "res://scripts/charm/hat_gull.gd"
## The gull's body passes this close to the hat it takes (it flies 0.45 m over it; a frame is 0.18 m of flight)
const REACH_M: float = 0.6
## The packing suite's budgets (DeviceClass.Kind order); the gull must fit inside them with the hats and puffs
const DRAW_BUDGET: Array[int] = [10, 6, 6, 6]
const UPDATE_BUDGET_US: float = 100.0
## A swoop: this many frames or more move level and down (or up) at once; reduced motion: no more than the corners
const MIN_DIVE_FRAMES: int = 30
const MAX_CORNER_FRAMES: int = 3
const SAME_MATCH_SECONDS: float = 60.0

var _gull: Node = null

func run() -> void:
	await boot(11)
	await freeze_ai()
	_gull = get_first_node_in_group("hat_gull")
	check("the hat gull script exists (%s) and a gull is in the match" % GULL_PATH, ResourceLoader.exists(GULL_PATH) and _gull != null)
	var spots := open_spots(3)
	check("the map has 3 open spots for the staged hats (%d found)" % spots.size(), spots.size() == 3)
	await section_theft(spots)
	await section_seeded(spots)
	await section_cost(spots)
	await unboot()
	await section_same_match()

func packing() -> Node:
	return get_first_node_in_group("sent_packing")

func thefts() -> Array:
	return _gull.get("thefts") if _gull else []

func flying() -> bool:
	return _gull != null and str(_gull.get("state")) == "fly"

func gull_transform() -> Transform3D:
	return _gull.call("transform_now") if _gull else Transform3D()

func ko(victim: BaseCharacter) -> void:
	victim.health_component.take_damage(10000.0, false, null, Vector3.INF)

func revive(unit: BaseCharacter) -> void:
	gm.blue_tickets = maxi(gm.blue_tickets, 50)
	gm.red_tickets = maxi(gm.red_tickets, 50)
	gm._respawn_at.erase(unit)
	gm._respawn(unit)

## Open ground near the middle: the first thing a ray from high above hits is the terrain itself, above the sea
func open_spots(count: int) -> Array:
	var spots: Array = []
	var space := root.get_world_3d().direct_space_state
	for z in range(-24, 25, 8):
		for x in range(-40, 41, 8):
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, 60.0, z), Vector3(x, -20.0, z), 1))
			if hit.is_empty():
				continue
			var y: float = hit.position.y
			if absf(y - Terrain.height(x, z)) > 0.25 or y < Terrain.SEA_LEVEL + 0.4 or (hit.normal as Vector3).y < 0.9:
				continue
			var at := Vector3(x, y + 0.05, z)
			if spots.all(func(s: Vector3) -> bool: return s.distance_to(at) >= 10.0):
				spots.append(at)
			if spots.size() == count:
				return spots
	return spots

## Three KOs on the spots, hats left to rest past the gull's wait (a hat lands about 1 s after the KO), then the gull
## may fly (chance 1)
func stage(spots: Array, seed_value: int) -> void:
	var node := packing()
	if node:
		node.call("clear_hats")
	if _gull:
		_gull.call("reseed", seed_value)
		_gull.set("active", false)
		_gull.set("chance", 1.0)
	var reds: Array = team_units(BaseCharacter.Team.RED)
	for i in spots.size():
		var victim: BaseCharacter = reds[i + 1]
		place(victim, spots[i])
		await frames(2)
		ko(victim)
		await frames(2)
		revive(victim)
	await sim_seconds(8.0)
	if _gull:
		_gull.set("active", true)

## Follows the gull frame by frame until it has finished `count` flights (or max_s): what the checks need
func watch(count: int, max_s: float, sample: Callable = Callable()) -> Dictionary:
	var out := {"most_flying": 0, "reach": [], "far": 0, "hung": 0, "diag": [], "max_roll": 0.0, "update_us": [], "frames": 0}
	var track: Array = []
	var diag := 0
	var last := Vector3.INF
	var done := thefts().size()
	while _gull and thefts().size() < done + count and out.frames < int(max_s * 60.0):
		await frames(1)
		out.frames += 1
		if sample.is_valid():
			sample.call()
		out.most_flying = maxi(out.most_flying, get_nodes_in_group("hat_gull").filter(func(g: Node) -> bool: return str(g.get("state")) == "fly").size())
		if thefts().size() > done + out.reach.size(): # a flight ended this frame
			var entry: Dictionary = thefts()[done + out.reach.size()]
			var near_m := INF
			for p: Vector3 in track:
				near_m = minf(near_m, p.distance_to(entry.at))
			out.reach.append(near_m)
			out.diag.append(diag)
			track.clear()
			diag = 0
			last = Vector3.INF
		if not flying():
			continue
		var xf := gull_transform()
		track.append(xf.origin)
		out.max_roll = maxf(out.max_roll, absf(xf.basis.x.normalized().y))
		out.update_us.append(float(_gull.get("last_update_us")))
		if last.is_finite():
			var step := xf.origin - last
			if Vector2(step.x, step.z).length() > 0.002 and absf(step.y) > 0.002:
				diag += 1
		last = xf.origin
		var carried: Array = packing().get("carried") if packing() else []
		for hat: Dictionary in carried:
			out.hung += 1
			if (hat.pos as Vector3).distance_to(xf.origin) > REACH_M + 0.1:
				out.far += 1
	return out

func outside_map(p: Vector3) -> bool:
	var def := MapRegistry.active()
	return def != null and p.is_finite() and (p.x < def.mesh_min.x or p.x > def.mesh_max.x or p.z < def.mesh_min.y or p.z > def.mesh_max.y)

func on_ground(id: int) -> bool:
	var node := packing()
	if node == null:
		return false
	for list: String in ["hats", "carried"]:
		for hat: Dictionary in node.get(list):
			if int(hat.id) == id:
				return true
	return false

func log_key(entry: Dictionary) -> String:
	var at: Vector3 = entry.get("at", Vector3.ZERO)
	return "t%.2f a%.3f (%.1f,%.1f) %s" % [float(entry.get("start", 0.0)), float(entry.get("angle", 0.0)), at.x, at.z, str(entry.get("took", false))]

# ---- 1 and 2 a theft, one thief at a time --------------------------------------------------------------------

func section_theft(spots: Array) -> void:
	AccessSettings.reduced_motion = false
	await stage(spots, 77)
	var seen := await watch(2, 70.0)
	var log_now := thefts()
	var took := log_now.filter(func(e: Dictionary) -> bool: return e.took)
	var reach: float = (seen.reach as Array).min() if not (seen.reach as Array).is_empty() else INF
	var worst_reach: float = (seen.reach as Array).max() if not (seen.reach as Array).is_empty() else INF
	check("a theft: the gull reaches the hat (its body passes %.2f m from it at worst, limit %.1f) in %d flights" % [worst_reach, REACH_M, log_now.size()],
		log_now.size() >= 2 and took.size() == log_now.size() and worst_reach <= REACH_M, "closest %.2f m" % reach)
	check("the hat hangs under the gull from the snatch to the end (%d frames carried, %d too far)" % [seen.hung, seen.far],
		seen.hung > 60 and seen.far == 0)
	var outs: Array = log_now.map(func(e: Dictionary) -> bool: return outside_map(e.out))
	check("each flight ends outside the map's mesh with its hat", not outs.is_empty() and outs.all(func(o: bool) -> bool: return o), str(log_now.map(func(e: Dictionary) -> Vector3: return e.out)))
	var gone := log_now.filter(func(e: Dictionary) -> bool: return not on_ground(int(e.hat)))
	check("a stolen hat is gone from the ground for good (%d of %d)" % [gone.size(), log_now.size()], log_now.size() >= 2 and gone.size() == log_now.size())
	var dives: Array = seen.diag
	check("it swoops: each flight dives (%s frames move level and down at once, at least %d)" % [str(dives), MIN_DIVE_FRAMES],
		not dives.is_empty() and dives.all(func(d: int) -> bool: return d >= MIN_DIVE_FRAMES))
	var overlap := 0
	for i in range(1, log_now.size()):
		if float(log_now[i].start) < float(log_now[i - 1].end):
			overlap += 1
	check("at most one thief at a time (most flying at once %d; overlapping flights %d)" % [seen.most_flying, overlap],
		seen.most_flying == 1 and overlap == 0 and log_now.size() >= 2)
	var avg := mean(seen.update_us)
	metric("charm_gull_update_us", avg)
	check("the gull's update takes %.0f us a frame on average while it flies (budget %.0f)" % [avg, UPDATE_BUDGET_US],
		not (seen.update_us as Array).is_empty() and avg <= UPDATE_BUDGET_US)

# ---- 3 and 4 seeded; reduced motion -----------------------------------------------------------------------

func section_seeded(spots: Array) -> void:
	AccessSettings.reduced_motion = true
	var logs: Array = []
	var shapes: Array = []
	for seed_value in [99, 99, 5]:
		await stage(spots, seed_value)
		shapes.append(await watch(1, 60.0))
		logs.append(thefts().map(log_key))
	AccessSettings.reduced_motion = false
	check("seeded: the same seed and the same hats give the same theft log", not logs[0].is_empty() and logs[0] == logs[1], "%s vs %s" % [str(logs[0]), str(logs[1])])
	check("seeded: another seed gives another theft log", not logs[2].is_empty() and logs[2] != logs[0], str(logs[2]))
	var corners := -1
	var roll := 0.0
	for shape: Dictionary in shapes:
		for d: int in shape.diag:
			corners = maxi(corners, d)
		roll = maxf(roll, float(shape.max_roll))
	check("reduced motion: no swoop (%d frames move level and up or down at once; corners allowed %d) and no sway (roll %.3f)" % [corners, MAX_CORNER_FRAMES, roll],
		corners >= 0 and corners <= MAX_CORNER_FRAMES and roll < 0.01)
	var seen: Dictionary = shapes[2] # the last run: its log is the one still held
	var entry: Dictionary = thefts()[0] if not thefts().is_empty() else {}
	check("reduced motion: the gull still takes the hat off the map (reach %s m, took %s)" % [str(seen.reach), str(entry.get("took", false))],
		not entry.is_empty() and entry.took and float((seen.reach as Array).max()) <= REACH_M and outside_map(entry.out) and not on_ground(int(entry.hat)))

# ---- 5 the frame cost per device class ------------------------------------------------------------------------

func section_cost(spots: Array) -> void:
	for kind in DeviceClass.NAMES.size():
		DeviceClass.current = kind as DeviceClass.Kind
		await stage(spots, 31 + kind)
		var waited := 0
		while not flying() and waited < 360:
			await frames(1)
			waited += 1
		var worst := 0
		var was_flying := flying()
		var blues: Array = team_units(BaseCharacter.Team.BLUE)
		var reds: Array = team_units(BaseCharacter.Team.RED)
		for i in 10:
			var victim: BaseCharacter = (reds if i % 2 == 0 else blues)[i % 4 + 1]
			ko(victim)
			for f in 6:
				await frames(1)
				var draw := 0
				for node in [packing(), _gull]:
					if node:
						draw += int((node.call("frame_cost") as Dictionary).draw)
				worst = maxi(worst, draw)
			revive(victim)
			await frames(1)
		check("%s: the jokes draw %d draw calls at most with the gull flying through a KO storm (budget %d)" % [DeviceClass.NAMES[kind], worst, DRAW_BUDGET[kind]],
			was_flying and flying() and worst <= DRAW_BUDGET[kind] and worst > 0, "flying at the start %s, at the end %s" % [was_flying, flying()])
		if _gull:
			_gull.call("reseed", 1)
	DeviceClass.current = DeviceClass.Kind.DESKTOP

# ---- 6 the match is the same with and without the jokes ------------------------------------------------------

func section_same_match() -> void:
	var runs: Array = []
	var flights := 0
	for jokes: bool in [true, false]:
		CharmLayer.enabled = jokes
		await boot(31)
		await replace_player_with_bot()
		var gull := get_first_node_in_group("hat_gull")
		if gull:
			gull.set("chance", 1.0)
		var kills: Array = []
		gm.unit_killed.connect(func(victim: BaseCharacter, killer: BaseCharacter, _h: bool) -> void:
			kills.append("%.3f %s>%s" % [gm.match_time, killer.character_name if killer else "-", victim.character_name]))
		var started := 0
		var was := false
		for f in int(SAME_MATCH_SECONDS * 60.0):
			await frames(1)
			var now := gull != null and str(gull.get("state")) == "fly"
			if now and not was:
				started += 1
			was = now
		if jokes:
			flights = started
		runs.append({"kills": kills, "tickets": [gm.blue_tickets, gm.red_tickets]})
		await unboot()
	CharmLayer.enabled = true
	var a: Dictionary = runs[0]
	var b: Dictionary = runs[1]
	var first := -1
	for i in mini(a.kills.size(), b.kills.size()):
		if a.kills[i] != b.kills[i]:
			first = i
			break
	check("the match is the same with the jokes on (%d gull flights) and off: %d and %d KOs, tickets %s and %s" % [flights, a.kills.size(), b.kills.size(), str(a.tickets), str(b.tickets)],
		flights >= 1 and a.kills.size() >= 3 and a.kills == b.kills and a.tickets == b.tickets,
		"first different KO: %s vs %s" % [a.kills[first] if first >= 0 else "-", b.kills[first] if first >= 0 else "-"])
