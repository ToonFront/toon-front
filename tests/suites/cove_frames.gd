extends "res://tests/lib/test_case.gd"
# Feature covemap (showpiece pillar 3, rubric F1, bar S5): is the Cove a place or an arena? Measured on frames, not on
# a screenshot: tests/lib/frame_probe.gd sends a 64 x 36 grid of rays through each camera and sorts what they meet
# (sky, sea, plain ground, cliff, the map's art).
# The frames:
#   match   100 or more frames of seeded bot matches: every living unit at INSTANTS of SEEDS, the camera where the player's
#           rig would put it behind that unit (2 seeds x 7 instants x 10 units less the dead: about 110)
#   spawn   every unit at the first tick of the first seed: what a player sees when the match starts
#   flag60  for each flag, the spots on a 60 m ring round its landmark where a unit can stand, looking at it
# The bars are the rubric's (docs/fun_rubric.md F1 level 2 and 3, SHOWPIECE_PLAN pillar 3):
#   - the box wall (a cliff that runs straight for over 25 m) in under 5 % of the match frames;
#   - no straight edge over 25 m: the cliff contour and the waterline (an edge is straight while it stays within
#     2 m of a line);
#   - 35 % plain ground or less in 8 of 10 match frames (on a fail it prints the 4 m cells where those frames see bare
#     ground: where dressing goes);
#   - the cliff, its ground and its art, fills at most 40 % of any frame (main's limit for step 4);
#   - S5: 9 of 10 match frames are neither empty nor have the aim blocked;
#   - two landmarks in view in every spawn frame;
#   - each flag has a landmark that reads from 60 m: from 3 of 4 ring spots it spans 4 grid rows (a ninth of the
#     frame's height), fills 0.3 % of the frame and its top stands against the sky.
# 100 frames: a build whose true rate is 87 % fails the 80 % bar in under 3 % of runs (binomial, 100 draws), so a
# pass near the bar is not luck; the frames of one match are not independent, so the suite also prints the rate
# per seed. A match seed can take one of a few courses (thread timing): the bars are rates, not single frames.
#   -- out=/abs/file.json  also writes every frame (camera, numbers) for tools/map_kit/frame_shots.gd

const FrameProbe := preload("res://tests/lib/frame_probe.gd")
const MAP := &"cove"
const SEEDS := [1, 2]
const INSTANTS := [30.0, 55.0, 80.0, 105.0, 130.0, 155.0, 180.0]
const PLAIN_MAX := 0.35
const PLAIN_FRAMES_MIN := 0.8
const WALL_FRAMES_MAX := 0.05
const GOOD_FRAMES_MIN := 0.9
const SPAWN_LANDMARKS := 2
const RING_M := 60.0
const RING_ROWS := 4
const RING_SHARE := 0.003
const RING_SPOTS_MIN := 0.75
const FLAG_LANDMARK_M := 30.0
## The cliff (its ground and its art) fills at most this share of any frame: a wall of rock is not a view
const CLIFF_MAX := 0.4

