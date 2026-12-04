extends "res://tests/lib/test_case.gd"
# Feature kits step 3 (BRIEF): the eight abilities' numbers, one check each, and the effect on the people an ability hits
# (2026-11-25: "The character you hit visually caught on fire and said ow, ow, ouch"): while the effect runs the
# affected unit carries its effect node and its comic word (KitFx "Fx_<kind>" / "Word_<kind>"), and loses both after.
#   part=numbers | fx (default: both). The hard rules: nothing one-shots (lowest health 80), no friendly damage.
# KitFx is looked up by path, so the suite runs (and fails with numbers) on a tree without it.

const FX_PATH := "res://scripts/roles/kit/kit_fx.gd"
const PALETTE_TABLE := "res://data/kits/palette.json" # tools/world_kit/palette_table.py makes it from kit.PALETTE
## The Cove's clear strip along the south lane (MapDef.test_spots; the roles and kits suites use it too)
const STRIP := Vector3(-25.0, 0.05, -26.0)
const EAST := Vector3(1.0, 0.0, 0.0)
const NORTH := Vector3(0.0, 0.0, -1.0)
const PARK := Vector3(0.0, -200.0, 0.0)

var FX: GDScript = null
var p: Player = null
var foe: BaseCharacter = null
var foe2: BaseCharacter = null
var mate: BaseCharacter = null
var mate2: BaseCharacter = null
var do_numbers := true
var do_fx := true
## kind -> [shown while it runs (node, word), gone after]
var fx_seen: Dictionary = {}
var standing: Dictionary = {} ## the bot bodies stand() put on the ground; step_bodies() moves them
var drawn_max := 0 ## the most effect nodes and words built under one unit (headless: must stay 0)

func run() -> void:
	timeout_sec = 600.0
	FX = load(FX_PATH) as GDScript
	var part: String = arg("part", "all")
	do_numbers = part == "all" or part.contains("numbers")
	do_fx = part == "all" or part.contains("fx")
	if part == "all" or part.contains("palette"):
		palette_words()
	if part == "palette":
		return
	await boot(3)
	await freeze_ai()
	physics_frame.connect(step_bodies)
	p = player()
	var mine: Array = team_units(p.team).filter(func(u: Node) -> bool: return u != p)
	var theirs: Array = characters().filter(func(u: Node) -> bool: return (u as BaseCharacter).team != p.team)
	mate = mine[0]; mate2 = mine[1]; foe = theirs[0]; foe2 = theirs[1]
	# the bodies of those standing move (gravity, knocks; stand()); the brains stay off
	await rule_numbers()
	await barge()
	await party()
	await bandage()
	await pepper()
	await keg()
	await barrel()
	# lane deadeye (2026-12-02): the Signal Bell is retired (the Lookout's E is Slip Away, suite `deadeye` (k)); its two cases went: await bell()
	await flare()
	if do_fx:
		var lines: Array = []
		var all_ok := true
		for kind: StringName in [&"barge", &"party", &"heal", &"pepper", &"launch", &"burn", &"spot"]:
			var seen: Array = fx_seen.get(kind, [false, false, false])
			all_ok = all_ok and seen[0] and seen[1] and seen[2]
			lines.append("%s node %s word %s gone %s" % [kind, seen[0], seen[1], seen[2]])
		var draws: bool = FX != null and FX.call("draws")
		print("FXBRANCH ", "drawn: effect node + word" if draws else "headless: timers only, %d nodes built" % drawn_max)
		check("fx: every effect runs on the unit it hits (drawn: its node and comic word; headless: its timers, no node built) while it runs, and is gone after",
			all_ok and (draws or drawn_max == 0), "%s; %s" % ["drawn" if draws else "headless, nodes built %d" % drawn_max, "; ".join(lines)])
		var slots: Array = FX.get_script_constant_map().get("VOICE_SLOTS", []) if FX else []
		check("fx: each reaction has a named voice slot, left empty for a real recording (D8: no synthetic voice)", slots.size() >= 7, str(slots))
	await unboot()

