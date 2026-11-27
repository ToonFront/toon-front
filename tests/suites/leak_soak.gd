extends "res://tests/lib/test_case.gd"
# The native leak soak (feature leaks, 2026-11-25; the design owner: "Audit for memory leaks ... mobile and desktop/browser play").
# The real game, headless at --fixed-fps 60: the door, PLAY (offline), a 10-bot match on one map, the results, back to
# the door; the next map; at least 3 matches back to back. Native audio uses streams, so Godot 4.3's web sample leak
# (feature mobile) does not exist here: this view is clean of it.
#
# Every SAMPLE_S sim seconds it records the engine counters (OBJECT_COUNT, OBJECT_NODE_COUNT, OBJECT_ORPHAN_NODE_COUNT,
# OBJECT_RESOURCE_COUNT, MEMORY_STATIC) and the size of every container that can grow: each Array, Dictionary and
# Packed*Array script variable of every scripted node in the tree (and of the RefCounted objects those hold, one
# level down), and every `static var` container of every script under res://scripts. Keys are "<script>:<var>".
#
# Bars (after a warm-up lap that visits each map once, so per-map caches are full before the first baseline):
#   1. in a match the counters may rise and fall but not trend: the least-squares slope over the last 60 % of each
#      match is under 1 % a minute of their mean;
#   2. between matches: at the door, after the last match, every counter and every container that outlives a match
#      equals its value at the door after match `door_base` (1, the same map), within 2 % (objects 5 %, see
#      DOOR_PCT_BAR); and static memory grows under
#      STATIC_MB_MATCH a match between those doors (2 % of ~700 MB would hide 14 MB).
# The warm-up also fills every bounded pool that fills on first use (charm/vfx_sheets.gd: an emitter pool per effect,
# up to POOL[effect][device] each), so match 1's first burst of an effect does not read as growth at the door. Every
# door is entered with the first map selected, so every door preloads the same map (front_door.gd:_preload).
# The gate is proved live on every run: tests/lib/leak_plant.gd (kind 1) adds one int a frame to an Array under the
# root; the same scan must find it and the same bars must call it a leak. `plant=2` plants RefCounted objects instead
# (OBJECT_COUNT then fails bar 1 and 2: run it by hand to see the counters' gate fail); `plant=0` plants nothing.
#   args: matches=<maps + 1>  match_s=240 (sim seconds before the match is ended by end_match)  plant=1  warm=1
#         door_base=1 (the door the last door is compared with; keep it on the last match's map)
#         census=1 (each door prints which variables gained or lost objects since the door before: a debug aid)
#         plant_rate=1 (appends a sim second)  map=<id> (every match on that map; default: the maps in turn)
# Each run also prints the smallest steady leak (units a sim second, a straight line added to the recorded series)
# that each bar would have caught on this run's own data: "LEAK sensitivity".
#   Run alone or with one other suite: `_slot.sh tests/run_all.sh --only leak_soak -j 1`.
# Floor (4 matches, the registered run): catches >= 0.21 objects/s (~760/h), the door bar on sI_fin's own data;
# a 0.1/s leak passes it. tests/suites/leak_soak_long.gd (13 cove matches, slow) is the 0.1/s proof.
#         wall_match_s=40 (the watchdog: 560 s + this a match)

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const PLANT := preload("res://tests/lib/leak_plant.gd")
const CENSUS := preload("res://tests/lib/leak_census.gd")
const SAMPLE_S := 5.0
const DOOR_S := 6.0 # sim seconds at the door before its sample (deferred frees and threaded preloads settle)
# The door's counters are the floor of DOOR_READS reads DOOR_READ_S apart: same-map doors of one 8-match run (sE,
# cove only) read objects 3111-3294 from single reads (sd ~1.8 %, so a 2 % bar false-failed ~1 run in 5). Objects
# that come and go at the door add above the floor; a leak lifts the floor itself.
const DOOR_READS := 10
const DOOR_READ_S := 0.5
const RESULTS_S := 8.0
const SLOPE_PCT_MIN := 1.0 # the mean over the matches (the brief's bar)
# No single match over this. One match's slope is noisy (fixed tree, 7 matches: nodes 0.00-1.05, resources 0.07-1.14
# %/min, sd ~0.33): "every match under 1" false-failed about 1 run in 3 (20 tests at p ~0.05). The mean of 4 has sd
# ~0.17 (P(> 1) ~0.03 %); this cap keeps a leak on one map only from hiding in the mean (the plant is +35 %/min).
const SLOPE_MATCH_MAX := 3.0
const DOOR_PCT := 2.0
# OBJECT_COUNT at the door carries the last match's map (+~200 objects after cove against lighthouse in 3 of 3 clean
# runs, none of them reachable from a node or a static: tests/lib/leak_census.gd found no holder) and a same-map spread
# (8 cove matches, sE: sd ~1.9 %, so a pair of doors ~2.7 %). The base door is on the last door's map, and objects get
# 5 % (false-fail ~3 % a run); a leak of ~0.2 objects a second still lifts it past that over 3 matches.
const DOOR_PCT_BAR := {"objects": 5.0}
const STATIC_MB_MATCH := 1.0 # main's bar (2026-11-25): static growth at the door under 1 MB a match
const COUNTERS := {
	"objects": Performance.OBJECT_COUNT,
	"nodes": Performance.OBJECT_NODE_COUNT,
	"orphans": Performance.OBJECT_ORPHAN_NODE_COUNT,
	"resources": Performance.OBJECT_RESOURCE_COUNT,
	"static_mb": Performance.MEMORY_STATIC,
}