func run() -> void:
	timeout_sec = 1500.0
	if not MapRegistry.all_ids().has(MAP):
		check("the map %s is in MapRegistry" % MAP, false, "ids %s" % str(MapRegistry.all_ids()))
		return
	MapRegistry.select(MAP)
	var def := MapRegistry.active()
	var straight := FrameProbe.edges(def)
	for key: String in ["cliff", "water"]:
		var e: Dictionary = straight[key]
		print("EDGE %s lines=%d longest_straight=%.1f m at (%.0f, %.0f) straight_over_%d_m=%.0f m" % [key, (e["lines"] as Array).size(), e["longest_m"], e["longest_at"].x, e["longest_at"].y, int(FrameProbe.STRAIGHT_M), e["straight_m"]])
		metric("%s_longest_straight_m" % key, e["longest_m"])
	# the ground past the walls keeps the navigation inside them (CoveMap's two rules, on the mesh's posts)
	var rules := FrameProbe.nav_rules(def, Rect2i(-CoveMap.KEEP_X, CoveMap.KEEP_NORTH, 2 * CoveMap.KEEP_X, CoveMap.KEEP_SOUTH - CoveMap.KEEP_NORTH))
	print("NAVRULE seam_min=%.2f m at %s south_max=%.1f deg at %s" % [rules["seam_min"], str(rules["seam_at"]), rules["south_max_deg"], str(rules["south_at"])])
	check("nav rule 1: every first post past the keep's north, west and east side is %.1f m above or below the keep's edge" % FrameProbe.SEAM_M, rules["seam_min"] >= FrameProbe.SEAM_M,
		"smallest step %.2f m at %s" % [rules["seam_min"], str(rules["seam_at"])])
	check("nav rule 2: the ground south of the keep (beach, groynes) stays under %d degrees" % int(FrameProbe.SOUTH_MAX_DEG), rules["south_max_deg"] < FrameProbe.SOUTH_MAX_DEG,
		"steepest %.1f deg at %s" % [rules["south_max_deg"], str(rules["south_at"])])
	# 1. where the cameras stand: the units of seeded matches
	var shots: Array[Dictionary] = []
	var seeds: Array = SEEDS
	if arg("seeds", "") != "":
		seeds = Array(String(arg("seeds", "")).split(",")).map(func(s: String) -> int: return int(s))
	for s: int in seeds:
		await boot(s)
		await replace_player_with_bot()
		if s == seeds[0]:
			_nav_digest(def)
			_awning_poles(def)
			_flag_mirror(def)
			_take(shots, "spawn", s, 0.0)
		var t := 0.0
		for at: float in INSTANTS:
			await sim_seconds(at - t)
			t = at
			_take(shots, "match", s, at)
		if s != seeds.back():
			await unboot()
	await freeze_ai()
	# 2. the probe: the map's art as ray targets (after the last sim tick: it changes collision layers)
	var map: Node = main_node.get_node("Map")
	# the edge dressing has no collision (layer 0), yet a body on layer 0 still sits in the physics broadphase and
	# reorders a unit's contacts: 16 of them moved seed 1 by 1 mm at t 8.5 s (feature covemap, SIM bisect 2026-11-25).
	# Disabled, they leave the physics space.
	var edge: Node = map.get_node_or_null("Dressing/EdgeDressing")
	var in_space: Array = [] if edge == null else edge.find_children("*", "CollisionObject3D", true, false).filter(func(b: CollisionObject3D) -> bool: return PhysicsServer3D.body_get_space(b.get_rid()).is_valid())
	check("the edge dressing is out of the physics space (disabled: its bodies would reorder the units' contacts)", edge != null and in_space.is_empty(), "%d bodies in the space" % in_space.size() if edge else "no Dressing/EdgeDressing")
	_ground_dressing(map, def)
	var holder := Node3D.new()
	root.add_child(holder)
	var gags_nodes := get_nodes_in_group("world_gags") # lane gags: hidden only for the spot check (a piece stands on its own spot)
	for gags_node in gags_nodes:
		gags_node.visible = false
	var built := FrameProbe.build(map, holder)
	await frames(3)
	var space := root.get_world_3d().direct_space_state
	print("PROBE bodies=%d triangles=%d landmarks=%s" % [built["bodies"], built["triangles"], str(built["landmarks"])])
	check("the probe sees the map's art (over 100 meshes)", int(built["bodies"]) > 100, "%d meshes" % built["bodies"])
	var landmark_names: Array = built["landmarks"]
	_gag_spots(space, def)
	var gag_bodies := 0 # lane gags: the S5 frames below measure the map WITH the gag pieces in it
	for gags_node in gags_nodes:
		gags_node.visible = true
		gag_bodies += int(FrameProbe.build(gags_node, holder)["bodies"])
	await frames(3)
	check("the S5 frames include the world gag pieces (lane gags)", gag_bodies > 0, "%d gag meshes" % gag_bodies)
	# the bounds as the eye reads them, and the mesh's rim
	var read := FrameProbe.bounds_read(space, def)
	var read_detail := PackedStringArray()
	for side: String in read["sides"]:
		var r: Dictionary = read["sides"][side]
		print("READ %s water=%d m rock=%d m art=%d m open=%d m longest_open=%d m at %s worst_10m=%.0f %%" % [side, r["water"], r["rock"], r["art"], r["open"], r["longest_open"], str(r["open_at"]), r["worst_window"] * 100.0])
		read_detail.append("%s %d/%d/%d/%d" % [side, r["water"], r["rock"], r["art"], r["open"]])
	check("the bounds read: no open run over %d m, every %d m at least 70 %% blocked by water, rock or art" % [FrameProbe.READ_OPEN_MAX_M, FrameProbe.READ_WINDOW],
		read["longest_open"] <= FrameProbe.READ_OPEN_MAX_M and read["worst_window"] >= 0.7,
		"longest open %d m, worst 10 m %.0f %%; water/rock/art/open m: %s" % [read["longest_open"], read["worst_window"] * 100.0, ", ".join(read_detail)])
	var rim := FrameProbe.rim(space, def)
	print("RIM high=%.2f north_art=%d of %d gaps %s" % [rim["high"], rim["north_covered"], rim["north_total"], str(rim["north_gaps"])])
	check("no world's end: the mesh's west, east and south rim lies under the sea, and art stands behind its north rim",
		rim["high"] < def.sea_level and rim["north_covered"] == rim["north_total"],
		"rim %.2f m (sea %.2f m); art behind the north rim at %d of %d x, gaps %s" % [rim["high"], def.sea_level, rim["north_covered"], rim["north_total"], str(rim["north_gaps"])])
	# 3. the 60 m rings
	var ring_of := {} # flag short name: the landmark it looks at
	for f: MapFlag in def.flags:
		var lm := _landmark_near(map, f.position)
		ring_of[f.short_name] = "" if lm == null else String(lm.name)
		if lm == null:
			continue
		for spot: Vector3 in _ring(space, def, lm.global_position):
			var eye := spot + Vector3(0.0, 1.6, 0.0)
			shots.append({"kind": "flag60", "name": "flag60_%s_%d_%d" % [f.short_name.to_lower(), roundi(spot.x), roundi(spot.z)], "flag": f.short_name,
				"cam": FrameProbe.looking(eye, lm.global_position + Vector3(0.0, 5.0, 0.0))})
	# 4. measure
	var by_kind := {"match": [], "spawn": [], "flag60": []}
	var dump: Array = []
	var over_cells := {} # 4 m cell: the plain rays that land in it from the match frames over the density bar
	for shot in shots:
		var cam: Transform3D = shot["cam"] if shot.has("cam") else FrameProbe.rig(space, shot["feet"], shot["yaw"])
		var cells := {}
		var fr := FrameProbe.frame(space, def, cam, straight, cells)
		if shot["kind"] == "match" and fr["plain"] > PLAIN_MAX:
			for key: Vector2i in cells:
				over_cells[key] = int(over_cells.get(key, 0)) + cells[key]
		fr["shot"] = shot
		by_kind[shot["kind"]].append(fr)
		print("FRAME %s plain=%.2f sky=%.2f sea=%.2f cliff=%.2f box=%.2f art=%.2f landmarks=%s aim=%.0fm%s%s" % [shot["name"], fr["plain"], fr["sky"], fr["sea"], fr["cliff"], fr["box"], fr["object"],
			str(fr["landmarks_in_view"]), fr["aim_m"], " EMPTY" if fr["empty"] else "", " BLOCKED" if fr["blocked_aim"] else ""])
		if shot["kind"] != "match": # the landmark detail: rays of each, its grid rows, its rays against the sky
			var detail := PackedStringArray()
			for lm: String in fr["landmarks"]:
				detail.append("%s:%d r%s s%d" % [lm, roundi(float(fr["landmarks"][lm]) * FrameProbe.GRID.x * FrameProbe.GRID.y), str(fr["rows"].get(lm, Vector2i.ZERO)), int(fr["skyline"].get(lm, 0))])
			print("  LM %s" % " ".join(detail))
		dump.append({"name": shot["name"], "kind": shot["kind"], "origin": [cam.origin.x, cam.origin.y, cam.origin.z],
			"x": [cam.basis.x.x, cam.basis.x.y, cam.basis.x.z], "y": [cam.basis.y.x, cam.basis.y.y, cam.basis.y.z], "z": [cam.basis.z.x, cam.basis.z.y, cam.basis.z.z],
			"plain": fr["plain"], "box": fr["box"], "art": fr["object"], "landmarks": fr["landmarks_in_view"], "empty": fr["empty"], "blocked": fr["blocked_aim"]})
	if arg("out", "") != "":
		var file := FileAccess.open(String(arg("out", "")), FileAccess.WRITE)
		file.store_string(JSON.stringify({"map": String(MAP), "fov": FrameProbe.VFOV_DEG, "frames": dump}, " "))
		file.close()
	# 5. the bars
	var mf: Array = by_kind["match"]
	check("the suite took 90 or more match frames (%d units x instants less the dead)" % (seeds.size() * INSTANTS.size() * 10), mf.size() >= 45 * seeds.size(), "%d frames" % mf.size())
	if mf.is_empty():
		return
	var plains: Array = mf.map(func(fr: Dictionary) -> float: return fr["plain"])
	plains.sort()
	var plain_ok := mf.filter(func(fr: Dictionary) -> bool: return fr["plain"] <= PLAIN_MAX).size() / float(mf.size())
	var wall := mf.filter(func(fr: Dictionary) -> bool: return fr["wall"]).size() / float(mf.size())
	var empty := mf.filter(func(fr: Dictionary) -> bool: return fr["empty"]).size() / float(mf.size())
	var blocked := mf.filter(func(fr: Dictionary) -> bool: return fr["blocked_aim"]).size() / float(mf.size())
	var good := mf.filter(func(fr: Dictionary) -> bool: return not fr["empty"] and not fr["blocked_aim"]).size() / float(mf.size())
	var seen := mean(mf.map(func(fr: Dictionary) -> float: return float((fr["landmarks_in_view"] as Array).size())))
	for s: int in seeds:
		var own := mf.filter(func(fr: Dictionary) -> bool: return fr["shot"]["seed"] == s)
		if own.is_empty():
			continue
		print("SEED %d frames=%d plain_ok=%.2f wall=%.2f good=%.2f" % [s, own.size(), own.filter(func(fr: Dictionary) -> bool: return fr["plain"] <= PLAIN_MAX).size() / float(own.size()),
			own.filter(func(fr: Dictionary) -> bool: return fr["wall"]).size() / float(own.size()), own.filter(func(fr: Dictionary) -> bool: return not fr["empty"] and not fr["blocked_aim"]).size() / float(own.size())])
	metric("frames", mf.size())
	metric("plain_median", percentile(plains, 0.5))
	metric("plain_p80", percentile(plains, 0.8))
	metric("plain_ok_share", plain_ok)
	metric("wall_frames_share", wall)
	metric("empty_frames_share", empty)
	metric("blocked_aim_share", blocked)
	metric("good_frames_share", good)
	metric("landmarks_in_view_mean", seen)
	metric("art_share_mean", mean(mf.map(func(fr: Dictionary) -> float: return fr["object"])))
	metric("sea_share_mean", mean(mf.map(func(fr: Dictionary) -> float: return fr["sea"])))
	check("no box: the straight wall is in under %d %% of the match frames" % roundi(WALL_FRAMES_MAX * 100.0), wall < WALL_FRAMES_MAX, "in %.0f %% of %d frames" % [wall * 100.0, mf.size()])
	check("no straight cliff edge over %d m" % int(FrameProbe.STRAIGHT_M), straight["cliff"]["longest_m"] <= FrameProbe.STRAIGHT_M, "longest %.1f m" % straight["cliff"]["longest_m"])
	check("no straight waterline over %d m" % int(FrameProbe.STRAIGHT_M), straight["water"]["longest_m"] <= FrameProbe.STRAIGHT_M, "longest %.1f m" % straight["water"]["longest_m"])
	check("density: %d %% plain ground or less in 8 of 10 match frames" % roundi(PLAIN_MAX * 100.0), plain_ok >= PLAIN_FRAMES_MIN, "%.0f %% of frames; median plain %.0f %%, 80th percentile %.0f %%" % [plain_ok * 100.0, percentile(plains, 0.5) * 100.0, percentile(plains, 0.8) * 100.0])
	if plain_ok < PLAIN_FRAMES_MIN:
		var keys := over_cells.keys()
		keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return over_cells[a] > over_cells[b])
		var where := PackedStringArray()
		for k: Vector2i in keys.slice(0, 12):
			where.append("(%d,%d):%d" % [k.x * 4 + 2, k.y * 4 + 2, over_cells[k]])
		print("PLAIN where the frames over the bar see bare ground (4 m cell centre x,z: rays): %s" % " ".join(where))
	var all_frames: Array = mf + by_kind["spawn"] + by_kind["flag60"]
	var cliffiest: Dictionary = all_frames.reduce(func(a: Dictionary, b: Dictionary) -> Dictionary: return a if a["cliff_all"] >= b["cliff_all"] else b)
	metric("cliff_share_max", cliffiest["cliff_all"])
	check("the cliff and its art fill %d %% of a frame or less (%d frames)" % [roundi(CLIFF_MAX * 100.0), all_frames.size()], cliffiest["cliff_all"] <= CLIFF_MAX,
		"%.0f %% in %s" % [cliffiest["cliff_all"] * 100.0, cliffiest["shot"]["name"]])
	check("S5: 9 of 10 match frames are neither empty nor aim-blocked", good >= GOOD_FRAMES_MIN, "%.0f %% good; empty %.0f %%, blocked %.0f %%" % [good * 100.0, empty * 100.0, blocked * 100.0])
	# the spawns
	var sf: Array = by_kind["spawn"]
	var poor: Array = sf.filter(func(fr: Dictionary) -> bool: return (fr["landmarks_in_view"] as Array).size() < SPAWN_LANDMARKS)
	var fewest := 99
	for fr: Dictionary in sf:
		fewest = mini(fewest, (fr["landmarks_in_view"] as Array).size())
	check("the map names its landmarks (3 or more in the group \"landmark\")", landmark_names.size() >= 3, "%d: %s" % [landmark_names.size(), str(landmark_names)])
	check("every spawn frame shows %d landmarks (%d spawn frames)" % [SPAWN_LANDMARKS, sf.size()], sf.size() >= 9 and poor.is_empty(), "%d of %d frames show fewer; the fewest is %d" % [poor.size(), sf.size(), fewest])
	# the flags from 60 m
	for f: MapFlag in def.flags:
		var lm_name: String = ring_of[f.short_name]
		var ring: Array = by_kind["flag60"].filter(func(fr: Dictionary) -> bool: return fr["shot"]["flag"] == f.short_name)
		if lm_name == "" or ring.is_empty():
			check("flag %s has a landmark that reads from %d m" % [f.short_name, int(RING_M)], false, "no landmark within %d m of the flag" % int(FLAG_LANDMARK_M) if lm_name == "" else "no spot to stand on the ring")
			continue
		var reads := 0
		for fr: Dictionary in ring:
			var span: Vector2i = fr["rows"].get(lm_name, Vector2i(0, -1))
			if span.y - span.x + 1 >= RING_ROWS and float(fr["landmarks"].get(lm_name, 0.0)) >= RING_SHARE and int(fr["skyline"].get(lm_name, 0)) >= 1:
				reads += 1
		check("flag %s: %s reads from %d m (3 of 4 ring spots)" % [f.short_name, lm_name, int(RING_M)], reads >= RING_SPOTS_MIN * ring.size(), "%d of %d spots" % [reads, ring.size()])

