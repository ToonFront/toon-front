extends "res://tests/lib/net_case.gd"
# Feature aimpitch (2026-11-25: "add the aim pitch for every body too"): every body tilts its chest and its gun with
# its aim. The own body follows the camera, a puppet the META_PITCH the snapshot carries, a bot the META_PITCH its brain
# sets where it aims (the eye line; a keg's lob). The pitch is presentation only: the rules never read it.
# The goals as numbers:
#   follow   pitched -30/+30 deg, the barrel's pitch (the drawn weapon's -Z) is within TOL_DEG of the aim after
#            SETTLE_S, every D20 role, both factions; the palms stay on the grips (right 1 cm, left 2 cm)
#   clamp    the body pitches 45 deg at most (the camera goes -70..+60); a dead body's pitch eases to 0
#   rules    the keg's start (muzzle_of, plan, launch), and the round's start (ShotLine.gun_point) are the same within
#            1 mm at any drawn pitch and with the visual off (the lean server); a crouched sapper's keg starts at its
#            crouched hands; one seeded match gives the same state hash with the aim pitch on and off
# It reaches AimPitch by path, so it also runs on a build without it (each check then FAILs).
#
#   (no argument)                     the checks
#   -- role=run seed=N secs=S off=B   one match run with the pitch on (off=0) or off (off=1): prints COURSE {json}

const AIM := "res://scripts/arms/aim_pitch.gd"
const ROLES: Array[StringName] = [&"boarder", &"cook", &"sapper", &"lookout"]
const PITCHES := [-30.0, 30.0]
const TOL_DEG := 8.0
const CLAMP_DEG := 45.0
const SETTLE_S := 0.75
const SAMPLES := 30 # frames read after the settle (0.5 s)
const GAP := Vector2(0.01, 0.02) # right, left palm to grip (unit_character's STRICT hold)
const MM := 0.001
const CROUCH_NEAR_M := 0.06 # a crouched keg starts this near the drawn crouched launch point
const LIVE_UP := 30.0 # the live bots fight in the air, so a foe 30 deg below is above the ground
const SEED := 4242
const SECS := 90.0
const CHECK_S := 5.0
const SAPPERS := 2 # a side, in the match run

const LABELS := [
	"own body: the camera pitched -30/+30 deg, the barrel's pitch follows the line its round flies within 8 deg after 0.75 s, every role, both factions; the palms stay on the grips (right 1 cm, left 2 cm)",
	"puppet: META_PITCH -30/+30 deg (what a net client is told), the barrel follows within 8 deg, every role, both factions; the palms stay on the grips",
	"live bot: fighting a foe 30 deg below / above its eye, it sets META_PITCH to its aim (the eye line; a keg's lob pitch) within 1 deg and its barrel follows within 8 deg, every role, both factions",
	"clamp: the camera at -70 / +60 deg pitches the barrel to -45 / +45 within 8 deg; a dead body's drawn pitch eases under 1 deg within 1 s",
	"the rules do not read the pitched body: muzzle_of, the keg's plan [burst, flight], launch's burst and ShotLine.gun_point are equal within 1 mm at META_PITCH -30/0/+30 and with the visual off (the lean server); precondition: the barrel pitched",
	"a crouched sapper's keg starts at its crouched hands (within 6 cm of the drawn launch point), and within 1 mm of that with the visual off",
	"a seeded match (90 s, 2 sappers a side): the state hash every 5 s is the same with the aim pitch on and off; preconditions: a drawn pitch of 10 deg or more, a keg launched",
	"own body still for 60 frames: its pitch ray is cast at least once and at most once per OWN_REFRESH_FRAMES (+1); a wall put into the still line shows in the cached pitch within OWN_REFRESH_FRAMES + 2 frames",
]

var AP = null # the AimPitch script, or null on a build without it

