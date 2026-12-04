extends "res://tests/lib/test_case.gd"
# Lane tools (role wave, 2026-12-02): the F and E tools the design owner picked for Boarder, Cook and Sapper, one case a pick.
# Every case fails on the base build (890e213) and prints what decided it.
#   part=grapnel   g1 flat roomy tops off the walking map, g2 the top aimed at, g3 the bots' 15 m rule, R7 the landing
#                  stagger; coverage bars a map (the sampling of tools/rolecheck/grapnel_cover.gd: navmesh spots on a
#                  2 m grid, 8 bearings x pitch 0/+20 from the eye 1.4 m; a spot counts when 1 of its 16 throws works;
#                  weighted flag 3 / route 2 / other 1); and the walk off every accepted top
#   part=barge     b1 a hit staggers 0.6 s, b2 a hit shoves the foe out of a flag ring and pauses his side's capture 2 s
#   part=keg       m1 the 2.5 m trigger (and T-4: no one-shot), m2 the 10 m lob, contract 3 arm_now(), the bot's place
#   part=sandbags  a1 on the flag ring's edge facing the nearest seen foe (in or near a ring), else in front as before;
#                  a2 the 1.6 m wall with its firing slit, nobody hops it; a3 a mate bot reloads behind it
#   part=stew      t1 the landing burst, t2 the ring's 25 % guard, t3 the field kitchen by a mate's wall
#   part=stagger   contract 2: KitAbilities.stagger(unit, seconds)
#   maps=cove,lighthouse,fog_harbour (default: all three)
# New rules are called by name through the script (has_static), so the suite runs on the base and FAILS with numbers.

const EYE := 1.4
const BEARINGS := 8
const PITCHES: Array[float] = [0.0, 20.0]
const GRID := 2.0
const FLAG_EXTRA := 4.0
const ROUTE_WIDTH := 6.0
const WEIGHT := {"flag": 3.0, "route": 2.0, "other": 1.0}
## BRIEF item 1: the weighted share of spots with a throw that works, a map; and the share at the flag zones
const COVER_BAR := {&"cove": 0.40, &"lighthouse": 0.45, &"fog_harbour": 0.70}
const FLAG_BAR := 0.65
## A walk off a top may take this long (360 frames: a 6.5 m drop and a few metres of roof)
const WALK_FRAMES := 360
const KA := "res://scripts/roles/kit_abilities.gd"
const GRAPNEL := "res://scripts/roles/grapnel.gd"

var p: Player = null
var def: MapDef = null
var nav_map: RID
## the accepted throws of the map now booted: {feet, origin, dir, land, onto (the ray met a top), nav (landing on the navmesh)}
var throws: Array = []

func run() -> void:
	timeout_sec = 850.0
	var part: String = arg("part", "all")
	var maps: String = arg("maps", "cove,lighthouse,fog_harbour")
	if part == "all" or part.contains("grapnel"):
		for id in maps.split(","):
			await grapnel_map(StringName(id))
	if part == "all" or part.contains("stagger"):
		await stagger()
	if part == "all" or part.contains("barge"):
		await barge()
	if part == "all" or part.contains("keg"):
		await keg()
	if part == "all" or part.contains("sandbags"):
		await sandbags()
	if part == "all" or part.contains("stew"):
		await stew()
	MapRegistry.reset()

## Seconds of stagger left on a unit (0 on a tree without the rule)
func stag(u: BaseCharacter) -> float:
	var v: Variant = Roles.state(u).get(&"stagger_left")
	return float(v) if v != null else 0.0

func has_static(path: String, method: String) -> bool:
	for m: Dictionary in (load(path) as GDScript).get_script_method_list():
		if m.name == method:
			return true
	return false

func up(map_id: StringName) -> void:
	MapRegistry.select(map_id)
	await boot(1)
	def = MapRegistry.active()
	await freeze_ai()
	p = player()
	nav_map = p.get_world_3d().navigation_map
	for i in 120:
		if NavigationServer3D.map_get_iteration_id(nav_map) > 0 and not NavigationServer3D.map_get_regions(nav_map).is_empty():
			break
		await physics_frame

# ---- 1. grapnel -------------------------------------------------------------------------------------------------

func grapnel_map(map_id: StringName) -> void:
	await up(map_id)
	if not check("%s: the map is up with its navmesh (the navmesh rule ran, not its staged pass)" % map_id, def.id == map_id and not NavigationServer3D.map_get_regions(nav_map).is_empty(), "active %s" % def.id):
		await unboot()
		return
	Roles.assign(p, &"boarder")
	var home := p.global_position
	var out := sample()
	var w: float = out.weighted
	var fl: float = out.flag
	print("GCOVER %s spots %d (flag %d route %d other %d) weighted %.1f%% flag %.1f%% route %.1f%% other %.1f%% | throws ok %d: on a top off the navmesh %d, on a top on it %d, over a wall %d, aimed at the top %d" % [
		map_id, out.spots, out.n.flag, out.n.route, out.n.other, 100 * w, 100 * fl, 100 * float(out.route), 100 * float(out.other), throws.size(), out.off_nav, out.on_nav_top, out.over, out.onto])
	check("grapnel %s: a throw works from >= %.0f %% of the places a player stands (weighted flag 3 / route 2 / other 1; base 1.2 / 3.8 / 6.1 %%)" % [map_id, 100 * float(COVER_BAR[map_id])],
		w >= float(COVER_BAR[map_id]), "%.1f %% of %d spots" % [100 * w, out.spots])
	check("grapnel %s: ... and from >= %.0f %% of the spots at the flag zones (ring + 4 m)" % [map_id, 100 * FLAG_BAR], fl >= FLAG_BAR, "%.1f %% of %d flag spots" % [100 * fl, out.n.flag])
	check("grapnel %s g1: throws end ON a top off the walking map (a roof, a wall's crown; base: none on any map)" % map_id, int(out.off_nav) > 0, "%d of %d accepted throws" % [out.off_nav, throws.size()])
	check("grapnel %s g2: throws aimed AT a top hook it (the ray met a flat surface 1.0-6.5 m up; base: refused, 'floor_hit')" % map_id, int(out.onto) > 0 or int(out.onto_rays) == 0, "%d accepted; %d rays met a level top%s" % [out.onto, out.onto_rays, " (the sample of this map holds none: its roofs are level boxes no ray from below meets, or pitched 34 deg where no body stands; the real pull g2 on the Cove proves the rule)" if int(out.onto_rays) == 0 else ""])
	posts(map_id)
	bots_stay_on_nav(map_id)
	walk_off(map_id)
	if map_id == &"cove":
		await real_pull(home)
		await bot_rule()
	await unboot()

## The coverage sample. Fills `throws`; returns the shares.
func sample() -> Dictionary:
	throws.clear()
	var routes := _routes()
	var share := {"flag": [0, 0], "route": [0, 0], "other": [0, 0]}
	var off_nav := 0
	var on_nav_top := 0
	var over := 0
	var onto := 0
	var onto_rays := 0 # rays of the sample that meet a LEVEL surface MIN_RISE..MAX_RISE up (what g2 can hook at all)
	var spots := _spots()
	var space := p.get_world_3d().direct_space_state
	for feet: Vector3 in spots:
		var cls := _class(feet, routes)
		p.global_position = feet
		var origin := feet + Vector3(0.0, EYE, 0.0)
		var ok := 0
		for b in BEARINGS:
			var a := TAU * b / BEARINGS
			for pitch in PITCHES:
				var pr := deg_to_rad(pitch)
				var dir := Vector3(cos(pr) * sin(a), sin(pr), -cos(pr) * cos(a)).normalized()
				var path := Grapnel.plan(p, origin, dir)
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + dir * Grapnel.RANGE, ShotSkin.unit_mask()))
				var is_onto: bool = not hit.is_empty() and (hit.normal as Vector3).y > 0.7
				var rise: float = (hit.position as Vector3).y - feet.y if is_onto else 0.0
				onto_rays += int(is_onto and (hit.normal as Vector3).y >= 0.95 and rise >= Grapnel.MIN_RISE and rise <= Grapnel.MAX_RISE) # level: a pitched roof (Fog: 34 deg) is no top to stand on
				if path.is_empty():
					continue
				ok += 1
				var land: Vector3 = path.back()
				var nav := Grapnel.walkable(p, land)
				var is_top := land.y - feet.y >= Grapnel.MIN_RISE - 0.3
				throws.append({"feet": feet, "origin": origin, "dir": dir, "land": land, "onto": is_onto, "nav": nav, "top": is_top})
				onto += int(is_onto)
				if is_top and not nav:
					off_nav += 1
				elif is_top:
					on_nav_top += 1
				else:
					over += 1
		share[cls][0] += int(ok > 0)
		share[cls][1] += 1
	var w_ok := 0.0
	var w_n := 0.0
	for c: String in share:
		w_ok += float(WEIGHT[c]) * share[c][0]
		w_n += float(WEIGHT[c]) * share[c][1]
	return {"spots": spots.size(), "weighted": w_ok / maxf(1.0, w_n), "flag": _frac(share.flag), "route": _frac(share.route), "other": _frac(share.other),
		"n": {"flag": share.flag[1], "route": share.route[1], "other": share.other[1]}, "off_nav": off_nav, "on_nav_top": on_nav_top, "over": over, "onto": onto, "onto_rays": onto_rays}