func _take(shots: Array[Dictionary], kind: String, s: int, at: float) -> void:
	var n := 0
	for c: BaseCharacter in characters():
		if c.health_component.is_dead or not c.is_inside_tree():
			continue
		n += 1
		shots.append({"kind": kind, "name": "%s_s%d_t%03d_%s%02d" % [kind, s, roundi(at), "b" if c.team == BaseCharacter.Team.BLUE else "r", n], "seed": s, "feet": c.global_position, "yaw": c.rotation.y})
	print("TAKE %s seed=%d t=%.0f units=%d" % [kind, s, at, n])
	# the match as bits: every unit's place, facing and health. The map's look must not move a seeded match, so a
	# change to the Cove's edges prints the same numbers here as the build before it.
	var bits := PackedByteArray()
	for c: BaseCharacter in characters():
		bits.append_array(var_to_bytes([c.global_position, c.rotation.y, c.health_component.is_dead]))
	print("SIM seed=%d t=%.0f hash=%d" % [s, at, hash(bits)])

## The nav mesh as numbers: all of it, and the part inside the play rectangle (order-free: its vertices, sorted)
func _nav_digest(def: MapDef) -> void:
	var region: NavigationRegion3D = main_node.get_node("Map/NavigationRegion3D")
	var nav := region.navigation_mesh
	var inner: Array[Vector3i] = []
	for v: Vector3 in nav.get_vertices():
		if absf(v.x) <= def.play_half_x and v.z >= def.play_north and v.z <= def.play_south:
			inner.append(Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0)))
	inner.sort()
	print("NAV vertices=%d polygons=%d hash=%d inner_vertices=%d inner_hash=%d" % [nav.get_vertices().size(), nav.get_polygon_count(), hash(var_to_bytes(nav.get_vertices())), inner.size(), hash(inner)])

