extends "res://tests/lib/test_case.gd"
# Lane rolecheck, measure 1: where the Boarder's grapnel finds a target. Measures only; changes no gameplay file.
#
#   godot --headless --fixed-fps 60 --path . --script tools/rolecheck/grapnel_cover.gd -- map=cove [grid=2]
#
# Stands a unit on every navmesh point of a GRID-metre grid over the play area and throws the hook along 8 bearings at
# two pitches (level, +20 deg) from the eyes (BotBrain.EYE_HEIGHT). Each throw is planned by a copy of Grapnel.plan
# that names the rule which said no (REASONS); the copy runs under the base rules and under the RULE variants below,
# so the coverage of a proposed rule is measured on the same throws. The copy's base verdict is checked against
# Grapnel.plan itself on every throw (a mismatch is a FAIL: the copy then measures nothing).
#
# Each spot is classed by where a player stands: "flag" (inside a flag's ring + 4 m), "route" (within 6 m of the
# navmesh path between neighbouring flags, or from a camp to its nearest flag), "other". The weighted share counts
# flag 3, route 2, other 1.
#
# Prints: GCOVER {json} per map (shares per class and rule, reason counts, the colliders behind the main rejects),
# and writes .runs/look/grapnel_<map>.png: a top-down heat map, base rule left, the best variant right.

const EYE := 1.4 # BotBrain.EYE_HEIGHT: the ray a bot and (about) the crosshair start from
const BEARINGS := 8
const PITCHES: Array[float] = [0.0, 20.0]
const FLAG_EXTRA := 4.0
const ROUTE_WIDTH := 6.0
const WEIGHT := {"flag": 3.0, "route": 2.0, "other": 1.0}

## Why a throw found nothing (or what it found)
const REASONS: Array[String] = [
	"ok_top",            # stands on the top
	"ok_over",           # over a thin wall
	"no_hit",            # nothing within RANGE along the crosshair
	"floor_hit",         # the ray met a floor or a ceiling (|normal.y| > 0.7): e.g. the top of a crate you look at
	"no_top",            # no flat top found above the face (a slope, a sloped roof)
	"too_tall",          # the face still stands MAX_RISE + 0.5 above the feet (a house wall, a cliff): the down ray
	                     # starts inside it and reports the ground (rise_low) or nothing; a level probe names it
	"rise_low",          # the top is less than MIN_RISE above the feet (a step: jump it)
	"rise_high",         # the top is more than MAX_RISE above the feet
	"top_off_nav",       # room on the top, but the top is not on the navmesh (a roof, a crate): refused at once
	"top_path_blocked",  # room on the top, but the capsule cast up and across hits something
	"no_far_face",       # no room on top and no far face within MAX_OVER + radius + 1 (a thick block: a house, a cliff)
	"too_thick",         # a far face, but thicker than MAX_OVER
	"landing_bad",       # over: no ground beyond, too high, no room, or off the navmesh
	"over_path_blocked", # over: the capsule cast hits something
]

## The rule variants measured on the same throws. base = Grapnel as shipped.
##   nav_top/nav_land: the landing must be on the navmesh (false: inside the play area is enough)
##   floor_hook: a ray that meets a flat top MIN_RISE..MAX_RISE above the feet hooks that top (aim at where you go)
const RULES := {
	"base": {"range": 14.0, "max_rise": 6.5, "max_over": 2.5, "nav_top": true, "nav_land": true, "floor_hook": false},
	"floor_hook": {"range": 14.0, "max_rise": 6.5, "max_over": 2.5, "nav_top": true, "nav_land": true, "floor_hook": true},
	"roofs": {"range": 14.0, "max_rise": 6.5, "max_over": 2.5, "nav_top": false, "nav_land": true, "floor_hook": false},
	"roofs_floor_hook": {"range": 14.0, "max_rise": 6.5, "max_over": 2.5, "nav_top": false, "nav_land": true, "floor_hook": true},
	"rise8_over4": {"range": 14.0, "max_rise": 8.0, "max_over": 4.0, "nav_top": true, "nav_land": true, "floor_hook": false},
	"all": {"range": 18.0, "max_rise": 8.0, "max_over": 4.0, "nav_top": false, "nav_land": false, "floor_hook": true},
}