## g1 "roomy": no accepted top is a post (a cypress's crown, a statue's head): the suite's own rays find floor 0.9 m
## both ways along one of four axes under every off-navmesh landing
func posts(map_id: StringName) -> void:
	var world := p.get_world_3d()
	var bad := {}
	var n := 0
	for t: Dictionary in throws:
		if not t.top or t.nav:
			continue
		n += 1
		var land: Vector3 = t.land
		var runs := false
		for i in 4:
			var axis := Vector3(cos(PI * 0.25 * i), 0.0, sin(PI * 0.25 * i)) * 0.9
			var a: Variant = RoleTools.ground(world, land + axis, 0.4, 0.5)
			var b: Variant = RoleTools.ground(world, land - axis, 0.4, 0.5)
			if a != null and b != null and absf((a as Vector3).y - land.y) <= 0.25 and absf((b as Vector3).y - land.y) <= 0.25:
				runs = true
				break
		if not runs:
			var under := world.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(land + Vector3(0.0, 0.3, 0.0), land - Vector3(0.0, 0.5, 0.0), ShotSkin.unit_mask()))
			var who := "?" if under.is_empty() else str((under.collider as Node).name)
			bad[who] = int(bad.get(who, 0)) + 1
	check("grapnel %s g1: no top is a post (under every landing off the walking map the floor runs on 0.9 m both ways along an axis; before the rule the Cove's cypress crowns took 169 throws: the body stood in the cone)" % map_id,
		n > 0 and bad.is_empty(), "%d landings off the navmesh, on a post: %s" % [n, str(bad)])

## g1: a bot's throw (nav_only) never ends off the navmesh: bots cannot path on a roof
func bots_stay_on_nav(map_id: StringName) -> void:
	var asked := 0
	var off := 0
	var kept := 0
	var g := load(GRAPNEL) as GDScript
	var have := has_static(GRAPNEL, "standable") # the base's plan() takes no nav_only
	for t: Dictionary in throws:
		p.global_position = t.feet
		var path: Array = g.call("plan", p, t.origin, t.dir, true) if have else g.call("plan", p, t.origin, t.dir)
		asked += 1
		if path.is_empty():
			continue
		kept += 1
		off += int(not Grapnel.walkable(p, path.back()))
	check("grapnel %s g1: a bot's throw never ends off the navmesh (of the throws a player has, a bot keeps only landings it can walk on)" % map_id,
		asked > 0 and off == 0 and kept < asked, "%d player throws, a bot keeps %d, off the navmesh %d" % [asked, kept, off])

## BRIEF item 1: a player on an off-navmesh top can always get down and never gets stuck or falls through. From every
## accepted top off the navmesh (one a 0.5 m cell) the body walks back the way the hook came (toward where the throw
## started), jumping when it stops; it must stand on the navmesh within WALK_FRAMES and never drop under the map.
## Then the same top is left in the 8 compass bearings: wherever the body ends off the navmesh (another roof, a slot
## between two houses), that place is tried again in 8 bearings: a place no bearing leaves is a pocket.
func walk_off(map_id: StringName) -> void:
	var tops := {}
	for t: Dictionary in throws:
		if t.top and not t.nav:
			var key := Vector3i((t.land as Vector3) * 2.0)
			if not tops.has(key):
				tops[key] = t
	var floor_y := INF
	for t: Dictionary in throws:
		floor_y = minf(floor_y, (t.feet as Vector3).y)
	var back_fail: Array = []
	var roundabout: Array = [] # tops the straight way back does not leave in 6 s, left in another bearing within 4 s
	var fell := 0
	var ends := {} # off-navmesh places a body came to rest on, leaving a top in some bearing
	var t0 := Time.get_ticks_msec()
	for key: Vector3i in tops:
		var t: Dictionary = tops[key]
		var land: Vector3 = t.land
		var back: Vector3 = (t.feet as Vector3) - land
		var r := _walk(land, Vector3(back.x, 0.0, back.z).normalized(), WALK_FRAMES)
		if r.min_y < floor_y - 3.0:
			fell += 1
		var other_way := -1
		for b in 8:
			var a := TAU * b / 8.0
			var e := _walk(land, Vector3(sin(a), 0.0, -cos(a)), 240)
			if e.min_y < floor_y - 3.0:
				fell += 1
			if e.nav and other_way < 0:
				other_way = b * 45
			if not e.nav and e.floor:
				var k2 := Vector3i((e.end as Vector3) * 2.0)
				if not tops.has(k2):
					ends[k2] = e.end
		if not r.nav and other_way < 0:
			back_fail.append("%s (from %s) -> %s" % [str(land.snapped(Vector3.ONE * 0.1)), str((t.feet as Vector3).snapped(Vector3.ONE * 0.1)), str((r.end as Vector3).snapped(Vector3.ONE * 0.1))])
		elif not r.nav:
			roundabout.append("%s (from %s) stops at %s, down at bearing %d" % [str(land.snapped(Vector3.ONE * 0.1)), str((t.feet as Vector3).snapped(Vector3.ONE * 0.1)), str((r.end as Vector3).snapped(Vector3.ONE * 0.1)), other_way])
	var pockets: Array = []
	for k2: Vector3i in ends:
		var from: Vector3 = ends[k2]
		var free := false
		for b in 8:
			var a := TAU * b / 8.0
			if _walk(from, Vector3(sin(a), 0.0, -cos(a)), WALK_FRAMES).nav:
				free = true
				break
		if not free:
			pockets.append(str(from.snapped(Vector3.ONE * 0.1)))
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	for line: String in roundabout:
		print("GWALK %s roundabout %s" % [map_id, line])
	print("GWALK %s tops %d (0.5 m cells), walked back %d ok (%d of them in another bearing), other resting places off the navmesh %d, pockets %d, fell under the map %d, %.0f s" % [
		map_id, tops.size(), tops.size() - back_fail.size(), roundabout.size(), ends.size(), pockets.size(), fell, secs])
	check("grapnel %s: from every accepted top off the navmesh the body gets down onto the navmesh: the way it came within %.0f s, or in one of 8 bearings within 4 s" % [map_id, WALK_FRAMES / 60.0],
		tops.size() > 0 and back_fail.is_empty(), "%d tops: %d the way they came, %d in another bearing, %d fail: %s" % [tops.size(), tops.size() - back_fail.size() - roundabout.size(), roundabout.size(), back_fail.size(), "; ".join(back_fail.slice(0, 5))])
	check("grapnel %s: no top leads into a pocket (every off-navmesh place a body rests on after leaving a top in any of 8 bearings can be left again) and nothing falls under the map" % map_id,
		tops.size() > 0 and pockets.is_empty() and fell == 0, "%d resting places, pockets %d: %s; fell %d" % [ends.size(), pockets.size(), "; ".join(pockets.slice(0, 5)), fell])

## Walks the player's body from `from` along `dir` (flat) with a jump whenever it stops, until it stands on the
## navmesh or `steps` frames passed. {nav, end, min_y, floor}
func _walk(from: Vector3, dir: Vector3, steps: int) -> Dictionary:
	p.global_position = from + Vector3(0.0, 0.02, 0.0)
	p.velocity = Vector3.ZERO
	var min_y := from.y
	var still := 0
	var last := p.global_position
	for i in steps:
		p.step_movement(dir * BaseCharacter.RUN_SPEED, TICK)
		var at := p.global_position
		min_y = minf(min_y, at.y)
		if p.is_on_floor() and Grapnel.walkable(p, at):
			return {"nav": true, "end": at, "min_y": min_y, "floor": true}
		if Vector2(at.x - last.x, at.z - last.z).length() < 0.02:
			still += 1
			if still % 12 == 4:
				p.request_jump()
		else:
			still = 0
		last = at
	return {"nav": false, "end": p.global_position, "min_y": min_y, "floor": p.is_on_floor()}