## The flat ground dressing (GroundDrape: paving, decks, nets, notices) makes a place only where a person would see a
## reason for it (main's ruling on step 4): every patch lies within ANCHOR_M of a building or stall (a body of the map
## 2 m tall or more on a footprint 1.5 m wide or more, not a palm, boulder or bush), a camp, a road patch (metadata
## kind = "road") or the shore. It is flat: every vertex and instance at most FLAT_M above the ground, and no body.
const ANCHOR_M := 2.0
const FLAT_M := 0.04
static var NOT_BUILT := RegEx.create_from_string("Palm|Cypress|Boulder|Bush|Rock|Driftwood") # nature, not a building
func _ground_dressing(map: Node, def: MapDef) -> void:
	var drapes := map.find_children("*", "GroundDrape", true, false)
	if drapes.is_empty():
		check("the map has ground dressing (GroundDrape)", false, "none")
		return
	var anchors: Array[Array] = [] # [name, Rect2 in xz]
	var region: Node = map.get_node("NavigationRegion3D")
	for b in region.find_children("*", "StaticBody3D", true, false):
		if b.get_parent() is StaticBody3D or b is Terrain or NOT_BUILT.search(String(b.name)) != null:
			continue
		var box := AABB()
		var first := true
		for m in (b as Node).find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi.mesh == null:
				continue
			var a := mi.global_transform * mi.get_aabb()
			box = a if first else box.merge(a)
			first = false
		if not first and box.size.y >= 2.0 and minf(box.size.x, box.size.z) >= 1.5:
			anchors.append([String(b.get_parent().name) + "/" + String(b.name), Rect2(box.position.x, box.position.z, box.size.x, box.size.z)])
	for camp: Vector3 in [def.blue_camp, def.red_camp]:
		anchors.append(["camp", Rect2(camp.x - def.camp_radius, camp.z - def.camp_radius, 2.0 * def.camp_radius, 2.0 * def.camp_radius)])
	var patches: Array[Array] = [] # [node, world vertices, road?]
	var too_high := PackedStringArray()
	var in_space := 0
	for d in drapes:
		in_space += (d as Node).find_children("*", "CollisionObject3D", true, false).size()
		for c in (d as Node).get_children():
			if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
				var mi := c as MeshInstance3D
				var pts := PackedVector3Array()
				for v: Vector3 in mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
					pts.append(mi.global_transform * v)
				patches.append([mi, pts, mi.get_meta(&"kind", "") == "road"])
			elif c is MultiMeshInstance3D and (c as MultiMeshInstance3D).multimesh != null:
				var mm := (c as MultiMeshInstance3D).multimesh
				var top := -INF
				for k in mm.instance_count:
					var p := (c as Node3D).global_transform * mm.get_instance_transform(k).origin
					top = maxf(top, p.y - def.height(p.x, p.z))
				if top > FLAT_M + 0.001:
					too_high.append("%s %.3f m" % [c.name, top])
	var roads: Array[Array] = [] # a road patch's xz bounds (roads are laid along x or z)
	for p: Array in patches:
		if p[2]:
			var r := Rect2(Vector2(p[1][0].x, p[1][0].z), Vector2.ZERO)
			for w: Vector3 in p[1]:
				r = r.expand(Vector2(w.x, w.z))
			roads.append(["road " + String((p[0] as Node).name), r])
	var near_all: Array[Array] = anchors + roads
	var worst_name := ""
	var worst_d := -1.0
	var worst_near := ""
	var far := 0
	for p: Array in patches:
		var mi: MeshInstance3D = p[0]
		var best := INF
		var near := ""
		var top := -INF
		for w: Vector3 in p[1]:
			top = maxf(top, w.y - def.height(w.x, w.z))
			if best <= ANCHOR_M:
				continue
			for a: Array in near_all:
				if a[0] == "road " + String(mi.name):
					continue
				var r: Rect2 = a[1]
				var dd := Vector2(maxf(0.0, maxf(r.position.x - w.x, w.x - r.end.x)), maxf(0.0, maxf(r.position.y - w.z, w.z - r.end.y))).length()
				if dd < best:
					best = dd
					near = a[0]
			for k in 9:
				var o := Vector2.ZERO if k == 0 else Vector2.from_angle(k * PI / 4.0) * ANCHOR_M
				if def.height(w.x + o.x, w.z + o.y) < def.sea_level:
					best = 0.0
					near = "shore"
					break
		if top > FLAT_M + 0.001:
			too_high.append("%s %.3f m" % [mi.name, top])
		if best > ANCHOR_M:
			far += 1
		if best > worst_d:
			worst_d = best
			worst_name = String(mi.name)
			worst_near = near
	print("ANCHORS ", ", ".join(anchors.map(func(a: Array) -> String: return "%s@%.0f,%.0f" % [a[0], (a[1] as Rect2).get_center().x, (a[1] as Rect2).get_center().y])))
	print("DRAPE patches=%d anchors=%d far=%d worst=%s %.1f m from %s too_high=%s" % [patches.size(), anchors.size(), far, worst_name, worst_d, worst_near, ",".join(too_high)])
	check("every ground dressing patch lies within %.0f m of a building, stall, camp, road patch or the shore" % ANCHOR_M, far == 0,
		"%d far; worst %s is %.1f m from the nearest (%s)" % [far, worst_name, worst_d, worst_near])
	check("the ground dressing is flat: at most %.0f cm above the ground" % (FLAT_M * 100.0), too_high.is_empty(), ", ".join(too_high))
	check("the ground dressing has no body (out of the physics space)", in_space == 0, "%d bodies" % in_space)