func run() -> void:
	AP = load(AIM) if ResourceLoader.exists(AIM) else null
	if str(arg("role", "")) == "run":
		await _one_run()
		return
	timeout_sec = 900.0
	print("INFO  AimPitch %s" % ("found" if AP else "missing"))
	check("AimPitch reads UnitState.META_PITCH and clamps at %.0f deg" % CLAMP_DEG, AP != null and AP.META == UnitState.META_PITCH
		and is_equal_approx(float(AP.CLAMP_DEG), CLAMP_DEG), "AimPitch %s" % ("missing" if AP == null else "META %s, clamp %s" % [AP.META, AP.CLAMP_DEG]))
	var own_bad := []
	var puppet_bad := []
	var clamp_bad := []
	var cache_bad := []
	# ---- the own body and puppets: blue, then red (a second boot dresses the own body in the red skin) ----
	for side in 2:
		CharacterVisual.forced_skin_path = "" if side == 0 else CharacterVisual.TEAM_SKIN_PATHS[BaseCharacter.Team.RED]
		await boot(1)
		await sim_seconds(1.0) # every body has landed: is_on_floor stays true while frozen
		await freeze_ai()
		var me := player()
		var blue := _on_foot(BaseCharacter.Team.BLUE)
		var red := _on_foot(BaseCharacter.Team.RED)
		var units: Array = [me] if side == 1 else [me, blue[0], red[0]]
		for k in units.size():
			place(units[k], Vector3(-20.0 + 3.0 * k, 0.1, 25.0), 0.0)
			if k > 0:
				UnitState.make_puppet(units[k])
		for role in ROLES:
			for u: BaseCharacter in units:
				RoleBody.apply(u, role)
				u.switch_weapon(0)
			for p: float in PITCHES:
				for u: BaseCharacter in units:
					_pitch(u, p)
				var got := await _track(units, func(u): return _want(u, p))
				if p < 0.0 and side == 0:
					print("INFO  own %s: camera %+.0f deg, shot line %+.1f deg" % [role, p, rad_to_deg(AimPitch.shot_pitch(me))])
				for k in units.size():
					var tag := "%s %s %s %+.0f" % ["own" if k == 0 else "puppet", _skin(units[k]), role, p]
					_note(tag, got[k], own_bad if k == 0 else puppet_bad)
		if side == 0:
			# the clamp, on the own body, and a dead body's pitch
			for p: float in [-70.0, 60.0]:
				_pitch(me, p)
				var got := await _track([me], func(u): return _want(u, p))
				_note("own clamp %+.0f" % p, got[0], clamp_bad, false)
			var dead: BaseCharacter = units[1]
			_pitch(dead, 30.0)
			await sim_seconds(SETTLE_S)
			var before := _drawn_deg(dead)
			dead.health_component.take_damage(1.0e6, false, null)
			await sim_seconds(1.0)
			var after := _drawn_deg(dead)
			print("INFO  dead puppet: drawn %.1f deg alive, %.1f deg 1 s after its death" % [before, after])
			if not (before > 20.0 and absf(after) < 1.0):
				clamp_bad.append("dead: drawn %.1f -> %.1f deg" % [before, after])
			cache_bad = await _own_cache(me)
		await unboot()
	CharacterVisual.forced_skin_path = ""
	check(LABELS[0], own_bad.is_empty(), str(own_bad))
	check(LABELS[1], puppet_bad.is_empty(), str(puppet_bad))
	check(LABELS[3], clamp_bad.is_empty(), str(clamp_bad))
	check(LABELS[7], cache_bad.is_empty(), str(cache_bad))
	await _live_bots()
	await _rules()
	await _match_hash()