## A real pull on the Cove: g1 (a wall aimed at, the landing off the navmesh), g2 (the top aimed at) and R7 (a foe
## within 2 m of the landing is staggered 0.6 s; one 3 m away is not)
func real_pull(home: Vector3) -> void:
	var g1: Dictionary = {}
	var g2: Dictionary = {}
	for t: Dictionary in throws:
		if t.top and not t.nav and not t.onto and g1.is_empty():
			g1 = t
		if t.top and t.onto and g2.is_empty():
			g2 = t
	var theirs: Array = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)
	var near_foe: BaseCharacter = theirs[0]
	var far_foe: BaseCharacter = theirs[1]
	for pair: Array in [["g1: aimed at a wall, the pull ends standing ON its top, off the walking map", g1, true], ["g2: aimed at the top itself, the pull ends on the point aimed at", g2, false]]:
		var t: Dictionary = pair[1]
		if not check("grapnel cove %s: the sample holds such a throw" % (pair[0] as String).left(2), not t.is_empty()):
			continue
		var state := Roles.state(p)
		state.tool_cooldown = 0.0
		state.pull = null
		p.global_position = t.feet
		p.velocity = Vector3.ZERO
		var land: Vector3 = t.land
		var with_foes: bool = pair[2]
		if with_foes: # R7: one foe 1.5 m from the landing (on the same top or beside it), one 3 m away
			near_foe.global_position = land + Vector3(1.5, 0.0, 0.0)
			far_foe.global_position = land + Vector3(-3.0, 0.0, 0.0)
		await frames(2)
		var used := state.use_tool(t.origin, t.dir)
		var took := 0
		while state.pull != null and took < 180:
			await physics_frame
			took += 1
		var s_near := stag(near_foe) if with_foes else 0.0
		var s_far := stag(far_foe) if with_foes else 0.0
		var arrive := p.global_position
		var drift := 0.0
		for i in 60: # a second on top: it stands, it does not slide off or sink in
			p.step_movement(Vector3.ZERO, TICK)
			await physics_frame
		drift = p.global_position.distance_to(land)
		check("grapnel cove %s" % pair[0], used and took > 0 and took < 180 and arrive.distance_to(land) < 0.3 and drift < 0.4 and p.is_on_floor() and land.y - (t.feet as Vector3).y >= 1.0,
			"used %s, %.2f s, from %s to %s (rise %.1f m), arrived %.2f m off, after 1 s %.2f m off, on floor %s, landing on navmesh %s" % [used, took / 60.0,
			str((t.feet as Vector3).snapped(Vector3.ONE * 0.1)), str(land.snapped(Vector3.ONE * 0.1)), land.y - (t.feet as Vector3).y, arrive.distance_to(land), drift, p.is_on_floor(), t.nav])
		if with_foes:
			check("grapnel R7: a foe within 2 m of where the pull ends is staggered 0.6 s; a foe 3 m away is not", absf(s_near - 0.6) < 0.05 and s_far == 0.0,
				"foe at 1.5 m: stagger %.2f s; foe at 3.0 m: %.2f s" % [s_near, s_far])
	near_foe.global_position = home + Vector3(0.0, -200.0, 0.0)
	far_foe.global_position = home + Vector3(8.0, -200.0, 0.0)
	p.global_position = home

## g3: a bot hooks only when the landing is within 15 m of the flag it goes for (and on the navmesh). The Cove's
## navmesh throws along the line to a flag are tried from every sampled spot; one whose landing is farther than 15 m
## from the flag (the base used it: 3 m nearer was enough) must not be thrown, one within 15 m must.
func bot_rule() -> void:
	var bot: BaseCharacter = null
	for u: BaseCharacter in team_units(p.team):
		if u != p and brain_of(u) != null:
			bot = u
			break
	var brain := brain_of(bot)
	var state := Roles.assign(bot, &"boarder")
	var far: Dictionary = {}
	var close: Dictionary = {}
	for feet: Vector3 in _spots(): # every place of the sample, aimed at each flag (the base accepts few throws: its 58 hold none toward a flag)
		if not far.is_empty() and not close.is_empty():
			break
		for f: CapturePoint in flags():
			var to := f.global_position - feet
			var flat := Vector3(to.x, 0.0, to.z)
			if flat.length() > RoleBot.BOARDER_FLAG_RANGE or flat.length() < RoleBot.BOARDER_GAIN * 2.0:
				continue
			bot.global_position = feet
			var path := Grapnel.plan(bot, RoleTools.eye(bot), flat.normalized())
			if path.is_empty() or not Grapnel.walkable(bot, path.back()):
				continue
			var land: Vector3 = path.back()
			var left := Vector2(f.global_position.x - land.x, f.global_position.z - land.z).length()
			if left > flat.length() - RoleBot.BOARDER_GAIN:
				continue
			if left > 15.5 and far.is_empty():
				far = {"feet": feet, "flag": f, "left": left}
			elif left < 14.5 and close.is_empty():
				close = {"feet": feet, "flag": f, "left": left}
	var results: Array = []
	for c: Dictionary in [far, close]:
		if c.is_empty():
			results.append(null)
			continue
		bot.global_position = c.feet
		bot.velocity = Vector3.ZERO
		for i in 90: # down onto the floor (a navmesh point floats up to 0.4 m over it)
			bot.step_movement(Vector3.ZERO, TICK)
			if bot.is_on_floor():
				break
		state.tool_cooldown = 0.0
		state.pull = null
		brain.current_state = BotBrain.State.NAVIGATE
		brain.target_flag = c.flag
		brain._route = [c.flag.global_position] # T-12: the walk ends at the flag (a hook toward it is the way on); an empty route means no hook
		var before := state.tool_uses
		print("GBOT at %s: on floor %s, dead %s, cooldown %.1f, stagger %.1f, plan %d points, is_bot %s" % [str((c.feet as Vector3).snapped(Vector3.ONE * 0.1)), bot.is_on_floor(), bot.health_component.is_dead, state.tool_cooldown, stag(bot),
			Grapnel.plan(bot, RoleTools.eye(bot), Vector3(c.flag.global_position.x - bot.global_position.x, 0.0, c.flag.global_position.z - bot.global_position.z).normalized()).size(), BotTag.is_bot(bot)])
		RoleBot._boarder(brain, state)
		results.append(state.tool_uses > before)
		state.pull = null
	print("GBOT far %s close %s" % [str(far.get("left", "none")), str(close.get("left", "none"))])
	check("grapnel g3: a Boarder bot does not hook when the landing is over 15 m from its flag (the base hooked there: 3 m nearer was enough), and hooks when it is within 15 m",
		results[0] == false and results[1] == true, "landing %.1f m from the flag: hooked %s; landing %.1f m: hooked %s" % [float(far.get("left", -1.0)), str(results[0]), float(close.get("left", -1.0)), str(results[1])])
	bot.global_position = Vector3(0.0, -200.0, 30.0)

# ---- contract 2: stagger ------------------------------------------------------------------------------------------

func stagger() -> void:
	await up(&"cove")
	var theirs: Array = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)
	var foe: BaseCharacter = theirs[0]
	var st := Roles.assign(p, &"cook")
	var spot := p.global_position
	for i in 30: # on the floor, and hurt: the stew pot and the bandage would both work
		p.step_movement(Vector3.ZERO, TICK)
		await physics_frame
	p.health_component.current_hp = p.health_component.max_hp - 30.0
	var have := has_static(KA, "stagger") and has_static(KA, "staggered")
	if not check("stagger: KitAbilities.stagger(unit, seconds) and KitAbilities.staggered(unit) exist (contract 2)", have):
		await unboot()
		return
	var ka := load(KA) as GDScript
	# not staggered: the weapon fires (the subject of the next check runs)
	var eye := RoleTools.eye(p)
	var aim := (foe.global_position + Vector3(0.0, 1.0, 0.0) - eye).normalized()
	var ammo0: int = p.current_weapon.current_ammo
	p.fire_weapon(eye, aim)
	var fired_free: int = ammo0 - p.current_weapon.current_ammo
	p.current_weapon.fire_cooldown = 0.0
	ka.call("stagger", p, 0.6)
	var on0: bool = ka.call("staggered", p)
	var ammo1: int = p.current_weapon.current_ammo
	var shot: Dictionary = p.fire_weapon(eye, aim)
	var fired_stag: int = ammo1 - p.current_weapon.current_ammo
	st.tool_cooldown = 0.0
	st.gadget_cooldown = 0.0
	st.moment_charge = st.role.moment.charge
	var f_used := st.use_tool(eye, -p.global_basis.z)
	var e_used := st.use_gadget(eye, -p.global_basis.z)
	var q_used := st.use_moment(eye, -p.global_basis.z)
	check("stagger: a staggered unit cannot fire (no round leaves the magazine) and cannot use F, E or Q; none of them is spent",
		fired_free == 1 and on0 and fired_stag == 0 and not shot.get("hit", false) and not f_used and not e_used and not q_used and st.tool_cooldown == 0.0 and st.gadget_cooldown == 0.0 and st.moment_ready(),
		"free: %d round fired; staggered: %d fired, F %s E %s Q %s, Q still full %s" % [fired_free, fired_stag, f_used, e_used, q_used, st.moment_ready()])
	# it still moves
	var from := p.global_position
	for i in 20:
		p.step_movement(Vector3(BaseCharacter.RUN_SPEED, 0.0, 0.0), TICK)
		await physics_frame
	var moved := Vector2(p.global_position.x - from.x, p.global_position.z - from.z).length()
	var mid: bool = ka.call("staggered", p)
	check("stagger: the body still moves (20 frames of run: over 1 m) while it is staggered", moved > 1.0 and mid, "%.2f m, still staggered %s (%.2f s left)" % [moved, mid, stag(p)])
	# the longer of two wins, a shorter one does not cut it; it ends on its own
	ka.call("stagger", p, 0.2)
	var kept := stag(p)
	var frames_left := 0
	while ka.call("staggered", p) and frames_left < 120:
		await physics_frame
		frames_left += 1
	var total := (20 + frames_left) / 60.0
	p.current_weapon.fire_cooldown = 0.0
	var ammo2: int = p.current_weapon.current_ammo
	p.fire_weapon(eye, aim)
	check("stagger: 0.6 s by the unit's own physics clock (a shorter stagger on top does not cut it), then the unit fires and uses its tool again",
		absf(total - 0.6) <= 0.05 and kept > 0.2 and ammo2 - p.current_weapon.current_ammo == 1 and st.use_tool(eye, -p.global_basis.z),
		"ended after %.3f s; after a 0.2 s stagger on top %.2f s were left; fired %d" % [total, kept, ammo2 - p.current_weapon.current_ammo])
	# shown on the body and sent to clients by name; a dead unit takes none; a respawn clears it
	var fx := load("res://scripts/roles/kit/kit_fx.gd") as GDScript
	var kinds: Dictionary = fx.get_script_constant_map().get("KINDS", {})
	var net_kinds: Array = (load("res://scripts/roles/role_net.gd") as GDScript).get_script_constant_map().get("FX_KINDS", [])
	ka.call("stagger", foe, 0.6)
	await frames(2)
	var live: Array = fx.call("live", foe, &"stagger") if kinds.has(&"stagger") else [false, false]
	check("stagger: it shows on the unit (KitFx kind 'stagger': stars, a wobble, a word) and rides EV_FX by name (RoleNet.FX_KINDS, R-1)",
		kinds.has(&"stagger") and net_kinds.has(&"stagger") and (live[0] or fx.call("draws")), "KitFx kind %s, FX_KINDS index %d, effect timer running %s" % [kinds.has(&"stagger"), net_kinds.find(&"stagger"), str(live)])
	ka.call("stagger", p, 5.0)
	st._on_respawned()
	check("stagger: a respawn clears it", not ka.call("staggered", p), "%.2f s left" % stag(p))
	# T-1 (main's ruling): a net client gets the own unit's stagger as an EV_FX mark; its own prediction then fires no
	# round either (no flash, recoil or sound for a shot the server refuses), and fires again once the mark ran out
	var ev := {"type": int((load("res://scripts/roles/role_net.gd") as GDScript).get_script_constant_map().get("EV_FX", 105)), "id": 9000001, "unit": 0, "kind": net_kinds.find(&"stagger"), "seconds": 0.6}
	RoleNet.on_event({0: p}, ev)
	await physics_frame
	p.current_weapon.fire_cooldown = 0.0
	var ammo3: int = p.current_weapon.current_ammo
	p.fire_weapon(eye, aim)
	var c_fired: int = ammo3 - p.current_weapon.current_ammo
	await sim_seconds(0.7)
	p.current_weapon.fire_cooldown = 0.0
	var ammo4: int = p.current_weapon.current_ammo
	p.fire_weapon(eye, aim)
	var c_after: int = ammo4 - p.current_weapon.current_ammo
	check("stagger T-1: a client whose own unit gets the 'stagger' mark (EV_FX, 0.6 s) fires no round of its own (no flash, recoil or sound); 0.7 s on it fires again",
		c_fired == 0 and c_after == 1, "under the mark: %d fired; after it: %d fired" % [c_fired, c_after])
	p.global_position = spot
	await unboot()