func _landmark_near(map: Node, at: Vector3) -> Node3D:
	var best: Node3D = null
	var best_d := FLAG_LANDMARK_M
	for lm in get_nodes_in_group("landmark"):
		var n := lm as Node3D
		if n == null or not map.is_ancestor_of(n):
			continue
		var d := Vector2(n.global_position.x - at.x, n.global_position.z - at.z).length()
		if d <= best_d:
			best = n
			best_d = d
	return best

## The gag spots (feature slapstick's world gags) stand on dry ground inside the play bounds: a crab or barrel spot with
## nothing of the map over it, an awning spot under the map's art (the stall's awning)
func _gag_spots(space: PhysicsDirectSpaceState3D, def: MapDef) -> void:
	var bad := PackedStringArray()
	var names := PackedStringArray()
	for spot: MapSpot in def.gag_spots:
		var p := spot.position
		names.append(String(spot.name))
		var y := def.height(p.x, p.z)
		var inside := absf(p.x) <= def.play_half_x - 2.0 and p.z >= def.play_north + 2.0 and p.z <= def.play_south - 2.0
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(p.x, y + 40.0, p.z), Vector3(p.x, y - 1.0, p.z), FrameProbe.PROBE_LAYER))
		var open := not hit.is_empty() and hit["collider"] is Terrain
		var wants_open := not String(spot.name).begins_with("awning")
		if not inside or y < def.sea_level + 0.2 or def.slope_deg(p.x, p.z) > 20.0 or open != wants_open:
			bad.append("%s (%.0f, %.0f) y %.1f %s" % [spot.name, p.x, p.z, y, "open" if open else "covered"])
	print("GAGS %s" % " ".join(names))
	check("gag spots: crab and barrel spots on open dry ground, awning spots under art (%d spots)" % def.gag_spots.size(),
		def.gag_spots.size() >= 2 and bad.is_empty(), ", ".join(bad) if not bad.is_empty() else "")

