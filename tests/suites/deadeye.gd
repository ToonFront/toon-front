extends "res://tests/lib/test_case.gd"
# Lane deadeye (role wave, 2026-12-02): the Corsair's (id `lookout`) Long Rifle charge, its glint, the spyglass mark,
# the Stealth and the knife. The numbers below are the brief's and main's rulings (R-3 to R-6, D-7 to D-9): this suite
# re-derives them and never reads them from the rule. New scripts load by path, so the suite also runs (and FAILS) on the base.

const RIFLE_CHARGE := "res://scripts/roles/rifle_charge.gd"
const CHARGE_META := &"rifle_charge"
const FULL_TICKS := 72 ## 1.2 s at 60 Hz
const BOLT_TICKS := 66 ## 1.1 s between rounds (the sheet's 1 / 1.1 rounds a second)
const BODY := [55.0, 65.0, 75.0] ## at charge 0 / 0.5 / 1
const HEAD_QUICK := 75.0 ## below full charge (R-5: a step)
const P0 := Vector3(0, 0.05, 0)

var RC: GDScript = null
var _seq := 0

func charge(u: Node) -> float:
	return float(u.get_meta(CHARGE_META, 0.0))

## One offline tick: the weapon's clock, then the charge rule
func tick(u: BaseCharacter, aiming: bool) -> void:
	u.current_weapon.process_weapon(TICK, false)
	if RC:
		RC.step(u, aiming, TICK)

## One round of `gun` from `u` at `point` with the charge forced to `c`; returns the damage dealt to `victim`
func round_at(u: BaseCharacter, victim: BaseCharacter, point: Vector3, c: float) -> float:
	var gun := u.current_weapon
	victim.health_component.reset()
	gun.reset_state()
	for f in 40: # past the rest: the round leaves exactly along the aim
		gun.process_weapon(TICK, false)
	u.set_meta(CHARGE_META, c)
	var origin := Vector3(u.global_position.x, BotBrain.MUZZLE_HEIGHT, u.global_position.z)
	gun.fire(origin, (point - origin).normalized(), false, u)
	return victim.health_component.max_hp - victim.health_component.current_hp

## One command through the server's step (NetSim.step), the unit held in place
func net_tick(u: BaseCharacter, seat: NetSim.Seat, buttons: int, aim_at_point: Vector3, actions: int = 0) -> Dictionary:
	_seq += 1
	u.global_position = P0
	u.velocity = Vector3.ZERO
	var c := NetCmd.new()
	c.seq = _seq
	c.buttons = buttons
	c.actions = actions
	c.origin_offset = Vector3(0, BotBrain.MUZZLE_HEIGHT - P0.y, 0)
	var d := (aim_at_point - (P0 + c.origin_offset)).normalized()
	c.aim_yaw = atan2(-d.x, -d.z)
	c.aim_pitch = asin(d.y)
	c.yaw = c.aim_yaw
	c.pitch = c.aim_pitch
	return NetSim.step(u, c, seat, TICK, true)

func run() -> void:
	RC = load(RIFLE_CHARGE) as GDScript if ResourceLoader.exists(RIFLE_CHARGE) else null
	check("the charge rule exists (scripts/roles/rifle_charge.gd)", RC != null)
	check("(f) the glint rides EV_FX by NAME (RoleNet.FX_KINDS, ruling R-1)", RoleNet.FX_KINDS.find(&"glint") >= 0 and KitFx.KINDS.has(&"glint"),
		"FX_KINDS %s" % [RoleNet.FX_KINDS])
	check("(c) the rule reads the weapon's name where Arms writes it", RC != null and RC.ARMS_ID_META == Arms.ID_META)

	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	var victim := lone_character(BaseCharacter.Team.RED, Vector3(10, 0, 0))
	await frames(3)
	victim.rotation.y = yaw_towards(victim.global_position, Vector3.ZERO)
	await frames(2)
	var gun: WeaponBase = shooter.weapons[0]
	(gun.get_node("FX") as WeaponFX).enabled = false
	check("the test body holds its first weapon", shooter.current_weapon == gun)
	Arms.equip(gun, RoleCombat.LONG_RIFLE)

	# ---------- (a) the charge's timing ----------
	tick(shooter, false)
	var at0 := charge(shooter)
	var seen := {}
	var glint_on := -1
	for i in range(1, FULL_TICKS + 3):
		tick(shooter, true)
		seen[i] = charge(shooter)
		if glint_on < 0 and KitFx.live(shooter, &"glint")[0]:
			glint_on = i
	check("(a) the charge is 0 before the sight is up, half at 0.6 s and full at 1.2 s of aim",
		at0 == 0.0 and absf(seen[36] - 0.5) < 0.001 and seen[71] < 1.0 and seen[72] == 1.0 and seen[74] == 1.0,
		"tick 0: %.3f, 36: %.3f, 71: %.4f, 72: %.4f, 74: %.4f" % [at0, seen[36], seen[71], seen[72], seen[74]])
	check("(e) the scope glints from 50 % of the charge, not before", glint_on == 36, "the glint came on at tick %d (want 36); charge at 35: %.3f" % [glint_on, seen[35]])
	tick(shooter, false)
	check("(a) leaving the sight drops the charge", charge(shooter) == 0.0, "%.3f" % charge(shooter))
	for i in 40:
		tick(shooter, true)
	var before_swap := charge(shooter)
	Arms.equip(gun, RoleCombat.PEPPERBOX)
	tick(shooter, true)
	check("(a) another weapon in the hand holds no charge", before_swap > 0.5 and charge(shooter) == 0.0, "before %.3f, after %.3f" % [before_swap, charge(shooter)])
	Arms.equip(gun, RoleCombat.LONG_RIFLE)
	# stagger (ruling R-2): RoleState.stagger_left; a lone body has no RoleState, so a stand-in carries the field
	for i in 40:
		tick(shooter, true)
	var before_stagger := charge(shooter)
	var stand_in := Node.new()
	var src := GDScript.new()
	src.source_code = "extends Node\nvar stagger_left: float = 0.0\n"
	src.reload()
	stand_in.set_script(src)
	stand_in.name = RoleState.NODE_NAME
	shooter.add_child(stand_in)
	stand_in.set(&"stagger_left", 0.4)
	tick(shooter, true)
	var in_stagger := charge(shooter)
	stand_in.set(&"stagger_left", 0.0)
	tick(shooter, true)
	check("(a) a stagger drops the charge, and it fills again after", before_stagger > 0.5 and in_stagger == 0.0 and charge(shooter) > 0.0,
		"before %.3f, staggered %.3f, after %.3f (stand-in RoleState; the real one has stagger_left: %s)" % [before_stagger, in_stagger, charge(shooter), "stagger_left" in RoleState.new()])
	shooter.remove_child(stand_in)
	stand_in.free()

	# ---------- (a2) ruling R-4: the charge starts after the bolt cycle ----------
	gun.reset_state()
	for i in 40:
		tick(shooter, false)
	for i in FULL_TICKS:
		tick(shooter, true)
	var origin := Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	gun.fire(origin, Vector3(0, 0, 1), false, shooter) # away from the victim
	var after_shot := {}
	var full_again := -1
	for i in range(1, BOLT_TICKS + FULL_TICKS + 6):
		tick(shooter, true)
		after_shot[i] = charge(shooter)
		if full_again < 0 and after_shot[i] >= 1.0:
			full_again = i
	check("(a) a shot drops the charge, and it stays 0 while the bolt cycles (R-4: a full shot every 2.3 s at best)",
		after_shot[1] == 0.0 and after_shot[60] == 0.0 and absf(full_again - (BOLT_TICKS + FULL_TICKS)) <= 2,
		"1 tick after: %.3f, 60 ticks after: %.3f, full again after %d ticks (want %d +/- 2)" % [after_shot[1], after_shot[60], full_again, BOLT_TICKS + FULL_TICKS])

	# ---------- (a3) ruling D-5: a reload gains no charge and does not drop one already held ----------
	gun.reset_state()
	for i in 40:
		tick(shooter, false)
	for i in 30:
		tick(shooter, true)
	var held := charge(shooter)
	gun.current_ammo = maxi(1, gun.current_ammo - 1) # a magazine that is not full: start_reload refuses a full one
	gun.start_reload()
	var in_reload := gun.is_reloading
	for i in 20:
		tick(shooter, true)
	var after_20 := charge(shooter)
	gun.reset_state() # the reload is over, the magazine is full
	tick(shooter, true)
	check("(a) D-5: a reload gains no charge (the sight up) and keeps the charge already held; the charge fills again after it",
		in_reload and held > 0.3 and absf(after_20 - held) < 0.0001 and charge(shooter) > held, "held %.4f, after 20 ticks of reload %.4f, one tick after the reload %.4f" % [held, after_20, charge(shooter)])

	# ---------- (b) the damage table, through real rounds ----------
	victim.health_component.max_hp = 10000.0
	var got := []
	for c: float in [0.0, 0.5, 1.0]:
		got.append(round_at(shooter, victim, body_point(victim), c))
	check("(b) a body round does 55 / 65 / 75 at charge 0 / 0.5 / 1 (R-3: no body shot kills from full health)",
		absf(got[0] - BODY[0]) < 0.05 and absf(got[1] - BODY[1]) < 0.05 and absf(got[2] - BODY[2]) < 0.05 and got[2] < RoleCombat.MIN_HEALTH, "%s" % [got])
	var head := []
	for c: float in [0.0, 0.5, 0.99]:
		head.append(round_at(shooter, victim, head_point(victim), c))
	check("(b) a head round below full charge does the sheet's 75 (R-5: a step, not a ramp)",
		absf(head[0] - HEAD_QUICK) < 0.05 and absf(head[1] - HEAD_QUICK) < 0.05 and absf(head[2] - HEAD_QUICK) < 0.05, "at 0 / 0.5 / 0.99: %s" % [head])
	victim.health_component.max_hp = 125.0 # the heaviest role
	var full_head := round_at(shooter, victim, head_point(victim), 1.0)
	check("(b) a head round at FULL charge is a KO on the heaviest role (the one exception to the one-shot rule)", victim.health_component.is_dead, "dealt %.1f of 125" % full_head)
	victim.health_component.max_hp = 10000.0
	Arms.equip(gun, RoleCombat.PEPPERBOX)
	var smg := round_at(shooter, victim, body_point(victim), 1.0)
	check("(b) another weapon ignores the charge", absf(smg - gun.stats.damage_torso) < 0.05, "dealt %.1f, the sheet says %.1f" % [smg, gun.stats.damage_torso])
	Arms.equip(gun, RoleCombat.LONG_RIFLE)
	if RC:
		var sheet: Vector2 = RC.sheet(gun.stats, 0.5, 125.0)
		var full: Vector2 = RC.sheet(gun.stats, 1.0, 125.0)
		check("(b) the rule's sheet says the same as the rounds", absf(sheet.x - BODY[1]) < 0.01 and sheet.y == HEAD_QUICK and full.x == BODY[2] and full.y >= 125.0, "half %s, full %s" % [sheet, full])

	# ---------- (d) the same through the server's step ----------
	var seat := NetSim.Seat.new()
	victim.health_component.max_hp = 125.0
	victim.health_component.reset()
	gun.reset_state()
	shooter.set_meta(CHARGE_META, 0.0)
	for i in 40:
		net_tick(shooter, seat, 0, head_point(victim))
	var net_seen := {}
	for i in range(1, FULL_TICKS + 1):
		net_tick(shooter, seat, NetCmd.ADS, head_point(victim))
		net_seen[i] = charge(shooter)
	var shot := net_tick(shooter, seat, NetCmd.ADS | NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED, head_point(victim))
	check("(d) online (NetSim.step with the ADS bit): the same charge, and the full-charge head round is a KO",
		absf(net_seen[36] - 0.5) < 0.001 and net_seen[72] == 1.0 and shot.get("is_headshot", false) and victim.health_component.is_dead,
		"charge at 36: %.3f, at 72: %.3f, shot %s, victim hp %.1f" % [net_seen[36], net_seen[72], shot.get("is_headshot", "none"), victim.health_component.current_hp])
	net_tick(shooter, seat, NetCmd.ADS, head_point(victim))
	check("(d) online: the round took the charge with it", charge(shooter) == 0.0, "%.3f" % charge(shooter))
	# a quick shot online: the sight up for 0.3 s only
	victim.health_component.max_hp = 10000.0
	victim.health_component.reset()
	for i in BOLT_TICKS + 40:
		net_tick(shooter, seat, 0, body_point(victim))
	for i in 18:
		net_tick(shooter, seat, NetCmd.ADS, body_point(victim))
	var quick_charge := charge(shooter)
	net_tick(shooter, seat, NetCmd.ADS | NetCmd.FIRE_HELD | NetCmd.FIRE_PRESSED, body_point(victim))
	var quick := victim.health_component.max_hp - victim.health_component.current_hp
	var want := lerpf(BODY[0], BODY[2], 19.0 / FULL_TICKS)
	check("(d) online: a body round after 19 ticks of aim does the ramp's share", absf(quick - want) < 0.1, "charge %.3f before the shot's tick, dealt %.2f, want %.2f" % [quick_charge, quick, want])

	await glint_cases(shooter, victim)
	ring_cases(shooter)
	await mark_cases(shooter, victim)
	await cue_cases(shooter, victim)
	await slip_cases(shooter, victim, seat)
	await blackout_cases(shooter, victim, seat)
	await bot_cases(shooter, victim)
	await loadout_cases()

	shooter.queue_free()
	victim.queue_free()
	await frames(2)