# ---- helpers --------------------------------------------------------------------------------------------------

## LANES colour rule: KitFx colours come from kit.PALETTE (tools/world_kit/kit.py) only. Every Color in kit_fx.gd is
## Color("<hex>") with a hex of that table, and each word colour of KINDS is one of them at run time too.
## The test copy holds no kit.py (run_all.sh copies tools/**/*.gd only), so the suite reads the table
## tools/world_kit/palette_table.py makes from it (data/kits/palette.json); --check there proves the table matches.
func palette_words() -> void:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(PALETTE_TABLE))
	var table: Dictionary = parsed.get("palette", {}) if parsed is Dictionary else {}
	var hexes: Dictionary = {}
	for name: String in table:
		hexes[str(table[name])] = true
	check("fx: the palette table is read (%s holds kit.PALETTE, at least 30 colours)" % PALETTE_TABLE,
		hexes.size() >= 30, "%d palette hexes in %s" % [hexes.size(), PALETTE_TABLE])
	# where kit.py is in reach (a direct run in the tree, or TOON_FRONT_ROOT), the table must say what it says
	var py_path := "res://tools/world_kit/kit.py"
	if not FileAccess.file_exists(py_path) and OS.get_environment("TOON_FRONT_ROOT") != "":
		py_path = OS.get_environment("TOON_FRONT_ROOT").path_join("tools/world_kit/kit.py")
	if FileAccess.file_exists(py_path):
		var py := FileAccess.get_file_as_string(py_path)
		var start := py.find("PALETTE = {")
		var kit: Dictionary = {}
		for m: RegExMatch in RegEx.create_from_string("\"([a-z_]+)\": \"([0-9a-f]{6})\"").search_all(py.substr(start, py.find("}", start) - start)):
			kit[m.get_string(1)] = m.get_string(2)
		print("PALBRANCH table checked against ", py_path)
		check("fx: the palette table matches kit.PALETTE (else run python3 tools/world_kit/palette_table.py)",
			kit.size() >= 30 and kit == table, "kit.py %d colours, table %d" % [kit.size(), table.size()])
	else:
		print("PALBRANCH kit.py not in this copy: the table match is tools/world_kit/palette_table.py --check")
	var src := FileAccess.get_file_as_string(FX_PATH)
	var bad: Array = []
	var total := 0
	for m: RegExMatch in RegEx.create_from_string("Color\\(([^)]*)\\)").search_all(src):
		total += 1
		var inner := m.get_string(1).strip_edges()
		if not (inner.length() == 8 and inner.begins_with("\"") and hexes.has(inner.substr(1, 6))):
			bad.append(m.get_string(0))
	var kinds: Dictionary = FX.get_script_constant_map().get("KINDS", {}) if FX else {}
	for kind: StringName in kinds:
		var c: Color = kinds[kind][1]
		if not hexes.has(c.to_html(false)):
			bad.append("%s word %s" % [kind, c.to_html(false)])
	check("fx: every KitFx colour (words, embers, tears, rings, outline) is a kit.PALETTE entry",
		hexes.size() >= 30 and total >= 8 and kinds.size() >= 8 and bad.is_empty(),
		"%d palette hexes, %d Color literals in kit_fx.gd, %d kinds; off-palette %d: %s" % [hexes.size(), total, kinds.size(), bad.size(), ", ".join(bad.slice(0, 6))])


func fresh(role: StringName) -> RoleState:
	var i := 0
	for u: BaseCharacter in [p, mate, mate2, foe, foe2]:
		i += 1
		place(u, PARK + Vector3(i * 8.0, 0.0, 0.0))
		u.set_physics_process(false) # parked: no fall; stand() wakes it
		standing.erase(u)
		u.health_component.current_hp = u.health_component.max_hp
		u.burn_ticks_remaining = 0
		u.bandage_ticks_remaining = 0
	var st := Roles.assign(p, role)
	for u: BaseCharacter in [p, mate, mate2, foe, foe2]:
		var s := Roles.state(u)
		if s:
			s.party_left = 0.0
			s.pepper_left = 0.0
			s.knock_left = 0.0
	st.gadget_cooldown = 0.0
	st.moment_charge = st.role.moment.charge
	await frames(2)
	return st

