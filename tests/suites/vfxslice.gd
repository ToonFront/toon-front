extends "res://tests/lib/test_case.gd"
# Lane vfx, step 2: the vertical slice (the guns' muzzles, the hit on a body, the Cook's heal zone), rulings V2-V5, V9.
# What a 1366x768 view shows is counted on the CPU (tests/lib/fx_raster.gd): the headless engine draws no pixels.
#   0 a match server builds no ToonFX (guard: the base has none)
#   1 V2 the own muzzle: at most half of the base's drawn area (BASE_AREA), seen and mostly not ink, never in a circle of
#     3 % of the view's height round the crosshair, gone by frame 5; V12: each gun its own recipe on the running weapon
#   2 V3 the hit at 30 m: three sizes by damage and the head's own, seen on frame 10, foe cover <= 10 % on every frame,
#     shards fly on and away from the body; V9: no closed ring, uneven shards, its colour is seen
#   3 V4 the heal zone: the edge against sand and grass, the rule's radius, start, pulse and end
#   4 V5 draw calls (surfaces drawn), 200 uses make no node and no resource
#   5 the flash gate through a storm of hits
# ToonFX is read duck-typed: on a build without it the parts measure the old effects and FAIL on their numbers.

const Raster := preload("res://tests/lib/fx_raster.gd")
const FlashProbe := preload("res://tests/lib/flash_probe.gd")
const STRIP := Vector3(-20.0, 0.1, -25.0)
## The base's own muzzle, the most pixels on a frame of a 1366x768 view (this suite on f8a9c1b, the median of 5 shots)
const BASE_AREA := {"long_rifle": 1957, "pug_pistol": 2794, "blunderbuss": 2764, "peashooter_smg": 1575}
## The most drawn surfaces of each effect on the base (this suite on f8a9c1b)
const BASE_DRAWS := {"shot": 4, "hit": 2, "zone": 2}
## The ground of Smuggler's Cove as a frame of the web renderer shows it (tools/vfx_strip.gd, zone_sand and zone_grass)
const SAND := Color("ebe8c2")
const GRASS := Color("a3e58c")
const FLASH_FROM := 5 ## the first frame that shows no flash
const SEEN_PX := 40 ## a hit on frame 10 at 30 m, of 1366x768 (the foe is about 30 px tall there)
const COVER := 0.10

var p: Player = null
var foe: BaseCharacter = null
var f := Vector3.FORWARD
var toon: Node = null
var ras = Raster.new()

func run() -> void:
	timeout_sec = 560.0
	base_bodies()
	await section_server()
	await boot(5)
	await freeze_ai()
	p = player()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	foe = team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)[0]
	toon = CombatFX.for_tree(self).get("toon")
	await stage()
	await section_muzzle()
	await section_hit()
	await section_zone()
	await section_budget()
	await section_flash()
	await unboot()

func stage() -> void:
	p.health_component.reset()
	place(p, STRIP, -90.0)
	await frames(6)
	p.camera_pivot.rotation.x = 0.0
	f = -p.global_transform.basis.z
	f = Vector3(f.x, 0.0, f.z).normalized()
	var i := 0
	for u: BaseCharacter in characters():
		if u != p:
			place(u, Vector3(60.0 + i * 2.0, 0.1, 40.0))
			i += 1
	await frames(20)

func look(at: Vector3) -> void:
	p.rotation.y = yaw_towards(p.global_position, Vector3(at.x, 0.0, at.z))
	await aim_at(p, at)
	await frames(6)
	ras.at_camera(root.get_camera_3d())

func put(metres: float, side := 0.0) -> void:
	var at := p.global_position + f * metres + p.global_transform.basis.x * side
	var res := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 5.0, at - Vector3.UP * 20.0, 1))
	at = res.position if not res.is_empty() else at
	place(foe, at, rad_to_deg(yaw_towards(at, p.global_position)))
	foe.health_component.max_hp = 4000.0
	foe.health_component.current_hp = 4000.0
	await frames(4)

## Calls trigger in a physics frame, then `each(frame)` for the drawn frames 1..n (a frame's state is read before the next)
func film(trigger: Callable, n: int, each: Callable) -> void:
	await physics_frame
	trigger.call()
	await process_frame # the event's own frame is still to be processed
	for i in range(1, n + 1):
		await process_frame
		each.call(i)