var def: MapDef = null
var unit: BaseCharacter = null

func run() -> void:
	timeout_sec = 1500.0
	var grid: float = arg("grid", 2.0)
	await boot(int(arg("seed", 1)))
	def = MapRegistry.active()
	print("MAP ", def.id)
	await freeze_ai()
	unit = characters()[0] as BaseCharacter
	var nav_map := unit.get_world_3d().navigation_map
	for i in 120:
		if NavigationServer3D.map_get_iteration_id(nav_map) > 0 and not NavigationServer3D.map_get_regions(nav_map).is_empty():
			break
		await physics_frame
	check("the navmesh is up (the walkable rule ran, not its no-navmesh pass)", not NavigationServer3D.map_get_regions(nav_map).is_empty())
	var routes := _routes(nav_map)
	var spots := _spots(nav_map, grid)
	check("the grid found navmesh spots", spots.size() > 200, "%d spots" % spots.size())
	var rule_names: Array = RULES.keys()
	var reasons := {} # rule -> reason -> rays (all spots)
	var ledge_reasons := {} # base: reason -> rays whose face has a top MIN_RISE..MAX_RISE up (a real ledge)
	var colliders := {} # base: reason -> collider label -> rays
	var share := {} # rule -> class -> [spots with a target, spots]
	var ray_share := {} # rule -> [rays ok, rays]
	for r in rule_names:
		reasons[r] = {}
		share[r] = {"flag": [0, 0], "route": [0, 0], "other": [0, 0]}
		ray_share[r] = [0, 0]
	var mismatch := 0
	var compared := 0
	var cells := {} # Vector2i -> {rule: ok rays}
	var t_start := Time.get_ticks_msec()
	for s: Dictionary in spots:
		var feet: Vector3 = s.feet
		var cls := _class(feet, routes)
		unit.global_position = feet
		var origin := feet + Vector3(0.0, EYE, 0.0)
		var cell := {}
		for r in rule_names:
			cell[r] = 0
		for b in BEARINGS:
			var a := TAU * b / BEARINGS
			for p in PITCHES:
				var pr := deg_to_rad(p)
				var dir := Vector3(cos(pr) * sin(a), sin(pr), -cos(pr) * cos(a)).normalized()
				for r in rule_names:
					var out := plan_r(origin, dir, RULES[r])
					var reason: String = out.reason
					reasons[r][reason] = int(reasons[r].get(reason, 0)) + 1
					var ok := reason.begins_with("ok")
					ray_share[r][0] += int(ok)
					ray_share[r][1] += 1
					cell[r] += int(ok)
					if r == "base":
						compared += 1
						if ok == Grapnel.plan(unit, origin, dir).is_empty():
							mismatch += 1
						if out.get("ledge", false):
							ledge_reasons[reason] = int(ledge_reasons.get(reason, 0)) + 1
						var lbl: String = out.get("collider", "")
						if lbl != "" and not ok:
							if not colliders.has(reason):
								colliders[reason] = {}
							colliders[reason][lbl] = int(colliders[reason].get(lbl, 0)) + 1
		for r in rule_names:
			share[r][cls][0] += int(cell[r] > 0)
			share[r][cls][1] += 1
		cells[Vector2i(roundi(feet.x / grid), roundi(feet.z / grid))] = cell
	var secs := (Time.get_ticks_msec() - t_start) / 1000.0
	check("the copy of Grapnel.plan agrees with it on every base throw (else it measures nothing)", mismatch == 0 and compared > 0, "%d of %d differ" % [mismatch, compared])
	# the table
	print("GRAPNEL %s: %d spots (%d flag, %d route, %d other), %d throws a rule, %.0f s" % [def.id, spots.size(),
		share.base.flag[1], share.base.route[1], share.base.other[1], ray_share.base[1], secs])
	print("rule              flag   route  other  all    weighted  rays_ok")
	var best := "base"
	var best_w := -1.0
	var summary := {}
	for r in rule_names:
		var sh: Dictionary = share[r]
		var all_ok: int = sh.flag[0] + sh.route[0] + sh.other[0]
		var all_n: int = sh.flag[1] + sh.route[1] + sh.other[1]
		var w_ok := 0.0
		var w_n := 0.0
		for c in ["flag", "route", "other"]:
			w_ok += WEIGHT[c] * sh[c][0]
			w_n += WEIGHT[c] * sh[c][1]
		var w := w_ok / maxf(1.0, w_n)
		summary[r] = {"flag": _frac(sh.flag), "route": _frac(sh.route), "other": _frac(sh.other), "all": float(all_ok) / maxi(1, all_n),
			"weighted": w, "rays_ok": float(ray_share[r][0]) / maxi(1, ray_share[r][1])}
		print("%-17s %5.1f%% %5.1f%% %5.1f%% %5.1f%% %6.1f%%   %5.2f%%" % [r, 100 * _frac(sh.flag), 100 * _frac(sh.route), 100 * _frac(sh.other),
			100.0 * all_ok / maxi(1, all_n), 100 * w, 100.0 * ray_share[r][0] / maxi(1, ray_share[r][1])])
		if r != "all" and r != "base" and w > best_w:
			best_w = w
			best = r
	print("base reasons (rays): ", _sorted(reasons.base))
	print("base reasons on real ledges (a wall face with a top 1-6.5 m up): ", _sorted(ledge_reasons))
	for reason in colliders:
		print("colliders behind %s: %s" % [reason, str(_sorted(colliders[reason]).slice(0, 8))])
	print("GCOVER " + JSON.stringify({"map": String(def.id), "spots": spots.size(), "summary": summary, "reasons": reasons,
		"ledge_reasons": ledge_reasons, "mismatch": mismatch}))
	_heat(cells, grid, ["base", best])