## Stands `u` ON the ground under `at` (a raycast down, mask 1: the Cove's south strip drops to y -2.1 east of x -23).
## A bot's body moves only when its brain steps it (BaseCharacter has no physics process of its own), so while the
## brains are frozen the suite steps every standing bot body as play does with no wish: gravity, hops, landing.
func stand(u: BaseCharacter, at: Vector3) -> void:
	var on := at.y > PARK.y + 50.0
	if on:
		at = ground(at)
	place(u, at, rad_to_deg(yaw_towards(at, at + EAST)))
	u.velocity = Vector3.ZERO
	u.set_physics_process(on)
	if on and not (u is Player):
		standing[u] = true
	else:
		standing.erase(u)

func ground(at: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 5.0, 0.0), at - Vector3(0.0, 20.0, 0.0), 1)
	var hit := root.get_world_3d().direct_space_state.intersect_ray(q)
	return (hit.position as Vector3) + Vector3(0.0, 0.05, 0.0) if not hit.is_empty() else at

## Each physics frame: the standing bot bodies take one movement step with no wish (the brain's own call in play)
func step_bodies() -> void:
	for k in standing.keys(): # untyped: a freed body in a typed var is an error
		if is_instance_valid(k) and not (k as BaseCharacter).health_component.is_dead:
			(k as BaseCharacter).step_movement(Vector3.ZERO, 1.0 / 60.0)