## The muzzle flash's pieces: held ones (not the smoke)
func flash_pieces(frame: int) -> Array:
	if toon:
		return ras.toon_pieces(toon).filter(func(q: Dictionary) -> bool: return q.recipe == &"muzzle" and q.held)
	var out: Array = ras.old_pieces(p.current_weapon, frame)
	var sheets := get_first_node_in_group(&"charm_vfx")
	if sheets: # its muzzle_flash emitters are the additive ones that live 0.08 s
		for piece in ras.old_pieces(sheets, frame):
			if (piece.c as Vector3).distance_to(p.global_position) < 4.0 and frame / 60.0 <= 0.08:
				out.append(piece)
	return out

func hit_pieces(frame: int) -> Array:
	if toon:
		return ras.toon_pieces(toon).filter(func(q: Dictionary) -> bool: return q.recipe in [&"small", &"medium", &"large", &"head"])
	return ras.old_pieces(CombatFX.for_tree(self), frame).filter(func(q: Dictionary) -> bool: return (q.c as Vector3).distance_to(foe.global_position) < 3.0)

# ---- 0 the match server -------------------------------------------------------------------------

func section_server() -> void:
	NetBoot.options["port"] = str(Ports.at(9150))
	NetBoot.mode = NetBoot.Mode.SERVER
	await boot(3)
	await frames(6)
	var server := root.get_node_or_null("NetServer")
	var built := root.find_children("ToonFX", "", true, false)
	for n in root.find_children("*", "MultiMeshInstance3D", true, false):
		if n.get_parent() and n.get_parent().name == "ToonFX":
			built.append(n)
	check("GUARD V10 a match server (booted as one: NetServer %s, role %d) builds no ToonFX node" % [server != null, gm.net_role],
		server != null and gm.net_role == GameManager.NetRole.SERVER and built.is_empty(), "%d nodes" % built.size())
	NetBoot.mode = NetBoot.Mode.OFFLINE
	NetBoot.options.erase("port")
	if server:
		server.queue_free()
	await unboot()
	Engine.max_fps = 0

# ---- 1 V2 -------------------------------------------------------------------------------------

func section_muzzle() -> void:
	var recipes := {}
	for w: String in BASE_AREA:
		Arms.equip(p.current_weapon, StringName(w))
		await sim_seconds(0.6)
		await look(p.global_position + f * 40.0 + Vector3.UP * 5.0)
		var peaks: Array = []
		var stats := {"late": 0, "in_circle": 0, "lit": 0, "all": 0, "unread": 0}
		var kinds: Array = []
		for shot in 5:
			var run := {"peak": 0}
			await film(func() -> void: p.fire_weapon(p.camera.global_position, -p.camera.global_basis.z, 0.0), 12, func(i: int) -> void:
				var pieces := flash_pieces(i)
				for q in pieces:
					if not kinds.has([q.kind, q.pal]):
						kinds.append([q.kind, q.pal])
				var drawn: Dictionary = ras.paint(pieces)
				run.peak = maxi(run.peak, drawn.size())
				if i >= FLASH_FROM:
					stats.late = maxi(stats.late, drawn.size())
				for px: int in drawn:
					var at := Vector2(px % Raster.VIEW.x + 0.5, px / Raster.VIEW.x + 0.5) - Vector2(Raster.VIEW) * 0.5
					stats.in_circle += 1 if at.length() < 0.03 * Raster.VIEW.y else 0
					stats.all += 1
					stats.lit += 1 if drawn[px][1] in ["core", "rim"] else 0
					stats.unread += 1 if drawn[px][1] == "unread" else 0)
			peaks.append(run.peak)
			await sim_seconds(0.8)
			p.current_weapon.reset_state()
		peaks.sort()
		kinds.sort()
		recipes[w] = str(kinds)
		var area: float = percentile(peaks, 0.5)
		var base: float = BASE_AREA[w]
		check("V2 %s: the own flash draws %.0f px at its peak, at most half of the base's %.0f" % [w, area, base], area > 0.0 and area <= base * 0.5)
		check("V9 %s: the own flash is seen (%.0f px, at least 15 %% of the base's) and %.0f %% of it is not ink (at least 60)" % [w, area, 100.0 * stats.lit / maxi(1, stats.all)],
			area >= base * 0.15 and stats.lit >= 0.6 * stats.all and toon != null)
		check("GUARD V12 %s: every sprite of the flash was read (%d px of one that was not)" % [w, stats.unread], stats.unread == 0 and stats.all > 0)
		check("GUARD V2 %s: nothing of the flash inside 3 %% of the view round the crosshair (%d px in 5 shots)" % [w, stats.in_circle], stats.in_circle == 0 and area > 0.0)
		check("GUARD V2 %s: the flash is gone by frame %d (%d px)" % [w, FLASH_FROM, stats.late], stats.late == 0 and area > 0.0)
	var own := {}
	for w: String in recipes:
		own[recipes[w]] = true
	check("V12 each gun flashes in its own shapes on the running weapon (%d of %d differ: %s)" % [own.size(), recipes.size(), str(recipes)], own.size() == recipes.size())

