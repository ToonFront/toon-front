extends "res://tests/lib/test_case.gd"
# Feature arms: the D20 role matrix (GAME_DESIGN 5, "Gates for D20", gates 1-4, 7 and 8; 5 and 6 with sims=1).
# Every role takes its health and weapons from RoleCombat. Duels: two lone units on open ground at 5, 15 and 35 m, each
# aimed by the frozen reference bot sheet (combat_feel.reference_bot_aim, GAME_DESIGN 7.1), each using whichever of its
# two weapons has the faster sheet kill on the other at that distance (the duel rule, main's decision 1). A rifle (a
# weapon with zoom) waits its aim time once, then fires aimed. Both units act every tick in a random order; a keg in
# flight when one side dies still lands, and a duel where both die (or nobody within 15 s) is a draw, half to each.
# Cover (gate 2): a passive 100-health target crouched 1.5 m behind a 1.2 m wall at 20 m, each role's main weapon, 10 s.
# The crouch is a stand-in until feature moves lands it: the unit sunk 0.55 m (head about 1.0-1.1 m), the share of the
# body a crouch hides. The suite reaches every lane script by path, so it also runs on a build without them (FAIL).
#
# Sample size (gate 8, LANES rule): 200 duels a pair and band. A correct build is taken as one whose true share lies
# 0.10 inside each line (0.70 for a 0.60 line, 0.20 for a 0.30 line); the suite computes the exact binomial chance that
# such a build still fails a line check and sums it over every line check: it must stay under 5 %.

const ROLE_COMBAT := "res://scripts/roles/role_combat.gd"
const KEG := "res://scripts/arms/arms_keg.gd"
const ARMS := "res://scripts/arms/arms.gd"
const RULES := "res://scripts/arms/arms_rules.gd"
const FEEL := "res://tests/suites/combat_feel.gd"
const BANDS := [5.0, 15.0, 35.0] ## the design's duel distances (gate 1)
const DUEL_LIMIT_S := 15.0
const COVER_LIMIT_S := 10.0
const COVER_D := 20.0
const WALL_H := 1.2
const BEHIND := 1.5
const CROUCH_SINK := 0.55
const SHEET_HP := 100.0
const FLOOR_HP := 80.0 ## RoleCombat.MIN_HEALTH, the all-head floor's victim
const FLOOR_S := 0.55
const WIN := 0.60 ## gate 1 and gate 4
const COVER_SAPPER := 0.60
const COVER_OTHERS := 0.30
const MEAN_LO := 0.35 ## gate 3
const MEAN_HI := 0.65
const MARGIN := 0.10 ## a correct build's distance from each line (gate 8)
const SEED0 := 73000
const FIGHT_BANDS := [10.0, 25.0] ## gate 5: under 10 m, 10-25 m, over 25 m

var RC: GDScript
var K: GDScript
var A: GDScript
var R: GDScript
var sheet: BotDifficulty
var n_duels := 200
var n_cover := 200
var scenery: Array = []
var line_checks := 0 ## line checks whose false-fail chance gate 8 sums
var false_fail := 0.0

func run() -> void:
	timeout_sec = 900.0
	n_duels = arg("n", 200)
	n_cover = arg("cover_n", 200)
	RC = load(ROLE_COMBAT) if ResourceLoader.exists(ROLE_COMBAT) else null
	K = load(KEG) if ResourceLoader.exists(KEG) else null
	A = load(ARMS) if ResourceLoader.exists(ARMS) else null
	R = load(RULES) if ResourceLoader.exists(RULES) else null
	var missing := ""
	if RC == null or K == null or A == null or R == null:
		missing = "no RoleCombat or arms scripts on this build"
	else:
		for role: StringName in RC.TABLE:
			for key in ["primary", "sidearm"]:
				if RC.weapon_or_null(RC.TABLE[role][key]) == null:
					missing = "no weapon %s on this build" % RC.TABLE[role][key]
	if missing != "":
		for label in ["gate 1: each direct-fire role wins 60 % or more at home", "gate 2: cover belongs to the Sapper",
				"gate 3: no role is best overall", "gate 4: every role loses somewhere", "gate 7: the 7.1 rules per weapon",
				"gate 8: sample sizes"]:
			check(label, false, missing)
		return
	sheet = (load(FEEL) as GDScript).reference_bot_aim()
	K.manual = true
	block(Vector3(0, -0.5, 0), Vector3(240, 1, 240)) # the ground, top at y = 0

	sheet_gates()
	var shares := await duels()
	duel_gates(shares)
	await cover_gate()
	sample_gate()
	await sims_gates()

	K.manual = false
	for b: Node in scenery:
		b.queue_free()
	await frames(2)