var samples: Array = [] # {t, phase, match, map, c: {counter: v}, k: {container key: size}}
var t_sim := 0.0
var statics: Array = [] # [script, var name, key]
var _plant: Node = null
var _t_plant := 0.0
var _own_bytes := 0.0 # MEMORY_STATIC the soak's own samples hold
var door_base := 1
var _same_map := false # map=<id>: every match on one map, so every door is held to door_base's bar
var _census_last := {} # census=1: the last door's census (tests/lib/leak_census.gd)

func run() -> void:
	# one match more than there are maps: the last match is on match 1's map, so the door after each holds the same
	# map's preload (front_door.gd:_preload reads the active map ahead; fog_harbour's is ~190 objects more than cove's)
	var matches: int = int(arg("matches", MapRegistry.ids().size() + 1))
	var match_s: float = float(arg("match_s", 240))
	var plant_kind: int = int(arg("plant", 1))
	var fixed_map := StringName(str(arg("map", "")))
	door_base = clampi(int(arg("door_base", 1)), 1, maxi(matches - 1, 1))
	timeout_sec = 560.0 + matches * float(arg("wall_match_s", 40.0))
	_same_map = fixed_map != &""
	FrontProfile.use_memory()
	FrontProfile.current().graduated = true # a known player: PLAY goes straight to the offline match
	FrontProfile.current().matches = 5
	_collect_statics()
	var ids := MapRegistry.ids()
	if arg("warm", 1) == 1: # the warm-up lap: every map once, ended at once, so per-map caches are full
		for id in ids:
			await _play(id, 20.0, -1)
		_fill_pools()
		_warm_wagons()
		await frames(roundi(DOOR_S * 60.0)) # the bursts end (one_shot) before the first door sample
	if plant_kind > 0:
		_plant = PLANT.new()
		_plant.kind = plant_kind
		_plant.rate = float(arg("plant_rate", 1.0))
		_t_plant = Engine.get_physics_frames() * TICK
		_plant.name = "LeakPlant"
		root.add_child(_plant)
	await _door_sample(0)
	for m in matches:
		await _play(fixed_map if fixed_map != &"" else ids[m % ids.size()], match_s, m + 1)
	_report(matches)

# ---- the loop: door -> PLAY -> match -> results -> door ---------------------------------------

