extends "res://tests/lib/test_case.gd"
# Feature slapstick (showpiece pillar 2, rubric B1 B2 B3 B5): every kill is a 1-second cartoon.
#   ids      each weapon in data/weapons and each role tool has its own gag id (5 weapons give 5 ids), and a real kill
#            with that weapon and role puts them in the gag log and on the signal; a kill in a keg's burst is the keg's
#   arc      a kill 40 m from a real camera (the player's field of view, the game's window), on the Chromebook class
#            (the thinnest trail): over the gag's second the effect touches SHARE_BAR of the screen or more, its largest
#            frame covers FRAME_BARS.x or more and no frame more than FRAME_BARS.y (main's size bar, 2026-11-25), from
#            the side, behind and ahead, for every gag; at 10 m no frame covers more than CLOSE_FRAME_BAR; the body's path
#            is an arc along the hit direction (ARC_PEAK_M up, ARC_FAR_M away, bowed ARC_BOW of its chord); the
#            blunderbuss blows the body back 4 m before it rises, the keg sends it KEG_TIMES as high; every gag is over
#            GAG_MAX_S after its launch (F3: the fight stays readable), and reduced motion flies nothing
#   mix      for 0.5 s after a kill 40 m from the listener, while the listener's own gun fires, the gag sound is the
#            loudest source at the listener that is not on the Voice bus (loudness of the samples + player + bus chain
#            + bus effects - distance)
#   cost     the Chromebook class, 10 kills in one second (every unit of the match): COST.bodies full bodies in the
#            air at most (one draw call each; a kill beyond them flies its trail and star only), every blob and star
#            together one more draw call and one transparent surface, no particle, COST.bodies x the largest role body in triangles of
#            bodies at most; update time inside its bar, and not one node more than after the first kill
#   server   a match server's CharmLayer makes no gag node (and a client's does: the precondition)
#   killcam  the killcam's last second frames the victim's launch: the flying body is on screen and nearer the middle
#            of the frame than the killer
#   same sim the same seed plays the same 35 s with the gags on and off (positions, health, tickets), and the run with
#            the gags on did launch some
# The feature is found by its group (duck-typed), so on a build without it every check FAILs with a number.

const GAGS_PATH := "res://scripts/charm/kill_gags.gd"
const RANGE_M: float = 40.0
## Rubric B1 level 3: 2 % of the screen or more at 40 m
const SHARE_BAR: float = 0.02
## Main's size bar: the largest single frame of a gag covers x or more, and no frame more than y (a bigger blob hides
## the fight: F3)
const FRAME_BARS: Vector2 = Vector2(0.005, 0.03)
## The same F3 bar for a kill next to the player, 10 m off: GAME_DESIGN gives no number. A unit standing 10 m away
## covers about 1 % of the screen; a frame of dust five times that still leaves the fight in sight.
const CLOSE_M: float = 10.0
const CLOSE_FRAME_BAR: float = 0.05
const GRID := Vector2i(256, 144)
## A pixel counts while what covers it is at least this opaque
const SEEN_ALPHA: float = 0.15
## main's F3 note on look6 (2026-11-25): at 40 m the puff column leaves the aim point (the 3 x 3 cells at the middle of the
## view, which looks at the victim's middle: about 1.3 degrees) within this long after the launch
const AIM_CLEAR_S: float = 0.5
## 2026-11-25 (LOOK NOTE 2): the ping star is the punchline: in the clear view this long for the look6 weapons at
## 10 m and 40 m, from the killer's own camera and from the side. Clear: the whole star (its tips) inside the view,
## below the top HUD band and on no shown HUD rect. The top band ends at the lowest edge of the shown HUD rects that
## start in the top TOP_BAND_SHARE of the view (the banner, the objective line, the minimap, the kill feed).
const STAR_SEEN_S: float = 0.3
const TOP_BAND_SHARE: float = 0.25
const STAR_WEAPONS: Array[StringName] = [&"pug_pistol", &"blunderbuss", &"keg_mortar"]
var _aim_covered: bool = false # rasterise: did this frame cover the aim point
## The arc: GAME_DESIGN gives no number. A two-storey Cove house is about 7 m, so a body that clears 8 m is seen over
## the roofs from the street, and 4 m away is the brief's own blunderbuss blow-back; bowed: not a straight line.
const ARC_PEAK_M: float = 8.0
const ARC_FAR_M: float = 4.0
const ARC_BOW: float = 0.12
const BLOWBACK_M: float = 4.0
const BLOWBACK_UNDER_M: float = 1.0
const KEG_TIMES: float = 1.5
const GAG_MAX_S: float = 1.0
const MIX_S: float = 0.5
## Chromebook class, 10 kills in a second. GAME_DESIGN 14.1: about 400 draw calls and 20 transparent surfaces a view
## on the low tier, 900k primitives, of which the Cove's spawn views already draw 887k. Main's bar (2026-11-25): at
## most 3 full bodies in the air at once (3 draw calls), 1 more draw call and 1 transparent surface for every blob and
## star of every gag, and at most 3 x the largest role body of triangles of bodies at any time (2026-11-25: a
## role body is about 12,000, and 3 of them are 36,008, so the bar is the bodies' own size, not a round 36,000).
const COST := {"bodies": 3, "draw": 4, "transparent": 1, "particles": 0, "quads": 96}
const UPDATE_BUDGET_US: float = 200.0
const SIM_S: float = 35.0

func run() -> void:
	base_bodies()
	await boot(11)
	await freeze_ai()
	var gull := get_first_node_in_group("hat_gull")
	if gull:
		gull.set("active", false)
	check("the kill-gags script exists (%s)" % GAGS_PATH, ResourceLoader.exists(GAGS_PATH))
	await section_ids()
	await section_arc()
	await section_mix()
	await section_cost()
	await section_server()
	await unboot()
	await section_killcam()
	await section_same_sim()

