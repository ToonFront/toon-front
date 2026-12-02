extends "res://tests/lib/test_case.gd"
# Lane vfx, step 1: the evidence strips. Every shot, hit, KO, explosion and ability effect of the game, staged on the
# Cove and shot as 6 frames, with each frame measured. A headless engine draws nothing: run it in a headless mutter,
# in the web build's renderer (Compatibility):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display vfx-strips -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 1500 godot --display-driver x11 --rendering-method \
#       gl_compatibility --fullscreen --fixed-fps 60 --path . --script tools/vfx_strip.gd -- out=/abs/dir only=a,b'
#
# mode=tiles (default): nothing is frozen, the tiles as the player sees them (the commander's card hidden).
# mode=numbers at=<1-5> (or fr=<frame>): at that one frame the world is frozen (paused, time scale 0, emitters awake: a drawn frame moves them
# 1 ms) and drawn without the HUD (A), without the HUD and the effect (B), without the HUD, the effect and the foe (C).
# A against B is the effect's pixels and draw calls; B against C is the foe; both together is the share of the foe the
# effect covers (the calmhud bar, 10 %). Frame 1 is the first frame drawn after the event.
# dark=1 with numbers: the effects' lights off in A too (drawn pixels only).
# mode=cost at=<1-5>: GPU ms of A and of B, the median of COST_FRAMES each.
# zone_sand, zone_grass: the heal zone 30 m off on the real ground: the ground's colour and the ring's contrast, "ZONE {json}".
# film_<sand|grass>_*: the before/after film, true pixels (no scaling), FILM_PX of a 1366x768 view round the effect; the
# HUD is off except on the own muzzles. tools/vfx_film.py makes the sheets.
# Output: <out>/<id>_<k>.png (k 0 = the frame before the event), one "VFX {json}" line a
# frozen frame. tools/vfx_strip.py builds the table and the sheets. It changes no game file.

const KitLedge := preload("res://tests/lib/kit_ledge.gd")
const STRIP := Vector3(-20.0, 0.1, -25.0)
const CHANGED := 0.07 ## the largest channel's change that counts as an effect pixel
const COST_FRAMES := 60
const STEP := 2 ## every STEP-th pixel each way is compared

var out := ""
var p: Player = null
var foe: BaseCharacter = null
var mate: BaseCharacter = null
var foes: Array = []
var f := Vector3.FORWARD
var r := Vector3.RIGHT
var judged := 0
var mode := "tiles" ## tiles: nothing frozen, the tiles only. numbers: frozen at each offset. cost: frozen once, GPU ms.
var at_k := 2 ## numbers, cost: the one offset of a strip that is frozen (1-5), so no earlier freeze moves an emitter
var at_frame := 0 ## > 0: freeze at this frame instead of at an offset (the first-frame check)
var dark := false ## dark=1: the effects' lights are off in A too, so a share counts drawn effect pixels, not lit ground
var _vp: RID

func run() -> void:
	timeout_sec = 1450.0
	out = str(arg("out", ProjectSettings.globalize_path("user://vfx_strip")))
	DirAccess.make_dir_recursive_absolute(out)
	var only := str(arg("only", ""))
	mode = str(arg("mode", "tiles"))
	at_k = int(str(arg("at", "2")))
	at_frame = int(str(arg("fr", "0")))
	dark = str(arg("dark", "0")) == "1"
	_vp = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp, true)
	await boot(5)
	await freeze_ai()
	p = player()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	foes = team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)
	foe = foes[0]
	for u: BaseCharacter in team_units(p.team):
		if u != p:
			mate = u
			break
	print("WINDOW %s canvas %s renderer %s adapter %s" % [str(root.get_texture().get_size()), str(root.get_visible_rect().size),
		"compatibility" if RenderingServer.get_rendering_device() == null else "rendering device", RenderingServer.get_video_adapter_name()])
	var all := table()
	var want := PackedStringArray()
	for id: String in all:
		if only == "" or only.split(",").has(id):
			want.append(id)
	for id in want:
		await reset_stage()
		await all[id].call(id)
		print("STRIP done %s" % id)
	check("vfx strips: %d of %d wanted effects shot, %d frames measured" % [want.size(), want.size(), judged], judged > 0)
	await unboot()

# ---- the effects --------------------------------------------------------------------------------