func _play(map_id: StringName, cap_s: float, m: int) -> void:
	paused = false
	change_scene_to_file(DOOR_SCENE)
	await frames(4)
	var door: Node = current_scene
	MapRegistry.select(map_id)
	door.press_play()
	var waited := 0
	while not (current_scene and current_scene.has_node("GameManager")) and waited < 600:
		await frames(1)
		waited += 1
	if not check("match %d: PLAY reached the match on %s (%d frames)" % [m, map_id, waited], current_scene != null and current_scene.has_node("GameManager")):
		return
	main_node = current_scene
	gm = main_node.get_node("GameManager")
	await frames(10)
	await replace_player_with_bot()
	var start_t := t_sim
	var tick := 0
	while not gm.is_game_over and t_sim - start_t < cap_s:
		await _step(tick, "match", m, map_id)
		tick += 1
	var natural: bool = gm.is_game_over
	if not gm.is_game_over:
		gm.end_match(gm.blue_tickets >= gm.red_tickets)
	if m > 0:
		print("LEAK match %d on %s: %.0f s sim, %s, %d units" % [m, map_id, t_sim - start_t, "tickets ran out" if natural else "ended at the cap", characters().size()])
	for i in roundi(RESULTS_S * 60.0):
		await _step(tick, "results", m, map_id)
		tick += 1
	MapRegistry.select(MapRegistry.ids()[0]) # every door preloads the same map, so any two doors compare
	FrontDoor.go_home(self)
	main_node = null
	gm = null
	await frames(4)
	if m > 0:
		await _door_sample(m)

## Fill each bounded first-use pool to its cap: every slot busy at once, so each burst makes the next emitter
## The comeback wagon shows only when a side trails, so its look (its own kit parts, one deck and pennant a side)
## met ToonKit's material cache first in a later match: _converted 98 -> 106 at the door, the 8 wagon and mule kit
## textures (w4, 2026-11-26). Build each side's look once in the warm-up, as the vfx pools are filled.
func _warm_wagons() -> void:
	var before := ToonKit._converted.size()
	for side in 2:
		ComebackWagon.create(side, true).free()
	print("LEAK warm-up: comeback wagon looks built (%+d toon materials)" % (ToonKit._converted.size() - before))

func _fill_pools() -> void:
	var fx := VfxSheets.for_tree(self)
	var kind := int(DeviceClass.current)
	var made := 0
	for effect: StringName in VfxSheets.POOL:
		for i in int(VfxSheets.POOL[effect][kind]):
			fx.burst(effect, Vector3(0.0, -500.0, 0.0), Vector3.UP)
		made += (fx._pools.get(effect, []) as Array).size()
	print("LEAK warm-up: vfx pools filled to their caps (%d emitters, device %d)" % [made, kind])

func _step(tick: int, phase: String, m: int, map_id: StringName) -> void:
	await physics_frame
	t_sim += TICK
	if m > 0 and tick % roundi(SAMPLE_S * 60.0) == 0:
		samples.append(_sample(phase, m, map_id))

func _door_sample(after: int) -> void:
	await frames(roundi(DOOR_S * 60.0))
	t_sim += DOOR_S
	# a threaded preload the door started is a load in flight, not a leak: wait for it (at most 20 s)
	var waited := 0
	while waited < 1200 and current_scene and (current_scene.get("_preloading") as Array).any(
			func(path: String) -> bool: return ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS):
		await frames(1)
		waited += 1
	if waited > 0:
		print("LEAK door after match %d: waited %d frames for the door's preload" % [after, waited])
	var lo := {}
	var hi := {}
	for i in DOOR_READS:
		await frames(roundi(DOOR_READ_S * 60.0))
		for name: String in COUNTERS:
			if name == "static_mb":
				continue
			var v := Performance.get_monitor(COUNTERS[name])
			lo[name] = minf(lo.get(name, INF), v)
			hi[name] = maxf(hi.get(name, -INF), v)
	t_sim += DOOR_READS * DOOR_READ_S
	var s := _sample("door", after, &"")
	for name: String in lo:
		s.c[name] = minf(lo[name], s.c[name])
	samples.append(s)
	if arg("census", 0) == 1:
		var cen := CENSUS.take(root, statics)
		if not _census_last.is_empty():
			for r in CENSUS.diff(_census_last, cen, 12):
				print("LEAK census door %d vs before: %+d %s %d -> %d" % [after, r[0], r[1], r[2], r[3]])
		_census_last = cen
	print("LEAK door after match %d: %s (floor of %d reads; objects read %d-%d)" % [after, _fmt(s.c), DOOR_READS + 1, lo.objects, hi.objects])