## The spots on the ring round `centre` where a unit can stand: inside the play rectangle, on dry level ground, with
## nothing of the map over them
func _ring(space: PhysicsDirectSpaceState3D, def: MapDef, centre: Vector3) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for step in 24:
		var a := TAU * step / 24.0
		var x := centre.x + cos(a) * RING_M
		var z := centre.z + sin(a) * RING_M
		if absf(x) > def.play_half_x - 2.0 or z < def.play_north + 2.0 or z > def.play_south - 2.0:
			continue
		var y := def.height(x, z)
		if y < def.sea_level + 0.2 or def.slope_deg(x, z) > 35.0:
			continue
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, y + 40.0, z), Vector3(x, y - 1.0, z), FrameProbe.PROBE_LAYER)
		var hit := space.intersect_ray(q)
		if hit.is_empty() or not hit["collider"] is Terrain:
			continue
		out.append(Vector3(x, y, z))
	return out

## The camp awnings' poles have no collider, so no unit path may pass through one (agent 12): every
## AwningPole stands at least POLE_CLEAR_M (a toon's capsule plus the pole) from every nav path out of both camps
## (formation slots and the 7 x 9 respawn box) to both camps, the flags and the cart pads. Read at the first tick.
const POLE_CLEAR_M := 0.45
const AWNING_POLES := 8
func _awning_poles(def: MapDef) -> void:
	var map := main_node.get_node("Map") as MapRoot
	var nav := map.nav_region.get_navigation_map()
	var poles: Array[Node3D] = []
	for n in map.find_children("AwningPole*", "MeshInstance3D", true, false):
		poles.append(n as Node3D)
	var targets: Array[Vector3] = [def.blue_camp, def.red_camp]
	for f in flags():
		targets.append((f as Node3D).global_position)
	for n in main_node.find_children("*", "Node", true, false):
		if n is CartDepot:
			for tr: Transform3D in (n as CartDepot)._pads.values() + (n as CartDepot)._flag_pads.values():
				targets.append(tr.origin)
	var near: Array[float] = []
	var near_at: Array[String] = []
	for p in poles:
		near.append(INF)
		near_at.append("")
	var paths := 0
	var empty := 0
	for camp: Vector3 in [def.blue_camp, def.red_camp]:
		var sx := 1.0 if camp.x < 0 else -1.0
		var sources: Array[Vector3] = []
		for slot: Vector2 in [Vector2(2, 3), Vector2(0, -3), Vector2(-2, 3), Vector2(-4, -3), Vector2(-5, 0)]:
			sources.append(camp + Vector3(slot.x * sx, 0, slot.y))
		for dx in range(-3, 4):
			for dz in range(-4, 5):
				sources.append(camp + Vector3(dx, 0, dz))
		for s in sources:
			for t in targets:
				var path := NavigationServer3D.map_get_path(nav, s, t, true)
				paths += 1
				if path.size() < 2:
					empty += 1
				for i in range(path.size() - 1):
					var a := Vector2(path[i].x, path[i].z)
					var b := Vector2(path[i + 1].x, path[i + 1].z)
					for j in poles.size():
						var pp := Vector2(poles[j].global_position.x, poles[j].global_position.z)
						var d := Geometry2D.get_closest_point_to_segment(pp, a, b).distance_to(pp)
						if d < near[j]:
							near[j] = d
							near_at[j] = "(%.0f, %.0f) -> (%.1f, %.1f)" % [s.x, s.z, t.x, t.z]
	var bad := PackedStringArray()
	for j in poles.size():
		var p := poles[j].global_position
		print("POLE %s (%.2f, %.2f) closest path %.2f m %s" % [poles[j].name, p.x, p.z, near[j], near_at[j]])
		if near[j] < POLE_CLEAR_M:
			bad.append("%s %.2f m" % [poles[j].name, near[j]])
	print("AWNING paths=%d empty=%d targets=%d nav_iteration=%d" % [paths, empty, targets.size(), NavigationServer3D.map_get_iteration_id(nav)])
	check("every awning pole stands %.2f m or more from every camp path (%d poles, %d paths)" % [POLE_CLEAR_M, poles.size(), paths],
		poles.size() == AWNING_POLES and paths > 500 and empty * 10 < paths and bad.is_empty(),
		"%d poles, %d of %d paths empty; %s" % [poles.size(), empty, paths, ", ".join(bad)])