func table() -> Dictionary:
	var t := {}
	for w: String in ["pug_pistol", "peashooter_smg", "blunderbuss", "long_rifle", "keg_mortar"]:
		t["shot_" + w] = shot_own.bind(w)
	t["shot_rifle_incoming"] = shot_incoming
	t["shot_blazing"] = shot_own.bind("peashooter_smg", true)
	t["hit_body_10m"] = hit.bind(false, 10.0, "peashooter_smg")
	t["hit_head_10m"] = hit.bind(true, 10.0, "peashooter_smg")
	t["hit_body_rifle_30m"] = hit.bind(false, 30.0, "long_rifle")
	t["hit_pellets_6m"] = hit.bind(false, 6.0, "blunderbuss")
	t["hit_world"] = hit_world
	t["hit_blocked"] = hit_blocked
	t["hit_water"] = hit_water
	t["hit_taken"] = hit_taken
	for w: String in ["long_rifle", "blunderbuss", "peashooter_smg"]:
		t["ko_" + w] = ko.bind(w, false)
	t["ko_head"] = ko.bind("long_rifle", true)
	t["boom_mortar"] = boom_mortar
	t["boom_mine"] = boom_mine
	t["boom_cart"] = boom_cart
	t["cook_pot_start"] = stew.bind(false)
	t["cook_pot_end"] = stew.bind(true)
	t["cook_pot_mate"] = stew_mate
	t["cook_bandage"] = ability.bind(&"cook", "gadget")
	t["cook_pepper"] = ability.bind(&"cook", "moment")
	t["boarder_grapnel"] = grapnel
	t["boarder_barge"] = ability.bind(&"boarder", "gadget")
	t["boarder_party"] = ability.bind(&"boarder", "moment")
	t["lookout_spyglass"] = spyglass
	t["lookout_bell"] = ability.bind(&"lookout", "gadget")
	t["lookout_flare"] = ability.bind(&"lookout", "moment")
	t["sapper_sandbags"] = sandbags
	t["sapper_mine_set"] = ability.bind(&"sapper", "gadget")
	t["sapper_barrel"] = ability.bind(&"sapper", "moment")
	t["burning_body"] = burning
	for g: String in ["sand", "grass"]:
		t["zone_" + g] = zone_ring.bind(g)
		for w: String in ["pug_pistol", "peashooter_smg", "blunderbuss", "long_rifle"]:
			t["film_%s_muzzle_%s" % [g, w]] = film_muzzle.bind(g, w)
		t["film_%s_hit_small" % g] = film_hit.bind(g, false, "peashooter_smg")
		t["film_%s_hit_body" % g] = film_hit.bind(g, false, "long_rifle")
		t["film_%s_hit_head" % g] = film_hit.bind(g, true, "long_rifle")
		t["film_%s_heal" % g] = film_heal.bind(g)
	return t

func shot_own(id: String, w: String, blazing := false) -> void:
	Arms.equip(p.current_weapon, StringName(w))
	await sim_seconds(0.6)
	if blazing:
		p.blazing_active_timer = 8.0
	await look(p.global_position + f * 40.0 + Vector3.UP * 5.0)
	await strip(id, func() -> void: fire(p, w != "keg_mortar"), [1, 2, 3, 5, 12], func() -> Rect2: return Rect2(0.2, 0.2, 0.6, 0.6))

func shot_incoming(id: String) -> void:
	put(foe, 15.0, 1.0)
	Arms.equip(foe.current_weapon, &"long_rifle")
	await sim_seconds(0.6)
	var to := p.global_position - f * 10.0 - r * 1.2 + Vector3.UP * 1.6
	await strip(id, func() -> void: foe.fire_weapon(foe.global_position + Vector3.UP * 1.5, (to - foe.global_position - Vector3.UP * 1.5).normalized(), 0.0),
		[1, 2, 3, 6, 15], func() -> Rect2: return around(foe.global_position + Vector3.UP * 1.2, 2.4), foe)

func hit(id: String, head: bool, metres: float, w: String) -> void:
	put(foe, metres, 0.0)
	foe.health_component.max_hp = 400.0
	foe.health_component.current_hp = 400.0
	Arms.equip(p.current_weapon, StringName(w))
	await sim_seconds(0.6)
	var at := head_point(foe) if head else body_point(foe)
	await look(at)
	await strip(id, func() -> void:
		var ray := p.camera.global_position
		p.fire_weapon(ray, ((head_point(foe) if head else body_point(foe)) - ray).normalized(), 0.0),
		[1, 2, 4, 8, 16], func() -> Rect2: return around(foe.global_position + Vector3.UP * 1.1, 1.8), foe)

func hit_world(id: String) -> void:
	Arms.equip(p.current_weapon, &"peashooter_smg") # not what the strip before left in the hand
	await box(STRIP + f * 8.0 + Vector3.UP * 1.2, Vector3(0.6, 2.4, 4.0))
	var at := STRIP + f * 7.7 + Vector3.UP * 1.3 + r * 0.6
	await look(at)
	await strip(id, func() -> void: p.fire_weapon(p.camera.global_position, (at - p.camera.global_position).normalized(), 0.0),
		[1, 2, 4, 8, 16], func() -> Rect2: return around(at, 1.4))

func hit_blocked(id: String) -> void:
	Arms.equip(p.current_weapon, &"peashooter_smg") # not what the strip before left in the hand
	await box(STRIP + f * 8.0 + Vector3.UP * 0.6, Vector3(0.6, 1.2, 4.0))
	put(foe, 9.6, 0.0)
	await sim_seconds(0.3)
	var at := STRIP + f * 7.7 + Vector3.UP * 0.95 + r * 0.5
	await look(at)
	await strip(id, func() -> void: p.fire_weapon(p.camera.global_position, (at - p.camera.global_position).normalized(), 0.0),
		[1, 2, 5, 12, 24], func() -> Rect2: return around(at, 1.6), foe)