# ---- gate 7: the stat sheet per weapon --------------------------------------------------------

func sheet_gates() -> void:
	for role: StringName in RC.TABLE:
		var row: Dictionary = RC.TABLE[role]
		var main := RC.weapon_or_null(row.primary) as WeaponStats
		var floor_s := all_head_s(main, FLOOR_HP)
		metric("%s_all_head_80hp_s" % row.primary, floor_s)
		check("gate 7: %s (%s): the all-head kill on 80 health takes 0.55 s or more" % [row.primary, role], floor_s >= FLOOR_S - 0.0001, "%.3f s" % floor_s)
		if main.lobbed:
			continue # the mortar is exempt from the TTK band: area fire
		var mid: float = (row.home.x + row.home.y) / 2.0
		var ttk := sheet_time(main, mid, SHEET_HP, false)
		metric("%s_sheet_ttk_home_mid" % row.primary, ttk)
		between("gate 7: %s sheet TTK at the middle of the %s's home (%.1f m) on 100 health is 0.8-1.2 s" % [row.primary, role, mid], ttk, 0.8, 1.2, " s")
	var pistol := RC.weapon_or_null(RC.PUG_PISTOL) as WeaponStats
	var p_floor := all_head_s(pistol, FLOOR_HP)
	check("gate 7: the sidearm's all-head kill on 80 health takes 0.55 s or more", p_floor >= FLOOR_S - 0.0001, "%.3f s" % p_floor)

## The most one trigger pull does, every pellet in (pellets never get a head bonus; a keg does its centre damage)
static func pull_max(s: WeaponStats) -> float:
	if s.pellets > 1:
		return s.pellets * s.damage_torso
	return s.damage_torso if s.lobbed else maxf(s.damage_head, s.damage_torso)

func all_head_s(s: WeaponStats, hp: float) -> float:
	return (ceili(hp / pull_max(s) - 0.0001) - 1) / s.fire_rate

## Sheet time to kill `hp` at `d` metres: perfect aim, torso, every pellet in, the weapon's own falloff. A keg: the
## launches (every magazine-th gap a reload) plus the flight; outside its range band it never kills. `aim` adds the
## aim time of a weapon with zoom (the duel rule compares what a bot really waits).
func sheet_time(s: WeaponStats, d: float, hp: float, aim: bool) -> float:
	if s.lobbed:
		if d < s.min_range - 0.001 or d > s.max_range + 0.001:
			return INF
		var kegs := ceili(hp / s.damage_torso - 0.0001)
		var reloads := (kegs - 1) / s.magazine_size
		var flight := lerpf(s.flight_s.x, s.flight_s.y, clampf((d - s.min_range) / maxf(0.01, s.max_range - s.min_range), 0.0, 1.0))
		return (kegs - 1 - reloads) / s.fire_rate + reloads * s.reload_time + flight
	var per := s.pellets * s.damage_torso * float(R.falloff(s, d))
	if per <= 0.0:
		return INF
	return (ceili(hp / per - 0.0001) - 1) / s.fire_rate + (s.aim_time_s if aim and s.zoom > 1.0 else 0.0)

## The duel rule: the weapon id of `role` with the faster sheet kill on `foe_hp` at `d`
func pick(role: StringName, d: float, foe_hp: float) -> StringName:
	var row: Dictionary = RC.TABLE[role]
	var main := sheet_time(RC.weapon_or_null(row.primary), d, foe_hp, true)
	var side := sheet_time(RC.weapon_or_null(row.sidearm), d, foe_hp, true)
	return row.primary if main <= side else row.sidearm

# ---- gates 1, 3, 4: duels -----------------------------------------------------------------------