## Flags A and C are one flag mirrored (x -> -x): the same y and z, and the same sight south past the mirrored crates.
## A stood 5 cm above C, so C's ray k=6 hit ZoneCrateSouthEast 2.2 cm under its top while A's mirror ray k=2 cleared
## the crate (feature covemap, agent 7's probe; agent 12's check). The fan is static_lint's south fan: 9 rays, 10 deg apart.
const FAN_RAYS := 9
const MIRROR_M := 0.02
func _flag_mirror(def: MapDef) -> void:
	var map: Node = main_node.get_node("Map")
	var a := (map.get_node("Flags/CapturePointAlpha") as Node3D).global_position
	var c := (map.get_node("Flags/CapturePointCharlie") as Node3D).global_position
	print("MIRROR A %s ground %.3f | C %s ground %.3f" % [str(a), def.height(a.x, a.z), str(c), def.height(c.x, c.z)])
	check("flags A and C mirror in x (A.x = -C.x, the same y and z)", is_equal_approx(a.x, -c.x) and is_equal_approx(a.y, c.y) and is_equal_approx(a.z, c.z),
		"A %s C %s" % [str(a), str(c)])
	# only the map's bodies, less the invisible walls: units and carts are not the map
	var skip: Array[RID] = []
	for body in main_node.find_children("*", "CollisionObject3D", true, false):
		if not map.is_ancestor_of(body) or map.get_node("Boundary").is_ancestor_of(body):
			skip.append((body as CollisionObject3D).get_rid())
	var space := root.get_world_3d().direct_space_state
	var bad := PackedStringArray()
	var hits := 0
	for k in FAN_RAYS:
		var ha := _fan_ray(space, skip, def, a, k)
		var hc := _fan_ray(space, skip, def, c, FAN_RAYS - 1 - k)
		var same := ha.is_empty() == hc.is_empty()
		if same and not ha.is_empty():
			hits += 1
			var pa: Vector3 = ha["position"]
			var pc: Vector3 = hc["position"]
			same = Vector3(-pa.x, pa.y, pa.z).distance_to(pc) <= MIRROR_M
		print("MIRROR A k=%d %s | C k=%d %s%s" % [k, _hit_s(ha), FAN_RAYS - 1 - k, _hit_s(hc), "" if same else "  <- differs"])
		if not same:
			bad.append("A k=%d %s / C k=%d %s" % [k, _hit_s(ha), FAN_RAYS - 1 - k, _hit_s(hc)])
	check("flags A and C see the same south fan, mirrored (%d rays a side, %d hit on both)" % [FAN_RAYS, hits], bad.is_empty(), "; ".join(bad))

func _fan_ray(space: PhysicsDirectSpaceState3D, skip: Array[RID], def: MapDef, flag: Vector3, k: int) -> Dictionary:
	var eye := flag + Vector3(0.0, 1.6, 0.0)
	var angle := PI / 2.0 + deg_to_rad(-40.0 + k * 10.0)
	var q := PhysicsRayQueryParameters3D.create(eye, Vector3(eye.x + cos(angle) * 160.0, def.sea_level, eye.z + sin(angle) * 160.0), 1)
	q.exclude = skip
	return space.intersect_ray(q)

func _hit_s(hit: Dictionary) -> String:
	return "clear" if hit.is_empty() else "%s@(%.2f, %.2f, %.2f)" % [(hit["collider"] as Node).name, hit["position"].x, hit["position"].y, hit["position"].z]