func gags() -> Node:
	return get_first_node_in_group("kill_gags")

func ko(victim: BaseCharacter, killer: BaseCharacter) -> void:
	victim.health_component.take_damage(10000.0, false, killer, Vector3.INF)

func revive(unit: BaseCharacter) -> void:
	gm.blue_tickets = maxi(gm.blue_tickets, 50)
	gm.red_tickets = maxi(gm.red_tickets, 50)
	gm._respawn_at.erase(unit)
	gm._respawn(unit)
	await frames(2)

func pair() -> Array:
	return [team_units(BaseCharacter.Team.BLUE)[1], team_units(BaseCharacter.Team.RED)[1]]

func weapon_ids() -> Array:
	var ids: Array = []
	for file in DirAccess.get_files_at(RoleCombat.WEAPONS_DIR):
		if file.trim_suffix(".remap").ends_with(".tres"):
			ids.append(StringName(file.trim_suffix(".remap").get_basename()))
	ids.sort()
	return ids

## One kill with this weapon in the killer's hands; the log's new rows
func kill_with(victim: BaseCharacter, killer: BaseCharacter, weapon_id: StringName, keg: bool = false) -> Array:
	var g := gags()
	var before: int = (g.get("gag_log") as Array).size() if g else 0
	if killer.current_weapon and weapon_id != &"":
		killer.current_weapon.stats = load(RoleCombat.weapon_path(weapon_id))
	ko(victim, killer)
	if keg:
		VfxSheets.on_keg(self, victim.global_position)
	await sim_seconds(0.7)
	var rows: Array = (g.get("gag_log") as Array).slice(before) if g else []
	await revive(victim)
	return rows

# ---- ids -----------------------------------------------------------------------------------------

func section_ids() -> void:
	var g := gags()
	var units := pair()
	var victim: BaseCharacter = units[0]
	var killer: BaseCharacter = units[1]
	var heard: Array = []
	if g and g.has_signal("gag_played"):
		g.connect("gag_played", func(_v: Node, _k: Node, gag: StringName, accent: StringName) -> void: heard.append([gag, accent]))
	var by_weapon := {}
	for id: StringName in weapon_ids():
		var rows: Array = await kill_with(victim, killer, id)
		by_weapon[id] = rows[0][3] if rows.size() == 1 else &""
	var distinct := {}
	for id: StringName in by_weapon:
		distinct[by_weapon[id]] = true
	check("ids: a kill with each of the %d weapons logs one gag, %d weapons give %d ids" % [by_weapon.size(), by_weapon.size(), by_weapon.size()],
		by_weapon.size() == 5 and distinct.size() == by_weapon.size() and not distinct.has(&""), str(by_weapon))
	var by_role := {}
	for role: StringName in Roles.ORDER:
		Roles.assign(killer, role)
		var rows: Array = await kill_with(victim, killer, &"")
		by_role[role] = rows[0][4] if rows.size() == 1 else &""
	var accents := {}
	for role: StringName in by_role:
		accents[by_role[role]] = true
	var clash := accents.keys().filter(func(a: StringName) -> bool: return distinct.has(a))
	check("ids: a kill by each of the %d roles logs its tool's accent, each its own, none a weapon's id" % Roles.ORDER.size(),
		accents.size() == Roles.ORDER.size() and not accents.has(&"") and clash.is_empty(), str(by_role))
	var plain: Array = await kill_with(victim, killer, &"pug_pistol")
	var keg: Array = await kill_with(victim, killer, &"pug_pistol", true)
	check("ids: a kill in a keg's burst is the keg's gag, whatever the killer holds (the same kill without the burst is the pistol's)",
		plain.size() == 1 and keg.size() == 1 and keg[0][3] == by_weapon.get(&"keg_mortar") and plain[0][3] == by_weapon.get(&"pug_pistol") and keg[0][3] != plain[0][3],
		"plain %s, keg %s" % [str(plain), str(keg)])
	check("ids: the signal gag_played fired once a kill with the logged ids", g != null and heard.size() == (g.get("gag_log") as Array).size() and heard.size() == 11
		and heard.back()[0] == keg[0][3], "%d signals" % heard.size())
	# in play a role's weapon is a COPY of its file (RoleBody.arm): the copy has no path of its own
	var kept: Resource = killer.current_weapon.stats if killer.current_weapon else null
	RoleBody.arm(killer, {"primary": &"blunderbuss", "sidearm": &"blunderbuss"})
	var worn: Array = await kill_with(victim, killer, &"")
	check("ids: a kill with a weapon the role system handed out (a copy of the file) is that weapon's gag",
		worn.size() == 1 and worn[0][3] == by_weapon.get(&"blunderbuss") and killer.current_weapon.stats.resource_path == "",
		"%s, the stats' path '%s'" % [str(worn), killer.current_weapon.stats.resource_path if killer.current_weapon else "-"])
	if kept:
		killer.current_weapon.stats = kept
	await section_kill_field()