# ---------- (q) the rifle a role is GIVEN (agent 9, 2026-12-03) ----------
## Every case above puts the rifle in the hand with Arms.equip (it writes the weapon's `arms_id`). A match gives it by
## Roles.assign -> RoleBody.arm, which writes `role_weapon` (the stats file) and no `arms_id`: the charge, the glint and
## the charged damage read the weapon's id and found none, so a real Corsair never charged. The case uses the real way.
func loadout_cases() -> void:
	var u := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 30))
	await frames(2)
	Roles.assign(u, &"lookout")
	await frames(4)
	var gun := u.current_weapon
	var given_by_arms: bool = gun != null and gun.has_meta(Arms.ID_META)
	var worn: Variant = gun.get_meta(&"role_weapon", "") if gun else ""
	var rifle: bool = RC != null and RC.is_rifle(gun)
	for i in 80:
		tick(u, true)
	check("(q) a Long Rifle GIVEN by the role (RoleBody.arm: no arms_id meta, worn %s) counts as the rifle and its charge fills in 1.2 s of aim" % str(worn),
		not given_by_arms and rifle and charge(u) >= 1.0 - 0.001, "arms_id %s, is_rifle %s, charge %.3f after 80 ticks" % [given_by_arms, rifle, charge(u)])
	u.queue_free()
	await frames(2)

# ---------- (g) the glint, seen from the target's camera ----------
## The painted pixels and the radius in px of the glint's core on a 1366x768 view of `cam` (0 when it is not drawn)
func glint_px(ras: RefCounted, cam: Camera3D, glint: Node3D) -> Vector2:
	var core := glint.get_node_or_null(^"Core") as MeshInstance3D
	if core == null or not core.is_visible_in_tree():
		return Vector2.ZERO
	ras.at_camera(cam)
	var radius: float = core.global_basis.get_scale().x * 0.5 * ras.DOT
	var px: float = (ras.project(core.global_position + cam.global_basis.x * radius) - ras.project(core.global_position)).length()
	return Vector2((ras.paint([ras._disc(core.global_position, radius)]) as Dictionary).size(), px)

func glint_cases(shooter: BaseCharacter, victim: BaseCharacter) -> void:
	const GLINT := "res://scripts/roles/rifle_glint.gd"
	const BAR_PX := 140.0 ## a disc of 7.2 px radius (9 px, 0.8 of a glow dot is seen) paints 163 px
	const BAR_RADIUS := 7.0
	var script: GDScript = load(GLINT) as GDScript if ResourceLoader.exists(GLINT) else null
	if not check("(g) the glint's drawing exists (scripts/roles/rifle_glint.gd)", script != null):
		return
	var ras: RefCounted = (load("res://tests/lib/fx_raster.gd") as GDScript).new()
	# as KitFx builds it where something draws: Fx_glint under the unit's KitFx, shown while the effect runs
	var holder := Node3D.new()
	holder.name = "Fx_glint_suite"
	KitFx.of(shooter).add_child(holder)
	var glint: Node3D = script.new()
	holder.add_child(glint)
	var cam := Camera3D.new()
	root.add_child(cam)
	var gun := shooter.current_weapon
	gun.reset_state()
	shooter.set_meta(CHARGE_META, 0.0)
	for i in 40:
		tick(shooter, false)
	await frames(40) # a mark of the cases above runs out
	var rows := []
	var worst := Vector2(INF, INF)
	var planted := Vector2.ZERO
	for probe: Array in [[30.0, 75.0], [60.0, 75.0], [60.0, 30.0], [8.0, 75.0]]: # metres, the viewer's fov (30: his own scope)
		victim.global_position = Vector3(probe[0], 0, 0)
		cam.fov = probe[1]
		await frames(2)
		cam.look_at_from_position(head_point(victim), body_point(shooter))
		# 35 ticks of aim: 49 %, no glint (the planted fault: the same view, the bar must FAIL)
		tick(shooter, false)
		for i in 35:
			tick(shooter, true)
		holder.visible = KitFx.live(shooter, &"glint")[0]
		glint.place(cam)
		var off := glint_px(ras, cam, glint)
		tick(shooter, true)
		holder.visible = KitFx.live(shooter, &"glint")[0]
		glint.place(cam)
		var on := glint_px(ras, cam, glint)
		planted = planted.max(off)
		worst = worst.min(on)
		rows.append("%dm fov %d: %d px, radius %.1f px (49 %%: %d px)" % [probe[0], probe[1], on.x, on.y, off.x])
		await frames(30) # the 0.3 s mark runs out
	check("(g) from the target's camera the glint paints %d px or more and a radius of %.0f px or more at 30 m and 60 m, zoomed or not" % [BAR_PX, BAR_RADIUS],
		worst.x >= BAR_PX and worst.y >= BAR_RADIUS, "; ".join(rows))
	check("(g) planted, no glint (49 % charge): the same bar fails", planted.x < BAR_PX, "%d px" % planted.x)
	var core := glint.get_node(^"Core") as MeshInstance3D
	var from: Vector3 = script.muzzle(shooter)
	check("(g) the glint sits at the muzzle, 0.4 m toward the camera, and a wall hides it (the depth test is on)",
		absf(glint.global_position.distance_to(from) - 0.4) < 0.01 and glint.global_position.distance_to(cam.global_position) < from.distance_to(cam.global_position)
		and not ((core.material_override as ShaderMaterial).shader.code.contains("depth_test_disabled")),
		"%.2f m from the muzzle" % glint.global_position.distance_to(from))
	var mate := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 5))
	check("(g) a foe is shown the glint; the Deadeye and a mate are not", script.shown_to(shooter, victim) and script.shown_to(shooter, null)
		and not script.shown_to(shooter, shooter) and not script.shown_to(shooter, mate))
	# the camera under a unit is that unit's eyes
	cam.get_parent().remove_child(cam)
	mate.add_child(cam)
	await frames(1)
	cam.look_at_from_position(mate.global_position + Vector3(0, 1.6, 0), body_point(shooter))
	for i in 40:
		tick(shooter, true)
	holder.visible = KitFx.live(shooter, &"glint")[0]
	var to_mate: bool = glint.place(cam)
	check("(g) through a mate's own camera the glint is hidden", holder.visible and not to_mate and script.viewer_of(cam) == mate and glint_px(ras, cam, glint) == Vector2.ZERO)
	mate.queue_free()
	holder.queue_free()