func hit_water(id: String) -> void: # the splash itself, at 8 m (the strip has no sea in view)
	var at := STRIP + f * 8.0
	await look(at + Vector3.UP * 0.5)
	await strip(id, func() -> void: VfxSheets.for_tree(self).burst(&"water_splash", at, Vector3.UP), [1, 2, 6, 14, 30],
		func() -> Rect2: return around(at + Vector3.UP * 0.6, 1.4))

func hit_taken(id: String) -> void: # the own body hit from the left front: what the victim sees
	put(foe, 14.0, -6.0)
	await sim_seconds(0.3)
	await strip(id, func() -> void: p.health_component.take_damage(18.0, false, foe, body_point(p)), [1, 2, 5, 12, 30],
		func() -> Rect2: return Rect2(0, 0, 1, 1))

func ko(id: String, w: String, head: bool) -> void:
	var metres := 10.0
	put(foe, metres, 0.0)
	Arms.equip(p.current_weapon, StringName(w))
	await sim_seconds(0.6)
	await look(body_point(foe))
	var at := foe.global_position
	await strip(id, func() -> void: foe.health_component.take_damage(999.0, head, p, head_point(foe) if head else body_point(foe)),
		[2, 12, 34, 42, 60], func() -> Rect2: return Rect2(0.2, 0.05, 0.6, 0.6), foe)
	await sim_seconds(0.5)
	foes.erase(foe) # a beaten unit is out: the next strip takes the next one
	foes.append(foe)
	foe = foes[0]

func boom_mortar(id: String) -> void:
	put(foe, 10.0, 2.5)
	await sim_seconds(0.3)
	var at := ground(STRIP + f * 10.0)
	await look(at + Vector3.UP)
	var keg := ArmsKeg.show_arc(main_node, at + Vector3.UP * 9.0 + f * 4.0, at, 0.5)
	keg.burst.connect(func(_a: Vector3, _s: Array) -> void: _event = true)
	await strip(id, Callable(), [1, 3, 6, 14, 36], func() -> Rect2: return around(at + Vector3.UP * 1.0, 3.2), foe)

func boom_mine(id: String) -> void:
	put(foe, 12.0, 3.0)
	await sim_seconds(0.3)
	var at := ground(STRIP + f * 9.0)
	await look(at + Vector3.UP)
	var keg := KegMine.place(main_node, at, p.team, p)
	await sim_seconds(0.3)
	await strip(id, func() -> void: keg.blow(), [1, 4, 10, 18, 30], func() -> Rect2: return around(at + Vector3.UP * 1.0, 4.0), foe)

func boom_cart(id: String) -> void:
	var at := ground(STRIP + f * 10.0)
	var cart := MuleCart.create(1 - int(p.team))
	main_node.add_child(cart)
	cart.global_position = at
	cart.rotation.y = 1.0
	await sim_seconds(0.5)
	await look(at + Vector3.UP)
	await strip(id, func() -> void:
		cart.wreck(p)
		KegMine.bang(main_node, at), [1, 4, 10, 18, 40], func() -> Rect2: return around(at + Vector3.UP * 1.0, 4.5))
	cart.queue_free()

func stew(id: String, end: bool) -> void:
	await role(&"cook")
	var st: RoleState = Roles.state(p)
	p.health_component.current_hp = 50.0
	await look(p.global_position + f * 6.0 + Vector3.UP * 0.2)
	if not end:
		await strip(id, func() -> void: StewPot.place(st, f), [1, 3, 10, 35, 120], func() -> Rect2: return Rect2(0, 0.1, 1, 0.9))
		return
	StewPot.place(st, f)
	await frames(int(StewPot.LIFETIME * 60.0) - 12)
	await strip(id, func() -> void: pass, [1, 6, 11, 14, 24], func() -> Rect2: return Rect2(0, 0.1, 1, 0.9))

func stew_mate(id: String) -> void: # a mate in the ring, seen from outside it (what the team and the foes see)
	put(mate, 9.0, 0.5)
	mate.health_component.current_hp = 30.0
	await sim_seconds(0.3)
	var pot := StewPot.new()
	pot.team = p.team
	pot.by = mate
	main_node.add_child(pot)
	pot.global_position = ground(STRIP + f * 9.0 - r * 0.6)
	await look(pot.global_position + Vector3.UP)
	await strip(id, func() -> void: pass, [5, 20, 32, 45, 90], func() -> Rect2: return around(pot.global_position + Vector3.UP * 0.8, 3.6), mate)