# ---- one sample ---------------------------------------------------------------------------------

func _sample(phase: String, m: int, map_id: StringName) -> Dictionary:
	var c := {}
	for name: String in COUNTERS:
		c[name] = Performance.get_monitor(COUNTERS[name])
	# MEMORY_STATIC counts the soak's own record too: every sample keeps a Dictionary of a few hundred "<script>:<var>"
	# keys (~5 MB a match). Each sample measures what it adds and static_mb is reported without it.
	c.static_mb = (c.static_mb - _own_bytes) / 1048576.0
	var before := Performance.get_monitor(Performance.MEMORY_STATIC)
	var k := {}
	_walk(root, k)
	for row in statics:
		var n := _size(row[0].get(row[1]))
		if n >= 0:
			k[row[2]] = n
	# pt: physics time since boot, which a planted leak (it runs every physics frame, paused or not) follows exactly
	var row := {"t": t_sim, "pt": Engine.get_physics_frames() * TICK, "phase": phase, "match": m, "map": map_id, "c": c, "k": k}
	_own_bytes += Performance.get_monitor(Performance.MEMORY_STATIC) - before
	return row

func _walk(node: Node, k: Dictionary) -> void:
	var script := node.get_script() as Script
	if script:
		_scan(node, script, _short(script.resource_path), k, 1)
	k["#" + node.get_class()] = int(k.get("#" + node.get_class(), 0)) + 1
	for child in node.get_children(true):
		_walk(child, k)

func _scan(obj: Object, script: Script, prefix: String, k: Dictionary, depth: int) -> void:
	for p: Dictionary in script.get_script_property_list():
		if not (p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var v: Variant = obj.get(p.name)
		var n := _size(v)
		var key: String = prefix + ":" + p.name
		if n >= 0:
			k[key] = int(k.get(key, 0)) + n
		elif depth > 0 and typeof(v) == TYPE_OBJECT and is_instance_valid(v) and v is RefCounted and v.get_script() != null and not (v is Script):
			_scan(v, v.get_script(), key + "." + _short(v.get_script().resource_path), k, depth - 1)

static func _size(v: Variant) -> int:
	match typeof(v):
		TYPE_ARRAY, TYPE_DICTIONARY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, \
		TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			return v.size()
	return -1

static func _short(path: String) -> String:
	return path.trim_prefix("res://").trim_prefix("scripts/") if path != "" else "<inline>"

## A container that fills by design up to a cap (-1: none): at the door it may grow up to the cap, never past it.
## LineMemory.said (feature deeds) keeps one entry per bank line heard in the last WINDOW matches: at most the bank.
func _bounded_cap(key: String) -> int:
	if key == "static commander_voice/line_memory.gd:said":
		return CommanderBank.all_lines().size()
	return -1

# Every `static var` of every script under res://scripts (loaded once here, before any baseline)
func _collect_statics() -> void:
	var re := RegEx.create_from_string("(?m)^static var (\\w+)")
	for path in _gd_files("res://scripts"):
		var src := FileAccess.get_file_as_string(path)
		var names := re.search_all(src)
		if names.is_empty():
			continue
		var script := load(path) as Script
		if script == null:
			continue
		for r in names:
			statics.append([script, r.get_string(1), "static " + _short(path) + ":" + r.get_string(1)])
	print("LEAK %d static vars watched" % statics.size())

func _gd_files(dir: String) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir + "/" + f)
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_gd_files(dir + "/" + d))
	return out

# ---- the verdict --------------------------------------------------------------------------------