# ---------- (h) the charge ring on the Deadeye's own crosshair ----------
func ring_cases(shooter: BaseCharacter) -> void:
	const RING := "res://scripts/roles/rifle_ring.gd"
	var script: GDScript = load(RING) as GDScript if ResourceLoader.exists(RING) else null
	if not check("(h) the charge ring exists (scripts/roles/rifle_ring.gd)", script != null):
		return
	var cross := Crosshair.new()
	root.add_child(cross)
	var rows := []
	var ok := true
	for probe: Array in [[0.0, false, false], [0.25, true, false], [0.99, true, false], [1.0, true, true]]: # charge, shown, the full colour
		shooter.set_meta(CHARGE_META, probe[0])
		script.follow(cross, shooter)
		var ring := cross.get_node_or_null("RifleRing") as Node2D
		var shown: bool = ring != null and ring.visible
		var full: bool = ring != null and ring.is_full() and ring.colour() != Crosshair.COLOR
		ok = ok and shown == probe[1] and full == probe[2] and (ring == null or is_equal_approx(ring.charge, probe[0]))
		rows.append("%.2f: shown %s, full colour %s" % [probe[0], shown, full])
	check("(h) the ring shows while the rifle holds a charge, fills with it and changes colour at 100 % only", ok and cross.get_child_count() == 1, "; ".join(rows))
	check("(h) the HUD draws it (one line in hud.gd)", FileAccess.get_file_as_string("res://scripts/hud.gd").contains("RifleRing.follow(crosshair, _player)"))
	shooter.set_meta(CHARGE_META, 0.0)
	cross.queue_free()

# ---------- (i) the Spyglass Mark: through cover, 1.15x, never a one-shot (contract 4, ruling R-6) ----------
func mark_cases(shooter: BaseCharacter, victim: BaseCharacter) -> void:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(1.0, 6.0, 4.0)
	wall.add_child(shape)
	root.add_child(wall)
	wall.global_position = Vector3(15.0, 3.0, 0.0)
	var far := lone_character(BaseCharacter.Team.RED, Vector3(45.0, 0, 0))
	var open_60 := lone_character(BaseCharacter.Team.RED, Vector3(60.0, 0, 12.0)) # past the wall's end: in free sight
	var open_80 := lone_character(BaseCharacter.Team.RED, Vector3(80.0, 0, 14.0))
	victim.global_position = Vector3(30.0, 0, 0)
	await frames(3)
	var eye := Vector3(0, 1.6, 0)
	var space := shooter.get_world_3d().direct_space_state
	var cut := func(u: BaseCharacter) -> bool: return not space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, u.global_position + Vector3(0, 1.08, 0), 1)).is_empty()
	var blocked: bool = cut.call(victim)
	var found: Array = Spyglass.in_view(shooter, eye, Vector3(1, 0, 0))
	check("(i) the spyglass finds the foe behind a wall at 30 m, and not the one behind it at 45 m (through cover the mark reaches 40 m)", blocked and cut.call(far) and found.has(victim) and not found.has(far),
		"a wall is between: %s and %s; found the 30 m foe: %s, the 45 m foe: %s" % [blocked, cut.call(far), found.has(victim), found.has(far)])
	check("(i) D-3: in free sight the mark keeps the spyglass's old range: a foe at 61 m is found, one at 81 m is not", not cut.call(open_60) and not cut.call(open_80) and found.has(open_60) and not found.has(open_80),
		"free sight to both: %s; found the 61 m foe: %s, the 81 m foe: %s" % [not cut.call(open_60) and not cut.call(open_80), found.has(open_60), found.has(open_80)])
	wall.queue_free()
	far.queue_free()
	open_60.queue_free()
	open_80.queue_free()
	victim.global_position = Vector3(10.0, 0, 0)
	await frames(3)
	var board := SpotBoard.of(self)
	var blue := BaseCharacter.Team.BLUE
	if not check("(i) the board holds marks (SpotBoard.mark, contract 4)", board.has_method(&"mark")):
		return
	board.call(&"mark", victim, blue, 8.0, shooter)
	var gun := shooter.current_weapon
	Arms.equip(gun, RoleCombat.LONG_RIFLE)
	victim.health_component.max_hp = 10000.0
	var quick := round_at(shooter, victim, body_point(victim), 0.0)
	var full_body := round_at(shooter, victim, body_point(victim), 1.0)
	var quick_head := round_at(shooter, victim, head_point(victim), 0.5)
	Arms.equip(gun, RoleCombat.PEPPERBOX)
	var smg := round_at(shooter, victim, body_point(victim), 0.0)
	Arms.equip(gun, RoleCombat.LONG_RIFLE)
	check("(i) a marked foe is spotted and takes 1.15x from the marking team: a quick body round 63.25, an SMG round 12.65",
		board.is_spotted(victim, blue) and board.call(&"is_marked", victim) and absf(quick - 63.25) < 0.05 and absf(smg - 12.65) < 0.05, "rifle %.2f, SMG %.2f" % [quick, smg])
	check("(i) R-6, the mark never makes a one-shot: a full-charge body round and a quick head round (86.25 by the 1.15x) stop at 79",
		absf(full_body - 79.0) < 0.05 and absf(quick_head - 79.0) < 0.05, "full body %.2f, quick head %.2f" % [full_body, quick_head])
	victim.health_component.max_hp = RoleCombat.MIN_HEALTH # a Deadeye
	round_at(shooter, victim, body_point(victim), 1.0)
	var lives_body := not victim.health_component.is_dead
	round_at(shooter, victim, head_point(victim), 0.99)
	var lives_head := not victim.health_component.is_dead
	round_at(shooter, victim, head_point(victim), 1.0)
	check("(i) R-6: a marked Deadeye (80) at full health survives a full-charge body round and a quick head round; the full-charge head round is still the KO",
		lives_body and lives_head and victim.health_component.is_dead, "survived the body round: %s, the quick head round: %s, KO by the full head round: %s" % [lives_body, lives_head, victim.health_component.is_dead])
	# the mark is the marking team's: a round from the other team, and a round after 8 s, do the sheet's damage
	victim.health_component.max_hp = 10000.0
	var other := lone_character(BaseCharacter.Team.RED, Vector3(0, 0, 4))
	await frames(3)
	var own_team: float = board.call(&"mark_damage", victim, other, 55.0) # no round of a mate lands: ask the rule (a burn, a blast)
	board.clock += 8.1
	var late := round_at(shooter, victim, body_point(victim), 0.0)
	check("(i) damage from the foe's own team, and a round after the mark's 8 s, do the sheet's 55", absf(own_team - 55.0) < 0.05 and absf(late - 55.0) < 0.05 and not board.call(&"is_marked", victim),
		"own team %.2f, after 8.1 s %.2f" % [own_team, late])
	other.queue_free()

# ---------- (j) what the team sees of a marked foe: the outline through cover, the arrow at the screen edge ----------
func cue_cases(shooter: BaseCharacter, victim: BaseCharacter) -> void:
	const CUE := "res://scripts/roles/mark_cue.gd"
	if not check("(j) the mark's HUD exists (scripts/roles/mark_cue.gd) and the HUD calls it", ResourceLoader.exists(CUE) and FileAccess.get_file_as_string("res://scripts/hud.gd").contains("MarkCue.follow(")):
		return
	var blue := BaseCharacter.Team.BLUE
	var board := SpotBoard.of(self)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.look_at_from_position(Vector3(0, 1.6, 0), Vector3(30, 1.6, 0)) # looks along +X: +Z is the screen's right
	cam.make_current()
	var cue: Control = (load(CUE) as GDScript).new()
	cue.set(&"forced_team", blue)
	root.add_child(cue)
	cue.set_process(false) # the suite steps it
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(1.0, 6.0, 6.0)
	wall.add_child(shape)
	root.add_child(wall)
	wall.global_position = Vector3(10.0, 3.0, 0.0)
	victim.health_component.reset()
	victim.global_position = Vector3(20.0, 0, 0)
	await frames(3)
	board.call(&"mark", victim, blue, 8.0, shooter)
	var view := root.get_visible_rect().size
	var overlay: ShaderMaterial = cue.call(&"_outline_of", victim)
	cue.call(&"step", 0.05)
	var early: bool = cue.call(&"outlined", victim)
	cue.call(&"step", 0.1)
	var behind_wall: bool = cue.call(&"outlined", victim)
	check("(j) a marked foe behind a wall, in the view: the outline's two passes hang on his team outline after 0.12 s of cover, and no arrow shows",
		overlay != null and not early and behind_wall and overlay.next_pass != null and (overlay.next_pass.shader as Shader).resource_path.ends_with("mark_xray.gdshader") and overlay.next_pass.next_pass != null and (cue.call(&"arrows") as Array).is_empty(),
		"the unit has a team outline: %s; outlined after 0.05 s: %s, after 0.15 s: %s; arrows %d" % [overlay != null, early, behind_wall, (cue.call(&"arrows") as Array).size()])
	cue.set(&"forced_team", BaseCharacter.Team.RED)
	cue.call(&"step", 0.2)
	var foe_team_sees: bool = cue.call(&"outlined", victim)
	cue.set(&"forced_team", blue)
	cue.call(&"step", 0.2)
	wall.global_position = Vector3(10.0, 3.0, 40.0) # the cover is gone
	await frames(2)
	cue.call(&"step", 0.2)
	check("(j) in plain sight he keeps his own look (the passes are off again), and his own team never sees the outline",
		not cue.call(&"outlined", victim) and overlay != null and overlay.next_pass == null and not foe_team_sees and (cue.call(&"arrows") as Array).is_empty(),
		"outlined in plain sight: %s, the passes left on: %s, seen by his own team: %s" % [cue.call(&"outlined", victim), overlay != null and overlay.next_pass != null, foe_team_sees])
	# out of the view: behind the camera, to its right
	victim.global_position = Vector3(-20.0, 0, 10.0)
	await frames(2)
	cue.call(&"step", 0.2)
	var arrows: Array = cue.call(&"arrows")
	var at: Vector2 = arrows[0].at if arrows.size() == 1 else Vector2(-1, -1)
	var dir: Vector2 = arrows[0].dir if arrows.size() == 1 else Vector2.ZERO
	var inset := view.y * 0.07
	check("(j) out of the view (behind, to the right): ONE arrow at the right screen edge, 7 % of the height inside it, pointing right; no outline",
		arrows.size() == 1 and absf(at.x - (view.x - inset)) < 1.0 and at.y > inset - 1.0 and at.y < view.y - inset + 1.0 and dir.x > 0.5 and not cue.call(&"outlined", victim),
		"arrows %d at %s on a %s view, direction %s" % [arrows.size(), at, view, dir])
	victim.global_position = Vector3(-20.0, 0, -10.0)
	await frames(2)
	cue.call(&"step", 0.2)
	arrows = cue.call(&"arrows")
	var left_at: Vector2 = arrows[0].at if arrows.size() == 1 else Vector2(-1, -1)
	board.clock += 8.1
	cue.call(&"step", 0.2)
	check("(j) behind to the left: the arrow is at the left edge; after the mark's 8 s: no arrow", absf(left_at.x - inset) < 1.0 and (cue.call(&"arrows") as Array).is_empty(),
		"at %s, arrows after 8.1 s: %d" % [left_at, (cue.call(&"arrows") as Array).size()])
	cue.queue_free()
	cam.queue_free()
	wall.queue_free()
	victim.global_position = Vector3(10.0, 0, 0)
	await frames(2)