func ability(id: String, role_id: StringName, slot: String) -> void:
	await role(role_id)
	var st: RoleState = Roles.state(p)
	var target := foe
	var metres := 9.0
	match id:
		"cook_bandage", "boarder_party":
			target = mate
			metres = 5.0
			mate.health_component.current_hp = 30.0
			p.health_component.current_hp = 40.0
		"boarder_barge":
			metres = 5.0
		"lookout_bell":
			metres = 6.0
	put(target, metres, 0.6)
	await sim_seconds(0.4)
	await look(body_point(target) - Vector3.UP * 0.5)
	var off: Array = {"cook_pepper": [10, 31, 40, 70, 200], "boarder_barge": [2, 6, 14, 24, 45], "lookout_flare": [10, 30, 50, 90, 200],
		"lookout_bell": [2, 10, 25, 60, 120], "sapper_mine_set": [1, 4, 10, 30, 70], "sapper_barrel": [4, 15, 30, 45, 70]}.get(id, [1, 4, 12, 30, 80])
	await strip(id, func() -> void:
		var ray := p.camera.global_position
		var dir := (body_point(target) - ray).normalized()
		var ok: bool = KitAbilities.use_gadget(st, ray, dir) if slot == "gadget" else KitAbilities.use_moment(st, ray, dir)
		print("USED %s %s" % [id, ok]), off, func() -> Rect2: return Rect2(0.1, 0.1, 0.8, 0.8), target)

func grapnel(id: String) -> void:
	await role(&"boarder")
	var found: Array = []
	for c: Array in KitLedge.candidates(p, flags()):
		place(p, c[0])
		p.rotation.y = yaw_towards(c[0], Vector3(c[1].x, c[0].y, c[1].z))
		await frames(8)
		await aim_at(p, c[1])
		for i in 6:
			KitLedge.steer(p, c[1])
			await frames(1)
		if KitLedge.camera_takes(p):
			found = c
			break
	if found.is_empty():
		print("USED %s false (no ledge)" % id)
		return
	var st: RoleState = Roles.state(p)
	await strip(id, func() -> void:
		var ray := p.camera.global_position
		print("USED %s %s" % [id, Grapnel.use(st, ray, -p.camera.global_basis.z)]), [1, 6, 12, 24, 50], func() -> Rect2: return Rect2(0.1, 0.0, 0.8, 0.9))

func spyglass(id: String) -> void:
	await role(&"lookout")
	put(foe, 18.0, 0.0)
	await sim_seconds(0.3)
	await look(body_point(foe))
	var st: RoleState = Roles.state(p)
	await strip(id, func() -> void: print("USED %s %s" % [id, Spyglass.use(st, p.camera.global_position, -p.camera.global_basis.z)]),
		[1, 4, 12, 30, 90], func() -> Rect2: return Rect2(0.2, 0.1, 0.6, 0.7), foe)

func sandbags(id: String) -> void:
	await role(&"sapper")
	await look(STRIP + f * 8.0 + Vector3.UP * 0.4)
	var st: RoleState = Roles.state(p)
	await strip(id, func() -> void: print("USED %s %s" % [id, Sandbags.place(st, f)]), [1, 3, 8, 20, 40], func() -> Rect2: return Rect2(0.1, 0.2, 0.8, 0.8))

func burning(id: String) -> void:
	put(foe, 8.0, 0.0)
	await sim_seconds(0.3)
	await look(body_point(foe))
	await strip(id, func() -> void:
		foe.apply_burn_debuff(p)
		KitFx.mark(foe, &"burn", 3.0), [1, 4, 12, 30, 90], func() -> Rect2: return around(foe.global_position + Vector3.UP * 1.3, 2.0), foe)

# ---- the slice on sand and on grass, 30 m ------------------------------------------------------

const FILM_PX := {"muzzle": Vector2i(220, 170), "hit": Vector2i(200, 150), "heal": Vector2i(300, 150)}
const FAR := 30.0
var _stages := {}

## The open ground of a kind: {"at": the place, "from": 30 m off with a clear view of it}. The kinds are those of
## shaders/ground.gdshader, clear of the blends, the paths and the flags' aprons.
func open_ground(kind: String) -> Dictionary:
	if _stages.has(kind):
		return _stages[kind]
	var best := {}
	for x in range(-58, 59, 2):
		for z in range(-40, 41, 2):
			if not is_kind(kind, Vector2(x, z)):
				continue
			var at := ground(Vector3(x + 0.4, 0.1, z + 0.4)) # off the floor bodies' seams: a ray on one falls through
			if not flat(at, 4.2):
				continue
			for d in 24:
				var dir := Vector3(cos(TAU * d / 24.0), 0.0, sin(TAU * d / 24.0))
				var from := ground(at + dir * FAR)
				if absf(from.y - at.y) > 0.6 or not flat(from, 0.6) or not seen(from, at, dir):
					continue
				var score := absf(from.y - at.y) + 0.01 * Vector2(from.x, from.z).length()
				if best.is_empty() or score < best.score:
					best = {"at": at, "from": from, "score": score}
	print("GROUND %s at %s from %s" % [kind, best.get("at"), best.get("from")])
	_stages[kind] = best
	return best

func is_kind(kind: String, at: Vector2) -> bool:
	if kind == "sand":
		return at.x < -45.5 and at.distance_to(Vector2(-48, 0)) > 6.5
	if at.x < -24.0 or at.x > 22.0 or absf(at.y) > 19.0 or absf(at.y + 25.0) < 6.0:
		return false
	var lines := [Vector2(-48, 0), Vector2(-28, -8), Vector2(0, 6), Vector2(28, -8), Vector2(48, 0)]
	for i in 4:
		if at.distance_to(Geometry2D.get_closest_point_to_segment(at, lines[i], lines[i + 1])) < 5.0:
			return false
	for c: Vector2 in [lines[1], lines[2], lines[3]]:
		if at.distance_to(c) < 12.5:
			return false
	return true