func flat_d(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## Where something draws: the effect node and the word shown. Headless (KitFx.draws false, as here): the effect's
## timers, and no node may be built (drawn_max stays 0; the dummy renderer would log one error per freed mesh).
func showing(u: Node3D, kind: StringName) -> Array:
	if FX == null:
		return [false, false]
	if FX.call("draws"):
		return FX.call("showing", u, kind)
	drawn_max = maxi(drawn_max, int(FX.call("drawn", u)))
	return FX.call("live", u, kind)

## Records the effect `kind` on `u`: shown now (call it while the effect runs)
func fx_on(u: Node3D, kind: StringName) -> void:
	var s := showing(u, kind)
	var seen: Array = fx_seen.get(kind, [false, false, false])
	fx_seen[kind] = [seen[0] or s[0], seen[1] or s[1], seen[2]]

## ... and gone (call it after the effect ended)
func fx_off(u: Node3D, kind: StringName) -> void:
	var s := showing(u, kind)
	var seen: Array = fx_seen.get(kind, [false, false, false])
	fx_seen[kind] = [seen[0], seen[1], seen[0] and seen[1] and not s[0] and not s[1]]

## A mine still set (not gone off: one that went off is spent, then freed)
func keg_live(k) -> bool: # untyped: a freed mine in a typed parameter is an error
	return is_instance_valid(k) and not (k as KegMine).spent and not (k as KegMine).is_queued_for_deletion()

func hp(u: BaseCharacter) -> float:
	return u.health_component.current_hp

# ---- the hard rules -------------------------------------------------------------------------------------------

func rule_numbers() -> void:
	if not do_numbers:
		return
	var lowest := 1000.0
	for id: StringName in Roles.ORDER:
		lowest = minf(lowest, float(RoleCombat.of(id)["health"]))
	var worst := maxf(maxf(KitAbilities.BARGE_DAMAGE, KegMine.BLAST_DAMAGE), BaseCharacter.BURN_TICKS * BaseCharacter.BURN_TICK_INTERVAL * BaseCharacter.BURN_DAMAGE_PER_SEC)
	check("rules: no ability one-shots (its worst hit is under the lowest health)", worst < lowest and lowest >= 80.0, "worst %.0f, lowest health %.0f" % [worst, lowest])

# ---- Boarder ----------------------------------------------------------------------------------------------------

func barge() -> void:
	var st := await fresh(&"boarder")
	stand(p, STRIP)
	await frames(6)
	var from := p.global_position
	st.use_gadget(RoleTools.eye(p), EAST)
	var n := 0
	var dash_seen := false
	while st.barge != null and n < 120:
		await frames(1)
		n += 1
		dash_seen = dash_seen or showing(p, &"dash")[0]
	var dash := flat_d(p.global_position, from)
	if do_numbers:
		check("barge: a %.0f m dash in %.2f s with nothing in the way, cooldown %.0f s" % [KitAbilities.BARGE_DISTANCE, KitAbilities.BARGE_SECONDS, st.role.gadget.cooldown],
			absf(dash - 6.0) <= 0.3 and absf(n / 60.0 - 0.35) <= 0.05 and st.role.gadget.cooldown == 12.0 and absf(st.gadget_cooldown - (12.0 - n / 60.0)) < 0.05, "%.2f m in %.3f s, cooldown %.1f (left %.1f)" % [dash, n / 60.0, st.role.gadget.cooldown, st.gadget_cooldown])
	if do_fx:
		check("barge: the user's own cue (a trail) shows while the dash runs", dash_seen)
	# into a foe 3 m ahead, a mate 1.5 m ahead off to the side gets no damage
	st = await fresh(&"boarder")
	stand(p, STRIP)
	stand(foe, STRIP + EAST * 3.0)
	stand(mate, STRIP + EAST * 1.5 + NORTH * 0.9)
	await frames(6)
	var foe_at := foe.global_position
	var mate_hp := hp(mate)
	st.use_gadget(RoleTools.eye(p), EAST)
	await frames(8)
	fx_on(foe, &"barge")
	await sim_seconds(0.6)
	var pushed := (foe.global_position - foe_at).dot(EAST)
	if do_numbers:
		check("barge: the first foe hit takes %.0f and is knocked back %.0f m; a mate takes no damage" % [KitAbilities.BARGE_DAMAGE, KitAbilities.BARGE_KNOCK],
			absf(foe.health_component.max_hp - hp(foe) - 15.0) < 0.01 and absf(pushed - 4.0) <= 0.6 and hp(mate) == mate_hp, "foe -%.1f HP, pushed %.2f m; mate %.0f -> %.0f" % [foe.health_component.max_hp - hp(foe), pushed, mate_hp, hp(mate)])
	await sim_seconds(1.2)
	fx_off(foe, &"barge")

func party() -> void:
	var st := await fresh(&"boarder")
	stand(p, STRIP)
	stand(mate, STRIP + EAST * 5.0)
	stand(mate2, STRIP + EAST * 19.0)
	await frames(4)
	var base_rate := Roles.capture_scale([p])
	var mate_base := Roles.capture_scale([mate])
	st.use_moment(RoleTools.eye(p), EAST)
	await sim_seconds(1.0) # lane moments: the call, then the 0.8 s wind-up
	fx_on(mate, &"party")
	var ms := Roles.state(mate)
	var m2 := Roles.state(mate2)
	var rate := Roles.capture_scale([p])
	var mate_rate := Roles.capture_scale([mate])
	if do_numbers:
		# lane moments (main's ruling M-5, the design owner's picks p1 p2): the pins moved 8 m -> 15 m, capture x2 -> x1.5, move 1.15 -> 1.25
		check("party: the Boarder and mates within 15 m (not one at 19 m), 0.8 s after the call: capture x1.5, move +25 %; the constants: 15 m, 8 s, x1.5, x1.25",
			st.party_left > 0.0 and ms.party_left > 0.0 and m2.party_left == 0.0 and absf(rate / base_rate - 1.5) < 0.001 and absf(mate_rate - 1.5 * mate_base) < 0.001
			and absf(p.kit_move_scale - 1.25) < 0.001 and absf(mate.kit_move_scale - 1.25) < 0.001 and mate2.kit_move_scale == 1.0
			and KitAbilities.PARTY_RADIUS == 15.0 and KitAbilities.PARTY_SECONDS == 8.0 and KitAbilities.PARTY_CAPTURE == 1.5 and KitAbilities.PARTY_PACE == 1.25,
			"left %.2f/%.2f/%.2f, capture x%.2f, move %.2f/%.2f/%.2f" % [st.party_left, ms.party_left, m2.party_left, rate / base_rate, p.kit_move_scale, mate.kit_move_scale, mate2.kit_move_scale])
	await sim_seconds(8.2)
	if do_numbers:
		check("party: over after 8 s (capture x1, move x1)", st.party_left == 0.0 and p.kit_move_scale == 1.0 and absf(Roles.capture_scale([p]) - base_rate) < 0.001, "left %.2f, move %.2f" % [st.party_left, p.kit_move_scale])
	fx_off(mate, &"party")

# ---- Cook -------------------------------------------------------------------------------------------------------

func bandage() -> void:
	var st := await fresh(&"cook")
	stand(p, STRIP)
	stand(mate, STRIP + EAST * 4.0)
	stand(mate2, STRIP + EAST * 8.0)
	await frames(4)
	for u: BaseCharacter in [p, mate, mate2]:
		u.health_component.current_hp = 30.0
	for u: BaseCharacter in [mate, mate2]:
		LifeRules.of(u).since_damage = 1 # just hurt: no regeneration inside the 3 s
	st.use_gadget(RoleTools.eye(p), EAST)
	for i in 192: # 3.2 s; the brains are off in this suite, and a bot's brain ticks its buffs (BotBrain.process_abilities_and_buffs)
		await frames(1)
		for u: BaseCharacter in [mate, mate2]:
			u.process_abilities_and_buffs(1.0 / 60.0)
		if i == 3:
			fx_on(mate, &"heal")
	if do_numbers:
		check("bandage: 40 HP over 3 s to the Cook and the nearest hurt mate within 6 m (not one at 8 m); cooldown 14 s",
			absf(hp(p) - 70.0) < 0.5 and absf(hp(mate) - 70.0) < 0.5 and hp(mate2) == 30.0 and st.role.gadget.cooldown == 14.0,
			"cook %.1f, mate %.1f, far mate %.1f, cooldown %.0f" % [hp(p), hp(mate), hp(mate2), st.role.gadget.cooldown])
	await sim_seconds(0.3)
	fx_off(mate, &"heal")

func pepper() -> void:
	var st := await fresh(&"cook")
	stand(p, STRIP)
	stand(foe, STRIP + EAST * 12.0)
	stand(foe2, STRIP + EAST * 12.0 + NORTH * 6.5)
	await frames(6)
	var eye := RoleTools.eye(p)
	st.use_moment(eye, (foe.global_position - eye).normalized())
	var cloud := get_first_node_in_group(PepperCloud.GROUP) as Node3D
	# lane moments (M-11): the read moved from 0.8 s after the throw (FLIGHT + 0.3) to 1.45 s (FLIGHT + the 0.8 s wind-up +
	# 0.15): the cloud's word lives 0.3 s from its first touch, so the read stands inside it, not on its last frame
	await sim_seconds(PepperCloud.FLIGHT + 0.8 + 0.15)
	fx_on(foe, &"pepper")
	var fs := Roles.state(foe)
	var f2 := Roles.state(foe2)
	if do_numbers:
		check("pepper: foes in the 5 m cloud move -25 % and spray +50 %; one 6.5 m out is not touched; no damage",
			cloud != null and fs.pepper_left > 0.0 and absf(foe.kit_move_scale - 0.75) < 0.001 and absf(foe.kit_spread_scale - 1.5) < 0.001 and f2.pepper_left == 0.0 and hp(foe) == foe.health_component.max_hp,
			"cloud %s at %.1f m, move %.2f, spread %.2f, outside %.2f, hp %.0f" % [cloud != null, flat_d(cloud.global_position, p.global_position) if cloud else -1.0, foe.kit_move_scale, foe.kit_spread_scale, f2.pepper_left, hp(foe)])
	await sim_seconds(KitAbilities.PEPPER_SECONDS + 0.15)
	if do_numbers:
		# lane moments (M-5, the design owner's pick r1): the pin moved 5 s -> 8 s
		check("pepper: the cloud lasts 8 s, then the foe moves and sprays as before", KitAbilities.PEPPER_SECONDS == 8.0 and not is_instance_valid(cloud) and foe.kit_move_scale == 1.0 and foe.kit_spread_scale == 1.0, "cloud gone %s, move %.2f" % [not is_instance_valid(cloud), foe.kit_move_scale])
	fx_off(foe, &"pepper")
	# a throw at a point 40 m off lands within 20 m
	st = await fresh(&"cook")
	stand(p, STRIP)
	await frames(4)
	eye = RoleTools.eye(p)
	st.use_moment(eye, (STRIP + EAST * 40.0 - eye).normalized())
	cloud = get_first_node_in_group(PepperCloud.GROUP) as Node3D
	var land: Vector3 = cloud.get(&"land") if cloud else Vector3.INF
	if do_numbers:
		check("pepper: thrown along the crosshair, 20 m at most", cloud != null and flat_d(land, p.global_position) <= 20.3, "landed %.1f m out" % flat_d(land, p.global_position))
	await sim_seconds(KitAbilities.PEPPER_SECONDS + 2.0)

# ---- Sapper -----------------------------------------------------------------------------------------------------

func keg() -> void:
	var st := await fresh(&"sapper")
	stand(p, STRIP)
	await frames(6)
	st.use_gadget(RoleTools.eye(p), Vector3.DOWN) # lane tools m2: the keg is lobbed where the crosshair points; at the feet = set as before
	var kegs := get_nodes_in_group(KitAbilities.MINE_GROUP)
	var k = kegs[0] if not kegs.is_empty() else null # untyped: it is freed once it went off
	stand(p, STRIP + EAST * 8.0)
	stand(mate, STRIP + EAST * 0.5 + NORTH * 0.5) # a mate on it: walkers of its own side never set it off
	stand(foe, STRIP + EAST * 0.6) # a foe on it before it arms: nothing
	await sim_seconds(1.2)
	var early := keg_live(k)
	stand(foe, STRIP + EAST * 6.0)
	await sim_seconds(0.6)
	var armed_ok := keg_live(k)
	var mate_hp := hp(mate)
	stand(foe, STRIP + EAST * 0.8) # armed, 0.8 m: it goes off
	var before_y := foe.global_position.y
	await frames(3)
	fx_on(foe, &"launch")
	var top := before_y
	for i in 30:
		await frames(1)
		top = maxf(top, foe.global_position.y)
	if do_numbers:
		check("keg: arms in 1.5 s (a foe on it at 1.2 s: nothing; a mate never), then a foe within 1 m sets it off: 35 HP (no one-shot) and a launch; the mate takes no damage",
			early and armed_ok and not keg_live(k) and absf(foe.health_component.max_hp - hp(foe) - 35.0) < 0.01 and hp(foe) > 0.0 and top - before_y > 0.4 and hp(mate) == mate_hp,
			"early %s, armed %s, gone %s, foe -%.0f HP, launch %.2f m up, mate %.0f -> %.0f" % [early, armed_ok, not keg_live(k), foe.health_component.max_hp - hp(foe), top - before_y, mate_hp, hp(mate)])
	await sim_seconds(1.4)
	fx_off(foe, &"launch")
	# one a Sapper, and it lasts 30 s
	st = await fresh(&"sapper")
	stand(p, STRIP)
	await frames(6)
	st.use_gadget(RoleTools.eye(p), EAST)
	stand(p, STRIP + EAST * 3.0)
	await frames(6)
	st.gadget_cooldown = 0.0
	st.use_gadget(RoleTools.eye(p), EAST)
	await frames(2)
	var live := get_nodes_in_group(KitAbilities.MINE_GROUP).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion() and not (n as KegMine).spent)
	await sim_seconds(29.0)
	var at29 := get_nodes_in_group(KitAbilities.MINE_GROUP).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion()).size()
	await sim_seconds(1.5)
	var at305 := get_nodes_in_group(KitAbilities.MINE_GROUP).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion()).size()
	if do_numbers:
		check("keg: one a Sapper (a second replaces the first), and it lasts 30 s", live.size() == 1 and at29 == 1 and at305 == 0, "live %d, at 29 s %d, at 30.5 s %d" % [live.size(), at29, at305])