# ---------- (k) the Stealth and the knife (main's rulings D-7, D-8, D-9) ----------
const SLIP := "res://scripts/roles/kit/slip_away.gd"
const VEIL := "res://scripts/roles/cloak_veil.gd"
const KNIFE := "res://scripts/roles/kit/knife.gd"
const CLOAK_TICKS := 360 ## 6 s at 60 Hz
const STAB_FRONT_DMG := 60.0
## Lane moments' Boarding Party guard (BigMoment.PARTY_GUARD): a member inside a live party takes this share of a hit
const GUARD_X := 0.7
const STAB_WAIT_TICKS := 36 ## 0.6 s
const KIT_1 := 8 ## NetCmd.KIT_1, the bit the knife rides

func cloak_left(u: Node) -> float:
	var v: Variant = Roles.state(u).get(&"cloak_left")
	return float(v) if v != null else 0.0

## Presses E for `u` with a ready gadget; returns its state
func slip(u: BaseCharacter) -> RoleState:
	var st := Roles.state(u)
	st.gadget_cooldown = 0.0
	st.use_gadget(Vector3(u.global_position.x, 1.6, u.global_position.z), -u.global_basis.z)
	return st

func slip_cases(shooter: BaseCharacter, victim: BaseCharacter, seat: NetSim.Seat) -> void:
	var def := Roles.def(&"lookout")
	check("(k) D-7: the role shows as the Corsair (the id stays `lookout`): name, job line, tool, and E is the Stealth with a 16 s cooldown",
		def.id == &"lookout" and def.display_name == "Corsair" and def.job == "Hunts foes, near or far" and def.tool_name == "Spyglass Mark" and def.gadget.id == &"slip_away" and def.gadget.cooldown == 16.0 and def.gadget.display_name == "Stealth",
		"%s / %s / %s / E %s (%s) %.0f s" % [def.display_name, def.job, def.tool_name, def.gadget.display_name, def.gadget.id, def.gadget.cooldown])
	var SA: GDScript = load(SLIP) as GDScript if ResourceLoader.exists(SLIP) else null
	var CV: GDScript = load(VEIL) as GDScript if ResourceLoader.exists(VEIL) else null
	var KN: GDScript = load(KNIFE) as GDScript if ResourceLoader.exists(KNIFE) else null
	check("(k) the cloak and the stab ride EV_FX by NAME after the glint (RoleNet.FX_KINDS, ruling R-1)", RoleNet.FX_KINDS.find(&"cloak") > RoleNet.FX_KINDS.find(&"glint") and RoleNet.FX_KINDS.find(&"stab") > RoleNet.FX_KINDS.find(&"cloak") and KitFx.KINDS.has(&"cloak") and KitFx.KINDS.has(&"stab"), "FX_KINDS %s" % [RoleNet.FX_KINDS])
	victim.health_component.max_hp = 125.0 # a Boarder
	victim.health_component.reset()
	shooter.health_component.reset()
	shooter.global_position = P0
	shooter.rotation.y = yaw_towards(P0, Vector3(10, 0, 0))
	victim.global_position = Vector3(10.0, 0, 0)
	var st := Roles.assign(shooter, &"lookout")
	shooter.set_physics_process(false)
	var gun := shooter.current_weapon
	(gun.get_node("FX") as WeaponFX).enabled = false
	await frames(3)

	# the pace and the 6 s
	slip(shooter)
	var at_start := cloak_left(shooter)
	KitAbilities.step(st, TICK)
	var pace := shooter.kit_move_scale
	for i in CLOAK_TICKS - 3:
		KitAbilities.step(st, TICK)
	var late := cloak_left(shooter) > 0.0
	for i in 4:
		KitAbilities.step(st, TICK)
	check("(k) D-9: the Stealth runs 6 s (on at tick 358, off at tick 362) and its user moves 1.2x; after it the pace is 1.0; the cooldown is spent",
		absf(at_start - 6.0) < 0.001 and absf(pace - 1.2) < 0.001 and late and cloak_left(shooter) == 0.0 and absf(shooter.kit_move_scale - 1.0) < 0.001 and st.gadget_cooldown > 9.0,
		"cloak %.2f s at the press, pace %.2f, on at tick 358: %s, left after 362: %.2f, pace then %.2f, cooldown %.1f s" % [at_start, pace, late, cloak_left(shooter), shooter.kit_move_scale, st.gadget_cooldown])

	# a bot loses a cloaked foe beyond 6 m and keeps one nearer
	var bot := load("res://scenes/characters/bot.tscn").instantiate() as BaseCharacter
	bot.team = BaseCharacter.Team.RED
	bot.add_to_group("characters")
	root.add_child(bot)
	bot.global_position = Vector3(0, 0, 10.0)
	bot.set_physics_process(false)
	await frames(3)
	var brain: BotBrain = null
	for child in bot.get_children():
		if child is BotBrain:
			brain = child
	if check("(k) the test bot has a brain", brain != null):
		brain.set_physics_process(false)
		var plain_10 := brain.has_line_of_sight(shooter)
		slip(shooter)
		var cloaked_10 := brain.has_line_of_sight(shooter)
		brain.current_target = shooter
		brain.current_state = BotBrain.State.COMBAT
		bot.rotation.y = yaw_towards(bot.global_position, shooter.global_position)
		brain.execute_combat(TICK)
		var dropped := brain.current_target != shooter or brain.current_state != BotBrain.State.COMBAT
		bot.global_position = Vector3(0, 0, 4.0)
		var cloaked_4 := brain.has_line_of_sight(shooter)
		brain.current_target = shooter
		brain.current_state = BotBrain.State.COMBAT
		brain.execute_combat(TICK)
		var kept := brain.current_target == shooter and brain.current_state == BotBrain.State.COMBAT
		check("(k) a bot 10 m from a cloaked Corsair loses sight of him and drops him as its fight target; a bot at 4 m keeps him",
			plain_10 and not cloaked_10 and dropped and cloaked_4 and kept, "sight at 10 m: uncloaked %s, cloaked %s; the fight dropped him: %s; at 4 m: sight %s, kept %s" % [plain_10, cloaked_10, dropped, cloaked_4, kept])
	bot.remove_from_group("characters")
	bot.queue_free()
	Roles.state(shooter).set(&"cloak_left", 0.0)
	await frames(2)

	# what a human foe sees: a shimmer beyond 6 m, never nothing
	if check("(k) the veil exists (scripts/roles/cloak_veil.gd)", CV != null and SA != null):
		var far: float = CV.fade_for(10.0, true)
		var near: float = CV.fade_for(4.0, true)
		var own: float = CV.fade_for(10.0, false)
		check("(k) a foe 10 m off sees a faint shimmer (80 % or more of the body gone, never all of it), a foe at 4 m and a mate see him half there; the veil's 6 m is the rule's",
			far >= 0.8 and far < 1.0 and near <= 0.5 and own <= 0.5 and own > 0.0 and CV.HIDE_BEYOND_M == SA.HIDE_BEYOND_M and SA.HIDE_BEYOND_M == 6.0, "gone at 10 m %.2f, at 4 m %.2f, to a mate %.2f; the line %.1f m" % [far, near, own, CV.HIDE_BEYOND_M])

	# agent 9: the fade reads the range from the viewer's body, not from the shoulder camera 3 m behind it
	if CV != null and CV.has_method(&"range_for"):
		var viewer := lone_character(BaseCharacter.Team.RED, Vector3(0, 0, 0))
		var hider := lone_character(BaseCharacter.Team.BLUE, Vector3(4, 0, 0))
		var rng: float = CV.range_for(Vector3(-3, 2, 0), viewer, hider)
		check("(k) the veil's range is from the viewer's body: a foe 4 m off with the camera 3 m behind the viewer reads %.1f m (half there), not 7 m" % rng,
			absf(rng - 4.0) < 0.01 and CV.fade_for(rng, true) <= 0.5, "range %.2f m, fade %.2f" % [rng, CV.fade_for(rng, true)])
		viewer.queue_free()
		hider.queue_free()
	else:
		check("(k) the veil reads its range from the viewer's body (CloakVeil.range_for)", false, "range_for is missing: the fade is read from the camera")

	# the knife: its own key, with or without the Stealth
	if not check("(k) D-8: the knife's rule exists (scripts/roles/kit/knife.gd)", KN != null):
		return
	KN.ensure_action()
	var clash: Array = []
	var knife_key: int = (InputMap.action_get_events(&"melee")[0] as InputEventKey).physical_keycode if InputMap.has_action(&"melee") else 0
	load("res://scripts/access/access_input.gd").ensure_actions()
	for action in InputMap.get_actions():
		for ev in InputMap.action_get_events(action):
			if action != &"melee" and not String(action).begins_with("ui_") and ev is InputEventKey and (ev as InputEventKey).physical_keycode == knife_key:
				clash.append(action)
	check("(k) D-8: the knife has its own action `melee` with a key no other action holds, and the player can move it", InputMap.has_action(&"melee") and knife_key != 0 and clash.is_empty() and AccessInput.REMAPPABLE.has(&"melee"),
		"key %s, also held by %s" % [OS.get_keycode_string(knife_key), clash])
	# [dealt, KO, rounds used, cloak left, a stab was made, hit, lunge, the gun can fire at once, the wait]
	var stab_from := func(at: Vector3, face_away: bool, marked: bool, cloaked: bool) -> Array:
		victim.health_component.max_hp = 125.0
		victim.health_component.reset()
		victim.global_position = Vector3(10.0, 0, 0)
		victim.rotation.y = yaw_towards(victim.global_position, victim.global_position + (Vector3(1, 0, 0) if face_away else Vector3(-1, 0, 0)))
		shooter.global_position = at
		shooter.rotation.y = yaw_towards(at, victim.global_position)
		Arms.equip(gun, RoleCombat.LONG_RIFLE)
		gun.reset_state()
		for f in 40:
			gun.process_weapon(TICK, false)
		shooter.set_meta(CHARGE_META, 0.0)
		st.set(&"stab_left", 0.0)
		st.set(&"cloak_left", 0.0)
		var board := SpotBoard.of(self)
		board.spots.erase(victim)
		if marked:
			board.call(&"mark", victim, BaseCharacter.Team.BLUE, 8.0, shooter)
		if cloaked:
			slip(shooter)
		var ammo := gun.current_ammo
		var origin := Vector3(at.x, BotBrain.MUZZLE_HEIGHT, at.z)
		var shot: Dictionary = KN.press(shooter, (body_point(victim) - origin).normalized())
		return [victim.health_component.max_hp - victim.health_component.current_hp, victim.health_component.is_dead, ammo - gun.current_ammo, cloak_left(shooter),
			shot.get("stab", false), shot.get("hit", false), shot.get("lunge", false), gun.can_fire(), float(st.get(&"stab_left"))]
	await frames(2)
	var front: Array = stab_from.call(Vector3(8.0, 0, 0), false, false, false)
	var back: Array = stab_from.call(Vector3(8.0, 0, 0), true, false, false)
	var side: Array = stab_from.call(Vector3(10.0, 0, 2.0), false, false, false) # 90 deg off his facing: not his back 120 deg
	var out: Array = stab_from.call(Vector3(7.5, 0, 0), true, false, false) # 2.5 m: out of the plain reach
	check("(k) D-8: WITHOUT the Stealth the knife stabs: 60 from the front on a Boarder (125), no round leaves, the weapon rests and the knife waits 0.6 s",
		absf(front[0] - STAB_FRONT_DMG) < 0.05 and not front[1] and front[2] == 0 and front[4] and front[5] and not front[6] and not front[7] and absf(front[8] - 0.6) < 0.001,
		"dealt %.1f, KO %s, rounds %d, a stab: %s, hit %s, lunge %s, can fire at once: %s, wait %.2f s" % [front[0], front[1], front[2], front[4], front[5], front[6], front[7], front[8]])
	check("(k) D-8: the stab from behind (inside the foe's back 120 deg) is a KO on a Boarder at full health: the second named exception to the one-shot rule; from his side it does 60",
		back[1] and back[4] and back[2] == 0 and absf(side[0] - STAB_FRONT_DMG) < 0.05 and not side[1], "behind: KO %s (dealt %.1f); the side: dealt %.1f, KO %s" % [back[1], back[0], side[0], side[1]])
	# D-15 (main, 21:00): a back stab ignores the Boarding Party's guard (lane moments: HealthComponent.take_damage x 0.7
	# for a member inside a live party); a front stab takes it. The hit a stab SENDS is what the guard would shrink.
	var sent: Array = []
	var on_hit := func(amount: float, _h: bool, _by: Node) -> void: sent.append(amount)
	victim.health_component.damage_taken.connect(on_hit)
	stab_from.call(Vector3(8.0, 0, 0), true, false, false)
	stab_from.call(Vector3(8.0, 0, 0), false, false, false)
	victim.health_component.damage_taken.disconnect(on_hit)
	check("(k) D-15: a back stab is a KO through the guard 0.7x (the hit it sends x 0.7 still covers 125); a front stab sends 60, so the guard takes it to 42",
		sent.size() == 2 and sent[0] * GUARD_X >= 125.0 and absf(sent[1] - STAB_FRONT_DMG) < 0.05, "sent %s; x 0.7: %s" % [str(sent), str(sent.map(func(a: float) -> float: return a * GUARD_X))])
	check("(k) D-8: a foe 2.5 m off is out of the plain knife's 2.2 m: the stab misses, no damage, and the wait still runs",
		out[4] and not out[5] and out[0] == 0.0 and absf(out[8] - 0.6) < 0.001, "a stab: %s, hit %s, dealt %.1f, wait %.2f s" % [out[4], out[5], out[0], out[8]])
	# the wait: a second press inside 0.6 s does nothing
	var first: Array = stab_from.call(Vector3(8.0, 0, 0), false, false, false)
	var o1 := Vector3(8.0, BotBrain.MUZZLE_HEIGHT, 0)
	var early_ticks := 0
	var again: Dictionary = {}
	for i in 60:
		KitAbilities.step(st, TICK)
		again = KN.press(shooter, (body_point(victim) - o1).normalized())
		if not again.is_empty():
			early_ticks = i + 1
			break
	check("(k) D-8: the next stab comes 0.6 s after the last (a press each tick: the second stab lands on tick 36)",
		first[5] and early_ticks == STAB_WAIT_TICKS and absf(victim.health_component.max_hp - victim.health_component.current_hp - 2.0 * STAB_FRONT_DMG) < 0.05,
		"the second stab on tick %d, dealt in all %.1f" % [early_ticks, victim.health_component.max_hp - victim.health_component.current_hp])
	# the lunge: out of the Stealth the stab reaches 3.5 m and the body dashes in
	var lunge: Array = stab_from.call(Vector3(6.6, 0, 0), true, false, true) # 3.4 m
	var lunge_ticks := 0
	while st.get(&"lunge_push") != Vector3.ZERO and lunge_ticks < 60:
		KitAbilities.step(st, TICK)
		lunge_ticks += 1
	var gap_after := shooter.global_position.distance_to(victim.global_position)
	var lunge_far: Array = stab_from.call(Vector3(6.3, 0, 0), true, false, true) # 3.7 m: beyond the lunge
	var plain_34: Array = stab_from.call(Vector3(6.6, 0, 0), true, false, false) # 3.4 m with no Stealth: a miss
	var stop_m: float = KN.LUNGE_STOP_M if KN else -1.0
	check("(k) D-8: out of the Stealth the stab is a LUNGE: it reaches a foe 3.4 m off (a KO from behind), ends the Stealth and the body dashes to the stop distance (1.7 m, tuned by the near duel, D-10) in under 0.25 s",
		lunge[1] and lunge[6] and lunge[3] == 0.0 and stop_m == 1.7 and absf(gap_after - stop_m) < 0.05 and lunge_ticks > 0 and lunge_ticks <= 15, "KO %s, lunge %s, cloak left %.2f, the gap after %d ticks: %.2f m (stop %.2f m)" % [lunge[1], lunge[6], lunge[3], lunge_ticks, gap_after, stop_m])
	check("(k) D-8: the lunge is 3.5 m and the Stealth's only: at 3.7 m it misses and the Stealth is gone (D-9: a stab ends it); the plain stab misses at 3.4 m",
		lunge_far[4] and not lunge_far[5] and lunge_far[3] == 0.0 and plain_34[4] and not plain_34[5], "3.7 m cloaked: hit %s, cloak left %.2f; 3.4 m plain: hit %s" % [lunge_far[5], lunge_far[3], plain_34[5]])
	# D-9: a shot ends the Stealth, and it is a round (the knife is the knife key's, not the trigger's)
	stab_from.call(Vector3(8.0, 0, 0), false, false, false)
	victim.health_component.reset()
	st.set(&"stab_left", 0.0)
	gun.reset_state()
	for f in 40:
		gun.process_weapon(TICK, false)
	slip(shooter)
	var o2 := Vector3(8.0, BotBrain.MUZZLE_HEIGHT, 0)
	var was_cloaked := cloak_left(shooter) > 0.0
	var plain := shooter.fire_weapon(o2, (body_point(victim) - o2).normalized())
	check("(k) D-9: a shot ends the Stealth, and the trigger at 2 m is a round (55), never a stab", was_cloaked and cloak_left(shooter) == 0.0 and not plain.get("stab", false) and gun.current_ammo == gun.stats.magazine_size - 1 and absf(victim.health_component.max_hp - victim.health_component.current_hp - BODY[0]) < 0.05,
		"cloaked before %s, cloak left %.2f, a stab: %s, rounds left %d of %d, dealt %.1f" % [was_cloaked, cloak_left(shooter), plain.get("stab", false), gun.current_ammo, gun.stats.magazine_size, victim.health_component.max_hp - victim.health_component.current_hp])
	# only the Corsair carries it: the Boarder 2 m in front of him presses the key
	stab_from.call(Vector3(8.0, 0, 0), false, false, false)
	shooter.health_component.reset()
	Roles.assign(victim, &"boarder")
	var no_knife: Dictionary = KN.press(victim, Vector3(-1, 0, 0))
	check("(k) D-8: only the Corsair carries the knife (a Boarder's press 2 m in front of a foe does nothing)", no_knife.is_empty() and shooter.health_component.current_hp == shooter.health_component.max_hp and Roles.state(victim) != null,
		"the press gave %s, the foe lost %.1f" % [no_knife, shooter.health_component.max_hp - shooter.health_component.current_hp])
	Roles.state(victim).free()

	# the mark is the last knife case offline: it stays on the victim for 8 s
	var marked: Array = stab_from.call(Vector3(8.0, 0, 0), false, true, false)
	check("(k) R-6 holds for the knife: the front stab on a marked foe does 69 (60 x 1.15), under 80", absf(marked[0] - 69.0) < 0.05 and not marked[1], "dealt %.2f" % marked[0])

	# online: the same stab through the server's step, from the KIT_1 bit
	victim.health_component.max_hp = 125.0
	victim.health_component.reset()
	victim.rotation.y = yaw_towards(victim.global_position, victim.global_position + Vector3(1, 0, 0)) # his back to the Corsair
	victim.global_position = Vector3(2.0, 0, 0)
	shooter.global_position = P0
	gun.reset_state()
	st.set(&"stab_left", 0.0)
	for i in 70:
		net_tick(shooter, seat, 0, body_point(victim))
	var ammo_net := gun.current_ammo
	var net_shot := net_tick(shooter, seat, 0, body_point(victim), KIT_1)
	check("(k) online: the same stab through the server's step (NetSim.step) from the action bit KIT_1 (a bit the protocol had; no new one): a KO from behind, no round, and the stab is that tick's shot",
		NetCmd.KIT_1 == KIT_1 and net_shot.get("stab", false) and net_shot.get("target") == victim and victim.health_component.is_dead and gun.current_ammo == ammo_net, "a stab: %s, KO %s, rounds used %d" % [net_shot.get("stab", false), victim.health_component.is_dead, ammo_net - gun.current_ammo])
	victim.health_component.reset()
	victim.global_position = Vector3(10.0, 0, 0)