## Integrate w3 (main's ruling b, 2026-11-26): the own body's pitch ray (45-49 us a frame, w2 P5) is cast only when what it
## reads moved, at most once a physics frame, and at least every OWN_REFRESH_FRAMES so a body moving into a still line shows
func _own_cache(me: Player) -> Array:
	var aim = me.visual.get("aim") if me.visual else null
	var n = AP.get("own_casts") if AP else null
	if aim == null or n == null:
		return ["no own_casts counter: the own pitch ray is cast every frame"]
	var every: int = AP.OWN_REFRESH_FRAMES
	_pitch(me, -10.0)
	await frames(10)
	var c0: int = AP.get("own_casts")
	await frames(60)
	var casts: int = int(AP.get("own_casts")) - c0
	print("INFO  own cache: %d casts in 60 still frames (every %d), drawn %.1f deg" % [casts, every, _drawn_deg(me)])
	var bad := []
	if casts < 1 or casts > 60 / every + 1:
		bad.append("%d casts in 60 still frames" % casts)
	var ray: Array[Vector3] = me.camera_pivot.aim_ray(me.global_position + Vector3(0.0, me.aim_height, 0.0))
	var free := AimPitch.shot_pitch(me)
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	var box := CollisionShape3D.new()
	box.shape = BoxShape3D.new()
	(box.shape as BoxShape3D).size = Vector3(6.0, 6.0, 0.3)
	wall.add_child(box)
	me.get_parent().add_child(wall)
	wall.global_position = ray[0] + ray[1] * 6.0
	wall.look_at(ray[0])
	await frames(1)
	var walled := AimPitch.shot_pitch(me)
	var seen := -1
	for k in every + 2:
		if absf(float(aim.get("_own_pitch")) - walled) < 0.0001:
			seen = k
			break
		await frames(1)
	print("INFO  own cache: a wall at 6 m moves the shot line %+.1f -> %+.1f deg; the cache has it after %d frames" % [rad_to_deg(free), rad_to_deg(walled), seen])
	if absf(rad_to_deg(walled - free)) < 1.0:
		bad.append("precondition: the wall moved the shot line only %.2f deg" % rad_to_deg(walled - free))
	if seen < 0:
		bad.append("the cache missed the wall for %d frames" % (every + 2))
	wall.queue_free()
	await frames(2)
	return bad

# ---- live bots -------------------------------------------------------------------------------------------------------