func flat(at: Vector3, round_m: float) -> bool:
	var res := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 5.0, at - Vector3.UP * 2.0, 1))
	if res.is_empty():
		return false
	for i in 12:
		for share in [0.5, 1.0]:
			var to: Vector3 = at + Vector3(cos(TAU * i / 12.0), 0.0, sin(TAU * i / 12.0)) * round_m * share
			if absf(ground(to).y - at.y) > 0.2:
				return false
			var wall := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.5, to + Vector3.UP * 0.5, 1)
			if not root.get_world_3d().direct_space_state.intersect_ray(wall).is_empty():
				return false
	return true

func seen(from: Vector3, at: Vector3, dir: Vector3) -> bool:
	var side := dir.cross(Vector3.UP)
	for m: float in [-4.2, -2.0, 0.0, 2.0, 4.2]:
		for up: float in [0.15, 1.9]:
			var q := PhysicsRayQueryParameters3D.create(from + Vector3.UP * 1.7, at + side * m + Vector3.UP * up, 1)
			if not root.get_world_3d().direct_space_state.intersect_ray(q).is_empty():
				return false
	return true

## Puts the player on `from` (or, near = true, on the ground itself) and turns f and r to the other end
func stand(kind: String, near := false) -> Dictionary:
	var s := open_ground(kind)
	if s.is_empty():
		return s
	var from: Vector3 = s.at if near else s.from
	var to: Vector3 = s.from if near else s.at
	place(p, from + Vector3.UP * 0.05, rad_to_deg(yaw_towards(from, to)))
	await sim_seconds(0.6)
	f = to - from
	f = Vector3(f.x, 0.0, f.z).normalized()
	r = f.cross(Vector3.UP)
	return s

func hud(on: bool) -> void:
	for n in root.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = on

## Frames `offsets` of what `trigger` starts, as they are on the screen, round `at` (a world point)
func film(id: String, kind: String, trigger: Callable, offsets: Array, at: Callable) -> void:
	if trigger.is_valid():
		await physics_frame
		trigger.call()
	for i in range(1, int(offsets[-1]) + 1):
		await RenderingServer.frame_post_draw
		if offsets.has(i):
			film_tile(id, kind, i, at.call())

func film_tile(id: String, kind: String, frame: int, at: Vector2) -> void:
	var img := root.get_texture().get_image()
	var size := Vector2i(Vector2(FILM_PX[kind]) * img.get_height() / 768.0)
	var c := Vector2i(at * Vector2(img.get_size())) - size / 2
	c = c.clamp(Vector2i.ZERO, img.get_size() - size)
	img.get_region(Rect2i(c, size)).save_png(out.path_join("%s_%03d.png" % [id, frame]))
	judged += 1

## A world point on the screen, as shares of the view
func share(at: Vector3) -> Vector2:
	return root.get_camera_3d().unproject_position(at) / root.get_visible_rect().size

func film_muzzle(id: String, kind: String, w: String) -> void:
	var s := await stand(kind, true)
	Arms.equip(p.current_weapon, StringName(w))
	await sim_seconds(1.0)
	await look(Vector3(s.from) + Vector3.UP * 0.4)
	var at := share(p.current_weapon.muzzle_point.global_position)
	await film(id, "muzzle", func() -> void: fire(p, true), [1, 2, 3, 4, 8, 16], func() -> Vector2: return at)

func film_hit(id: String, kind: String, head: bool, w: String) -> void:
	await stand(kind)
	put(foe, FAR, 0.0)
	foe.health_component.max_hp = 400.0
	foe.health_component.current_hp = 400.0
	Arms.equip(p.current_weapon, StringName(w))
	await sim_seconds(0.6)
	await look(head_point(foe) if head else body_point(foe))
	hud(false)
	print("FOE %s %s hp %s dead %s visible %s" % [id, foe.global_position, foe.health_component.current_hp, foe.health_component.is_dead, foe.visible])
	var at := share(foe.global_position + Vector3.UP * 1.1)
	await film(id, "hit", func() -> void:
		var ray := p.camera.global_position
		p.fire_weapon(ray, ((head_point(foe) if head else body_point(foe)) - ray).normalized(), 0.0),
		[1, 3, 6, 10, 15, 20], func() -> Vector2: return at)
	hud(true)

func film_heal(id: String, kind: String) -> void:
	var s := await stand(kind)
	put(mate, FAR, 1.2)
	mate.health_component.current_hp = 30.0
	Arms.equip(p.current_weapon, &"peashooter_smg")
	await look(Vector3(s.at) + Vector3.UP * 0.2)
	hud(false)
	var pot := StewPot.new()
	pot.team = p.team
	pot.by = mate
	var at := share(Vector3(s.at) + Vector3.UP * 0.6)
	await film(id, "heal", func() -> void:
		main_node.add_child(pot)
		pot.global_position = s.at, [4, 10, 26, 42, 50], func() -> Vector2: return at)
	pot.age = StewPot.LIFETIME - 0.5 / 60.0
	await film(id + "_end", "heal", Callable(), [6, 14, 20], func() -> Vector2: return at)
	hud(true)