## The recorder's KILL event carries the gag played (optional [gag, accent] at ReplayRecording.KILL_GAG); an event
## without it (an old replay, the lean server) reads as no gag and still parses and plays
func section_kill_field() -> void:
	var g := gags()
	var recorder := main_node.get_node_or_null("ReplayRecorder") if main_node else null
	if not check("kill field: the match has a recorder and the gags (precondition)", recorder != null and g != null):
		return
	var rec: ReplayRecording = recorder.get("recording")
	# every kill of section_ids played a gag: the newest KILL events and the newest log rows pair up from the end
	var kills: Array = rec.events_of(ReplayRecording.Kind.KILL)
	var log_rows: Array = g.get("gag_log")
	var n := mini(kills.size(), log_rows.size())
	var same := n >= 5
	for k in range(1, n + 1):
		var e: Array = kills[kills.size() - k]
		var row: Array = log_rows[log_rows.size() - k]
		same = same and ReplayRecording.gag_of_kill(e) == StringName(row[3]) and ReplayRecording.accent_of_kill(e) == StringName(row[4])
	check("kill field: each of the last %d KILL events carries the gag and accent the client played" % n, same,
		"last event %s, last row %s" % [str(kills.back()) if not kills.is_empty() else "-", str(log_rows.back()) if not log_rows.is_empty() else "-"])
	# the sound cache (KillGags.stream_for): a killer with no accent asks for &"", which must not be a cache key
	var no_accent: AudioStream = KillGags.stream_for(&"")
	var first: AudioStream = KillGags.stream_for(&"rifle_zip")
	var cache: Dictionary = KillGags._streams
	check("sound: no accent (&\"\") is no sound and no cache key; a gag's stream loads once and is cached",
		no_accent == null and first != null and KillGags.stream_for(&"rifle_zip") == first and not cache.keys().has(&"") and not cache.keys().has(""),
		"keys %s" % str(cache.keys()))
	var old := ReplayRecording.new()
	old.meta = {"map": "test"}
	old.add_event([1.0, ReplayRecording.Kind.KILL, 3, 4, false, "Pug Pistol", 12.0, 80.0])
	old.add_event([2.0, ReplayRecording.Kind.KILL, 4, 3, true, "Long Rifle", 40.0, 55.0, "rifle_zip", "spyglass_pop"])
	var back := ReplayRecording.from_bytes(old.to_bytes())
	var ev: Array = back.events_of(ReplayRecording.Kind.KILL) if back else []
	check("kill field: a KILL event with no gag field (an old replay) parses as no gag; one with it round-trips",
		ev.size() == 2 and ReplayRecording.gag_of_kill(ev[0]) == &"" and ReplayRecording.accent_of_kill(ev[0]) == &""
		and ReplayRecording.gag_of_kill(ev[1]) == &"rifle_zip" and ReplayRecording.accent_of_kill(ev[1]) == &"spyglass_pop", str(ev))

# ---- the arc at 40 m -------------------------------------------------------------------------------

## Marks the grid cells this frame's gag elements cover through `cam`
func rasterise(cam: Camera3D, elements: Array, grid: PackedByteArray, view: Vector2) -> int:
	var half := tan(deg_to_rad(cam.fov) * 0.5)
	var frame := PackedByteArray()
	frame.resize(grid.size())
	for e: Array in elements:
		var at: Vector3 = e[0]
		var depth := -(cam.global_transform.affine_inverse() * at).z
		if float(e[3]) < SEEN_ALPHA or float(e[1]) <= 0.0 or depth <= cam.near:
			continue
		var c := cam.unproject_position(at) / view * Vector2(GRID)
		var r := float(e[1]) / (depth * half) * GRID.y * 0.5 # radius in cells: the view's height spans 2 * depth * tan(fov / 2)
		for y in range(maxi(0, floori(c.y - r)), mini(GRID.y, ceili(c.y + r) + 1)):
			for x in range(maxi(0, floori(c.x - r)), mini(GRID.x, ceili(c.x + r) + 1)):
				var q := (Vector2(x + 0.5, y + 0.5) - c).abs() / maxf(r, 0.001)
				var inside := sqrt(q.x) + sqrt(q.y) <= 0.92 if int(e[2]) == 1 else q.length() <= 0.86 # the shader's star and blob edges
				if inside:
					grid[y * GRID.x + x] = 1
					frame[y * GRID.x + x] = 1
	_aim_covered = false
	for y in range(GRID.y / 2 - 1, GRID.y / 2 + 2):
		for x in range(GRID.x / 2 - 1, GRID.x / 2 + 2):
			_aim_covered = _aim_covered or frame[y * GRID.x + x] == 1
	return frame.count(1)

## The shown HUD rects of the match's screen layers (a box container only lays out; a rect of a quarter of the view or
## more is an overlay such as the vignette, not a panel)
func hud_rects(layers: Array, view: Vector2) -> Array:
	var out: Array = []
	for layer: CanvasLayer in layers:
		if not is_instance_valid(layer) or not layer.visible:
			continue
		for node in layer.find_children("*", "Control", true, false):
			var c := node as Control
			if not c.is_visible_in_tree() or c is BoxContainer or (c is Label and (c as Label).text.strip_edges() == ""):
				continue
			var r := c.get_global_rect()
			var alpha := 1.0
			var n: Node = c
			while n is CanvasItem:
				alpha *= (n as CanvasItem).modulate.a * (n as CanvasItem).self_modulate.a
				n = n.get_parent()
			if alpha > 0.05 and r.get_area() >= 4.0 and r.get_area() < 0.25 * view.x * view.y:
				out.append(r)
	return out

## Is a ping star of this frame wholly in the clear view: inside the view, below the top HUD band, on no HUD rect
func star_clear(cam: Camera3D, elements: Array, view: Vector2, rects: Array) -> bool:
	var band := 0.0
	for r: Rect2 in rects:
		if r.position.y < TOP_BAND_SHARE * view.y:
			band = maxf(band, r.end.y)
	var half := tan(deg_to_rad(cam.fov) * 0.5)
	for e: Array in elements:
		var at: Vector3 = e[0]
		var depth := -(cam.global_transform.affine_inverse() * at).z
		if int(e[2]) != 1 or float(e[3]) < SEEN_ALPHA or float(e[1]) <= 0.0 or depth <= cam.near:
			continue
		var c := cam.unproject_position(at)
		var r := float(e[1]) / (depth * half) * view.y * 0.5 * 0.92 # the shader's star tips
		var box := Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0)
		if not Rect2(0.0, band, view.x, view.y - band).encloses(box):
			continue
		var clear := true
		for h: Rect2 in rects:
			clear = clear and not h.intersects(box)
		if clear:
			return true
	return false