## Grapnel.plan with every "no" named. rule: one of RULES. {reason, ledge (a real ledge was met), collider}
func plan_r(origin: Vector3, direction: Vector3, rule: Dictionary) -> Dictionary:
	var world := unit.get_world_3d()
	var space := world.direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + direction * float(rule["range"]), ShotSkin.unit_mask()))
	if hit.is_empty():
		return {"reason": "no_hit"}
	var label := _label(hit.collider)
	var feet := unit.global_position
	var radius := Grapnel._radius(unit)
	var height := Grapnel._height(unit)
	var max_rise: float = rule.max_rise
	var normal: Vector3 = hit.normal
	if absf(normal.y) > 0.7:
		var rise := (hit.position as Vector3).y - feet.y
		if rule.floor_hook and normal.y > 0.7 and rise >= Grapnel.MIN_RISE and rise <= max_rise:
			var land := hit.position as Vector3
			if Grapnel._fits(unit, land, radius, height) and _walk(land, rule.nav_top):
				var up: Array[Vector3] = [feet, Vector3(feet.x, land.y + Grapnel.CLEAR, feet.z), land + Vector3(0.0, Grapnel.CLEAR, 0.0), land + Vector3(0.0, 0.02, 0.0)]
				if Grapnel._clear(unit, up, radius, height):
					return {"reason": "ok_top", "collider": label}
		# aiming at the top itself (a crate's lid, a wall's crown): a real ledge the hook refuses
		var lid := normal.y > 0.7 and rise >= Grapnel.MIN_RISE and rise <= max_rise
		return {"reason": "floor_hit", "ledge": lid, "collider": label}
	var n := Vector3(normal.x, 0.0, normal.z).normalized()
	var face: Vector3 = hit.position
	var top_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(face.x, feet.y + max_rise + 1.0, face.z) - n * 0.06, Vector3(face.x, feet.y - 0.5, face.z) - n * 0.06, ShotSkin.unit_mask()))
	var tall := _too_tall(space, face, n, feet.y + max_rise + 0.5)
	if top_hit.is_empty() or (top_hit.normal as Vector3).y < 0.7:
		return {"reason": "too_tall" if tall else "no_top", "collider": label}
	var top: float = (top_hit.position as Vector3).y
	if top - feet.y < Grapnel.MIN_RISE:
		return {"reason": "too_tall" if tall else "rise_low", "collider": label}
	if top - feet.y > max_rise:
		return {"reason": "rise_high", "collider": label}
	var below_lip := Vector3(face.x, feet.y, face.z) + n * (radius + 0.08)
	var lip := Vector3(below_lip.x, top + Grapnel.CLEAR, below_lip.z)
	for depth: float in [radius + 0.2, radius + 0.6]:
		var spot := Vector3(face.x, top, face.z) - n * depth
		var floor_y: Variant = RoleTools.ground(world, spot, 0.4, 0.5)
		if floor_y != null and absf((floor_y as Vector3).y - top) < 0.25 and Grapnel._fits(unit, floor_y as Vector3, radius, height):
			var land := floor_y as Vector3
			if not _walk(land, rule.nav_top):
				return {"reason": "top_off_nav", "ledge": true, "collider": label}
			var path: Array[Vector3] = [feet, lip, Vector3(land.x, top + Grapnel.CLEAR, land.z), land + Vector3(0.0, 0.02, 0.0)]
			return {"reason": "ok_top" if Grapnel._clear(unit, path, radius, height) else "top_path_blocked", "ledge": true, "collider": label}
	var max_over: float = rule.max_over
	var probe_from := Vector3(face.x, top - 0.3, face.z) - n * (max_over + radius + 1.0)
	var far := space.intersect_ray(PhysicsRayQueryParameters3D.create(probe_from, Vector3(face.x, top - 0.3, face.z), ShotSkin.unit_mask()))
	if far.is_empty():
		return {"reason": "no_far_face", "ledge": true, "collider": label}
	var thickness := ((far.position as Vector3) - face).dot(-n)
	if thickness <= 0.0 or thickness > max_over:
		return {"reason": "too_thick", "ledge": true, "collider": label}
	var beyond := Vector3(face.x, top, face.z) - n * (thickness + radius + 0.4)
	var landing: Variant = RoleTools.ground(world, beyond, top - feet.y + 3.0, 0.0)
	if landing == null or (landing as Vector3).y > top - 0.5 or not Grapnel._fits(unit, landing as Vector3, radius, height) or not _walk(landing as Vector3, rule.nav_land):
		return {"reason": "landing_bad", "ledge": true, "collider": label}
	var down := landing as Vector3
	var over: Array[Vector3] = [feet, lip, Vector3(down.x, top + Grapnel.CLEAR, down.z), down + Vector3(0.0, 0.02, 0.0)]
	return {"reason": "ok_over" if Grapnel._clear(unit, over, radius, height) else "over_path_blocked", "ledge": true, "collider": label}