## The ring on the real ground, nobody healed: A with the zone, B without it. The ring's pixels are those of the circle
## of the rule's radius, half its ink line in: "exact" is that pixel, "median" the best of it and the one above and below.
func zone_ring(id: String, kind: String) -> void:
	var s := await stand(kind)
	await look(Vector3(s.at) + Vector3.UP * 0.2)
	hud(false)
	var pot := StewPot.new()
	pot.team = p.team
	main_node.add_child(pot)
	pot.global_position = s.at
	await frames(60)
	paused = true
	Engine.time_scale = 0.0
	var a := await grab()
	var hidden: Array = []
	for n: VisualInstance3D in pot.find_children("*", "VisualInstance3D", true, false) + root.find_children("Zone*", "MeshInstance3D", true, false) + root.find_children("Shapes", "MultiMeshInstance3D", true, false):
		hidden.append([n, n.layers])
		n.layers = 0
	var b := await grab()
	for row in hidden:
		row[0].layers = row[1]
	var cam := root.get_camera_3d()
	var scale := Vector2(a.get_size()) / root.get_visible_rect().size
	var mid_y := (cam.unproject_position(Vector3(s.at) + Vector3.UP * 0.03) * scale).y
	var exact: Array = []
	var near: Array = []
	var floor_px: Array = []
	for i in 720:
		var dir := Vector3(cos(TAU * i / 720.0), 0.0, sin(TAU * i / 720.0))
		var at := ground(Vector3(s.at) + dir * StewPot.RADIUS) + Vector3.UP * 0.03
		var edge_at := cam.unproject_position(at) * scale
		# half an ink line (1.6 px) in, the way the line is thick on the screen: up the near side, down the far one
		var px := Vector2i((edge_at + Vector2(0.0, 0.8 * signf(mid_y - edge_at.y))).floor())
		var most := 0.0
		for y in [0, -1, 1]:
			var q := px + Vector2i(0, y)
			var c := contrast(a.get_pixelv(q), b.get_pixelv(q))
			most = maxf(most, c)
			if y == 0:
				exact.append(c)
		near.append(most)
		var inside := ground(Vector3(s.at) + dir * StewPot.RADIUS * (0.3 + 0.6 * fposmod(i * 0.618, 1.0)))
		floor_px.append(b.get_pixelv(Vector2i((cam.unproject_position(inside) * scale).floor())))
	exact.sort()
	near.sort()
	var mid := Color(median_of(floor_px, 0), median_of(floor_px, 1), median_of(floor_px, 2))
	for n: Array in [[a, "a"], [b, "b"]]:
		var size := Vector2i(Vector2(300, 150) * a.get_height() / 768.0)
		var c := Vector2i(share(Vector3(s.at)) * Vector2(a.get_size())) - size / 2
		(n[0] as Image).get_region(Rect2i(c, size)).save_png(out.path_join("%s_%d_%s.png" % [id, a.get_height(), n[1]]))
	print("ZONE %s" % JSON.stringify({"id": id, "view": str(a.get_size()), "ground": mid.to_html(false), "exact_median": snappedf(percentile(exact, 0.5), 0.01),
		"median": snappedf(percentile(near, 0.5), 0.01), "p25": snappedf(percentile(near, 0.25), 0.01), "distance": snappedf(cam.global_position.distance_to(s.at), 0.1), "fov": cam.fov}))
	judged += 1
	Engine.time_scale = 1.0
	paused = false
	hud(true)

func median_of(colors: Array, channel: int) -> float:
	var v := colors.map(func(c: Color) -> float: return c[channel])
	v.sort()
	return percentile(v, 0.5)

func contrast(a: Color, b: Color) -> float:
	var la := a.srgb_to_linear().get_luminance() + 0.05
	var lb := b.srgb_to_linear().get_luminance() + 0.05
	return maxf(la, lb) / minf(la, lb)

# ---- staging --------------------------------------------------------------------------------

func reset_stage() -> void:
	for group: StringName in [&"role_stew_pots", &"kit_signal_bells", &"kit_flares", &"kit_pepper_clouds", &"kit_barrels", &"role_sandbags", &"kit_keg_mines"]:
		for node in get_nodes_in_group(group):
			node.queue_free()
	for node in get_nodes_in_group(&"vfx_stage"):
		node.queue_free()
	p.health_component.reset()
	p.blazing_active_timer = 0.0
	Roles.assign(p, &"cook")
	place(p, STRIP, -90.0)
	await frames(6)
	p.camera_pivot.rotation.x = 0.0
	for card in root.find_children("*", "RadioCard", true, false):
		(card as CanvasItem).modulate.a = 0.0 # the commander's card hides the tile's lower left
	f = -p.global_transform.basis.z
	f = Vector3(f.x, 0.0, f.z).normalized()
	r = p.global_transform.basis.x
	var i := 0
	for u: BaseCharacter in characters():
		if u != p:
			u.health_component.reset() if u.health_component.is_dead else null
			place(u, Vector3(60.0 + i * 2.0, 0.1, 40.0))
			i += 1
	await sim_seconds(1.5)