func _live_bots() -> void:
	await boot(1)
	await sim_seconds(1.0)
	await freeze_ai()
	var bad := []
	var keg_seen := 0
	var blue := _on_foot(BaseCharacter.Team.BLUE)
	var red := _on_foot(BaseCharacter.Team.RED)
	for side in 2:
		var bot: BaseCharacter = (blue if side == 0 else red)[0]
		var foe: BaseCharacter = (red if side == 0 else blue)[1]
		for role in ROLES:
			var home: Vector2 = RoleCombat.TABLE[role].home
			var d := clampf((home.x + home.y) * 0.5, 6.0, 25.0)
			for p: float in PITCHES:
				var k := 0
				for c: BaseCharacter in characters(): # everyone else out of sight, far below
					c.set_physics_process(false)
					if brain_of(c):
						brain_of(c).set_physics_process(false)
					place(c, Vector3(-200.0 + 4.0 * k, -300.0, 0.0))
					k += 1
				place(bot, Vector3(-20.0, LIVE_UP, 25.0), 0.0)
				RoleBody.apply(bot, role)
				bot.switch_weapon(0)
				var eye := bot.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0)
				var at := eye + Vector3(0.0, sin(deg_to_rad(p)), -cos(deg_to_rad(p))) * d
				place(foe, at - Vector3(0.0, foe.aim_height, 0.0), 180.0)
				foe.health_component.max_hp = 1.0e6
				foe.health_component.current_hp = 1.0e6
				bot.remove_meta(UnitState.META_PITCH)
				var brain := brain_of(bot)
				brain.set_meta(BotArms.PIN_META, 0) # the role's main stays drawn (a sapper would draw its pistol at a foe of 1e6 hp)
				brain.current_target = null
				brain.set_physics_process(true)
				# The bot fights in the air, and its body still falls (agent 3: it dropped 11-12 m in a shot and read +27 deg
				# against a foe placed 30 deg below): the check puts it back every frame (position only, the brain turns it),
				# and holds B8's long-stuck time (bot_brain _watch_long_stuck) at zero, else a body held on one spot is moved
				# to its next route point on the ground every 5 s
				var spot := bot.global_position
				var keep := func() -> void:
					brain.set("_stuck_long", 0.0)
					bot.global_position = spot
					bot.velocity = Vector3.ZERO
				if brain.get("_stuck_long") == null:
					bad.append("BotBrain._stuck_long is gone: hold the bot another way")
				var waited := 0
				while waited < 240 and not (brain.current_state == BotBrain.State.COMBAT and brain.current_target == foe):
					await frames(1)
					keep.call()
					waited += 1
				if waited >= 240:
					bad.append("%s %s %+.0f: no fight in 4 s (state %d)" % [_skin(bot), role, p, brain.current_state])
					brain.set_physics_process(false)
					continue
				var want := func(u: BaseCharacter) -> float: return clampf(rad_to_deg(float(u.get_meta(UnitState.META_PITCH, 0.0))), -CLAMP_DEG, CLAMP_DEG)
				var got := await _track([bot], want, keep)
				var moved := bot.global_position.distance_to(Vector3(-20.0, LIVE_UP, 25.0))
				if moved > 0.05:
					bad.append("%s %s %+.0f: the bot moved %.2f m, the geometry no longer holds" % [_skin(bot), role, p, moved])
				var w := bot.current_weapon
				var aim := foe.global_position + Vector3(0.0, foe.aim_height, 0.0)
				var expect := p
				if w.stats.lobbed:
					keg_seen += 1
					var to := aim - ArmsKeg.muzzle_of(w)
					expect = rad_to_deg(asin(ArmsKeg.aim_dir_for_range(w.stats, to, Vector2(to.x, to.z).length()).y))
				var meta := rad_to_deg(float(bot.get_meta(UnitState.META_PITCH, 0.0)))
				brain.set_physics_process(false)
				var tag := "%s %s %+.0f (%s)" % [_skin(bot), role, p, HeroArms.weapon_id(w)]
				print("INFO  live %s: META_PITCH %.1f deg (want %.1f), barrel off it by %.1f deg" % [tag, meta, expect, got[0].err])
				if absf(meta - expect) > 1.0:
					bad.append("%s: META_PITCH %.1f, want %.1f" % [tag, meta, expect])
				_note("live " + tag, got[0], bad, false)
	check("precondition: a live bot fought with a lobbed weapon drawn", keg_seen > 0, "%d keg fights" % keg_seen)
	check(LABELS[2], bad.is_empty(), str(bad))
	await unboot()

# ---- the rules -------------------------------------------------------------------------------------------------------