# ---- 3. shoulder barge (b1 the stagger, b2 out of the flag ring + the capture pause) -------------------------------

## One barge of the player along `dir` at a foe standing `foe_off` from the flag's centre. Returns what the foe took.
func _barge_at(f: CapturePoint, foe: BaseCharacter, foe_off: Vector3, dir: Vector3) -> Dictionary:
	var st := Roles.state(p)
	var c := f.global_position
	foe.global_position = Vector3(c.x, c.y + 0.3, c.z) + foe_off
	foe.velocity = Vector3.ZERO
	p.global_position = foe.global_position - dir * 3.0
	p.velocity = Vector3.ZERO
	Roles.state(foe).set(&"stagger_left", 0.0)
	for i in 20: # both on the floor, the zone has counted them
		p.step_movement(Vector3.ZERO, TICK)
		foe.step_movement(Vector3.ZERO, TICK)
		await physics_frame
	var side := CapturePoint.owner_for_team(foe.team)
	var in_before := f.occupants_of(side).has(foe)
	var from := foe.global_position
	var hp := foe.health_component.current_hp
	st.gadget_cooldown = 0.0
	var used := st.use_gadget(RoleTools.eye(p), dir)
	var took := 0
	while st.barge != null and took < 60:
		await physics_frame
		took += 1
	var hit := hp - foe.health_component.current_hp
	var s0 := stag(foe)
	foe.current_weapon.fire_cooldown = 0.0
	var ammo: int = foe.current_weapon.current_ammo
	foe.fire_weapon(RoleTools.eye(foe), -dir)
	var fired: int = ammo - foe.current_weapon.current_ammo
	var s_frames := 0
	for i in 60: # the knock runs out; the foe stands where it ends; the stagger is timed
		foe.step_movement(Vector3.ZERO, TICK)
		await physics_frame
		if stag(foe) > 0.0:
			s_frames += 1
	var q := foe.global_position - c
	return {"used": used, "hit": hit, "stagger": s0, "stagger_s": s_frames / 60.0, "fired": fired, "in_before": in_before, "in_after": f.occupants_of(side).has(foe),
		"moved": Vector2(foe.global_position.x - from.x, foe.global_position.z - from.z).length(), "off": Vector2(q.x, q.z).length(), "side": side}

func barge() -> void:
	await up(&"cove")
	var theirs: Array = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)
	var foe: BaseCharacter = theirs[0]
	var mate: BaseCharacter = theirs[1]
	var home := p.global_position
	Roles.assign(p, &"boarder")
	for u: BaseCharacter in theirs:
		u.global_position += Vector3(0.0, -200.0, 0.0)
	# the roomiest ring of the map: the shove needs open ground to show its length
	var best: CapturePoint = null
	var best_free := -1
	var space := p.get_world_3d().direct_space_state
	for f: CapturePoint in flags():
		var free := 0
		for b in 16:
			var d := Vector3.FORWARD.rotated(Vector3.UP, TAU * b / 16.0)
			var from: Vector3 = f.global_position + Vector3(0.0, 1.0, 0.0)
			if space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + d * 10.0, ShotSkin.unit_mask())).is_empty():
				free += 1
		if free > best_free:
			best_free = free
			best = f
	var f := best
	var out := Vector3.RIGHT
	for b in 16: # a bearing that is open from the centre to 10 m, both ways (the second barge runs through the centre)
		var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * b / 16.0)
		var from: Vector3 = f.global_position + Vector3(0.0, 1.0, 0.0)
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + d * 10.0, ShotSkin.unit_mask())).is_empty() and space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from - d * 10.0, ShotSkin.unit_mask())).is_empty():
			out = d
			break
	# b1 + b2, the plain case: the foe 2 m from the centre, the barge points outward (the base's 4 m knock leaves him at 6 m, inside)
	var r: Dictionary = await _barge_at(f, foe, out * 2.0, out)
	check("barge b1: a hit staggers the foe 0.6 s (he cannot fire; base: no stagger) and still does its 15 damage",
		r.used and is_equal_approx(r.hit, 15.0) and absf(r.stagger - 0.6) < 0.05 and absf(r.stagger_s - 0.6) < 0.06 and r.fired == 0,
		"used %s, damage %.0f, stagger at the hit %.2f s, it lasted %.2f s, rounds the foe fired in it: %d" % [r.used, r.hit, r.stagger, r.stagger_s, r.fired])
	check("barge b2: a foe hit inside a flag ring (%s, 2 m from its centre) ends outside it (the ring is %.1f m; base: knocked 4 m, still inside)" % [f.point_id, CapturePoint.CAPTURE_RADIUS],
		r.in_before and not r.in_after and r.off > CapturePoint.CAPTURE_RADIUS, "in the ring before %s, after %s; shoved %.1f m, now %.1f m from the centre" % [r.in_before, r.in_after, r.moved, r.off])
	# his side's capture stands still for 2 s, then runs again: a mate of his stands in the ring alone
	var side: int = r.side
	p.global_position = home
	mate.global_position = f.global_position + Vector3(0.0, 0.3, 0.0) - out * 1.0
	mate.velocity = Vector3.ZERO
	f.capture_progress = 0.0
	f.current_owner = CapturePoint.OwnerTeam.NEUTRAL
	var spent := 0 # frames since the hit that the zone did not run (the zone is frozen in this suite: it is stepped by hand)
	for i in 12:
		mate.step_movement(Vector3.ZERO, TICK)
		await physics_frame
	var alone := f.occupants_of(side).has(mate) and f.occupants_of(side).size() == 1 and f.occupants_of(CapturePoint.owner_for_team(p.team)).is_empty()
	var prog: Array[float] = []
	for i in 150: # 2.5 s of the zone's own clock
		f._process(TICK)
		spent += 1
		if i == 59 or i == 114 or i == 149:
			prog.append(absf(f.capture_progress))
	check("barge b2: his side's capture of that flag stands still for 2 s after the hit, then runs again (a mate of his alone in the ring; base: it runs at once)",
		alone and prog[0] == 0.0 and prog[1] == 0.0 and prog[2] > 2.0, "mate alone in the ring %s; progress after 1.0 s %.1f, after 1.9 s %.1f, after 2.5 s %.1f (of 100)" % [alone, prog[0], prog[1], prog[2]])
	# the other side is not paused, and a barge outside any ring is the plain 4 m knock
	var other: int = CapturePoint.owner_for_team(p.team)
	var paused_other: float = float(f.get(&"team_pause")[other]) if f.get(&"team_pause") != null else 0.0
	mate.global_position += Vector3(0.0, -200.0, 0.0)
	var far: Vector3 = out * (CapturePoint.CAPTURE_RADIUS + 6.0)
	var r2: Dictionary = await _barge_at(f, foe, far, out)
	check("barge: outside a ring the hit is the plain knock (4 m) with the stagger; the barger's own side is never paused",
		r2.used and not r2.in_before and absf(r2.moved - 4.0) < 0.6 and absf(r2.stagger - 0.6) < 0.05 and paused_other == 0.0,
		"knocked %.1f m, stagger %.2f s, the barger's side paused %.1f s" % [r2.moved, r2.stagger, paused_other])
	# a barge that points INTO the ring still gets him out: the shove turns (45 or 90 degrees), never through the whole ring
	var r3: Dictionary = await _barge_at(f, foe, -out * 5.0, out)
	check("barge b2: a barge that points through the centre (the foe 5 m on the near side) still shoves him out, by a turn of the shove (at most %.1f m)" % 8.5,
		r3.in_before and not r3.in_after and r3.moved <= 8.6, "in the ring before %s, after %s; shoved %.1f m, now %.1f m from the centre" % [r3.in_before, r3.in_after, r3.moved, r3.off])
	p.global_position = home
	await unboot()