func barrel() -> void:
	var st := await fresh(&"sapper")
	stand(p, STRIP)
	stand(foe, STRIP + EAST * 10.0)
	stand(mate, STRIP + EAST * 5.0 + NORTH * 0.3)
	await frames(6)
	var foe_at := foe.global_position
	var mate_hp := hp(mate)
	st.use_moment(RoleTools.eye(p), EAST)
	await sim_seconds(0.8) # lane moments: the call, then the 0.8 s wind-up; the barrel starts 1 m ahead of the place of the call
	var b := get_first_node_in_group(BlazingBarrel.GROUP) as Node3D
	var start := b.global_position if b else Vector3.ZERO
	var far := 0.0
	var burned_at := -1
	var nearest := INF
	# the strip's ground along the roll, sampled off the heightmap's grid lines (x +0.37, z +0.31): flat within 0.1 m
	var lo := INF
	var hi := -INF
	for k in 26:
		var gy := ground(Vector3(start.x + k + 0.37, 0.0, start.z + 0.31)).y - 0.05
		lo = minf(lo, gy); hi = maxf(hi, gy)
	var off_ground := 0.0 ## the most the barrel's y left that ground while it rolled
	for i in 240:
		await frames(1)
		if is_instance_valid(b):
			far = maxf(far, flat_d(b.global_position, start))
			nearest = minf(nearest, b.global_position.distance_to(foe.global_position))
			off_ground = maxf(off_ground, absf(b.global_position.y - (lo + hi) * 0.5))
		if burned_at < 0 and foe.is_burning():
			burned_at = i
			await frames(3)
			fx_on(foe, &"burn")
	var aside := absf((foe.global_position - foe_at).dot(NORTH))
	if do_numbers:
		# a vertical ray through a seam of the map's HeightMapShape3D can miss the ground; the barrel must not drop
		# through it to the bedrock slab 2.1 m below and roll on under the street
		check("barrel: rolls on the ground it starts on, also across the heightmap's seams (strip flat: ground %.2f..%.2f m)" % [lo, hi],
			hi - lo <= 0.1 and far >= 20.0 and off_ground <= 0.15, "rolled %.1f m along z %.2f, most off the ground %.2f m" % [far, start.z, off_ground])
		check("barrel: rolls 25 m along the crosshair; a foe it touches burns and is knocked aside; a mate it passes takes no damage and does not burn",
			absf(far - 25.0) <= 1.0 and KitAbilities.BARREL_REACH == 2.0 and burned_at >= 0 and aside >= 1.5 and hp(mate) == mate_hp and not mate.is_burning() and not is_instance_valid(b),
			"rolled %.1f m, burned %s, aside %.2f m, mate %.0f -> %.0f burning %s; nearest %.2f m, foe dead %s at %s, start %s" % [far, burned_at >= 0, aside, mate_hp, hp(mate), mate.is_burning(), nearest, foe.health_component.is_dead, str(foe_at), str(start)])
	await sim_seconds(3.5)
	fx_off(foe, &"burn")