func _rules() -> void:
	await boot(1)
	await sim_seconds(1.0)
	await freeze_ai()
	var bad := []
	var crouch_bad := []
	var saps := [_on_foot(BaseCharacter.Team.BLUE)[0], _on_foot(BaseCharacter.Team.RED)[0]]
	for k in saps.size():
		var u: BaseCharacter = saps[k]
		place(u, Vector3(-20.0 + 3.0 * k, 0.1, 25.0), 0.0)
		UnitState.make_puppet(u)
		RoleBody.apply(u, &"sapper")
		u.switch_weapon(0)
	for u: BaseCharacter in saps:
		var w := u.current_weapon
		var dir := Basis(Vector3.UP, u.rotation.y) * Vector3(0.0, sin(deg_to_rad(25.0)), -cos(deg_to_rad(25.0)))
		var rows := []
		var barrels := []
		for p: float in [-30.0, 0.0, 30.0]:
			_pitch(u, p)
			await sim_seconds(SETTLE_S)
			barrels.append(_barrel_deg(u))
			rows.append(_rule_row(u, w, dir))
		rows.append(await _visual_off(u, w, dir))
		var worst := 0.0
		for r: Array in rows:
			for i in r.size():
				worst = maxf(worst, (r[i] as Vector3).distance_to(rows[0][i]) if r[i] is Vector3 else absf(float(r[i]) - float(rows[0][i])))
		print("INFO  rules %s: barrel %s deg; muzzle_of %s; apart by %.5f m" % [_skin(u), str(barrels.map(func(b): return snappedf(b, 0.1))), str(rows[0][0]), worst])
		if not (barrels[0] < -30.0 + TOL_DEG and barrels[2] > 30.0 - TOL_DEG):
			bad.append("%s: precondition, the barrel did not pitch: %s" % [_skin(u), str(barrels)])
		if worst > MM:
			bad.append("%s: apart by %.4f m" % [_skin(u), worst])
		metric("rules_apart_mm_%s" % _skin(u), worst * 1000.0)
	check(LABELS[4], bad.is_empty(), str(bad))
	# a crouched sapper: its keg starts at its crouched hands
	for u: BaseCharacter in saps:
		var w := u.current_weapon
		var dir := Basis(Vector3.UP, u.rotation.y) * Vector3(0.0, sin(deg_to_rad(25.0)), -cos(deg_to_rad(25.0)))
		_pitch(u, 0.0)
		var standing := ArmsKeg.muzzle_of(w)
		var drawn_standing := HeroArms.launch_point(w)
		var m := Moves.of(u)
		for i in Crouch.TICKS:
			Crouch.tick(u, m, true)
		await sim_seconds(1.0)
		var drawn := HeroArms.launch_point(w)
		var rules := ArmsKeg.muzzle_of(w)
		var off: Array = await _visual_off(u, w, dir)
		var to_unit := Basis(Vector3.UP, u.rotation.y).inverse()
		print("INFO  crouch %s: drawn launch point rode %s m (standing drawn %s), rules start rode %s m, %.3f m from the drawn; visual off %.4f m apart" % [_skin(u),
			str((to_unit * (drawn - drawn_standing)).snapped(Vector3.ONE * 0.001)), str((to_unit * (drawn_standing - standing)).snapped(Vector3.ONE * 0.001)),
			str((to_unit * (rules - standing)).snapped(Vector3.ONE * 0.001)), rules.distance_to(drawn), (off[0] as Vector3).distance_to(rules)])
		if rules.distance_to(drawn) > CROUCH_NEAR_M or (off[0] as Vector3).distance_to(rules) > MM:
			crouch_bad.append("%s: %.3f m from the crouched hands, %.4f m off with the visual off" % [_skin(u), rules.distance_to(drawn), (off[0] as Vector3).distance_to(rules)])
	check(LABELS[5], crouch_bad.is_empty(), str(crouch_bad))
	await unboot()

## [muzzle_of, burst point, flight, launch's burst, ShotLine.gun_point] of `u` lobbing `w` along `dir`
func _rule_row(u: BaseCharacter, w: WeaponBase, dir: Vector3) -> Array:
	var plan := ArmsKeg.plan(w, dir)
	var shot := ArmsKeg.launch(w, u.global_position + Vector3(0.0, 1.5, 0.0), dir, u)
	if shot.get("keg"):
		(shot.keg as Node).free()
	return [ArmsKeg.muzzle_of(w), plan[0], plan[1], shot.get("position", Vector3.INF), ShotLine.gun_point(u)]

## The row with the visual stopped and the gun back at its mount, as on the lean server (net_server._lean)
func _visual_off(u: BaseCharacter, w: WeaponBase, dir: Vector3) -> Array:
	u.visual.process_mode = Node.PROCESS_MODE_DISABLED
	u.weapon_carry.transform = Transform3D.IDENTITY
	await frames(2)
	var row := _rule_row(u, w, dir)
	u.visual.process_mode = Node.PROCESS_MODE_INHERIT
	await frames(2)
	return row

# ---- one match, the pitch on and off ---------------------------------------------------------------------------------