func role(id: StringName) -> void:
	Roles.assign(p, id)
	await frames(10)
	Roles.state(p).tool_cooldown = 0.0

func put(u: BaseCharacter, ahead: float, side: float) -> void:
	var at := ground(p.global_position + f * ahead + r * side)
	place(u, at, rad_to_deg(yaw_towards(at, p.global_position)))
	u.health_component.reset()

func look(at: Vector3) -> void:
	p.rotation.y = yaw_towards(p.global_position, Vector3(at.x, 0.0, at.z))
	await aim_at(p, at)
	await frames(4)

func ground(at: Vector3) -> Vector3:
	var res := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 5.0, at - Vector3.UP * 20.0, 1))
	return res.position if not res.is_empty() else at

func box(center: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.add_to_group(&"vfx_stage")
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	shape.shape = bs
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = ToonKit.flat(Color("c9b38a")) # kit.PALETTE sandstone
	mesh.mesh = bm
	body.add_child(mesh)
	main_node.add_child(body)
	body.global_position = center
	body.rotation.y = p.rotation.y + PI * 0.5
	await frames(3)

func fire(u: BaseCharacter, _straight: bool) -> void:
	var cam := p.camera
	u.fire_weapon(cam.global_position, -cam.global_basis.z, 0.0)

## The screen rect (shares) round a world point, `m` metres up and down of it
func around(at: Vector3, m: float) -> Rect2:
	var cam := root.get_camera_3d()
	var view := root.get_visible_rect().size
	var c := cam.unproject_position(at)
	var h := absf(cam.unproject_position(at + cam.global_basis.y * m).y - c.y) * 2.0
	h = clampf(h, view.y * 0.12, view.y)
	var w := h * 16.0 / 9.0
	var rect := Rect2((c.x - w * 0.5) / view.x, (c.y - h * 0.5) / view.y, w / view.x, h / view.y)
	rect.position = rect.position.clamp(Vector2.ZERO, Vector2.ONE - rect.size)
	return rect

# ---- shooting and measuring --------------------------------------------------------------------------------

var _event := false

func strip(id: String, trigger: Callable, offsets: Array, crop: Callable, target: BaseCharacter = null) -> void:
	if mode == "tiles":
		await freeze_measure(id, 0, 0, crop, target)
	_event = false
	if trigger.is_valid():
		await physics_frame
		trigger.call()
	else:
		for i in 240:
			if _event:
				break
			await physics_frame
	var k := 1
	var last: int = offsets[-1]
	for i in range(1, last + 1):
		await RenderingServer.frame_post_draw
		var hit_frame := i == at_frame if at_frame > 0 else offsets.has(i) and k == at_k
		if mode == "tiles" and offsets.has(i) or mode != "tiles" and hit_frame:
			await freeze_measure(id, k, i, crop, target)
		if offsets.has(i):
			k += 1
		if mode != "tiles" and hit_frame:
			break

## Every drawn piece of an effect now in the tree (not the body, the gun, the map or the HUD)
func fx_nodes() -> Array:
	var found: Array = []
	for node in root.find_children("*", "GPUParticles3D", true, false):
		found.append(node)
	for path in ["CombatFX", "VfxSheets", "BlockedShotFX", "SentPacking", "KillGags", "SpotBoard", "KitFx", "WeaponFX"]:
		for n in root.find_children("*", "", true, false):
			var s: Script = n.get_script()
			if s and String(s.get_global_name()) == path:
				found.append_array(n.find_children("*", "VisualInstance3D", true, false))
	for group: StringName in [&"role_stew_pots", &"kit_signal_bells", &"kit_flares", &"kit_pepper_clouds", &"kit_barrels", &"role_sandbags"]:
		for n in get_nodes_in_group(group):
			found.append_array(n.find_children("*", "VisualInstance3D", true, false))
	for n in main_node.get_children(): # loose effect pieces: the mine's bang ball, a keg
		if n is MeshInstance3D or n is ArmsKeg or n is KegMine:
			found.append(n)
			found.append_array(n.find_children("*", "VisualInstance3D", true, false))
	var out_list: Array = []
	for n in found:
		if n is VisualInstance3D and not out_list.has(n):
			out_list.append(n)
	return out_list

func freeze_measure(id: String, k: int, frame: int, crop: Callable, target: BaseCharacter) -> Dictionary:
	var rect: Rect2 = crop.call()
	var woken: Array = []
	var tile := root.get_texture().get_image() if frame > 0 else await grab()
	if mode == "tiles":
		save_tile(tile, rect, out.path_join("%s_%d.png" % [id, k]))
		judged += 1
		return {"changed": 0.0, "draws": 0}
	for n in root.find_children("*", "GPUParticles3D", true, false): # a paused emitter loses up to 1/30 s at each freeze
		if n.process_mode != Node.PROCESS_MODE_ALWAYS:
			woken.append([n, n.process_mode])
			n.process_mode = Node.PROCESS_MODE_ALWAYS
	paused = true
	Engine.time_scale = 0.0
	var layers: Array = []
	for n in root.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			layers.append(n)
			(n as CanvasLayer).visible = false
	var lights: Array = []
	if dark:
		for n: VisualInstance3D in fx_nodes():
			if n is Light3D and n.visible:
				lights.append(n)
				n.visible = false
	var a := await grab()
	var info_a := info()
	var a2 := await grab() # the same frame again: whatever moves by itself (a shader's clock) is not the effect
	var hidden: Array = []
	for n: VisualInstance3D in fx_nodes():
		hidden.append([n, n.layers, n.visible])
		if n is Light3D:
			n.visible = false
		else:
			n.layers = 0
	var b := await grab()
	var info_b := info()
	var c: Image = null
	var bodies: Array = []
	if target:
		for n: VisualInstance3D in target.find_children("*", "VisualInstance3D", true, false):
			bodies.append([n, n.layers])
			n.layers = 0
		c = await grab()
		for row in bodies:
			row[0].layers = row[1]
	for row in hidden:
		row[0].layers = row[1] if not row[0] is Light3D else row[0].layers
		row[0].visible = row[2]
	var m := diff(a, a2, b, c)
	m["id"] = id
	m["k"] = k
	m["frame"] = frame
	m["draws"] = int(info_a.draws) - int(info_b.draws)
	m["prims"] = int(info_a.prims) - int(info_b.prims)
	m["frame_draws"] = info_a.draws
	if mode == "cost": # a run of its own (the drawn frames move the emitters on by 1 ms each)
		m["gpu_with_without"] = await gpu_ms(hidden)
	elif at_frame == 0 and not dark: # the proof that B is drawn without the effect
		save_tile(a, rect, out.path_join("%s_%d_a.png" % [id, k]))
		save_tile(b, rect, out.path_join("%s_%d_b.png" % [id, k]))
	for n in layers + lights:
		n.visible = true
	Engine.time_scale = 1.0
	paused = false
	for row in woken:
		if is_instance_valid(row[0]):
			row[0].process_mode = row[1]
	judged += 1
	print("VFX %s" % JSON.stringify(m))
	return m

func gpu_ms(hidden: Array) -> Array:
	var with: Array = []
	var without: Array = []
	for side in [0, 1]:
		for row in hidden:
			if row[0] is Light3D:
				row[0].visible = row[2] if side == 0 else false
			else:
				row[0].layers = row[1] if side == 0 else 0
		for i in 4:
			await RenderingServer.frame_post_draw
		for i in COST_FRAMES:
			await RenderingServer.frame_post_draw
			(with if side == 0 else without).append(RenderingServer.viewport_get_measured_render_time_gpu(_vp))
	for row in hidden:
		if row[0] is Light3D:
			row[0].visible = row[2]
		else:
			row[0].layers = row[1]
	with.sort()
	without.sort()
	return [snappedf(percentile(with, 0.5), 0.001), snappedf(percentile(without, 0.5), 0.001)]

func info() -> Dictionary:
	return {"draws": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"prims": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)}