## One kill seen from `view_deg` round the victim (0: the body flies away from the lens, 90: across the frame)
func watch_kill(victim: BaseCharacter, killer: BaseCharacter, weapon_id: StringName, view_deg: float, keg: bool = false, range_m: float = RANGE_M) -> Dictionary:
	var g := gags()
	var out := {"share": 0.0, "frame": 0.0, "peak": 0.0, "far": 0.0, "bow": 0.0, "along": -1.0, "seconds": -1.0, "low_far": 0.0, "path": 0, "logged": 0, "aim_s": 0.0, "star_s": 0.0}
	var at := victim.global_position
	var away := Vector3(at.x - killer.global_position.x, 0.0, at.z - killer.global_position.z).normalized()
	var cam := Camera3D.new()
	root.add_child(cam)
	var player_cam := root.get_camera_3d()
	cam.fov = player_cam.fov if player_cam else 75.0
	cam.global_position = at - away.rotated(Vector3.UP, deg_to_rad(view_deg)) * range_m + Vector3.UP * 1.7
	cam.look_at(at + Vector3.UP * 1.0, Vector3.UP)
	cam.make_current()
	await frames(1)
	var view := root.get_visible_rect().size
	var grid := PackedByteArray()
	grid.resize(GRID.x * GRID.y)
	if killer.current_weapon and weapon_id != &"":
		killer.current_weapon.stats = load(RoleCombat.weapon_path(weapon_id))
	var launched0: int = int(g.get("launched")) if g else 0
	var logged0: int = (g.get("gag_log") as Array).size() if g else 0
	ko(victim, killer)
	if keg:
		VfxSheets.on_keg(self, at)
	var start := -1
	var last := -1
	var aim_last := -1
	var layers: Array = main_node.find_children("*", "CanvasLayer", true, false) if main_node else []
	var star_frames := 0
	var path: Array = []
	for f in 150:
		await physics_frame
		if g == null:
			continue
		var elements: Array = g.call("drawn")
		if start < 0 and int(g.get("launched")) > launched0:
			start = f
		if start >= 0 and not elements.is_empty():
			last = f
			out.frame = maxf(out.frame, float(rasterise(cam, elements, grid, view)) / float(grid.size()))
			if _aim_covered:
				aim_last = f
			if star_clear(cam, elements, view, hud_rects(layers, view)):
				star_frames += 1
			for e: Array in elements:
				if int(e[2]) == 2:
					path.append(e[0])
	cam.queue_free()
	out.logged = (g.get("gag_log") as Array).size() - logged0 if g else 0
	await revive(victim)
	out.share = float(grid.count(1)) / float(grid.size())
	out.seconds = (last - start + 1) / 60.0 if start >= 0 else -1.0
	out.star_s = star_frames / 60.0
	out.aim_s = (aim_last - start + 1) / 60.0 if start >= 0 and aim_last >= start else 0.0
	out.path = path.size()
	if path.size() >= 3:
		var p0: Vector3 = path[0]
		var p1: Vector3 = path.back()
		var chord := p1 - p0
		for p: Vector3 in path:
			out.peak = maxf(out.peak, p.y - at.y)
			var flat := Vector3(p.x - at.x, 0.0, p.z - at.z)
			out.far = maxf(out.far, flat.length())
			if p.y - at.y < BLOWBACK_UNDER_M + 1.0: # `at` is the feet; the body leaves from the hips
				out.low_far = maxf(out.low_far, flat.dot(away))
			out.bow = maxf(out.bow, (p - p0).cross(chord.normalized()).length() / maxf(chord.length(), 0.01))
		out.along = Vector3(chord.x, 0.0, chord.z).normalized().dot(away)
	return out