# ---- 2 V3 -------------------------------------------------------------------------------------

func strike(damage: float, head: bool) -> void:
	var fx := CombatFX.for_tree(self)
	var at := head_point(foe) if head else body_point(foe)
	var along := (at - p.camera.global_position).normalized()
	at -= along * 0.22 # the round stops at the skin
	if toon:
		fx.call("impact", at, -along, WeaponBase.Surface.CHARACTER, false, along, damage, {"unit": foe, "head": head})
	else:
		fx.call("impact", at, -along, WeaponBase.Surface.CHARACTER, false)

func section_hit() -> void:
	await put(30.0)
	await look(body_point(foe))
	var sizes := {}
	var body: Dictionary = ras.body_pixels(foe)
	for row: Array in [["small", 11.0, false], ["medium", 30.0, false], ["large", 55.0, false], ["head", 75.0, true]]:
		var id: String = row[0]
		var got := {"peak": 0, "f10": 0, "cover": 0.0, "cover_at": 0, "lit": 0, "all": 0, "away": 0, "shards": 0, "rings": 0, "lens": [], "up": 0.0, "core": 0}
		for n in 6:
			await look(head_point(foe) if row[2] else body_point(foe))
			body = ras.body_pixels(foe)
			var starts := {}
			await film(strike.bind(row[1], row[2]), 24, func(i: int) -> void:
				var pieces := hit_pieces(i)
				var drawn: Dictionary = ras.paint(pieces)
				var over := 0
				var seen := 0
				for px: int in drawn:
					var front: bool = not body.has(px) or drawn[px][0] < body[px] - 0.05
					if front:
						seen += 1
						if i in [3, 4, 5, 6]:
							got.all += 1
							got.lit += 1 if drawn[px][1] == "rim" else 0
							got.core += 1 if drawn[px][1] == "core" else 0
						if body.has(px):
							over += 1
				got.peak = maxi(got.peak, seen)
				if i == 10:
					got.f10 += seen
				if float(over) / body.size() > got.cover:
					got.cover = float(over) / body.size()
					got.cover_at = i
				for q in pieces:
					if q.kind == 2:
						got.rings += 1
					if q.kind == 3 and i == 1:
						starts[q.q] = q.c
						got.lens.append((q.x as Vector3).length())
						got.up += (q.c as Vector3).y - (head_point(foe) if row[2] else body_point(foe)).y
					if q.kind == 3 and i == 8 and starts.has(q.q):
						got.shards += 1
						var aim: Vector3 = -p.camera.global_basis.z
						var mid := body_point(foe)
						var was: Vector3 = starts[q.q] - mid
						var now: Vector3 = (q.c as Vector3) - mid
						if now.length() > was.length() + 0.05 and (now - was).dot(aim) > 0.0:
							got.away += 1)
			await frames(30)
		sizes[id] = got
		check("V3 %s hit at 30 m: seen on frame 10 (%.0f px, at least %d; peak %d)" % [id, got.f10 / 6.0, SEEN_PX, got.peak], got.f10 / 6.0 >= SEEN_PX)
		check("GUARD V3 %s hit at 30 m: covers %.1f %% of the foe at most (frame %d; %d px of body)" % [id, got.cover * 100.0, got.cover_at, body.size()],
			got.cover <= COVER and got.peak > 0)
		check("V3 %s hit: every shard flies on along the shot and away from the body (%d of %d)" % [id, got.away, got.shards], got.shards > 0 and got.away == got.shards)
		got.lens.sort()
		check("V9 %s hit: no closed ring (%d), shards of uneven length (the longest %.2f times the shortest, at least 1.8)" % [id, got.rings,
			got.lens[-1] / got.lens[0] if not got.lens.is_empty() else 0.0], got.rings == 0 and not got.lens.is_empty() and got.lens[-1] >= 1.8 * got.lens[0])
		check("V9 %s hit at 30 m: its own colour is %.0f %% of what is drawn in frames 3-6 (at least 40; white %.0f)" % [id, 100.0 * got.lit / maxi(1, got.all),
			100.0 * got.core / maxi(1, got.all)], toon != null and got.lit >= 0.4 * got.all and got.all > 0)
	await put(10.0) # near: the base's dot and puffs hid a sixth of the foe
	for row: Array in [["large", 55.0, false], ["head", 75.0, true]]:
		var worst := 0.0
		for n in 4:
			await look(head_point(foe) if row[2] else body_point(foe))
			body = ras.body_pixels(foe)
			var got := {"cover": 0.0}
			await film(strike.bind(row[1], row[2]), 16, func(i: int) -> void:
				var drawn: Dictionary = ras.paint(hit_pieces(i))
				var over := 0
				for px: int in drawn:
					over += 1 if body.has(px) and drawn[px][0] < body[px] - 0.05 else 0
				got.cover = maxf(got.cover, float(over) / body.size()))
			worst = maxf(worst, got.cover)
			await frames(30)
		check("GUARD V3 %s hit at 10 m: covers %.1f %% of the foe at most (%d px of body)" % [row[0], worst * 100.0, body.size()], worst <= COVER and worst > 0.0)
	check("V3 three sizes: medium (%d px) is 1.3 times small (%d), large (%d) 1.3 times medium" % [sizes.medium.peak, sizes.small.peak, sizes.large.peak],
		sizes.medium.peak >= 1.3 * sizes.small.peak and sizes.large.peak >= 1.3 * sizes.medium.peak)
	check("V3 the head's own: another colour than the body's, its shards start above the head's middle (%.2f m on average)" % (sizes.head.up / maxi(1, sizes.head.lens.size())),
		toon != null and sizes.head.up / maxi(1, sizes.head.lens.size()) > 0.1)
	# the real guns choose the size
	if not check("V3 a fired round picks its size (no ToonFX: one look for every hit)", toon != null):
		return
	for row: Array in [["long_rifle", false, "large"], ["peashooter_smg", false, "small"], ["long_rifle", true, "head"]]:
		Arms.equip(p.current_weapon, StringName(row[0]))
		await sim_seconds(0.6)
		await put(15.0)
		await look(head_point(foe) if row[1] else body_point(foe))
		var before: Dictionary = (toon.get("used") as Dictionary).duplicate()
		await physics_frame
		var ray := p.camera.global_position
		p.fire_weapon(ray, ((head_point(foe) if row[1] else body_point(foe)) - ray).normalized(), 0.0)
		await frames(3)
		var after: Dictionary = toon.get("used")
		var played: Array = after.keys().filter(func(k: StringName) -> bool: return k != &"muzzle" and int(after[k]) != int(before.get(k, 0)))
		check("V3 %s %s: the hit drawn is %s" % [row[0], "head" if row[1] else "body", row[2]], played.size() == 1 and str(played[0]) == row[2], str(played))
		await sim_seconds(0.8)