func _match_hash() -> void:
	net_setup("aim-pitch")
	var seed_no: int = arg("seed", SEED)
	var secs: float = arg("secs", SECS)
	var runs: Array = []
	for off: int in [0, 1]: # in sequence: one Godot at a time beside this one
		var proc := spawn_program("match_off%d" % off, [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path",
			ProjectSettings.globalize_path("res://"), "--script", "res://tests/suites/aim_pitch.gd", "--", "role=run", "seed=%d" % seed_no,
			"secs=%s" % secs, "off=%d" % off])
		while alive(proc):
			await wall_wait(1.0)
		runs.append(_course(proc))
	var on: Dictionary = runs[0]
	var off_run: Dictionary = runs[1]
	if not check("both match runs report a course", not on.is_empty() and not off_run.is_empty()):
		check(LABELS[6], false, "no course")
		return
	print("INFO  match on: max drawn %.1f deg, kegs %d; off: max drawn %.1f deg, kegs %d" % [on.max_drawn, on.kegs, off_run.max_drawn, off_run.kegs])
	metric("match_max_drawn_deg", float(on.max_drawn))
	metric("match_kegs", float(on.kegs))
	var a: Array = on.hashes
	var b: Array = off_run.hashes
	var first := -1
	for k in mini(a.size(), b.size()):
		if a[k] != b[k]:
			first = k
			break
	if first < 0 and a.size() != b.size():
		first = mini(a.size(), b.size())
	var pre := float(on.max_drawn) >= 10.0 and absf(float(off_run.max_drawn)) < 0.01 and int(on.kegs) > 0
	check(LABELS[6], pre and first < 0 and a.size() > 0,
		"preconditions %s (max drawn %.1f on, %.2f off; kegs %d); first different hash at t=%s s of %d" % [pre, on.max_drawn, off_run.max_drawn, on.kegs,
		"-" if first < 0 else str((first + 1) * CHECK_S), a.size()])

func _course(proc: Dictionary) -> Dictionary:
	var text := FileAccess.get_file_as_string(proc.log)
	for l in text.split("\n"):
		if l.begins_with("COURSE {"):
			var j: Variant = JSON.parse_string(l.substr(7))
			return j if j is Dictionary else {}
	print("      %s printed no COURSE line; its last lines: %s" % [proc.name, text.right(600)])
	return {}

func _one_run() -> void:
	timeout_sec = 1800.0
	var seed_no: int = arg("seed", SEED)
	var secs: float = arg("secs", SECS)
	var off: bool = int(arg("off", 0)) == 1
	if AP:
		AP.off = off
	MatchModes.reset()
	MapRegistry.reset()
	await boot(seed_no)
	await replace_player_with_bot()
	var kegs := [0]
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var mine := team_units(team)
		for i in mini(SAPPERS, mine.size()):
			RoleBody.apply(mine[i], &"sapper")
	for c: BaseCharacter in characters():
		for w: WeaponBase in c.weapons:
			w.keg_launched.connect(func(_at: Vector3, _s: float) -> void: kegs[0] += 1)
	var hashes: Array = []
	var max_drawn := 0.0
	var per_check := roundi(CHECK_S * 60.0)
	var total := roundi(secs * 60.0)
	for played in range(1, total + 1):
		await physics_frame
		for c: BaseCharacter in characters():
			max_drawn = maxf(max_drawn, absf(_drawn_deg(c)))
		if played % per_check == 0:
			hashes.append(_state().hash())
	print("COURSE " + JSON.stringify({"seed": seed_no, "off": off, "hashes": hashes, "max_drawn": max_drawn, "kegs": kegs[0]}))

## What the sim decided, as text: each unit's place (mm), yaw, hp, death and weapon; the clock and the tickets
func _state() -> String:
	var rows: Array = []
	for c: BaseCharacter in characters():
		rows.append([c.character_name, int(c.team), c.global_position.snapped(Vector3.ONE * 0.001), snappedf(c.rotation.y, 0.001),
			snappedf(c.health_component.current_hp, 0.01), c.health_component.is_dead, c.current_weapon_index])
	rows.append([snappedf(gm.match_time, 0.001), gm.blue_tickets, gm.red_tickets])
	return str(rows)

# ---- helpers ---------------------------------------------------------------------------------------------------------

## Aims `u` `deg` up: the own body by its camera, any other by the meta a net client sets
func _pitch(u: BaseCharacter, deg: float) -> void:
	var pivot = u.get("camera_pivot")
	if pivot is Node3D:
		(pivot as Node3D).rotation.x = deg_to_rad(deg)
	else:
		u.set_meta(UnitState.META_PITCH, deg_to_rad(deg))