# ---- Lookout ----------------------------------------------------------------------------------------------------

func spotted(u: BaseCharacter, team: int) -> bool:
	var board := SpotBoard.of(main_node.get_tree())
	var by_team: Dictionary = board.spots.get(u, {})
	return by_team.has(team) and float(by_team[team]) > board.clock

func bell() -> void:
	var st := await fresh(&"lookout")
	stand(p, STRIP)
	await frames(6)
	st.use_gadget(RoleTools.eye(p), EAST)
	var b := get_first_node_in_group(SignalBell.GROUP) as Node3D
	stand(p, STRIP + EAST * 20.0)
	stand(foe2, (b.global_position if b else STRIP) + NORTH * 7.0)
	await sim_seconds(0.5)
	var far_spotted := spotted(foe2, p.team)
	stand(foe, (b.global_position if b else STRIP) + NORTH * 5.0)
	await sim_seconds(0.3)
	fx_on(foe, &"spot")
	var rang := spotted(foe, p.team)
	if do_numbers:
		check("bell: a foe within 6 m rings it and is spotted for the team; one at 7 m is not; cooldown 20 s",
			b != null and rang and not far_spotted and st.role.gadget.cooldown == 20.0, "bell %s, 5 m %s, 7 m %s" % [b != null, rang, far_spotted])
	stand(foe, PARK)
	await sim_seconds(Spyglass.BASE_SPOT_SECONDS + 3.0)
	fx_off(foe, &"spot")
	# one a Lookout; it lasts 40 s
	st.gadget_cooldown = 0.0
	stand(p, STRIP + EAST * 3.0)
	await frames(4)
	st.use_gadget(RoleTools.eye(p), EAST)
	await frames(2)
	var bells := get_nodes_in_group(SignalBell.GROUP).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion()).size()
	await sim_seconds(39.0)
	var at39 := get_nodes_in_group(SignalBell.GROUP).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion()).size()
	await sim_seconds(1.5)
	var at405 := get_nodes_in_group(SignalBell.GROUP).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion()).size()
	if do_numbers:
		check("bell: one a Lookout (a second replaces the first), and it lasts 40 s", bells == 1 and at39 == 1 and at405 == 0, "%d, at 39 s %d, at 40.5 s %d" % [bells, at39, at405])