func section_arc() -> void:
	var units := pair()
	var victim: BaseCharacter = units[0]
	var killer: BaseCharacter = units[1]
	var kept_stats: Resource = killer.current_weapon.stats if killer.current_weapon else null
	var g := gags()
	var worst := 1.0
	var lines: Array = []
	var slow := 0.0
	var arcs := true
	var results := {}
	var frames_at := Vector2(1.0, 0.0) # the smallest and the largest "largest frame" of a gag at 40 m
	var close := 0.0
	var close_lines: Array = []
	var aim_worst := 0.0
	var aim_lines: Array = []
	var kept_class: int = DeviceClass.current
	DeviceClass.current = DeviceClass.Kind.CHROMEBOOK
	for id: StringName in weapon_ids():
		for view_deg: float in [90.0, 180.0]:
			var near: Dictionary = await watch_kill(victim, killer, id, view_deg, id == &"keg_mortar", CLOSE_M)
			close = maxf(close, near.frame)
			close_lines.append("%s@%d %.2f%%" % [id, int(view_deg), near.frame * 100.0])
		for view_deg: float in [90.0, 0.0, 180.0]:
			var r: Dictionary = await watch_kill(victim, killer, id, view_deg, id == &"keg_mortar")
			worst = minf(worst, r.share)
			slow = maxf(slow, r.seconds)
			frames_at = Vector2(minf(frames_at.x, r.frame), maxf(frames_at.y, r.frame))
			aim_worst = maxf(aim_worst, r.aim_s)
			aim_lines.append("%s@%d %.2f s" % [id, int(view_deg), r.aim_s])
			lines.append("%s@%d %.2f%% (frame %.2f%%)" % [id, int(view_deg), r.share * 100.0, r.frame * 100.0])
			if view_deg == 90.0:
				results[id] = r
				var keg_like := id == &"keg_mortar" # the keg goes up, not away: its arc is judged by KEG_TIMES below
				arcs = arcs and r.peak >= ARC_PEAK_M and (keg_like or (r.far >= ARC_FAR_M and r.bow >= ARC_BOW and r.along >= 0.9))
				print("SLAPSTICK arc %s: share %.2f%%, peak %.1f m, far %.1f m, bow %.2f, along %.2f, %.2f s, %d body frames" % [id, r.share * 100.0, r.peak, r.far, r.bow, r.along, r.seconds, r.path])
	metric("slapstick_worst_share_pct", worst * 100.0)
	check("arc: a kill %d m from the camera touches %.0f %% of the screen or more over its second, every weapon, from the side, behind and ahead" % [int(RANGE_M), SHARE_BAR * 100.0],
		g != null and worst >= SHARE_BAR, "worst %.2f %%: %s" % [worst * 100.0, ", ".join(lines)])
	metric("slapstick_largest_frame_pct", frames_at.y * 100.0)
	check("arc: at %d m the largest frame of every gag covers %.1f %% of the screen or more, and no frame more than %.0f %% (the fight stays in sight)" % [int(RANGE_M), FRAME_BARS.x * 100.0, FRAME_BARS.y * 100.0],
		g != null and frames_at.x >= FRAME_BARS.x and frames_at.y <= FRAME_BARS.y, "largest frames from %.2f %% to %.2f %%" % [frames_at.x * 100.0, frames_at.y * 100.0])
	check("arc: at %d m no frame of a gag covers more than %.0f %% of the screen" % [int(CLOSE_M), CLOSE_FRAME_BAR * 100.0],
		g != null and close > 0.0 and close <= CLOSE_FRAME_BAR, "worst %.2f %%: %s" % [close * 100.0, ", ".join(close_lines)])
	check("arc: the body's path is an arc along the hit direction: %.0f m up, %.0f m away, bowed %.0f %% of its chord or more" % [ARC_PEAK_M, ARC_FAR_M, ARC_BOW * 100.0],
		g != null and results.size() == 5 and arcs, "see the SLAPSTICK arc lines" if g else "no gag node: the base's kill is a 0.7 s puff, no body in the air")
	var blunder: Dictionary = results.get(&"blunderbuss", {})
	var plain: Dictionary = results.get(&"pug_pistol", {})
	var keg: Dictionary = results.get(&"keg_mortar", {})
	check("arc: the blunderbuss blows the body back %.0f m before it is %.0f m up" % [BLOWBACK_M, BLOWBACK_UNDER_M],
		float(blunder.get("low_far", 0.0)) >= BLOWBACK_M, "%.1f m" % float(blunder.get("low_far", 0.0)))
	check("arc: a keg sends the body %.1f times as high as a pistol does" % KEG_TIMES,
		float(plain.get("peak", 0.0)) > 0.0 and float(keg.get("peak", 0.0)) >= KEG_TIMES * float(plain.peak), "%.1f m against %.1f m" % [float(keg.get("peak", 0.0)), float(plain.get("peak", 0.0))])
	metric("slapstick_aim_clear_s", aim_worst)
	check("arc: at %d m every gag's puff column leaves the aim point within %.1f s of its launch, from the side, behind and ahead (F3: the fight stays readable)" % [int(RANGE_M), AIM_CLEAR_S],
		g != null and aim_worst <= AIM_CLEAR_S + 0.001, "worst %.2f s: %s" % [aim_worst, ", ".join(aim_lines)])
	check("arc: every gag is over %.1f s after its launch (the fight stays readable)" % GAG_MAX_S, slow > 0.0 and slow <= GAG_MAX_S + 0.02, "%.2f s" % slow)
	var star_lines: Array = []
	var star_worst := INF
	for id: StringName in STAR_WEAPONS:
		for range_m: float in [CLOSE_M, RANGE_M]:
			for view_deg: float in [0.0, 90.0]:
				var r: Dictionary = await watch_kill(victim, killer, id, view_deg, id == &"keg_mortar", range_m)
				star_worst = minf(star_worst, r.star_s)
				star_lines.append("%s %dm@%d %.2f s" % [id, int(range_m), int(view_deg), r.star_s])
				print("SLAPSTICK star %s" % star_lines.back())
	metric("slapstick_star_seen_s", star_worst)
	check("arc: the ping star is in the clear view (the whole star inside the view, below the top HUD band, on no HUD panel) %.1f s or more for %s at %d m and %d m, from the killer's camera and from the side" % [STAR_SEEN_S, ", ".join(STAR_WEAPONS), int(CLOSE_M), int(RANGE_M)],
		g != null and star_worst >= STAR_SEEN_S - 0.001, "worst %.2f s: %s" % [star_worst, ", ".join(star_lines)])
	AccessSettings.reduced_motion = true
	var still: Dictionary = await watch_kill(victim, killer, &"pug_pistol", 90.0)
	AccessSettings.reduced_motion = false
	check("arc: reduced motion flies nothing, and the kill is still logged", g != null and int(still.path) == 0 and still.share == 0.0 and int(still.logged) == 1,
		"%d body frames, share %.2f %%, %d logged" % [int(still.path), still.share * 100.0, int(still.logged)])
	if kept_stats:
		killer.current_weapon.stats = kept_stats
	DeviceClass.current = kept_class

# ---- the mix ---------------------------------------------------------------------------------------

func on_voice_bus(bus: StringName) -> bool:
	var name := str(bus)
	for i in AudioServer.bus_count:
		if name == "Voice":
			return true
		var index := AudioServer.get_bus_index(name)
		if index <= 0:
			return false
		name = str(AudioServer.get_bus_send(index))
	return false