func grab() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func save_tile(img: Image, rect: Rect2, path: String) -> void:
	var size := Vector2(img.get_size())
	var region := Rect2i(Vector2i(rect.position * size), Vector2i(rect.size * size)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var t := img.get_region(region)
	t.resize(640, roundi(640.0 * region.size.y / maxi(1, region.size.x)), Image.INTERPOLATE_LANCZOS)
	t.save_png(path)

## A (effect), A2 (A again), B (no effect), C (no effect, no foe): shares of the screen and of the foe
func diff(a: Image, a2: Image, b: Image, c: Image) -> Dictionary:
	for img: Image in [a, a2, b, c]:
		if img:
			img.convert(Image.FORMAT_RGB8)
	var w := a.get_width()
	var h := a.get_height()
	var da := a.get_data()
	var da2 := a2.get_data()
	var db := b.get_data()
	var dc := c.get_data() if c else PackedByteArray()
	var limit := roundi(CHANGED * 255.0)
	var seen := 0
	var fx := 0
	var body := 0
	var covered := 0
	var bright := 0
	for y in range(0, h, STEP):
		for x in range(0, w, STEP):
			var i := (y * w + x) * 3
			seen += 1
			var changed := maxi(absi(da[i] - db[i]), maxi(absi(da[i + 1] - db[i + 1]), absi(da[i + 2] - db[i + 2]))) > limit
			if changed and maxi(absi(da[i] - da2[i]), maxi(absi(da[i + 1] - da2[i + 1]), absi(da[i + 2] - da2[i + 2]))) > limit:
				changed = false
			if changed:
				fx += 1
				if da[i] + da[i + 1] + da[i + 2] > 690:
					bright += 1
			if not dc.is_empty() and maxi(absi(dc[i] - db[i]), maxi(absi(dc[i + 1] - db[i + 1]), absi(dc[i + 2] - db[i + 2]))) > limit:
				body += 1
				if changed:
					covered += 1
	return {"changed": snappedf(float(fx) / seen, 0.00001), "bright": snappedf(float(bright) / seen, 0.00001),
		"foe_px": body, "cover": snappedf(float(covered) / body, 0.001) if body > 0 else -1.0}