## Lane cutlass: the Q is the CUTLASS RUN now; the parked Blackout is reached only with BLACKOUT_FOR_TESTS on (and off at
## the end), as in deadeye blackout_cases.
func flare() -> void:
	var CR: GDScript = load("res://scripts/roles/kit/cutlass_run.gd") as GDScript
	CR.set(&"BLACKOUT_FOR_TESTS", true)
	await flare_body()
	CR.set(&"BLACKOUT_FOR_TESTS", false)

func flare_body() -> void:
	var st := await fresh(&"lookout")
	stand(p, STRIP)
	await frames(6)
	var eye := RoleTools.eye(p)
	var aim_at_ground := STRIP + EAST * 20.0
	var land := KitAbilities.landing(p, eye, (aim_at_ground - eye).normalized(), KitAbilities.FLARE_RANGE)
	stand(foe, land + NORTH * 8.0)
	stand(foe2, land + NORTH * 12.0)
	stand(mate, land)
	await frames(3)
	st.use_moment(eye, (aim_at_ground - eye).normalized())
	await sim_seconds(1.5)
	var early := spotted(foe, p.team)
	await sim_seconds(KitAbilities.FLARE_WINDUP - 1.5 + 0.2)
	fx_on(foe, &"spot")
	var near_spotted := spotted(foe, p.team)
	var far_spotted := spotted(foe2, p.team)
	var board := SpotBoard.of(main_node.get_tree())
	var left: float = float(board.spots.get(foe, {}).get(p.team, 0.0)) - board.clock
	if do_numbers:
		# lane deadeye, main's ruling D-11: the Flare became the Blackout (the id stays). Was: 25 m, spotted for 6 s at the landing.
		check("flare (the Blackout): thrown along the crosshair; 2 s after the call foes within 10 m of where it lands are spotted while the smoke stands (1 s a spot, renewed); one at 12 m is not; a mate is never spotted",
			not early and near_spotted and not far_spotted and left > 0.4 and left <= 1.0 and not spotted(mate, p.team), "at 1.5 s %s; 8 m %s, 12 m %s, left %.2f s, landed %.1f m out" % [early, near_spotted, far_spotted, left, flat_d(land, p.global_position)])
	await sim_seconds(6.5)
	fx_off(foe, &"spot")