## shares[band][role][foe] = role's win share against foe at that band (draws half)
func duels() -> Dictionary:
	var roles: Array = RC.TABLE.keys()
	var a := lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	var b := lone_character(BaseCharacter.Team.RED, Vector3(15, 0, 0))
	await frames(3)
	var shares := {}
	var seed_n := SEED0
	for d: float in BANDS:
		shares[d] = {}
		for r: StringName in roles:
			shares[d][r] = {}
		place_pair(a, b, d)
		await frames(2)
		for i in roles.size():
			for j in range(i + 1, roles.size()):
				var ra: StringName = roles[i]
				var rb: StringName = roles[j]
				var wa := arm(a, ra, pick(ra, d, RC.TABLE[rb].health))
				var wb := arm(b, rb, pick(rb, d, RC.TABLE[ra].health))
				var score := 0.0
				for k in n_duels:
					seed(seed_n)
					seed_n += 1
					score += 0.5 + 0.5 * duel(a, b, wa, wb, DUEL_LIMIT_S)
					if k % 25 == 24:
						await frames(1) # let burst effects and spent kegs free
				shares[d][ra][rb] = score / n_duels
				shares[d][rb][ra] = 1.0 - score / n_duels
				metric("pair_%s_vs_%s_%dm" % [ra, rb, int(d)], score / n_duels)
		for r: StringName in roles:
			var vs: Array = shares[d][r].values()
			metric("share_%s_%dm" % [r, int(d)], mean(vs))
	a.queue_free()
	b.queue_free()
	await frames(2)
	return shares

func duel_gates(shares: Dictionary) -> void:
	var roles: Array = RC.TABLE.keys()
	for r: StringName in roles:
		var main := RC.weapon_or_null(RC.TABLE[r].primary) as WeaponStats
		if main.lobbed:
			continue # gate 1 is for the direct-fire roles
		var home := home_band(r)
		var worst := 1.0
		var detail: Array = []
		for o: StringName in roles:
			if o == r:
				continue
			var s: float = shares[home][r][o]
			worst = minf(worst, s)
			detail.append("%s %.2f" % [o, s])
			line(WIN, true, n_duels)
		check("gate 1: the %s wins 60 %% or more against every other role at %d m (its home)" % [r, int(home)], worst >= WIN, ", ".join(detail))
	for r: StringName in roles:
		var all: Array = []
		var per_band: Array = []
		for d: float in BANDS:
			var vs: Array = shares[d][r].values()
			all.append_array(vs)
			per_band.append("%dm %.2f" % [int(d), mean(vs)])
		var m := mean(all)
		metric("mean_share_%s" % r, m)
		# Gate 3 is the "but-sapper" form (main, GAME_DESIGN D20): the Sapper is judged by gate 2 (cover), not by
		# open duels, so its open-duel mean is printed and not gated.
		if (RC.weapon_or_null(RC.TABLE[r].primary) as WeaponStats).lobbed:
			print("INFO gate 3 (not gated, judged by gate 2): the %s's open-duel mean win share is %.3f (%s)" % [r, m, ", ".join(per_band)])
			continue
		between("gate 3: the %s's mean win share over all bands and opponents is 35-65 %% (%s)" % [r, ", ".join(per_band)], m, MEAN_LO, MEAN_HI)
	for r: StringName in roles:
		var best := 0.0
		var by := ""
		for d: float in BANDS:
			for o: StringName in roles:
				if o != r and shares[d][o][r] > best:
					best = shares[d][o][r]
					by = "%s at %d m" % [o, int(d)]
		line(WIN, true, n_duels)
		check("gate 4: some role wins 60 %% or more against the %s somewhere" % r, best >= WIN, "best %.2f (%s)" % [best, by])

## The duel distance nearest the middle of a role's home range
func home_band(role: StringName) -> float:
	var home: Vector2 = RC.TABLE[role].home
	var mid := (home.x + home.y) / 2.0
	var best: float = BANDS[0]
	for d: float in BANDS:
		if absf(d - mid) < absf(best - mid):
			best = d
	return best