## The least-squares slope of ys over ts (seconds), as % of their mean a minute
static func slope_pct_min(ts: Array, ys: Array) -> float:
	var n := ts.size()
	if n < 3:
		return 0.0
	var mt := 0.0
	var my := 0.0
	for i in n:
		mt += ts[i]
		my += ys[i]
	mt /= n
	my /= n
	var num := 0.0
	var den := 0.0
	for i in n:
		num += (ts[i] - mt) * (ys[i] - my)
		den += (ts[i] - mt) * (ts[i] - mt)
	if den == 0.0 or absf(my) < 1e-9:
		return 0.0
	return num / den * 60.0 / absf(my) * 100.0

## Bar 1 for one series of one match: the slope of its last 60 %
func in_match_slope(m: int, getter: Callable) -> float:
	var rows := samples.filter(func(s: Dictionary) -> bool: return s.match == m and s.phase == "match")
	if rows.size() < 5:
		return 0.0
	var t0: float = rows[0].t
	var t1: float = rows.back().t
	var tail := rows.filter(func(s: Dictionary) -> bool: return s.t >= t0 + 0.4 * (t1 - t0))
	var ts := tail.map(func(s: Dictionary) -> float: return s.t)
	var ys := tail.map(func(s: Dictionary) -> float: return float(getter.call(s)))
	return slope_pct_min(ts, ys)

## Bar 2: the % change at the door from after match 1 to after the last match (0 when both are 0)
static func door_pct(first: float, last: float) -> float:
	if first == last:
		return 0.0
	return (last - first) / maxf(absf(first), 1.0) * 100.0

func _door(after: int) -> Dictionary:
	for s in samples:
		if s.phase == "door" and s.match == after:
			return s
	return {}