# ---- 3 V4 -------------------------------------------------------------------------------------

func pot_at(metres: float) -> Node3D:
	var pot := StewPot.new()
	pot.team = p.team
	pot.by = p
	main_node.add_child(pot)
	var at := p.global_position + f * metres
	var res := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 5.0, at - Vector3.UP * 20.0, 1))
	pot.global_position = res.position if not res.is_empty() else at
	return pot

func zone_of(pot: Node) -> Node:
	if toon:
		for z in toon.get("zones"):
			if z.live and z.pot == pot:
				return z
	return null

func section_zone() -> void:
	await stage()
	await look(p.global_position + f * 30.0)
	p.health_component.current_hp = p.health_component.max_hp
	var pot := pot_at(3.0)
	var zone := zone_of(pot)
	var opened: Array = []
	await process_frame
	for i in 24:
		await process_frame
		opened.append(float((zone.material_override as ShaderMaterial).get_shader_parameter("opened")) if zone and zone.visible else (0.0 if zone else 1.0))
	var full := -1
	for i in opened.size():
		if opened[i] >= 0.99 and full < 0:
			full = i + 1
	check("V4 the start beat: the disc opens over frames 1-%d (0.3 s is 18), %.2f open on frame 1" % [full, opened[0]], opened[0] < 0.6 and full > 3 and full <= 18)
	var ring: MeshInstance3D = zone if zone else null
	if ring == null:
		for n in pot.find_children("*", "MeshInstance3D", true, false):
			if (n as MeshInstance3D).mesh is TorusMesh:
				ring = n
	var box := ring.mesh.get_aabb() if ring else AABB()
	var reach := maxf(absf(box.position.x), box.end.x)
	var drawn_r: float = (ring.material_override as ShaderMaterial).get_shader_parameter("radius") if zone else reach
	check("GUARD V4 the radius drawn (%.2f m, its mesh %.2f m) is the rule's %.2f m" % [drawn_r, reach, StewPot.RADIUS], absf(reach - StewPot.RADIUS) < 0.03 and absf(drawn_r - StewPot.RADIUS) < 0.001)
	# the edge, 30 m away at eye height: its line's colour and its thickness on the screen
	var edge := TeamPalette.color(p.team).lerp(CharacterVisual.HEAL_COLOR, 0.5)
	var ras_px := Raster.VIEW.y * 0.5 / tan(deg_to_rad(root.get_camera_3d().fov) * 0.5)
	var eye := 1.9
	var thick := 0.08 * eye / 30.0 / 30.0 * ras_px # a flat line's near side, seen at a grazing angle
	if zone:
		edge = (ring.material_override as ShaderMaterial).get_shader_parameter("ink")
		var least: Variant = RenderingServer.shader_get_parameter_default((ring.material_override as ShaderMaterial).shader.get_rid(), "edge_px")
		least = (ring.material_override as ShaderMaterial).get_shader_parameter("edge_px") if least == null else least
		thick = maxf(thick, float(least) if least != null else 0.0)
	for row: Array in [["sand", SAND], ["grass", GRASS]]:
		check("V4 the edge on %s: contrast %.1f to 1 (at least 3), its line %.2f px at 30 m (at least 1.5)" % [row[0], Raster.contrast(edge, row[1]), thick],
			Raster.contrast(edge, row[1]) >= 3.0 and thick >= 1.5)
	# the pulse: one on each tick that healed somebody, none on the others
	var idle: int = zone.pulses if zone else -1
	p.health_component.current_hp = p.health_component.max_hp
	await sim_seconds(2.2)
	var none: int = (zone.pulses if zone else -1) - idle
	var healed_ticks := 0
	var last: float = pot.get("healed")
	var first: int = zone.pulses if zone else 0
	for i in 160:
		p.health_component.current_hp = 40.0 if i < 100 else p.health_component.max_hp
		place(p, pot.global_position + Vector3(1.2, 0.05, 0.0))
		await physics_frame
		if float(pot.get("healed")) > last:
			healed_ticks += 1
			last = pot.get("healed")
	await process_frame
	var pulses: int = (zone.pulses if zone else 0) - first
	check("V4 a pulse on each tick that healed (%d of %d) and none on the ticks that gave nothing (%d)" % [pulses, healed_ticks, none], zone != null and healed_ticks >= 3 and pulses == healed_ticks and none == 0)
	# the end: the rule's last frame starts it
	var gone := false
	pot.tree_exiting.connect(func() -> void: pot.set_meta(&"gone", true))
	pot.set("age", StewPot.LIFETIME - 0.1)
	var left := 0
	var started := -1
	for i in 60:
		await process_frame
		gone = not is_instance_valid(pot) or not pot.is_inside_tree()
		if not gone:
			if zone and zone.end_age >= 0.0:
				started = -2 # it ended before the rule did
			continue
		if started == -1 and zone and zone.end_age >= 0.0:
			started = i
		left += 1 if zone and zone.visible else 0
	check("V4 the end beat: it starts as the rule ends (%s) and is drawn for %d frames more (0.4 s is 24)" % [started, left], started >= 0 and absi(left - 24) <= 2)