## One duel: 1 when a wins, -1 when b wins, 0 for a draw
func duel(a: BaseCharacter, b: BaseCharacter, wa: WeaponBase, wb: WeaponBase, limit_s: float) -> int:
	for u: BaseCharacter in [a, b]:
		u.health_component.reset()
	wa.reset_state()
	wb.reset_state()
	clear_kegs()
	for f in int(limit_s * 60.0):
		var t := f * TICK
		if randf() < 0.5:
			act(a, b, wa, t)
			act(b, a, wb, t)
		else:
			act(b, a, wb, t)
			act(a, b, wa, t)
		K.step_all(TICK)
		if a.health_component.is_dead or b.health_component.is_dead:
			for g in 120: # a keg already in flight still lands
				if K.live.is_empty():
					break
				K.step_all(TICK)
			var da := a.health_component.is_dead
			var db := b.health_component.is_dead
			return 0 if da and db else (1 if db else -1)
	return 0

## One tick of a bot's fire: the frozen reference aim; a keg aimed for the aim point's flat distance; a rifle aimed
func act(me: BaseCharacter, foe: BaseCharacter, w: WeaponBase, t: float) -> void:
	w.process_weapon(TICK, true)
	if me.health_component.is_dead or foe.health_component.is_dead or not w.can_fire():
		return
	var zoomed := w.stats.zoom > 1.0
	if zoomed and t < w.stats.aim_time_s:
		return
	var origin := me.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	var aim := BotBrain.sample_aim_point(foe, sheet)
	var dir := (aim - origin).normalized()
	if w.stats.lobbed:
		var to: Vector3 = aim - K.muzzle_of(w)
		dir = K.aim_dir_for_range(w.stats, to, Vector2(to.x, to.z).length())
	w.fire(origin, dir, false, me, w.stats.ads_spread_scale if zoomed else 1.0)

func arm(u: BaseCharacter, role: StringName, weapon_id: StringName) -> WeaponBase:
	var w: WeaponBase = u.weapons[0]
	A.equip(w, weapon_id)
	var fx := w.get_node_or_null("FX") as WeaponFX
	if fx:
		fx.enabled = false
	u.health_component.max_hp = RC.TABLE[role].health
	u.health_component.reset()
	return w

func place_pair(a: BaseCharacter, b: BaseCharacter, d: float) -> void:
	a.global_position = Vector3.ZERO
	b.global_position = Vector3(d, 0, 0)
	a.rotation.y = yaw_towards(a.global_position, b.global_position)
	b.rotation.y = yaw_towards(b.global_position, a.global_position)

func clear_kegs() -> void:
	for keg: Node in K.live.duplicate():
		if is_instance_valid(keg):
			keg.queue_free()
	K.live.clear()

# ---- gate 2: cover ----------------------------------------------------------------------------

func cover_gate() -> void:
	var wall := block(Vector3(COVER_D - BEHIND, WALL_H / 2.0, 0), Vector3(0.3, WALL_H, 6.0))
	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	var target := lone_character(BaseCharacter.Team.RED, Vector3(COVER_D, -CROUCH_SINK, 0))
	shooter.rotation.y = yaw_towards(shooter.global_position, Vector3(COVER_D, 0, 0))
	await frames(3)
	var seed_n := SEED0 + 500000
	for role: StringName in RC.TABLE:
		var w := arm(shooter, role, RC.TABLE[role].primary)
		target.health_component.max_hp = SHEET_HP
		var kills := 0
		for k in n_cover:
			seed(seed_n)
			seed_n += 1
			target.health_component.reset()
			shooter.health_component.reset()
			w.reset_state()
			clear_kegs()
			for f in int(COVER_LIMIT_S * 60.0):
				act(shooter, target, w, f * TICK)
				K.step_all(TICK)
				if target.health_component.is_dead:
					kills += 1
					break
			if k % 25 == 24:
				await frames(1)
		var share := kills / float(n_cover)
		metric("cover_kill_share_%s" % role, share)
		var is_sapper: bool = (RC.weapon_or_null(RC.TABLE[role].primary) as WeaponStats).lobbed
		if is_sapper:
			line(COVER_SAPPER, true, n_cover)
			check("gate 2: the %s kills a target crouched behind a 1.2 m wall at 20 m in 60 %% or more of %d runs" % [role, n_cover], share >= COVER_SAPPER, "%.2f" % share)
		else:
			line(COVER_OTHERS, false, n_cover)
			check("gate 2: the %s (%s) kills it in 30 %% or less of %d runs" % [role, RC.TABLE[role].primary, n_cover], share <= COVER_OTHERS, "%.2f" % share)
	shooter.queue_free()
	target.queue_free()
	wall.queue_free()
	scenery.erase(wall)
	await frames(2)