func _report(matches: int) -> void:
	var d1 := _door(door_base)
	var dn := _door(matches)
	if not check("the soak ran %d matches and sampled the door after each (door base: after match %d)" % [matches, door_base], not d1.is_empty() and not dn.is_empty() and matches > door_base, "%d samples" % samples.size()):
		return
	# the series
	for name: String in COUNTERS:
		var line := PackedStringArray()
		for s in samples:
			line.append(("D" if s.phase == "door" else ("R" if s.phase == "results" else "")) + ("%.1f" % s.c[name] if name == "static_mb" else str(int(s.c[name]))))
		print("LEAK series %s: %s" % [name, " ".join(line)])
	# bar 1, the counters, each match
	var worst := {}
	var mean := {}
	for name: String in COUNTERS:
		worst[name] = -INF
		mean[name] = 0.0
		for m in range(1, matches + 1):
			var sl := in_match_slope(m, func(s: Dictionary) -> float: return s.c[name])
			metric("slope_%s_m%d_pct_min" % [name, m], sl)
			worst[name] = maxf(worst[name], sl)
			mean[name] += sl / matches
	for name: String in COUNTERS:
		if name == "orphans" and _flat_small(name):
			check("in a match, orphan nodes stay at a small flat count (slope of a near-zero series is noise)", true, "max %d" % _max(name))
			continue
		check("in a match, %s does not trend up: slope of the last 60 %%, mean over the matches under %.0f %%/min, none over %.0f" % [name, SLOPE_PCT_MIN, SLOPE_MATCH_MAX],
			mean[name] < SLOPE_PCT_MIN and worst[name] < SLOPE_MATCH_MAX, "mean %+.2f, worst %+.2f %%/min" % [mean[name], worst[name]])
	# bar 2, the counters at the door
	for name: String in COUNTERS:
		var pct := door_pct(d1.c[name], dn.c[name])
		metric("door_%s_pct" % name, pct)
		var bar: float = DOOR_PCT_BAR.get(name, DOOR_PCT)
		check("at the door, %s after match %d equals after match %d within %.0f %%" % [name, matches, door_base, bar], pct < bar, "%s -> %s (%+.2f %%)" % [_num(d1.c[name]), _num(dn.c[name]), pct])
	if _same_map: # every door, not only the last (one map: no by-map residue between doors)
		var over := PackedStringArray()
		var line := PackedStringArray()
		var pcts: Array[float] = []
		for m in range(door_base + 1, matches + 1):
			var p := door_pct(d1.c.objects, _door(m).c.objects)
			pcts.append(p)
			line.append("%+.1f" % p)
			if p >= DOOR_PCT_BAR.objects:
				over.append("door %d %+.2f %%" % [m, p])
		var mu := 0.0
		for p in pcts:
			mu += p / pcts.size()
		var sd := 0.0
		for p in pcts:
			sd += (p - mu) * (p - mu) / maxf(pcts.size() - 1, 1)
		metric("door_objects_sd_pct", sqrt(sd))
		check("same map: objects at every door after match %d stay within %.0f %% of door %d" % [door_base, DOOR_PCT_BAR.objects, door_base],
			over.is_empty(), "%s (sd %.2f %%) %s" % [" ".join(line), sqrt(sd), "; ".join(over)])
	var mb_match: float = (dn.c.static_mb - d1.c.static_mb) / float(matches - door_base)
	metric("door_static_mb_per_match", mb_match)
	check("at the door, static memory grows under %.0f MB a match from match %d to %d" % [STATIC_MB_MATCH, door_base, matches], mb_match < STATIC_MB_MATCH, "%.1f -> %.1f MB (%+.2f MB a match)" % [d1.c.static_mb, dn.c.static_mb, mb_match])
	# bar 2, the containers that outlive a match (present at the door)
	var grown: Array = []
	for key: String in dn.k:
		if key.begins_with("leak_plant") or key.begins_with("tests/lib/leak_plant"):
			continue
		var a := float(d1.k.get(key, 0))
		var b := float(dn.k[key])
		var cap := _bounded_cap(key)
		if cap >= 0 and b > a:
			print("INFO  %s %d -> %d: bounded by design at %d" % [key, a, b, cap])
			if b <= cap:
				continue
		if b > a and door_pct(a, b) >= DOOR_PCT:
			grown.append("%s %d -> %d" % [key, a, b])
	check("at the door, no container that outlives a match grew from match %d to match %d (%d watched)" % [door_base, matches, dn.k.size()], grown.is_empty(), "; ".join(grown.slice(0, 12)))
	_top_growers(matches)
	# the gate sees a leak: the plant, with the same bars (bar 1: the mean over the matches or one match over the cap)
	if _plant:
		var key := ""
		for k: String in dn.k:
			if k.contains("leak_plant") and k.ends_with(":junk"):
				key = k
		var pm := 0.0
		var pw := -INF
		for m in range(1, matches + 1):
			var sl := in_match_slope(m, func(s: Dictionary) -> float: return float(s.k.get(key, 0)))
			pm += sl / matches
			pw = maxf(pw, sl)
		var pct := door_pct(float(d1.k.get(key, 0)), float(dn.k.get(key, 0)))
		check("the gate sees a planted leak: the scan finds %s and both bars call it a leak (slope mean %+.1f, worst %+.1f %%/min, door %+.1f %%)" % [key, pm, pw, pct],
			key != "" and not (pm < SLOPE_PCT_MIN and pw < SLOPE_MATCH_MAX) and pct >= DOOR_PCT, "planted kind %d at %.2f a second" % [_plant.kind, _plant.rate])
	_sensitivity(matches)
	print("LEAK the soak's own samples hold %.1f MB of MEMORY_STATIC (%d samples), left out of static_mb" % [_own_bytes / 1048576.0, samples.size()])
	var orphans_end: float = dn.c.orphans
	if orphans_end > d1.c.orphans:
		print("LEAK orphan nodes at the door grew; the engine's list follows")
		Node.print_orphan_nodes()