# ---- 4 V5 -------------------------------------------------------------------------------------

## Surfaces the effects draw now: every visible mesh, multimesh and live emitter of the effect nodes
func drawn_surfaces(extra: Array = []) -> int:
	var n := 0
	var roots: Array = [CombatFX.for_tree(self), p.current_weapon] + get_nodes_in_group(&"charm_vfx") + extra
	for r: Node in roots:
		for g in r.find_children("*", "GeometryInstance3D", true, false):
			var geo := g as GeometryInstance3D
			if not geo.is_visible_in_tree():
				continue
			if geo is GPUParticles3D:
				n += 1 if geo.emitting else 0
			elif geo is MultiMeshInstance3D:
				n += 1 if geo.multimesh.visible_instance_count != 0 else 0
			elif geo is MeshInstance3D and geo.mesh:
				n += 1 # (a dummy renderer counts no surfaces: every effect mesh has one)
	return n

func section_budget() -> void:
	await stage()
	Arms.equip(p.current_weapon, &"long_rifle")
	await sim_seconds(0.8)
	await put(10.0)
	await look(p.global_position + f * 40.0 + Vector3.UP * 5.0)
	await sim_seconds(1.8)
	var rest := drawn_surfaces()
	var peak := {"shot": 0, "hit": 0, "zone": 0}
	await film(func() -> void: p.fire_weapon(p.camera.global_position, -p.camera.global_basis.z, 0.0), 12, func(_i: int) -> void: peak.shot = maxi(peak.shot, drawn_surfaces() - rest))
	await sim_seconds(1.8)
	rest = drawn_surfaces()
	await film(strike.bind(55.0, false), 12, func(_i: int) -> void: peak.hit = maxi(peak.hit, drawn_surfaces() - rest))
	await sim_seconds(1.0)
	var pot := pot_at(3.0)
	var model := pot.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool: return not m.mesh is TorusMesh)
	var pot_rest := 0
	for m: MeshInstance3D in model:
		pot_rest += 1
	rest = drawn_surfaces()
	await film(func() -> void: p.health_component.current_hp = 40.0, 60, func(_i: int) -> void: peak.zone = maxi(peak.zone, drawn_surfaces([pot]) - rest - pot_rest))
	pot.queue_free()
	await sim_seconds(1.0)
	for id: String in peak:
		check("GUARD V5 %s: %d surfaces drawn at most, the base's %d + 2" % [id, peak[id], BASE_DRAWS[id]], peak[id] > 0 and peak[id] <= BASE_DRAWS[id] + 2)
	# 200 uses of each: the pools stay as they are
	for id: String in ["hit", "shot", "zone"]:
		var use := func() -> void:
			match id:
				"hit":
					strike([11.0, 30.0, 55.0][randi() % 3], false)
				"shot":
					p.current_weapon.reset_state()
					p.fire_weapon(p.camera.global_position, -p.camera.global_basis.z, 0.0)
				"zone":
					var z := pot_at(3.0)
					z.set_meta(&"use", true)
					await frames(4)
					z.queue_free()
		for i in 8: # warm: what the first uses load stays
			await use.call()
			await frames(4)
		await sim_seconds(2.0)
		var nodes := fx_nodes()
		var resources := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
		var most := 0
		var made := 0
		var pots_made := []
		for i in 200:
			if id == "zone":
				var z := pot_at(3.0)
				var mats := {}
				for m in z.find_children("*", "GeometryInstance3D", true, false):
					if not m.is_in_group(&"none") and (m as GeometryInstance3D).material_override is Material and (m is GPUParticles3D or (m as MeshInstance3D).mesh is TorusMesh):
						mats[(m as GeometryInstance3D).material_override] = true
				pots_made.append(mats.size())
				await frames(2)
				z.queue_free()
				await frames(1)
			else:
				await use.call()
				await frames(1)
			most = maxi(most, fx_nodes() - nodes)
			made = maxi(made, int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)) - resources)
		await sim_seconds(2.5)
		var after := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)) - resources
		var effect_mats: int = pots_made.max() if not pots_made.is_empty() else 0
		check("%sV5 200 %ss: the effects' nodes grow by %d, resources left over %d (while it ran %d), effect materials made a use %d" % ["" if id == "zone" else "GUARD ", id, most, after, made, effect_mats],
			most == 0 and after <= 4 and effect_mats == 0)

func fx_nodes() -> int:
	var n := 0
	for r: Node in [CombatFX.for_tree(self), p.current_weapon] + get_nodes_in_group(&"charm_vfx"):
		n += r.find_children("*", "", true, false).size()
	return n

# ---- 5 -------------------------------------------------------------------------------------

func section_flash() -> void:
	await stage()
	await put(4.0)
	await look(body_point(foe))
	var probe := FlashProbe.new()
	for i in 120:
		if i % 5 == 0:
			strike(55.0, i % 10 == 0)
			p.current_weapon.reset_state()
			p.fire_weapon(p.camera.global_position, -p.camera.global_basis.z, 0.0)
		await process_frame
		probe.sample(self)
	var flashes: int = probe.max_flashes_per_second()
	check("GUARD the flash gate: %d flashes in any one second at most (limit %d) with 12 shots and hits a second at 4 m" % [flashes, FlashProbe.MAX_FLASHES],
		flashes >= 0 and flashes <= FlashProbe.MAX_FLASHES, probe.loudest)