# ---- gate 8: sample sizes ---------------------------------------------------------------------

## Adds one share of `n` runs held against a line to gate 8's sum: a correct build lies MARGIN inside the line (above
## it when `at_least`)
func line(at: float, at_least: bool, n: int) -> void:
	line_checks += 1
	if at_least: # fails when the count is below at * n
		false_fail += binom_cdf(ceili(at * n - 0.0001) - 1, n, at + MARGIN)
	else: # fails when the count is above at * n
		false_fail += 1.0 - binom_cdf(floori(at * n + 0.0001), n, at - MARGIN)

## P(X <= k) for X ~ Binomial(n, p)
static func binom_cdf(k: int, n: int, p: float) -> float:
	if k < 0:
		return 0.0
	if k >= n:
		return 1.0
	var pmf := pow(1.0 - p, n)
	var total := pmf
	for i in range(0, k):
		pmf *= float(n - i) / float(i + 1) * p / (1.0 - p)
		total += pmf
	return minf(1.0, total)

func sample_gate() -> void:
	metric("false_fail_sum", false_fail)
	check("gate 8: %d duels a pair and band, %d cover runs: a correct build (0.10 inside each line) fails one of the %d line checks with chance under 5 %%" % [n_duels, n_cover, line_checks],
		line_checks > 0 and false_fail < 0.05, "%.2f %%" % (false_fail * 100.0))

# ---- gates 5 and 6: seeded sims (for the integrator, with sims=1) -----------------------------

func sims_gates() -> void:
	var g5 := "gate 5: every map has every range: each band (under 10 m, 10-25 m, over 25 m) holds 10 % or more of a map's fights"
	var g6 := "gate 6: bots keep their range: each role's median fight distance lies inside its home band"
	if int(arg("sims", 0)) != 1:
		skip(g5, "for the integrator: run role_matrix with sims=1 on the merged tree (needs feature roles' role-aware bots)")
		skip(g6, "for the integrator: run role_matrix with sims=1 on the merged tree (needs feature roles' role-aware bots)")
		return
	var sim_s: float = arg("sim_s", 300.0)
	var by_role := {}
	var map_ok := true
	var map_detail: Array = []
	var has_roles := [false] # an Array: a lambda captures a bool by value
	for map_id: StringName in MapRegistry.ids():
		MapRegistry.select(map_id)
		await boot(int(arg("seed", 1)))
		await replace_player_with_bot()
		var dists: Array = []
		gm.unit_killed.connect(func(victim: BaseCharacter, killer: BaseCharacter, _h: bool) -> void:
			if killer == null or not is_instance_valid(killer) or killer == victim:
				return
			var d := killer.global_position.distance_to(victim.global_position)
			dists.append(d)
			var role: Variant = killer.get("role")
			if role != null and String(role) != "":
				has_roles[0] = true
				if not by_role.has(role):
					by_role[role] = []
				by_role[role].append(d))
		await sim_seconds(sim_s)
		var counts := [0, 0, 0]
		for d: float in dists:
			counts[0 if d < FIGHT_BANDS[0] else (1 if d <= FIGHT_BANDS[1] else 2)] += 1
		var n := maxi(1, dists.size())
		var low := mini(counts[0], mini(counts[1], counts[2])) / float(n)
		map_ok = map_ok and dists.size() >= 30 and low >= 0.10
		map_detail.append("%s %d/%d/%d" % [map_id, counts[0], counts[1], counts[2]])
		await unboot()
	MapRegistry.reset()
	check(g5, map_ok, ", ".join(map_detail))
	if not has_roles[0]:
		check(g6, false, "the units carry no `role` on this build (feature roles)")
		return
	var ok := true
	var detail: Array = []
	for role: Variant in by_role:
		var ds: Array = by_role[role]
		ds.sort()
		var med := percentile(ds, 0.5)
		var home: Vector2 = RC.TABLE.get(StringName(role), {}).get("home", Vector2(-1, -1))
		ok = ok and med >= home.x and med <= home.y
		detail.append("%s %.1f m in %s" % [role, med, home])
	check(g6, ok, ", ".join(detail))

# ---- helpers ----

func block(centre: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	root.add_child(body)
	body.global_position = centre
	scenery.append(body)
	return body