# ---- 4. keg mine (m1 the 2.5 m trigger, m2 the lob, contract 3 arm_now, where a bot throws it) -----------------------

## The roomiest flag ring of the map and a bearing that is open 10 m both ways from its centre: [flag, bearing]
func _open_ring() -> Array:
	var space := p.get_world_3d().direct_space_state
	var best: CapturePoint = null
	var best_out := Vector3.RIGHT
	var best_free := -1
	for f: CapturePoint in flags():
		var from: Vector3 = f.global_position + Vector3(0.0, 1.0, 0.0)
		var free := 0
		var out := Vector3.ZERO
		for b in 16:
			var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * b / 16.0)
			if space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + d * 10.0, ShotSkin.unit_mask())).is_empty():
				free += 1
				if out == Vector3.ZERO and space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from - d * 10.0, ShotSkin.unit_mask())).is_empty():
					out = d
		if out != Vector3.ZERO and free > best_free:
			best_free = free
			best = f
			best_out = out
	return [best, best_out]

func _put(u: BaseCharacter, at: Vector3) -> void:
	u.global_position = at + Vector3(0.0, 0.3, 0.0)
	u.velocity = Vector3.ZERO
	for i in 20:
		u.step_movement(Vector3.ZERO, TICK)
		await physics_frame

## The live keg `u` set (untyped: a keg that went off is freed), or null
func _keg_of(u: BaseCharacter):
	for k in get_nodes_in_group(KitAbilities.MINE_GROUP):
		if k.get_meta(&"placed_by", null) == u and not k.is_queued_for_deletion() and not (k as KegMine).spent:
			return k
	return null

func _keg_live(k) -> bool:
	return is_instance_valid(k) and not k.is_queued_for_deletion() and not (k as KegMine).spent

func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func keg() -> void:
	await up(&"cove")
	var theirs: Array = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)
	var foe: BaseCharacter = theirs[0]
	var home := p.global_position
	for u: BaseCharacter in theirs:
		u.global_position += Vector3(0.0, -200.0, 0.0)
	var ring := _open_ring()
	var f: CapturePoint = ring[0]
	var out: Vector3 = ring[1]
	var c := f.global_position
	var st := Roles.assign(p, &"sapper")
	# m1: set at the feet (the crosshair straight down), armed; a foe 3.2 m off does nothing, a foe 2.2 m off sets it off
	await _put(p, c)
	st.gadget_cooldown = 0.0
	var used := st.use_gadget(RoleTools.eye(p), Vector3.DOWN)
	await physics_frame
	var k = _keg_of(p)
	var at_feet := k != null and _flat(k.global_position, p.global_position) < 0.3
	var spot: Vector3 = k.global_position if k != null else c
	await _put(foe, spot + out * 3.2)
	for i in 100: # 1.67 s: the 1.5 s fuse ran out
		await physics_frame
	var far_ok := _keg_live(k)
	var hp := foe.health_component.current_hp
	await _put(foe, spot + out * 2.2)
	var gone := not _keg_live(k)
	var took := hp - foe.health_component.current_hp
	var lowest: float = RoleCombat.MIN_HEALTH
	check("keg m1: a foe on foot within 2.5 m sets it off (at 3.2 m: nothing; at 2.2 m: it blows; base: 1 m), and it one-shots no role (T-4: its damage against the lowest role health)",
		used and at_feet and far_ok and gone and is_equal_approx(took, KegMine.BLAST_DAMAGE) and KegMine.BLAST_DAMAGE < lowest,
		"set at the feet %s; armed with the foe at 3.2 m: still there %s; foe at 2.2 m: blew %s, foe -%.0f HP; keg damage %.0f against the lowest role health %.0f" % [at_feet, far_ok, gone, took, KegMine.BLAST_DAMAGE, lowest])
	if _keg_live(k):
		(k as KegMine).blow()
	foe.global_position = home + Vector3(0.0, -200.0, 0.0)
	foe.health_component.current_hp = foe.health_component.max_hp
	# m2: the lob. Level crosshair over open ground: it lands 10 m on, on an arc; the crosshair on the ground 4 m on: there
	await _put(p, c - out * 5.0)
	var ground_y := p.global_position.y
	st.gadget_cooldown = 0.0
	st.use_gadget(RoleTools.eye(p), out)
	await physics_frame
	k = _keg_of(p)
	var top := -INF
	var flight := 0
	var longest := 0.0
	for i in 90:
		if k == null or not _keg_live(k):
			break
		top = maxf(top, k.global_position.y - ground_y)
		longest = maxf(longest, _flat(k.global_position, p.global_position))
		if k.get(&"flying") == true:
			flight = i + 1
		await physics_frame
	var land10: float = _flat(k.global_position, p.global_position) if _keg_live(k) else -1.0
	var rest_y: float = k.global_position.y - ground_y if _keg_live(k) else -99.0
	st.gadget_cooldown = 0.0
	st.use_gadget(RoleTools.eye(p), (p.global_position + out * 4.0 + Vector3(0.0, 0.05, 0.0) - RoleTools.eye(p)).normalized())
	for i in 60:
		await physics_frame
	k = _keg_of(p)
	var land4: float = _flat(k.global_position, p.global_position) if k != null else -1.0
	check("keg m2: the Sapper lobs it where the crosshair points, at most 10 m, on an arc (level crosshair: 10 m on; crosshair on the ground 4 m on: there; base: set at the feet)",
		absf(land10 - 10.0) < 0.4 and longest <= 10.05 and top > 1.8 and absf(rest_y) < 0.3 and flight > 20 and flight < 60 and absf(land4 - 4.0) < 0.5,
		"level: landed %.1f m on (never past %.1f m), top of the arc %.1f m over the ground, %.2f s in the air, at rest %.2f m over the ground; aimed 4 m on: landed %.1f m on" % [land10, longest, top, flight / 60.0, rest_y, land4])
	# contract 3: arm_now() on every keg of the group; a keg armed in the air goes off when it lands, not before
	st.gadget_cooldown = 0.0
	st.use_gadget(RoleTools.eye(p), out)
	await physics_frame
	k = _keg_of(p)
	var has: bool = k != null and k.has_method(&"arm_now") and get_nodes_in_group(KitAbilities.MINE_GROUP).all(func(n: Node) -> bool: return n.has_method(&"arm_now"))
	if has:
		k.call(&"arm_now")
	var armed_at_once: bool = has and (k as KegMine).armed
	foe.global_position = p.global_position + out * 9.0 + Vector3(0.0, 0.3, 0.0) # 1 m short of the landing: the keg passes within 2.5 m of him in the air
	foe.velocity = Vector3.ZERO
	var blew_at := -1
	var blew_far := -1.0
	var last := Vector3.ZERO
	for i in 120:
		if not _keg_live(k):
			blew_at = i
			break
		last = k.global_position
		foe.step_movement(Vector3.ZERO, TICK)
		await physics_frame
	blew_far = _flat(last, p.global_position)
	check("keg contract 3: every node of group kit_keg_mines has arm_now(); a lobbed keg armed at once goes off the moment it lands by a foe (before its 1.5 s fuse), never in the air (base: no arm_now)",
		has and armed_at_once and blew_at > 20 and blew_at < 60 and absf(blew_far - 10.0) < 0.4,
		"arm_now on every keg %s, armed at once %s; it blew %.2f s after the throw, %.1f m on (the landing is 10 m on, the foe stood at 9 m)" % [has, armed_at_once, blew_at / 60.0, blew_far])
	foe.global_position = home + Vector3(0.0, -200.0, 0.0)
	p.global_position = home + Vector3(0.0, -200.0, 8.0)
	# the bot (T-2): the edge of its flag's ring on the side of the foe it fights, else the foe camp's side
	var bot: BaseCharacter = null
	for u: BaseCharacter in team_units(p.team):
		if u != p and brain_of(u) != null:
			bot = u
			break
	var brain := brain_of(bot)
	var bs := Roles.assign(bot, &"sapper")
	var camp: Vector3 = gm.base_position(foe.team) - c
	camp.y = 0.0
	var sides: Array = [-out, camp.normalized()]
	var got: Array = []
	for n in 2:
		await _put(bot, c)
		if n == 0:
			foe.global_position = c + sides[0] * 9.5 + Vector3(0.0, 0.3, 0.0)
		else:
			foe.global_position = home + Vector3(0.0, -200.0, 0.0)
		brain.current_state = BotBrain.State.HOLD_ZONE
		brain.target_flag = f
		brain.current_target = foe if n == 0 else null
		bs.gadget_cooldown = 0.0
		RoleBot._kit(brain, bs)
		for i in 70:
			await physics_frame
		var bk = _keg_of(bot)
		var q: Vector3 = (bk.global_position - c) if bk != null else Vector3.ZERO
		q.y = 0.0
		got.append({"none": bk == null, "far": q.length(), "turn": rad_to_deg(q.normalized().angle_to(sides[n])) if q.length() > 0.1 else 180.0})
		if bk != null:
			(bk as KegMine).life_left = 0.01
	# 2026-12-03: the keg gate (KegLob.bot_ready, ef1ed11) stays, so with no foe known within KegLob.GATE_M the bot lobs
	# nothing (was: the foe camp's side). Restore the old arm only if the gate A/B rejects the gate.
	var no_foe_none: bool = got[1].none if KegLob.gate_on else (got[1].far > 5.5 and got[1].far < 8.5 and got[1].turn < 20.0)
	check("keg, the bot: a Sapper bot on its flag throws the keg to the ring's edge (%.1f m from the centre) on the side of the foe it fights, and with no foe known within %.0f m it lobs none (base: at its feet)" % [CapturePoint.CAPTURE_RADIUS, KegLob.GATE_M],
		got[0].far > 5.5 and got[0].far < 8.5 and got[0].turn < 20.0 and no_foe_none,
		"foe side: %.1f m from the centre, %.0f deg off the foe's bearing; no foe: %s" % [got[0].far, got[0].turn, "no keg" if got[1].none else "a keg %.1f m from the centre, %.0f deg off the camp's bearing" % [got[1].far, got[1].turn]])
	bot.global_position = home + Vector3(0.0, -200.0, 16.0)
	p.global_position = home
	await unboot()