## The wall still stands at height y over the hit point: a level ray from just in front of the face meets it
func _too_tall(space: PhysicsDirectSpaceState3D, face: Vector3, n: Vector3, y: float) -> bool:
	var at := Vector3(face.x, y, face.z)
	return not space.intersect_ray(PhysicsRayQueryParameters3D.create(at + n * 0.6, at - n * 0.3, ShotSkin.unit_mask())).is_empty()

## The landing rule: on the navmesh (Grapnel.walkable), or (nav false) only inside the play area
func _walk(feet: Vector3, nav: bool) -> bool:
	if nav:
		return Grapnel.walkable(unit, feet)
	return absf(feet.x) <= def.play_half_x and feet.z >= def.play_north and feet.z <= def.play_south

## A collider's name with its parent's, digits dropped ("Crate", "House/Roof"): which kind of thing a ray met
func _label(collider: Object) -> String:
	var node := collider as Node
	if node == null:
		return "?"
	var re := RegEx.create_from_string("[0-9@_]+$")
	var own := re.sub(String(node.name), "")
	var parent := re.sub(String(node.get_parent().name), "") if node.get_parent() else ""
	return parent + "/" + own

## Navmesh points on a grid over the play area (one a cell: the highest floor the downward ray meets)
func _spots(nav_map: RID, grid: float) -> Array:
	var out: Array = []
	var space := unit.get_world_3d().direct_space_state
	var x := -def.play_half_x
	while x <= def.play_half_x:
		var z := def.play_north
		while z <= def.play_south:
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, 80.0, z), Vector3(x, -20.0, z), ShotSkin.unit_mask()))
			if not hit.is_empty() and (hit.normal as Vector3).y >= 0.7:
				var at: Vector3 = hit.position
				var near := NavigationServer3D.map_get_closest_point(nav_map, at)
				if Vector2(near.x - at.x, near.z - at.z).length() < 0.6 and absf(near.y - at.y) < 0.8:
					out.append({"feet": near})
			z += grid
		x += grid
	return out