## The amplify effects on a bus and on every bus it sends to (a duck)
func effects_db(bus: StringName) -> float:
	var total := 0.0
	var name := str(bus)
	for i in AudioServer.bus_count:
		var index := AudioServer.get_bus_index(name)
		if index < 0:
			break
		for k in AudioServer.get_bus_effect_count(index):
			var fx := AudioServer.get_bus_effect(index, k)
			if fx is AudioEffectAmplify and AudioServer.is_bus_effect_enabled(index, k):
				total += (fx as AudioEffectAmplify).volume_db
		if index == 0:
			break
		name = str(AudioServer.get_bus_send(index))
	return total

## A playing source's level at the listener, dB: the loudest 50 ms of its samples, its own volume, its bus chain, the
## chain's amplify effects, and the distance the way the player attenuates
func level_at(node: Node, ear: Vector3) -> float:
	var stream: AudioStream = node.get("stream")
	var level := SoundCues.loudness_db(stream) + float(node.get("volume_db")) + SoundCues.bus_chain_db(node.get("bus")) + effects_db(node.get("bus"))
	var p3 := node as AudioStreamPlayer3D
	if p3:
		var d := maxf(p3.global_position.distance_to(ear), 0.01)
		if p3.max_distance > 0.0 and d > p3.max_distance:
			return -INF
		match p3.attenuation_model:
			AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE:
				level += minf(0.0, 20.0 * log(p3.unit_size / d) / log(10.0))
			AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE:
				level += minf(0.0, 40.0 * log(p3.unit_size / d) / log(10.0))
			AudioStreamPlayer3D.ATTENUATION_LOGARITHMIC:
				level += minf(0.0, -20.0 * log(d / p3.unit_size))
	return level

func playing_sources(node: Node, out: Array) -> void:
	if (node is AudioStreamPlayer or node is AudioStreamPlayer3D or node is AudioStreamPlayer2D) and node.get("playing") and node.get("stream") != null:
		out.append(node)
	for child in node.get_children():
		playing_sources(child, out)

func section_mix() -> void:
	var g := gags()
	var p := player()
	var units := pair()
	var victim: BaseCharacter = units[0]
	var killer: BaseCharacter = units[1]
	if not check("mix: the player, a gag node and its sound players are in the match (precondition)", g != null and p != null and g.has_method("sound_players") and not (g.call("sound_players") as Array).is_empty()):
		return
	var ear := p.global_position + Vector3.UP * 1.6
	var kept := victim.global_position
	place(victim, p.global_position + Vector3(RANGE_M, 0.0, 0.0))
	var gag_players: Array = g.call("sound_players")
	var shot := ArmsSound.audio_of(p.current_weapon)
	ko(victim, killer)
	var frames_heard := 0
	var frames_loudest := 0
	var worst := INF
	var rival := ""
	var known := true
	var started := -1
	for f in 90:
		await physics_frame
		if shot and shot.stream and f % 6 == 0: # the listener's own gun, 10 rounds a second, at its own shot volume
			shot.volume_db = p.current_weapon.stats.shot_volume_db
			shot.play()
		var playing: Array = []
		playing_sources(root, playing)
		# The gag's own players are read in game time (KillGags.sounding): the mixer plays in wall time, and under
		# load 16 s of wall time passed between the kill and the next frame (2026-11-25): the 0.58 s sound was over.
		var gag_level := -INF
		for node: Node in g.call("sounding"):
			gag_level = maxf(gag_level, level_at(node, ear))
			known = known and SoundCues.loudness_known(node.get("stream"))
		var other := -INF
		var other_name := ""
		for node: Node in playing:
			if on_voice_bus(node.get("bus")) or gag_players.has(node):
				continue
			var level := level_at(node, ear)
			if level > other:
				other = level
				other_name = "%s (%s)" % [node.name, str(node.get("stream").resource_path).get_file()]
		if gag_level > -INF and started < 0:
			started = f
		if started >= 0 and f - started < roundi(MIX_S * 60.0):
			frames_heard += 1 if gag_level > -INF else 0
			frames_loudest += 1 if gag_level > other else 0
			if gag_level - other < worst:
				worst = gag_level - other
				rival = other_name
	metric("slapstick_mix_margin_db", worst if worst < INF else -99.0)
	check("mix: a kill %d m from the listener starts a gag sound whose loudness is measured from its samples" % int(RANGE_M), started >= 0 and known, "started at frame %d, measured %s" % [started, known])
	check("mix: for %.1f s the gag sound plays and is the loudest non-voice source at the listener, under the listener's own gun fire" % MIX_S,
		started >= 0 and frames_heard == roundi(MIX_S * 60.0) and frames_loudest == frames_heard and shot != null,
		"heard %d and loudest %d of %d frames, worst margin %.1f dB against %s" % [frames_heard, frames_loudest, roundi(MIX_S * 60.0), worst, rival])
	await sim_seconds(0.5)
	check("mix: the world is back at its own level 1 s after the gag", is_zero_approx(effects_db(&"World")), "%.1f dB" % effects_db(&"World"))
	await revive(victim)
	place(victim, kept)

# ---- the cost --------------------------------------------------------------------------------------

func node_names(node: Node, out: Dictionary) -> void:
	out[str(node.get_path())] = true
	for child in node.get_children():
		node_names(child, out)

func count_nodes(node: Node) -> int:
	var n := 1
	for child in node.get_children():
		n += count_nodes(child)
	return n

var _tris := {}