# ---- 5. sandbags (a1 the ring's edge) ---------------------------------------------------------------------------------

## One wall set by `p` standing at `feet`, looking along `look`: {used, far (m from the flag's centre), turn (deg off
## `want`), face (deg between the wall's front and `want`), ahead (m from the Sapper), look (deg off his look)}
func _wall(st: RoleState, c: Vector3, feet: Vector3, looks: Array, want: Vector3) -> Dictionary:
	await _put(p, feet)
	var look: Vector3 = looks[0]
	for l: Vector3 in looks: # the first look the wall has room along (so the base sets its wall too, and fails on where it stands)
		if Sandbags.fit(p, l) != null:
			look = l
			break
	st.tool_cooldown = 0.0
	for w in get_nodes_in_group(Sandbags.GROUP):
		w.get_parent().remove_child(w)
		w.queue_free()
	var used := st.use_tool(RoleTools.eye(p), look)
	await physics_frame
	var walls := get_nodes_in_group(Sandbags.GROUP)
	if not used or walls.is_empty():
		return {"used": false, "far": -1.0, "turn": 180.0, "face": 180.0, "ahead": -1.0, "look": 180.0, "looked": rad_to_deg(look.angle_to(want))}
	var wall := walls[0] as Node3D
	var q := wall.global_position - c
	q.y = 0.0
	var from_p := wall.global_position - p.global_position
	from_p.y = 0.0
	var front := -wall.global_basis.z
	return {"used": true, "far": q.length(), "turn": rad_to_deg(q.normalized().angle_to(want)), "face": rad_to_deg(front.angle_to(want)),
		"ahead": from_p.length(), "look": rad_to_deg(from_p.normalized().angle_to(look)), "looked": rad_to_deg(look.angle_to(want))}

func sandbags() -> void:
	await up(&"cove")
	await _t6()
	var theirs: Array = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)
	var foe: BaseCharacter = theirs[0]
	var home := p.global_position
	for u: BaseCharacter in characters():
		if u != p:
			u.global_position += Vector3(0.0, -200.0, 0.0)
	var ring := _open_ring()
	var f: CapturePoint = ring[0]
	var out: Vector3 = ring[1]
	var c := f.global_position
	var st := Roles.assign(p, &"sapper")
	var across: Array = []
	for deg: float in [90.0, -90.0, 60.0, -60.0, 120.0, -120.0, 150.0, -150.0]:
		across.append(out.rotated(Vector3.UP, deg_to_rad(deg)))
	# in the ring, a foe seen 9.5 m out along the open bearing, the Sapper looks across it: the wall stands on the edge, facing the foe
	await _put(foe, c + out * 9.5)
	var a: Dictionary = await _wall(st, c, c + out * 2.0, across, out)
	# near the ring (2.5 m outside it, the far side), the same foe seen through the ring
	var b: Dictionary = await _wall(st, c, c - out * 10.0, across, out)
	check("sandbags a1: the Sapper in a flag ring (%s) who sees a foe sets the wall on the ring's edge (%.1f m from the centre) facing that foe, wherever he looks; near the ring (2.5 m outside) the same (base: 1.4 m in front of him, across his look)" % [f.point_id, CapturePoint.CAPTURE_RADIUS],
		a.used and a.far > 5.4 and a.far < 7.6 and a.turn < 8.0 and a.face < 8.0 and b.used and b.far > 5.4 and b.far < 7.6 and b.turn < 8.0 and b.face < 8.0,
		"in the ring (he looks %.0f deg off the foe, set %s): %.1f m from the centre, %.0f deg off the foe's bearing, its front %.0f deg off it (%.1f m from the Sapper); near the ring (looks %.0f deg off, set %s): %.1f m, %.0f deg, front %.0f deg (%.1f m from the Sapper)" % [a.looked, a.used, a.far, a.turn, a.face, a.ahead, b.looked, b.used, b.far, b.turn, b.face, b.ahead])
	# no foe seen in the ring, and a foe seen far from any ring: in front of him, across his look (as before)
	foe.global_position = home + Vector3(0.0, -200.0, 0.0)
	var n: Dictionary = await _wall(st, c, c + out * 2.0, [out], out)
	await _put(p, home)
	var fwd := -p.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var near_flag := INF
	for g: CapturePoint in flags():
		near_flag = minf(near_flag, _flat(g.global_position, home))
	await _put(foe, home + fwd * 6.0)
	var h: Dictionary = await _wall(st, c, home, [fwd], fwd)
	var sees := has_static("res://scripts/roles/sandbags.gd", "ring_edge")
	check("sandbags a1: with no foe seen, or far from every ring (the camp, %.0f m from the nearest flag, a foe 6 m in front), the wall stands 1.4 m in front of him across his look (as before; the rule exists: %s)" % [near_flag, sees],
		sees and n.used and absf(n.ahead - Sandbags.AHEAD) < 0.2 and n.look < 5.0 and h.used and absf(h.ahead - Sandbags.AHEAD) < 0.2 and h.look < 5.0 and near_flag > CapturePoint.CAPTURE_RADIUS + 4.0,
		"in the ring, no foe: %.1f m in front, %.0f deg off his look; in the camp: %.1f m in front, %.0f deg off his look" % [n.ahead, n.look, h.ahead, h.look])
	foe.global_position = home + Vector3(0.0, -200.0, 0.0)
	if h.used:
		await _a2(get_nodes_in_group(Sandbags.GROUP)[0] as Node3D, home, fwd)
		await _a3(get_nodes_in_group(Sandbags.GROUP)[0] as Node3D, home, fwd, foe)
	p.global_position = home
	await unboot()

## A const of Sandbags by name (a tree without it: `otherwise`; the base has no slit, and naming the const would not parse there)
func _slit(name: String, otherwise: float) -> float:
	var consts: Dictionary = (load("res://scripts/roles/sandbags.gd") as GDScript).get_script_constant_map()
	return float(consts[name]) if consts.has(name) else otherwise