## The smallest steady leak each bar catches on this run's data: add r units a sim second from the plant's start
## (a straight line, as a planted leak adds) to the recorded series and find the r where the bar first fails
func _sensitivity(matches: int) -> void:
	var t0: float = _t_plant if _plant else _door(0).get("pt", 0.0)
	for name: String in COUNTERS:
		if name == "orphans":
			continue
		var r1 := _bisect(func(r: float) -> bool: return _bar1_fails(name, matches, r, t0))
		var r2 := _bisect(func(r: float) -> bool: return _bar2_fails(name, matches, r, t0))
		metric("sensitivity_%s_bar1_per_s" % name, r1)
		metric("sensitivity_%s_bar2_per_s" % name, r2)
		print("LEAK sensitivity %s: bar 1 (in match) catches >= %.4f a second (%.3f a minute), bar 2 (door) >= %.4f a second (%.3f a match)" % [
			name, r1, r1 * 60.0, r2, r2 * (_door(matches).pt - _door(door_base).pt) / maxf(matches - door_base, 1)])

func _bar1_fails(name: String, matches: int, r: float, t0: float) -> bool:
	var mean := 0.0
	var worst := -INF
	for m in range(1, matches + 1):
		var sl := in_match_slope(m, func(s: Dictionary) -> float: return s.c[name] + r * maxf(s.pt - t0, 0.0))
		mean += sl / matches
		worst = maxf(worst, sl)
	return not (mean < SLOPE_PCT_MIN and worst < SLOPE_MATCH_MAX)

func _bar2_fails(name: String, matches: int, r: float, t0: float) -> bool:
	var a: Dictionary = _door(door_base)
	var b: Dictionary = _door(matches)
	return door_pct(a.c[name] + r * (a.pt - t0), b.c[name] + r * (b.pt - t0)) >= float(DOOR_PCT_BAR.get(name, DOOR_PCT))

## The smallest r in (0, 1e6] for which fails(r) holds (fails is monotone in r); INF when even 1e6 passes
static func _bisect(fails: Callable) -> float:
	if fails.call(0.0):
		return 0.0
	var hi := 1e-3
	while not fails.call(hi):
		hi *= 4.0
		if hi > 1e6:
			return INF
	var lo := hi / 4.0
	for i in 40:
		var mid := (lo + hi) * 0.5
		if fails.call(mid):
			hi = mid
		else:
			lo = mid
	return hi

func _flat_small(name: String) -> bool:
	return _max(name) <= 20

func _max(name: String) -> int:
	var hi := 0
	for s in samples:
		hi = maxi(hi, int(s.c[name]))
	return hi

## The ten containers that grew most from the first sample of match 1 to the door after the last match, and the ten
## that grew most inside a match (the last 60 %)
func _top_growers(matches: int) -> void:
	var first: Dictionary = samples.filter(func(s: Dictionary) -> bool: return s.match == 1)[0].k
	var last: Dictionary = _door(matches).k
	var rows: Array = []
	for key: String in last:
		var d := int(last[key]) - int(first.get(key, 0))
		if d > 0:
			rows.append([d, key, int(first.get(key, 0)), int(last[key])])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	for r in rows.slice(0, 10):
		print("LEAK grower (run) %s %d -> %d (+%d)" % [r[1], r[2], r[3], r[0]])
	var in_match: Array = []
	for m in range(1, matches + 1):
		var rows_m := samples.filter(func(s: Dictionary) -> bool: return s.match == m and s.phase == "match")
		if rows_m.size() < 5:
			continue
		var a: Dictionary = rows_m[int(rows_m.size() * 0.4)].k
		var b: Dictionary = rows_m.back().k
		for key: String in b:
			var d := int(b[key]) - int(a.get(key, 0))
			if d > 0:
				in_match.append([d, key, m, int(a.get(key, 0)), int(b[key])])
	in_match.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
	for r in in_match.slice(0, 12):
		print("LEAK grower (in match %d, last 60 %%) %s %d -> %d (+%d)" % [r[2], r[1], r[3], r[4], r[0]])

func _fmt(c: Dictionary) -> String:
	return "objects %d nodes %d orphans %d resources %d static %.1f MB" % [c.objects, c.nodes, c.orphans, c.resources, c.static_mb]

static func _num(v: float) -> String:
	return "%.1f" % v if absf(v - roundf(v)) > 0.001 else str(int(v))