func triangles_of(mesh: Mesh) -> int:
	if not _tris.has(mesh):
		var n := 0
		for surface in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surface)
			var index = arrays[Mesh.ARRAY_INDEX]
			n += (index.size() if index != null and index.size() > 0 else (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		_tris[mesh] = n
	return _tris[mesh]

## The triangles of the bodies the puffs hid: what the stand-ins fly in place of
func hidden_triangles(units: Array) -> int:
	var n := 0
	for u: BaseCharacter in units:
		if u.visual and not u.visual.visible:
			var body := RoleLook.body_of(u.visual)
			n += triangles_of(body.mesh) if body and body.mesh else 0
	return n

func section_cost() -> void:
	var g := gags()
	var kept_class: int = DeviceClass.current
	DeviceClass.current = DeviceClass.Kind.CHROMEBOOK
	var p := player()
	var victims: Array = characters().filter(func(c: BaseCharacter) -> bool: return c != p)
	if p:
		victims.append(p) # the player last: its killcam starts 0.8 s later, when every gag is in the air
	if not check("cost: 10 units to beat and a gag node (precondition)", victims.size() == 10 and g != null, "%d units" % victims.size()):
		DeviceClass.current = kept_class
		return
	var blues := team_units(BaseCharacter.Team.BLUE)
	var reds := team_units(BaseCharacter.Team.RED)
	ko(victims[0], reds[0] if victims[0].team == 0 else blues[0]) # the first kill makes what the gags pool
	await sim_seconds(2.0)
	await revive(victims[0])
	var layer := main_node.get_node_or_null("CharmLayer")
	var nodes0 := count_nodes(g) # the gags' own nodes; the layer's other pools (SentPacking's puffs) grow as the base's do
	var names0 := {}
	node_names(layer, names0)
	var made := {}
	var launched0: int = g.get("launched")
	var peak := {"draw": 0, "transparent": 0, "particles": 0, "triangles": 0, "quads": 0, "bodies": 0, "flights": 0, "body_triangles": 0}
	var spent: Array = []
	var most_nodes := nodes0
	var layer_nodes := count_nodes(layer)
	var extra := -1000000
	var draws_ok := true
	var largest := 0 # the largest body of the units that fly: the triangle bar is COST.bodies of it
	for u: BaseCharacter in victims:
		var body := RoleLook.body_of(u.visual) if u.visual else null
		largest = maxi(largest, triangles_of(body.mesh) if body and body.mesh else 0)
	var tri_bar := int(COST.bodies) * largest
	for f in 150:
		if f < 60 and f % 6 == 0:
			var v: BaseCharacter = victims[f / 6]
			ko(v, reds[0] if v.team == 0 else blues[0])
		await physics_frame
		var cost: Dictionary = g.call("frame_cost")
		for key: String in peak:
			peak[key] = maxi(peak[key], int(cost[key]))
		draws_ok = draws_ok and int(cost.draw) <= int(cost.bodies) + 1
		extra = maxi(extra, int(cost.body_triangles) - hidden_triangles(victims))
		spent.append(float(cost.update_us))
		most_nodes = maxi(most_nodes, count_nodes(g))
		if count_nodes(layer) > layer_nodes:
			layer_nodes = count_nodes(layer)
			var names := {}
			node_names(layer, names)
			for n: String in names:
				if not names0.has(n):
					made[n.get_file()] = true
	metric("slapstick_update_us_mean", mean(spent))
	print("SLAPSTICK cost 10 kills in 1 s (Chromebook): peak %s, nodes under the gag node %d (at the start %d), update mean %.1f us" % [str(peak), most_nodes, nodes0, mean(spent)])
	check("cost: 10 kills in one second on the Chromebook class launch 10 gags, more than %d of them in the air at once (the subject ran)" % COST.bodies,
		int(g.get("launched")) - launched0 == 10 and peak.flights > int(COST.bodies), "launched %d, %d in the air at once" % [int(g.get("launched")) - launched0, peak.flights])
	check("cost: %d full bodies in the air at most, and that many flew (a kill beyond them has its trail and star only)" % COST.bodies,
		peak.bodies == int(COST.bodies), "%d bodies at most, %d flights" % [peak.bodies, peak.flights])
	check("cost: one draw call a body and one for every blob and star (%d or fewer in all), %d transparent surface, %d particles, %d quads or fewer" % [COST.draw, COST.transparent, COST.particles, COST.quads],
		draws_ok and peak.draw > 0 and peak.draw <= int(COST.draw) and peak.transparent <= int(COST.transparent) and peak.particles <= int(COST.particles) and peak.quads <= int(COST.quads), str(peak))
	check("cost: the stand-ins are real bodies (triangles counted), %d x the largest body (%d) or fewer in the air at any time" % [COST.bodies, tri_bar],
		peak.body_triangles > 0 and largest > 0 and peak.body_triangles <= tri_bar, "%d body triangles in the air at most (%d over the bodies the puffs hid)" % [peak.body_triangles, extra])
	check("cost: the update takes %.0f us a frame or less on average" % UPDATE_BUDGET_US, mean(spent) <= UPDATE_BUDGET_US, "%.1f us" % mean(spent))
	check("cost: the gags make no node after the first kill (%d under the gag node)" % nodes0, most_nodes == nodes0 and nodes0 > 1,
		"%d at most; new under the rest of the charm layer: %s" % [most_nodes, str(made.keys())])
	for v: BaseCharacter in victims:
		await revive(v)
	DeviceClass.current = kept_class

# ---- the match server ------------------------------------------------------------------------------

func section_server() -> void:
	var on_client := gags() != null
	var kept: int = gm.net_role
	var old := main_node.get_node_or_null("CharmLayer")
	if old:
		old.name = "CharmLayerOld"
		old.queue_free()
		await frames(2)
	gm.net_role = GameManager.NetRole.SERVER
	var layer := CharmLayer.attach(main_node)
	await frames(2)
	var on_server := get_nodes_in_group("kill_gags").size()
	check("server: a client's charm layer has a gag node (precondition) and a match server's has none", on_client and on_server == 0,
		"client %s, server %d" % [on_client, on_server])
	gm.net_role = kept
	if layer:
		layer.queue_free()

# ---- the killcam -----------------------------------------------------------------------------------

func section_killcam() -> void:
	await boot(11)
	var p := player()
	var cam := main_node.get_node_or_null("Killcam") as Killcam
	var recorder := main_node.get_node_or_null("ReplayRecorder") as ReplayRecorder
	var g := gags()
	if not check("killcam: the match carries a player, a killcam and a recorder (precondition)", cam != null and p != null and recorder != null):
		await unboot()
		return
	await sim_seconds(7.0)
	var killer: BaseCharacter = null
	for u in team_units(BaseCharacter.Team.RED):
		if not u.health_component.is_dead:
			killer = u
			break
	var ended := [false]
	cam.ended.connect(func(_skipped: bool) -> void: ended[0] = true)
	var bar := ""
	var rows: Array = [] # [match time, body on screen, body's angle off the view axis, killer's angle]
	var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	p.health_component.take_damage(1000.0, false, killer)
	for i in 12 * 60:
		await physics_frame
		await process_frame
		if cam.active:
			bar = cam._title.text
			var body := Vector3.INF
			if g:
				for e: Array in g.call("drawn"):
					if int(e[2]) == 2 or (int(e[2]) == 1 and not body.is_finite()):
						body = e[0] # the flying body, or its star
			var forward := -cam.camera.global_transform.basis.z
			var puppet: BaseCharacter = cam.replay.puppet(recorder.id_of(killer))
			var on := body.is_finite() and not cam.camera.is_position_behind(body) and view.has_point(cam.camera.unproject_position(body))
			var body_angle := forward.angle_to(body - cam.camera.global_position) if body.is_finite() else PI
			var killer_angle := forward.angle_to(puppet.global_position + Vector3.UP - cam.camera.global_position) if puppet else PI
			rows.append([gm.match_time, on, body_angle, killer_angle])
		if ended[0]:
			break
	var last: Array = rows.filter(func(r: Array) -> bool: return float(r[0]) >= float(rows.back()[0]) - 1.0) if not rows.is_empty() else []
	var on_screen := last.filter(func(r: Array) -> bool: return r[1]).size()
	var subject := last.filter(func(r: Array) -> bool: return r[1] and float(r[2]) < float(r[3])).size()
	check("killcam: it ran and ended (precondition)", ended[0] and last.size() >= 30, "%d frames in its last second" % last.size())
	check("killcam: in its last second the victim's flying body (or its star) is on screen 80 % of the frames or more", not last.is_empty() and on_screen >= 0.8 * last.size(),
		"%d of %d frames" % [on_screen, last.size()])
	check("killcam: and it is the subject there: nearer the middle of the frame than the killer", not last.is_empty() and subject >= 0.8 * last.size(),
		"%d of %d frames" % [subject, last.size()])
	# lane juice (ruling 8b/15c): the death card may open the line with a joke verb; the bar must still name the killer
	# and keep the weapon line after it. A planted bar with the killer line removed must fail the same test.
	var weapon: String = killer.current_weapon.weapon_name if killer and killer.current_weapon else ""
	check("killcam: the killer-line test rejects a bar with the killer line removed (planted)", killer != null and not _keeps_killer_line(bar.get_slice("\n", 1), killer, weapon), bar.get_slice("\n", 1))
	check("killcam: the bar keeps the killer line (name, weapon)", _keeps_killer_line(bar, killer, weapon), bar)
	await unboot()

# ---- the same sim ----------------------------------------------------------------------------------

func section_same_sim() -> void:
	var runs: Array = []
	var launched: Array = []
	for on: bool in [true, true, false]: # the first boot of a process warms caches (tests/suites/determinism.gd compares runs 2 and 3)
		var script: Script = load(GAGS_PATH) if ResourceLoader.exists(GAGS_PATH) else null
		if script:
			script.set("enabled", on)
		await boot(7)
		await replace_player_with_bot()
		var samples: Array = []
		for k in int(SIM_S / 5.0):
			await sim_seconds(5.0)
			var row: Array = []
			for c: BaseCharacter in characters():
				row.append([c.global_position, c.health_component.current_hp])
			row.append([gm.blue_tickets, gm.red_tickets])
			samples.append(row)
		runs.append(samples)
		launched.append(int(gags().get("launched")) if gags() else -1)
		await unboot()
		if script:
			script.set("enabled", true)
	var first_diff := -1
	for k in runs[1].size():
		var a: Array = runs[1][k]
		var b: Array = runs[2][k]
		var same: bool = a.size() == b.size() and a.back() == b.back()
		for j in mini(a.size(), b.size()) - 1:
			same = same and (a[j][0] as Vector3).distance_to(b[j][0]) <= 0.001 and absf(a[j][1] - b[j][1]) <= 0.001
		if not same and first_diff < 0:
			first_diff = k
	check("same sim: the run with the gags on launched some and the run with them off none (the subject ran)", launched[1] > 0 and launched[2] == 0, "on %d, off %d" % [launched[1], launched[2]])
	check("same sim: seed 7 plays the same %d s with the gags on and off (positions, health, tickets every 5 s)" % int(SIM_S), first_diff < 0 and launched[1] > 0,
		"first difference after %d s" % ((first_diff + 1) * 5) if first_diff >= 0 else "identical")

## The killcam bar's first line names the killer and keeps the weapon line ("<verb> by <killer>  -  <weapon>, N m")
func _keeps_killer_line(bar: String, killer: BaseCharacter, weapon: String) -> bool:
	var line := bar.get_slice("\n", 0)
	return killer != null and line.contains(" by " + killer.character_name) and line.contains("  -  " + (weapon if weapon != "" else "unknown weapon") + ", ")