## T-6 a (20:28): the slit sits where the guns are. The round's ray starts at ShotLine.gun_point (the
## skin's weapon mount, turned by the yaw only): its height over the feet for both teams' models, every role, standing
## and fully crouched; the slit is the lowest - 0.10 m to the highest + 0.10 m
func _t6() -> void:
	var lo := INF
	var hi := -INF
	var rows: Array = []
	var seen := {}
	for u: BaseCharacter in characters():
		if seen.has(u.team) and u != p:
			continue
		seen[u.team] = true
		for id: StringName in Roles.ORDER:
			Roles.assign(u, id)
			await physics_frame
			var stand := ShotLine.gun_point(u).y - u.global_position.y
			var down := NAN
			if u.has_meta(Moves.META):
				var m := u.get_meta(Moves.META) as Moves
				for i in Crouch.TICKS:
					Crouch.tick(u, m, true)
				if is_equal_approx(Crouch.amount_of(u), 1.0):
					down = ShotLine.gun_point(u).y - u.global_position.y
				for i in Crouch.TICKS * 2:
					Crouch.tick(u, m, false)
			rows.append("%s team %d %s: standing %.3f m, crouched %s" % ["player" if u == p else "bot", u.team, id, stand, ("%.3f m" % down) if not is_nan(down) else "(a bot: no crouch state)"])
			lo = minf(lo, minf(stand, down) if not is_nan(down) else stand)
			hi = maxf(hi, maxf(stand, down) if not is_nan(down) else stand)
	var slit_lo := _slit("SLIT_LO", -1.0)
	var slit_hi := _slit("SLIT_HI", -1.0)
	check("sandbags T-6 a: the slit is cut where the guns are: the gun point's height over the feet (ShotLine.gun_point: both teams' models, every role, standing and crouched) is %.3f-%.3f m, so the slit is %.2f-%.2f m (0.10 m under the lowest to 0.10 m over the highest; T-5 had 0.90-1.20 m)" % [lo, hi, lo - 0.1, hi + 0.1],
		absf(slit_lo - (lo - 0.1)) < 0.005 and absf(slit_hi - (hi + 0.1)) < 0.005, "the wall's slit: %.2f-%.2f m; %s" % [slit_lo, slit_hi, "; ".join(rows)])

## Whether a ray through `wall` (its own space: `x` along it, `y` above its base) stops on it
func _stops(wall: Node3D, x: float, y: float) -> bool:
	var hit := p.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(wall.to_global(Vector3(x, y, -1.0)), wall.to_global(Vector3(x, y, 1.0)), 1))
	return not hit.is_empty() and hit.collider == wall

## a3 (the design owner's pick): a mate bot whose magazine ran dry in a fight by the wall reloads behind it, off its slit, crouched
## and out of the foe's sight (base: the brain's own search, which knows of no wall)
func _a3(wall: Node3D, home: Vector3, fwd: Vector3, foe: BaseCharacter) -> void:
	var mate: BaseCharacter = null
	for u: BaseCharacter in characters():
		if u != p and u.team == p.team:
			mate = u
			break
	var brain := brain_of(mate)
	var back := wall.global_basis.z
	var along := wall.global_basis.x
	await _put(p, home - fwd * 6.0)
	await _put(foe, wall.global_position - back * 4.6)
	await _put(mate, wall.global_position + back * 1.0 + along * 2.2) # by the wall's end: it sees the foe past it
	var want := wall.global_position + back * 0.9 + along * 0.75
	brain.reset()
	brain.current_target = foe
	brain.current_state = BotBrain.State.COMBAT
	brain._note_threat(foe.global_position)
	var sees := brain.has_line_of_sight(foe)
	var w := mate.current_weapon
	w.current_ammo = 0
	w.start_reload()
	var planned := brain._plan_route_to_cover(foe.global_position)
	var goal: Vector3 = brain._route.back() if planned and not brain._route.is_empty() else Vector3.INF
	var off := _flat(goal, want) if planned else -1.0
	brain.current_state = BotBrain.State.TAKE_COVER
	brain._cover_timer = BotBrain.COVER_TIMEOUT
	var crouch := 0.0
	for i in 150:
		w.is_reloading = true
		w.reload_timer = 5.0 # the reload lasts the walk: the cover is what is looked at
		brain._cover_timer = BotBrain.COVER_TIMEOUT
		brain._threat_timer = 5.0
		brain._physics_process(TICK)
		await physics_frame
	crouch = Crouch.amount_of(mate)
	var eye := foe.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0)
	var space := p.get_world_3d().direct_space_state
	var hidden := true
	for y: float in [0.3, 0.7, 1.2]:
		hidden = hidden and not space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, mate.global_position + Vector3(0.0, y, 0.0), 1)).is_empty()
	var local := wall.to_local(mate.global_position)
	check("sandbags a3: a mate bot by the wall's end that sees the foe (%s) and runs dry plans its cover behind the wall, off the slit (the spot 0.9 m behind, 0.75 m along); 2.5 s on it stands there crouched, out of the foe's sight (base: no such rule)" % sees,
		sees and planned and off < 0.3 and _flat(mate.global_position, want) < 0.6 and crouch > 0.5 and hidden and absf(local.x) > 0.3,
		"planned %s, its goal %.2f m from the spot; it ends %.2f m from the spot (%.2f m along the wall, %.2f m behind), crouch %.2f, hidden from the foe's eye %s" % [planned, off, _flat(mate.global_position, want), local.x, local.z, crouch, hidden])
	w.finish_reload()
	brain.reset()
	mate.global_position = home + Vector3(0.0, -200.0, 0.0)
	foe.global_position = home + Vector3(0.0, -200.0, 0.0)

## a2 (the design owner's pick, main's ruling T-5): the wall the camp case just set is 1.6 m high with a window at shot height
## (0.90-1.20 m, 0.6 m wide, in the middle), read by rays through it; and nobody hops it
func _a2(wall: Node3D, home: Vector3, fwd: Vector3) -> void:
	var lo := _slit("SLIT_LO", 0.9) # T-6 a: the slit's band is the gun's (_t6 checks the numbers); the rays follow it
	var hi := _slit("SLIT_HI", 1.2)
	var over := 0 # rays 1.5 m up (above every eye and muzzle, under the wall's top) that stop on the wall, of 5 along it
	for x: float in [-1.0, -0.6, 0.0, 0.6, 1.0]:
		over += int(_stops(wall, x, 1.5))
	var through := 0 # rays through the window that pass, of 9
	for x: float in [-0.2, 0.0, 0.2]:
		for y: float in [lo + 0.05, (lo + hi) * 0.5, hi - 0.05]:
			through += int(not _stops(wall, x, y))
	var mid := (lo + hi) * 0.5
	var frame := 0 # rays just outside the window that stop, of 6: beside it, under it, over it
	for at: Vector2 in [Vector2(-0.4, mid), Vector2(0.4, mid), Vector2(-1.0, mid), Vector2(1.0, mid), Vector2(0.0, lo - 0.1), Vector2(0.0, hi + 0.1)]:
		frame += int(_stops(wall, at.x, at.y))
	check("sandbags a2: the wall is 1.6 m high (5 of 5 rays 1.5 m up stop on it) with a firing slit 0.6 m wide in its middle (9 of 9 rays through it pass, 6 of 6 beside, under and over it stop; base: a 1.1 m box)",
		over == 5 and through == 9 and frame == 6, "the slit %.2f-%.2f m; 1.5 m up: %d of 5 stop; through the slit: %d of 9 pass; round the slit: %d of 6 stop" % [lo, hi, over, through, frame])
	# a mate bot walks into the wall from behind for 1.5 s: on the base it hopped over (RoleLayer), now it stays down and behind
	var mate: BaseCharacter = null
	for u: BaseCharacter in characters():
		if u != p and u.team == p.team:
			mate = u
			break
	await _put(p, home - fwd * 4.0)
	var start := wall.global_position - fwd * 1.3
	await _put(mate, start)
	var top := 0.0
	var along := 0.0
	var floor_y := mate.global_position.y
	for i in 90:
		mate.step_movement(fwd * BaseCharacter.RUN_SPEED, TICK)
		await physics_frame
		top = maxf(top, mate.global_position.y - floor_y)
		along = maxf(along, absf(wall.to_local(mate.global_position).x))
	var side := wall.to_local(mate.global_position).z # behind the wall is +Z of its own space
	# T-5 / T-9: a body walks round the 1.6 m wall (SandbagRound), so it may end in front, but only past one of its ends
	check("sandbags a2: nobody hops the wall: a mate bot that runs into it for 1.5 s keeps its feet down; it stays behind it or walks round an end (base: it hopped over the 1.1 m wall)",
		top < 0.3 and (side > 0.3 or along > 1.25), "its feet rose %.2f m at most; it ends %.2f m %s the wall's middle line; it went %.2f m along the wall from its middle (an end: 1.20 m)" % [top, absf(side), "behind" if side > 0.0 else "in front of", along])
	mate.global_position = home + Vector3(0.0, -200.0, 0.0)

# ---- the sampling of tools/rolecheck/grapnel_cover.gd ---------------------------------------------------------------

func _spots() -> Array:
	var out: Array = []
	var space := p.get_world_3d().direct_space_state
	var x := -def.play_half_x
	while x <= def.play_half_x:
		var z := def.play_north
		while z <= def.play_south:
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, 80.0, z), Vector3(x, -20.0, z), ShotSkin.unit_mask()))
			if not hit.is_empty() and (hit.normal as Vector3).y >= 0.7:
				var at: Vector3 = hit.position
				var near := NavigationServer3D.map_get_closest_point(nav_map, at)
				if Vector2(near.x - at.x, near.z - at.z).length() < 0.6 and absf(near.y - at.y) < 0.8:
					out.append(near)
			z += GRID
		x += GRID
	return out