## The navmesh paths a player runs: between flags that are neighbours along x, and from each camp to its nearest flag
func _routes(nav_map: RID) -> Array:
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
	for p in pairs:
		out.append(NavigationServer3D.map_get_path(nav_map, p[0], p[1], true))
	return out

func _class(feet: Vector3, routes: Array) -> String:
	for f in flags():
		var d: Vector3 = f.global_position - feet
		if Vector2(d.x, d.z).length() <= CapturePoint.CAPTURE_RADIUS + FLAG_EXTRA:
			return "flag"
	var p := Vector2(feet.x, feet.z)
	for path: PackedVector3Array in routes:
		for i in path.size() - 1:
			var a := Vector2(path[i].x, path[i].z)
			var b := Vector2(path[i + 1].x, path[i + 1].z)
			if p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) <= ROUTE_WIDTH:
				return "route"
	return "other"

func _frac(pair: Array) -> float:
	return float(pair[0]) / maxi(1, pair[1])

func _sorted(d: Dictionary) -> Array:
	var keys := d.keys()
	keys.sort_custom(func(a, b) -> bool: return d[a] > d[b])
	return keys.map(func(k) -> String: return "%s=%d" % [k, d[k]])

## A top-down heat map per rule, side by side: each cell the share of its 16 throws that found a target
## (dark blue 0, through yellow, to white 50 % and more); grey: no navmesh; flags as red rings.
func _heat(cells: Dictionary, grid: float, rules: Array) -> void:
	var px := 6
	var w := int(ceil(def.play_half_x * 2.0 / grid)) + 1
	var h := int(ceil((def.play_south - def.play_north) / grid)) + 1
	var gap := 12
	var img := Image.create(w * px * rules.size() + gap * (rules.size() - 1), h * px + 18, false, Image.FORMAT_RGB8)
	img.fill(Color(0.12, 0.12, 0.13))
	var throws := BEARINGS * PITCHES.size()
	for k in rules.size():
		var x0 := k * (w * px + gap)
		img.fill_rect(Rect2i(x0, 18, w * px, h * px), Color(0.3, 0.3, 0.3))
		for c: Vector2i in cells:
			var v := float(cells[c][rules[k]]) / throws
			var col := Color(0.05, 0.08, 0.35) if v <= 0.0 else Color(0.1, 0.1, 0.4).lerp(Color(1, 0.85, 0.1), minf(1.0, v / 0.25)) if v < 0.25 else Color(1, 0.85, 0.1).lerp(Color.WHITE, minf(1.0, (v - 0.25) / 0.25))
			var cx := x0 + int((c.x * grid + def.play_half_x) / grid) * px
			var cz := 18 + int((c.y * grid - def.play_north) / grid) * px
			img.fill_rect(Rect2i(cx, cz, px, px), col)
		for f in flags():
			var fx := x0 + int((f.global_position.x + def.play_half_x) / grid * px)
			var fz := 18 + int((f.global_position.z - def.play_north) / grid * px)
			var rr := int(CapturePoint.CAPTURE_RADIUS / grid * px)
			for i in 72:
				var a := TAU * i / 72.0
				var q := Vector2i(fx + int(cos(a) * rr), fz + int(sin(a) * rr))
				if q.x >= x0 and q.x < x0 + w * px and q.y >= 18 and q.y < img.get_height():
					img.fill_rect(Rect2i(q.x - 1, q.y - 1, 2, 2), Color(0.9, 0.15, 0.1))
	var path := "res://.runs/look/grapnel_%s_%s.png" % [def.id, "_vs_".join(rules)]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.runs/look"))
	img.save_png(ProjectSettings.globalize_path(path))
	print("HEATMAP ", ProjectSettings.globalize_path(path))