# ---------- (m) the Blackout (Q, id `flare`), main's ruling D-11 ----------
const FLARE := "res://scripts/roles/kit/flare.gd"
const BIG := "res://scripts/roles/kit/big_moment.gd"
const SMOKE := "res://scripts/roles/blackout_smoke.gd"

func flat_m(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func clear_smoke() -> void:
	for group in [&"kit_flares", &"big_moments"]:
		for n in get_nodes_in_group(group):
			n.free()

func newest(group: StringName) -> Node3D:
	var all := get_nodes_in_group(group)
	return all[all.size() - 1] as Node3D if not all.is_empty() else null

## Lane cutlass: the Q is the CUTLASS RUN now; the parked Blackout is reached only with BLACKOUT_FOR_TESTS on (and off at
## the end, also after an early return of the body).
func blackout_cases(shooter: BaseCharacter, victim: BaseCharacter, seat: NetSim.Seat) -> void:
	var CR: GDScript = load("res://scripts/roles/kit/cutlass_run.gd") as GDScript
	CR.set(&"BLACKOUT_FOR_TESTS", true)
	await blackout_body(shooter, victim, seat)
	CR.set(&"BLACKOUT_FOR_TESTS", false)

func blackout_body(shooter: BaseCharacter, victim: BaseCharacter, seat: NetSim.Seat) -> void:
	var def := Roles.def(&"lookout")
	var FL: GDScript = load(FLARE) as GDScript if ResourceLoader.exists(FLARE) else null
	var BM: GDScript = load(BIG) as GDScript if ResourceLoader.exists(BIG) else null
	var SM: GDScript = load(SMOKE) as GDScript if ResourceLoader.exists(SMOKE) else null
	var kc: Dictionary = (load("res://scripts/roles/kit_abilities.gd") as GDScript).get_script_constant_map()
	var fc: Dictionary = FL.get_script_constant_map() if FL else {}
	check("(m) D-11 + M-28: Q shows as the CUTLASS RUN (the id stays `flare`); the parked Blackout: thrown 30 m at most, 10 m wide, the smoke stands 2 s after the call for 5 s, the own team is unseen beyond 4 m, the counter is named",
		def.moment.id == &"flare" and def.moment.display_name == "Cutlass Run" and def.moment.icon_text == "RUN" and kc.get("FLARE_RANGE") == 30.0 and kc.get("FLARE_RADIUS") == 10.0
		and kc.get("FLARE_WINDUP", -1.0) == 2.0 and kc.get("FLARE_SECONDS", -1.0) == 5.0 and fc.get("HIDE_BEYOND_M", -1.0) == 4.0 and fc.get("COUNTER", "") == "Leave the smoke",
		"Q %s (%s, %s): range %s, radius %s, wind-up %s, smoke %s s, unseen beyond %s m, counter '%s'" % [def.moment.display_name, def.moment.id, def.moment.icon_text, kc.get("FLARE_RANGE"), kc.get("FLARE_RADIUS"),
		kc.get("FLARE_WINDUP", "none"), kc.get("FLARE_SECONDS", "none"), fc.get("HIDE_BEYOND_M", "none"), fc.get("COUNTER", "")])
	var has_rule := false
	if FL:
		for m in FL.get_script_method_list():
			has_rule = has_rule or m.name == "locks"
	if not check("(m) the Blackout's rule and the Big Moment record exist (Flare.locks, BigMoment.covers; contract 1)", has_rule and BM != null and SM != null,
			"Flare.locks %s, big_moment.gd %s, blackout_smoke.gd %s" % [has_rule, BM != null, SM != null]):
		return
	clear_smoke()
	var st := Roles.assign(shooter, &"lookout")
	var vs := Roles.assign(victim, &"lookout") # a red Corsair: his tool, E and Q all work from a standing start
	shooter.health_component.reset()
	victim.health_component.max_hp = 10000.0
	victim.health_component.reset()
	shooter.global_position = P0
	await frames(2)
	var eye := RoleTools.eye(shooter)
	var board := SpotBoard.of(shooter.get_tree())
	var blue: int = shooter.team
	board.spots.erase(victim) # the earlier cases' spot and mark on him are not this Q's
	board.marks.erase(victim)

	# the throw's reach
	st.moment_charge = st.role.moment.charge
	var used_far := st.use_moment(eye, Vector3(1, 0, 0))
	var far_f := newest(&"kit_flares")
	var far_m := flat_m(far_f.get(&"land"), eye) if far_f else -1.0
	check("(m) a throw along a level crosshair lands 30 m out at most, and the charge is spent", used_far and far_m > 20.0 and far_m <= 30.01 and st.moment_charge == 0.0, "used %s, landed %.2f m out, charge left %.0f" % [used_far, far_m, st.moment_charge])
	clear_smoke()

	# the call, the wind-up
	var aim := (P0 + Vector3(20, 0, 0) - eye).normalized()
	var land: Vector3 = KitAbilities.landing(shooter, eye, aim, float(kc.get("FLARE_RANGE")))
	var inside_at := Vector3(land.x, 0.0, land.z + 9.5)
	var outside_at := Vector3(land.x, 0.0, land.z + 10.5)
	victim.global_position = inside_at
	st.moment_charge = st.role.moment.charge
	st.use_moment(eye, aim)
	var f := newest(&"kit_flares")
	var rec := newest(&"big_moments")
	var tree := shooter.get_tree()
	check("(m) the call: one record of Q `flare` at the landing point (10 m, 2 s, 5 s) for the Corsair's team; covers() is true from the call, live() not yet",
		f != null and rec != null and rec.get(&"id") == &"flare" and flat_m(rec.global_position, land) < 0.05 and rec.get(&"radius") == 10.0 and rec.get(&"windup") == 2.0 and rec.get(&"seconds") == 5.0
		and BM.covers(tree, &"flare", inside_at, blue) and not BM.covers(tree, &"flare", inside_at, victim.team) and not BM.covers(tree, &"flare", outside_at) and not BM.live(tree, &"flare", inside_at, blue),
		"record %s, covers 9.5 m %s, 10.5 m %s, live %s" % [rec != null, BM.covers(tree, &"flare", inside_at, blue), BM.covers(tree, &"flare", outside_at), BM.live(tree, &"flare", inside_at, blue)])
	# D-17 (main's correction): the lock asks the FOE question of contract 1 (lane moments' foe_covers / foe_live: `team` is the
	# asker's team), because live() / covers() take the CALLER's team and would never lock a foe.
	var has_foe := false
	for m in BM.get_script_method_list():
		has_foe = has_foe or m.name == "foe_live"
	var foe_wind: bool = has_foe and BM.foe_covers(tree, &"flare", inside_at, victim.team) and not BM.foe_live(tree, &"flare", inside_at, victim.team)
	var foe_own: bool = has_foe and not BM.foe_covers(tree, &"flare", inside_at, blue) and not BM.foe_live(tree, &"flare", inside_at, blue)
	check("(m) D-17: the foe question: in the wind-up foe_covers() is true for the Corsair's foe and foe_live() not yet; never for the Corsair's own team; 10.5 m out no",
		has_foe and foe_wind and foe_own and not BM.foe_covers(tree, &"flare", outside_at, victim.team),
		"foe_live exists %s, wind-up foe_covers/foe_live for the foe %s, own team asks %s" % [has_foe, foe_wind, foe_own])
	await sim_seconds(1.0)
	vs.gadget_cooldown = 0.0
	var windup_lock: bool = FL.locks(victim)
	var windup_e := vs.use_gadget(RoleTools.eye(victim), Vector3(-1, 0, 0))
	var windup_hides: bool = FL.hides(victim, shooter)
	check("(m) the wind-up is the counter's time: 1 s after the call a foe in the ring is not locked (his E works) and not spotted", not windup_lock and windup_e and not SpotBoard.noticed(victim, blue) and not f.get(&"lit"),
		"locked %s, E used %s, spotted %s, the smoke stands %s" % [windup_lock, windup_e, SpotBoard.noticed(victim, blue), f.get(&"lit")])
	SlipAway.end(victim)
	var marks_before := float((board.marks.get(victim, {}) as Dictionary).get(blue, 0.0))
	var guard := 0
	while not f.get(&"lit") and guard < 120:
		await physics_frame
		guard += 1
	var stood_at: float = f.get(&"age")
	check("(m) the smoke stands 2.0 s after the call (match time)", stood_at >= 2.0 - 0.001 and stood_at <= 2.0 + 0.02, "at %.3f s" % stood_at)

	# the lock: tool, gadget and Q of a foe inside
	var eye_v := RoleTools.eye(victim)
	var at_corsair := (body_point(shooter) - eye_v).normalized()
	vs.tool_cooldown = 0.0
	vs.gadget_cooldown = 0.0
	vs.moment_charge = vs.role.moment.charge
	var tool_uses := vs.tool_uses
	var in_lock: bool = FL.locks(victim)
	var in_tool := vs.use_tool(eye_v, at_corsair)
	var in_e := vs.use_gadget(eye_v, at_corsair)
	var in_q := vs.use_moment(eye_v, at_corsair)
	var said_e := KitAbilities.why_not(vs, false)
	var said_q := KitAbilities.why_not(vs, true)
	check("(m) in the smoke (9.5 m from its middle) a foe's tool, gadget and Q refuse and cost nothing; the cell says 'Leave the smoke'",
		in_lock and not in_tool and not in_e and not in_q and vs.tool_cooldown == 0.0 and vs.gadget_cooldown == 0.0 and vs.moment_charge == vs.role.moment.charge and vs.tool_uses == tool_uses and said_e == "Leave the smoke" and said_q == "Leave the smoke",
		"locked %s; tool %s, E %s, Q %s; charge %.0f; E says '%s', Q says '%s'" % [in_lock, in_tool, in_e, in_q, vs.moment_charge, said_e, said_q])
	check("(m) D-17: once the smoke stands foe_live() is true for the foe in it and false for the Corsair's team (the lock reads this question)",
		has_foe and BM.foe_live(tree, &"flare", inside_at, victim.team) and not BM.foe_live(tree, &"flare", inside_at, blue) and BM.foe_covers(tree, &"flare", inside_at, victim.team),
		"foe_live for the foe %s, for the Corsair's team %s" % [has_foe and BM.foe_live(tree, &"flare", inside_at, victim.team), has_foe and BM.foe_live(tree, &"flare", inside_at, blue)])
	check("(m) the Corsair in his own smoke is not locked", not FL.locks(shooter) and not BM.live(tree, &"flare", inside_at, victim.team), "locked %s" % [FL.locks(shooter)])
	await sim_seconds(0.6)
	var spot_left: float = float((board.spots.get(victim, {}) as Dictionary).get(blue, 0.0)) - board.clock
	var marks_in := float((board.marks.get(victim, {}) as Dictionary).get(blue, 0.0))
	check("(m) a foe inside is spotted for the Corsair's team, renewed each 0.5 s (1 s a spot), and never marked by it (no 1.15x)",
		SpotBoard.noticed(victim, blue) and float(spot_left) > 0.4 and float(spot_left) <= 1.0 and marks_in == marks_before and int(f.get(&"spotted")) == 1,
		"spotted %s, %.2f s left, the mark's end %.2f -> %.2f, foes spotted %d" % [SpotBoard.noticed(victim, blue), float(spot_left), marks_before, marks_in, int(f.get(&"spotted"))])
	# the own team inside is unseen beyond 4 m
	shooter.global_position = Vector3(land.x, P0.y, land.z)
	victim.global_position = Vector3(land.x, 0.0, land.z + 4.5)
	var hid_far: bool = FL.hides(shooter, victim)
	victim.global_position = Vector3(land.x, 0.0, land.z + 3.5)
	var hid_near: bool = FL.hides(shooter, victim)
	victim.global_position = outside_at
	var hid_outside: bool = FL.hides(shooter, victim)
	shooter.global_position = Vector3(land.x + 10.5, P0.y, land.z)
	var hid_left: bool = FL.hides(shooter, victim)
	shooter.global_position = Vector3(land.x, P0.y, land.z)
	check("(m) the Corsair in his smoke is unseen by a foe at 4.5 m and at 10.5 m, seen at 3.5 m, seen when he steps out of it; never hidden from a mate; a foe in it is not hidden; nobody was in the wind-up",
		hid_far and hid_outside and not hid_near and not hid_left and not FL.hides(shooter, shooter) and not FL.hides(victim, shooter) and not windup_hides,
		"4.5 m %s, 10.5 m %s, 3.5 m %s, out of the smoke %s, in the wind-up %s" % [hid_far, hid_outside, hid_near, hid_left, windup_hides])
	# outside the ring the foe's kit works
	victim.global_position = outside_at
	eye_v = RoleTools.eye(victim)
	var out_e := vs.use_gadget(eye_v, at_corsair)
	SlipAway.end(victim)
	shooter.global_position = Vector3(land.x + 10.5, P0.y, land.z + 10.5) # out of the smoke too, 10.5 m from him
	vs.tool_cooldown = 0.0
	var out_tool := vs.use_tool(eye_v, (body_point(shooter) - eye_v).normalized())
	check("(m) 10.5 m from the middle the same foe is not locked: his E and his tool work", not FL.locks(victim) and out_e and vs.gadget_cooldown > 0.0 and out_tool, "locked %s, E used %s, tool used %s" % [FL.locks(victim), out_e, out_tool])
	SlipAway.end(victim)
	victim.global_position = inside_at
	shooter.global_position = P0
	var last_age := 0.0
	guard = 0
	while is_instance_valid(f) and not f.is_queued_for_deletion() and guard < 400:
		last_age = f.get(&"age")
		await physics_frame
		guard += 1
	await frames(1)
	vs.gadget_cooldown = 0.0
	var after_lock: bool = FL.locks(victim)
	var after_e := vs.use_gadget(RoleTools.eye(victim), at_corsair)
	SlipAway.end(victim)
	await sim_seconds(1.1)
	check("(m) the smoke ends 5 s after it stood (7.0 s after the call): the lock ends with it, the last spot 1 s later",
		last_age >= 7.0 - 0.02 and last_age <= 7.0 + 0.001 and not after_lock and after_e and not SpotBoard.noticed(victim, blue) and not BM.covers(tree, &"flare", inside_at),
		"the last tick at %.3f s; locked after %s, E used %s, spotted 1.1 s later %s" % [last_age, after_lock, after_e, SpotBoard.noticed(victim, blue)])

	# a net client's copy: the look and the lock for its own presses; it spots nobody
	clear_smoke()
	var copy: Node3D = FL.fire(shooter, land)
	copy.set(&"shown_only", true)
	await sim_seconds(2.1)
	check("(m) a net client's copy (shown_only, the wire's KIND_FLARE 5, no new kind) stands the same smoke: it locks the foe's own press there and spots nobody",
		RoleNet.KIND_FLARE == 5 and copy.get(&"lit") and FL.locks(victim) and not FL.locks(shooter) and int(copy.get(&"spotted")) == 0 and not SpotBoard.noticed(victim, blue) and get_nodes_in_group(&"big_moments").is_empty(),
		"stands %s, locks the foe %s, spotted %d" % [copy.get(&"lit"), FL.locks(victim), int(copy.get(&"spotted"))])
	clear_smoke()

	# online: the Q through the server's step
	st.moment_charge = st.role.moment.charge
	for i in 3:
		net_tick(shooter, seat, 0, P0 + Vector3(20, 0, 0))
	net_tick(shooter, seat, 0, P0 + Vector3(20, 0, 0), NetCmd.KIT_3)
	var net_f := newest(&"kit_flares")
	var net_rec := newest(&"big_moments")
	check("(m) online: the same Blackout through the server's step (NetSim.step, the action bit KIT_3): the canister, the record and the charge spent",
		net_f != null and net_rec != null and st.moment_charge == 0.0 and flat_m(net_f.get(&"land"), P0) <= 30.01 and flat_m(net_f.get(&"land"), P0) > 10.0,
		"canister %s, record %s, charge %.0f, landed %.1f m out" % [net_f != null, net_rec != null, st.moment_charge, flat_m(net_f.get(&"land"), P0) if net_f else -1.0])
	clear_smoke()
	check("(m) the look: a foe is shown a thick smoke, the Corsair's team a thin one; both rise and thin out", SM.alpha_for(true, 2.0, 3.0) == 0.62 and SM.alpha_for(false, 2.0, 3.0) == 0.2 and SM.alpha_for(true, 0.0, 5.0) == 0.0 and SM.alpha_for(true, 4.9, 0.0) == 0.0,
		"foe %.2f, mate %.2f" % [SM.alpha_for(true, 2.0, 3.0), SM.alpha_for(false, 2.0, 3.0)])
	victim.health_component.max_hp = 125.0
	victim.health_component.reset()
	victim.global_position = Vector3(10.0, 0, 0)
	vs.free()

# ---------- (n) the bot Corsair plays both halves (main's ruling D-12) and throws the Blackout (D-11) ----------
const BOT := "res://scripts/roles/deadeye_bot.gd"

func face(u: BaseCharacter, at: Vector3) -> void:
	u.rotation.y = yaw_towards(u.global_position, at)

func bot_cases(shooter: BaseCharacter, victim: BaseCharacter) -> void:
	var DB: GDScript = load(BOT) as GDScript
	var names := {}
	for m in DB.get_script_method_list():
		names[m.name] = true
	if not check("(n) D-12: the bot Corsair's rules exist (DeadeyeBot.is_prey, may_stab, stab, hunt, blackout_at)", names.has("is_prey") and names.has("may_stab") and names.has("stab") and names.has("hunt") and names.has("blackout_at"),
			"is_prey %s, may_stab %s, stab %s, hunt %s, blackout_at %s" % [names.has("is_prey"), names.has("may_stab"), names.has("stab"), names.has("hunt"), names.has("blackout_at")]):
		return
	clear_smoke()
	var st := Roles.assign(shooter, &"lookout")
	var other := lone_character(BaseCharacter.Team.RED, Vector3(60, 0, 60))
	var human: BaseCharacter = load("res://scenes/characters/base_character.tscn").instantiate()
	human.set_script(load("res://tests/lib/human_body.gd"))
	human.team = BaseCharacter.Team.RED
	human.add_to_group("characters")
	root.add_child(human)
	human.global_position = Vector3(-60, 0, 60)
	human.set_physics_process(false)
	await frames(3)
	shooter.health_component.reset()
	shooter.global_position = P0
	victim.health_component.max_hp = 125.0
	victim.health_component.reset()
	SlipAway.end(shooter)
	st.set(&"stab_left", 0.0)

	# prey: alone or turned away, within the hunt range (D-21: 30 m; it was 18 m)
	victim.global_position = Vector3(12, 0, 0)
	face(victim, P0)
	var alone: bool = DB.is_prey(shooter, victim)
	other.global_position = Vector3(12, 0, 5)
	var guarded: bool = DB.is_prey(shooter, victim)
	face(victim, Vector3(30, 0, 0))
	var turned: bool = DB.is_prey(shooter, victim)
	other.global_position = Vector3(60, 0, 60)
	victim.global_position = Vector3(DB.HUNT_WITHIN_M + 5.0, 0, 0)
	var far: bool = DB.is_prey(shooter, victim)
	check("(n) prey is the foe within the hunt range (30 m, D-21) who is alone (no other foe within 8 m of him) or turned away: 12 m alone yes, with a mate 5 m from him no, the same with his back turned yes, 5 m past the range no",
		alone and not guarded and turned and not far, "alone %s, guarded %s, turned away %s, past the range %s" % [alone, guarded, turned, far])

	# the knife in reach, at any time
	victim.global_position = Vector3(3.0, 0, 0)
	face(victim, P0)
	var hp := victim.health_component.current_hp
	var short: Dictionary = DB.stab(shooter, victim, Vector3(1, 0, 0))
	var wait_after_short: float = Knife.ready_in(shooter)
	victim.global_position = Vector3(2.0, 0, 0)
	var front: Dictionary = DB.stab(shooter, victim, Vector3(1, 0, 0))
	var front_dealt := hp - victim.health_component.current_hp
	var again: Dictionary = DB.stab(shooter, victim, Vector3(1, 0, 0))
	check("(n) a bot stabs the foe in the knife's reach: at 3.0 m no press and no wait spent, at 2.0 m the front stab (60), no second press inside the 0.6 s wait",
		short.is_empty() and wait_after_short == 0.0 and front.get("stab", false) and absf(front_dealt - 60.0) < 0.05 and again.is_empty() and hp - victim.health_component.current_hp == front_dealt,
		"3.0 m %s (wait %.2f), 2.0 m dealt %.1f, again %s" % [short, wait_after_short, front_dealt, again])
	st.set(&"stab_left", 0.0)
	victim.health_component.reset()
	victim.global_position = Vector3(3.3, 0, 0)
	shooter.global_position = P0
	slip(shooter)
	var lunge: Dictionary = DB.stab(shooter, victim, Vector3(1, 0, 0))
	check("(n) out of the Stealth the bot's stab is the lunge (3.3 m)", lunge.get("lunge", false) and lunge.get("target") == victim and not SlipAway.cloaked(shooter), "%s" % [lunge.get("lunge", false)])
	st.set(&"stab_left", 0.0)
	st.set(&"lunge_push", Vector3.ZERO)
	shooter.global_position = P0
	victim.global_position = Vector3(60, 0, -60)

	# the human's fair death
	var board := SpotBoard.of(shooter.get_tree())
	human.global_position = Vector3(2.0, 0, 0)
	face(human, Vector3(30, 0, 0)) # his back to the bot
	var first: Dictionary = DB.stab(shooter, human, Vector3(1, 0, 0))
	var first_ko := human.health_component.is_dead
	human.health_component.reset()
	st.set(&"stab_left", 0.0)
	board.clock += 10.0
	var may_10: bool = DB.may_stab(shooter, human)
	var prey_10: bool = DB.is_prey(shooter, human)
	var second: Dictionary = DB.stab(shooter, human, Vector3(1, 0, 0))
	var unharmed := human.health_component.current_hp == human.health_component.max_hp
	face(human, P0) # he turns: the front stab is fair at any time
	var front_10: Dictionary = DB.stab(shooter, human, Vector3(1, 0, 0))
	var front_10_dealt := human.health_component.max_hp - human.health_component.current_hp
	human.health_component.reset()
	st.set(&"stab_left", 0.0)
	face(human, Vector3(30, 0, 0))
	board.clock += 10.0
	var may_20: bool = DB.may_stab(shooter, human)
	var third: Dictionary = DB.stab(shooter, human, Vector3(1, 0, 0))
	check("(n) D-12: a bot's back stab on the human is a KO once; 10 s later the bot may not (no press, he is unharmed, he is no prey) but a front stab does 60; 20 s after the first it may again. Counted on his body: 2 hits, 1 held back",
		first.get("from_behind", false) and first_ko and not may_10 and not prey_10 and second.is_empty() and unharmed and absf(front_10_dealt - 60.0) < 0.05 and not front_10.get("from_behind", true) and may_20 and third.get("from_behind", false)
		and int(human.get_meta(DB.HUMAN_STABS, 0)) == 2 and int(human.get_meta(DB.HUMAN_HELD, 0)) == 1,
		"first KO %s; at 10 s may %s, press %s, front dealt %.1f; at 20 s may %s, KO %s; hits %d, held %d" % [first_ko, may_10, second, front_10_dealt, may_20, human.health_component.is_dead, int(human.get_meta(DB.HUMAN_STABS, 0)), int(human.get_meta(DB.HUMAN_HELD, 0))])
	human.health_component.reset()
	st.set(&"stab_left", 0.0)
	# a bot foe has no such guard: two back stabs in a row
	victim.global_position = Vector3(2.0, 0, 0)
	face(victim, Vector3(30, 0, 0))
	human.global_position = Vector3(-60, 0, 60)
	var bot_1: Dictionary = DB.stab(shooter, victim, Vector3(1, 0, 0))
	victim.health_component.reset()
	st.set(&"stab_left", 0.0)
	var bot_2: Dictionary = DB.stab(shooter, victim, Vector3(1, 0, 0))
	check("(n) the guard is the human's only: a bot foe takes two back stabs in a row", bot_1.get("from_behind", false) and bot_2.get("from_behind", false), "%s, %s" % [bot_1.get("from_behind", false), bot_2.get("from_behind", false)])
	victim.health_component.reset()
	st.set(&"stab_left", 0.0)

	# the Blackout: a flag ring with 3 known foes, or a foe's Q in its wind-up
	var flag_at := Vector3(25, 0, 0)
	victim.global_position = flag_at + Vector3(0, 0, 4)
	other.global_position = flag_at + Vector3(0, 0, -6)
	human.global_position = flag_at + Vector3(9, 0, 0)
	var three: Variant = DB.blackout_at(shooter, [victim, other, human], [flag_at], [])
	var two: Variant = DB.blackout_at(shooter, [victim, other], [flag_at], [])
	human.global_position = flag_at + Vector3(11, 0, 0)
	var one_out: Variant = DB.blackout_at(shooter, [victim, other, human], [flag_at], [])
	var far_flag := Vector3(35, 0, 0)
	victim.global_position = far_flag
	other.global_position = far_flag + Vector3(0, 0, 2)
	human.global_position = far_flag + Vector3(0, 0, -2)
	var too_far: Variant = DB.blackout_at(shooter, [victim, other, human], [far_flag], [])
	check("(n) D-11: a bot throws the Blackout on a flag ring with 3 known foes within 10 m of its middle (2 no, the third at 11 m no, a ring 35 m away no)",
		three is Vector3 and (three as Vector3).distance_to(flag_at) < 0.01 and two == null and one_out == null and too_far == null, "3 foes %s, 2 foes %s, one at 11 m %s, 35 m %s" % [three, two, one_out, too_far])
	victim.global_position = Vector3(20, 0, 0)
	Roles.assign(victim, &"lookout")
	(load(BIG) as GDScript).call_out(victim, &"flare", Vector3(5, 0, 0), 10.0, 2.0, 5.0)
	var call := newest(&"big_moments")
	call.set_physics_process(false)
	var answer: Variant = DB.blackout_at(shooter, [], [], [call])
	call.set(&"age", 2.1)
	var late: Variant = DB.blackout_at(shooter, [], [], [call])
	check("(n) D-11: or onto a foe who is winding up a Q (the caller, 20 m away); not once the wind-up is over", answer is Vector3 and (answer as Vector3).distance_to(victim.global_position) < 0.01 and late == null, "in the wind-up %s, after it %s" % [answer, late])
	clear_smoke()
	Roles.state(victim).free()
	victim.global_position = Vector3(10.0, 0, 0)
	other.queue_free()
	human.queue_free()
	await frames(2)