func _routes() -> Array:
	var fl := flags()
	fl.sort_custom(func(a, b) -> bool: return a.global_position.x < b.global_position.x)
	var pairs: Array = []
	for i in fl.size() - 1:
		pairs.append([fl[i].global_position, fl[i + 1].global_position])
	for camp: Vector3 in [def.blue_camp, def.red_camp]:
		var best: Vector3 = fl[0].global_position
		for f in fl:
			if f.global_position.distance_to(camp) < best.distance_to(camp):
				best = f.global_position
		pairs.append([camp, best])
	var out: Array = []
	for pair in pairs:
		out.append(NavigationServer3D.map_get_path(nav_map, pair[0], pair[1], true))
	return out

func _class(feet: Vector3, routes: Array) -> String:
	for f in flags():
		var d: Vector3 = f.global_position - feet
		if Vector2(d.x, d.z).length() <= CapturePoint.CAPTURE_RADIUS + FLAG_EXTRA:
			return "flag"
	var at := Vector2(feet.x, feet.z)
	for path: PackedVector3Array in routes:
		for i in path.size() - 1:
			var a := Vector2(path[i].x, path[i].z)
			var b := Vector2(path[i + 1].x, path[i + 1].z)
			if at.distance_to(Geometry2D.get_closest_point_to_segment(at, a, b)) <= ROUTE_WIDTH:
				return "route"
	return "other"

func _frac(pair: Array) -> float:
	return float(pair[0]) / maxi(1, pair[1])

# ---- 5. stew pot ------------------------------------------------------------------------------------------------

## HP lost to one 20 HP hit, from full health
func _hit20(u: BaseCharacter) -> float:
	u.health_component.reset()
	var before: float = u.health_component.current_hp
	u.health_component.take_damage(20.0, false)
	var lost: float = before - u.health_component.current_hp
	u.health_component.reset()
	return lost

## The field kitchens of `team` (by group: the base has no such class)
func _kitchens(team: int) -> Array:
	return get_nodes_in_group(&"role_field_kitchens").filter(func(k: Node) -> bool: return int(k.get(&"team")) == team and not k.is_queued_for_deletion())

## t1 t2 t3 (the design owner's picks, main's ruling T-13): the burst as the pot lands, the ring's guard, the field kitchen
func stew() -> void:
	await up(&"cove")
	var mates: Array = characters().filter(func(u: Node) -> bool: return u != p and (u as BaseCharacter).team == p.team)
	var foe: BaseCharacter = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)[0]
	var park := Vector3(600.0, -200.0, 600.0) # far on the ground plane too: SpawnWaves.is_safe reads x and z only
	for u: BaseCharacter in characters():
		if u != p:
			u.global_position = park
	var ring := _open_ring()
	var c: Vector3 = (ring[0] as CapturePoint).global_position
	var out: Vector3 = ring[1]
	var side := out.cross(Vector3.UP).normalized()
	await _put(p, c)
	p.look_at(p.global_position + out, Vector3.UP)
	var q := p.global_position + p.global_basis.x.normalized() * 0.7 # where the pot lands (StewPot.spot)
	var m5: BaseCharacter = mates[0]
	var m7: BaseCharacter = mates[1]
	await _put(m5, q + out * 5.0)
	await _put(m7, q + out * 7.0)
	await _put(foe, q - out * 3.0)
	var st := Roles.assign(p, &"cook") # first: the role sets the Cook's health
	await frames(1)
	for u: BaseCharacter in [p, m5, m7, foe]:
		u.health_component.reset()
		u.health_component.current_hp = u.health_component.max_hp - 50.0
	var hp0 := {}
	for u: BaseCharacter in [p, m5, m7, foe]:
		hp0[u] = u.health_component.current_hp
	var used := st.use_tool(RoleTools.eye(p), out)
	await frames(3)
	var pots := get_nodes_in_group(&"role_stew_pots")
	var pot: Node3D = pots[0] if not pots.is_empty() else null
	var at := pot.global_position if pot else q
	var gain := func(u: BaseCharacter) -> float: return u.health_component.current_hp - float(hp0[u])
	check("stew t1: the pot's landing gives 30 HP at once to every mate within 6 m, the Cook too, and none to a mate 7 m off or a foe (3 frames after the throw, before the ring's first heal; base: no burst)",
		used and pot != null and is_equal_approx(gain.call(p), 30.0) and is_equal_approx(gain.call(m5), 30.0) and is_equal_approx(gain.call(m7), 0.0) and is_equal_approx(gain.call(foe), 0.0),
		"used %s; the Cook +%.0f (%.1f m), a mate +%.0f (%.1f m), a mate +%.0f (%.1f m), a foe +%.0f (%.1f m)" % [used, gain.call(p), _flat(p.global_position, at), gain.call(m5), _flat(m5.global_position, at), gain.call(m7), _flat(m7.global_position, at), gain.call(foe), _flat(foe.global_position, at)])
	if pot == null:
		await unboot()
		return
	# t2: a mate and a foe in the ring, a mate outside it
	await _put(m5, at + out * 2.0)
	await _put(foe, at - out * 2.0)
	await frames(2)
	var in_mate := _hit20(m5)
	var in_foe := _hit20(foe)
	var out_mate := _hit20(m7)
	await _put(m5, at + out * 7.0 + side * 1.5) # walks out of the ring
	await frames(2)
	var left_mate := _hit20(m5)
	check("stew t2: a mate in the ring loses 15 of a 20 HP hit (25 % less), a foe in it 20, a mate outside 20, the mate who walked out 20 again (base: 20 for all)",
		is_equal_approx(in_mate, 15.0) and is_equal_approx(in_foe, 20.0) and is_equal_approx(out_mate, 20.0) and is_equal_approx(left_mate, 20.0),
		"in the ring: a mate -%.1f, a foe -%.1f; outside: a mate -%.1f; walked out: -%.1f" % [in_mate, in_foe, out_mate, left_mate])
	# t3: a wall of the Cook's team 6 m off opens nothing; 3 m off it opens a kitchen the crew comes back at
	foe.global_position = park
	var wall := Sandbags.new()
	wall.team = p.team
	p.get_parent().add_child(wall)
	var g6: Variant = RoleTools.ground(p.get_world_3d(), at + side * 6.0, 1.5, 1.5)
	wall.global_position = g6 if g6 != null else at + side * 6.0
	await sim_seconds(0.6)
	var far_none := _kitchens(p.team).size()
	var g3: Variant = RoleTools.ground(p.get_world_3d(), at + side * 3.0, 1.5, 1.5)
	wall.global_position = g3 if g3 != null else at + side * 3.0
	await sim_seconds(0.6)
	var near_open := _kitchens(p.team).size()
	var board := ""
	for k: Node in _kitchens(p.team):
		var l := k.get_node_or_null("Sign") as Label3D
		board = l.text if l else ""
	var home := gm.get_team_spawn_position(p.team) as Vector3
	var line := "" # read while the kitchen is safe (with the foe 10 m off the screen rightly says only "Down")
	var path := "res://scripts/roles/field_kitchen.gd"
	if ResourceLoader.exists(path):
		line = str((load(path) as GDScript).call("respawn_text", "Down", p, 5.0))
	await _put(foe, at + out * 10.0)
	var unsafe := gm.get_team_spawn_position(p.team) as Vector3
	foe.global_position = park
	check("stew t3: a pot 3 m from a wall of its team opens a field kitchen (a sign \"FIELD KITCHEN\"), the crew comes back by the pot (within 2 m), the death screen names it; a wall 6 m off opens none; a foe within 15 m: the old place (base: no kitchen)",
		far_none == 0 and near_open == 1 and board == "FIELD KITCHEN" and _flat(home, at) <= 2.0 and _flat(unsafe, at) > 5.0 and line == "Down. Back at the field kitchen in 5",
		"wall 6 m off: %d kitchens; 3 m off: %d (sign \"%s\"); the crew comes back %.1f m from the pot; a foe 10 m off: %.1f m from it; the death line \"%s\"" % [far_none, near_open, board, _flat(home, at), _flat(unsafe, at), line])
	# the pot's 10 s are over: the guard goes with it; the kitchen's 20 s are over: the old place
	await sim_seconds(10.0)
	var gone := get_nodes_in_group(&"role_stew_pots").is_empty()
	await _put(m5, at + out * 2.0)
	var after_pot := _hit20(m5)
	var mid := _kitchens(p.team).size()
	await sim_seconds(10.5)
	var end := _kitchens(p.team).size()
	var late := gm.get_team_spawn_position(p.team) as Vector3
	check("stew t2 t3: after the pot is gone a mate where the ring was loses 20 again; the kitchen outlives the pot and closes after 20 s (the old place again)",
		gone and is_equal_approx(after_pot, 20.0) and mid == 1 and end == 0 and _flat(late, at) > 5.0,
		"pot gone %s: -%.1f; kitchens at 11 s %d, at 21.5 s %d; the crew comes back %.1f m from the pot" % [gone, after_pot, mid, end, _flat(late, at)])
	wall.queue_free()
	await unboot()