## Where `u`'s barrel points, degrees, clamped: the own body along the line its round flies (AimPitch.shot_pitch: main,
## 2026-11-25), any other body at the pitch it was given
func _want(u: BaseCharacter, deg: float) -> float:
	return clampf(rad_to_deg(AimPitch.shot_pitch(u)) if u is Player else deg, -CLAMP_DEG, CLAMP_DEG)

## The drawn weapon's pitch, degrees (+ up): its -Z, the way its barrel points
func _barrel_deg(u: BaseCharacter) -> float:
	var w := u.current_weapon
	if w == null:
		return NAN
	return rad_to_deg(asin(clampf((-w.global_basis.z).normalized().y, -1.0, 1.0)))

func _drawn_deg(u: BaseCharacter) -> float:
	var aim = u.visual.get("aim") if u.visual else null
	return rad_to_deg(float(aim.drawn)) if aim else 0.0

## A team's bots on foot (a cart seat releases the gun), the player left out
func _on_foot(team: BaseCharacter.Team) -> Array:
	return team_units(team).filter(func(c): return not c is Player and c.ride == null)

func _skin(u: BaseCharacter) -> String:
	return u.visual.skin.resource_path.get_file().get_basename() if u.visual and u.visual.skin else "?"

## After SETTLE_S, SAMPLES frames: per unit the worst |barrel - want(u)| (deg) and the worst palm gaps (frames a
## gesture clip holds the body are skipped)
## `keep` runs every frame (the live bot's watchdog). A gesture (a shout's cheer) draws the body with the pitch off:
## the settle starts again once it ends, up to 6 s
func _track(units: Array, want: Callable, keep: Callable = Callable()) -> Array:
	var calm := 0
	var waited := 0
	while calm < int(SETTLE_S * 60.0) and waited < 360:
		await frames(1)
		if keep.is_valid():
			keep.call()
		waited += 1
		calm = 0 if units.any(func(u): return u.has_meta(CharacterVisual.GESTURE_META)) else calm + 1
	var out := []
	for u in units:
		out.append({"err": 0.0, "gap": Vector2.ZERO, "n": 0, "barrel": NAN, "drawn": 0.0})
	for f in SAMPLES:
		await frames(1)
		if keep.is_valid():
			keep.call()
		for k in units.size():
			var u: BaseCharacter = units[k]
			if u.has_meta(CharacterVisual.GESTURE_META):
				continue
			var o: Dictionary = out[k]
			o.barrel = _barrel_deg(u)
			o.err = maxf(o.err, absf(o.barrel - float(want.call(u)))) if is_finite(o.barrel) else INF
			o.drawn = _drawn_deg(u)
			var hold: WeaponHold = u.visual.get("_hold") if u.visual else null
			var gap := hold.hand_gap() if hold else Vector2(INF, INF)
			if u.current_weapon and u.current_weapon.grip(&"LeftGrip") == null:
				gap.y = 0.0 # a one-handed gun: the left arm stays on the clip
			o.gap = (o.gap as Vector2).max(gap)
			o.n += 1
	return out

## Notes a tracked unit that missed: the barrel off by more than TOL_DEG, or (with `hands`) a palm off its grip
func _note(tag: String, o: Dictionary, bad: Array, hands: bool = true) -> void:
	var gap: Vector2 = o.gap
	var ok: bool = o.n > 0 and o.err <= TOL_DEG and (not hands or (gap.x <= GAP.x and gap.y <= GAP.y))
	print("%s %s: barrel %.1f deg (off by %.1f), drawn %.1f, palms %.3f / %.3f m, %d frames" % ["INFO " if ok else "MISS ", tag, o.barrel, o.err,
		o.drawn, gap.x, gap.y, o.n])
	if not ok:
		bad.append("%s: off %.1f deg, palms %.3f/%.3f" % [tag, o.err, gap.x, gap.y])
