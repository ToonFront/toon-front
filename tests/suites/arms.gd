extends "res://tests/lib/test_case.gd"
# Feature arms (D20, GAME_DESIGN 5 "The weapons" and 7.1): every role weapon, loaded from the paths in RoleCombat, against
# the design's rules. Part 1 is the stat sheet (no one-shot, the all-head floor, sheet TTK at the middle of the home
# band, the table's rates and magazines). Part 2 measures the damage falloff in the engine, one round at a time.
# The design numbers below are the spec: this suite re-derives them and never reads them from the weapon code.

const ROLE_COMBAT := "res://scripts/roles/role_combat.gd"
const HP_SHEET := 100.0 ## sheet TTK is measured on 100 health (GAME_DESIGN 7.1)
const FLOOR_S := 0.55 ## the all-head floor (GAME_DESIGN 7.1)
const TTK_LO := 0.8
const TTK_HI := 1.2

## GAME_DESIGN 5, "The weapons": (metres, damage share) knots, linear between, the last share held past the last knot.
## An empty list is no falloff.
const FALLOFF := {
	"blunderbuss": [Vector2(6, 1.0), Vector2(14, 0.3), Vector2(20, 0.0)],
	"peashooter_smg": [Vector2(15, 1.0), Vector2(30, 0.6)],
	"pug_pistol": [Vector2(12, 1.0), Vector2(35, 0.6)],
	"long_rifle": [],
}
## The table's numbers: torso, head, rounds a second, magazine, pellets
const TABLE := {
	"blunderbuss": [9.0, 9.0, 1.0 / 0.85, 4, 8],
	"peashooter_smg": [11.0, 15.0, 9.0, 30, 1],
	"long_rifle": [55.0, 75.0, 1.0 / 1.1, 5, 1],
	"pug_pistol": [20.0, 30.0, 3.0, 8, 1], # main's decision 2026-11-22 (was 24/36 at 3.5)
	"keg_mortar": [55.0, 55.0, 1.0 / 1.6, 3, 1],
}

static func share(knots: Array, d: float) -> float:
	if knots.is_empty() or d <= knots[0].x:
		return 1.0 if knots.is_empty() else knots[0].y
	for i in range(1, knots.size()):
		if d <= knots[i].x:
			return lerpf(knots[i - 1].y, knots[i].y, (d - knots[i - 1].x) / (knots[i].x - knots[i - 1].x))
	return knots[-1].y

static func key_of(path: String) -> String:
	return path.get_file().get_basename()

static func num(stats: Resource, field: String, fallback: Variant) -> Variant:
	var v: Variant = stats.get(field) if stats else null
	return fallback if v == null else v

## The most one trigger pull can do: every pellet on the head, where a head bonus exists (pellets never get one)
static func shot_max(stats: Resource) -> float:
	var pellets: int = num(stats, "pellets", 1)
	return pellets * (stats.damage_torso if pellets > 1 else maxf(stats.damage_head, stats.damage_torso))

static func hits_to_kill(hp: float, per_shot: float) -> int:
	return 1 << 20 if per_shot <= 0.0 else int(ceil(hp / per_shot - 0.0001))

## Sheet TTK: perfect aim, torso, every pellet in, at distance d, on 100 health, the design table's falloff
static func sheet_ttk(stats: Resource, key: String, d: float) -> float:
	var per_shot: float = num(stats, "pellets", 1) * stats.damage_torso * share(FALLOFF.get(key, []), d)
	return (hits_to_kill(HP_SHEET, per_shot) - 1) / stats.fire_rate

func run() -> void:
	var rc: GDScript = load(ROLE_COMBAT)
	var table: Dictionary = rc.TABLE
	var min_health: float = rc.MIN_HEALTH
	# every weapon a role holds, once, with the roles that hold it as a main
	var paths := {}
	for role: StringName in table:
		var main_path: String = rc.weapon_path(table[role].primary)
		var side_path: String = rc.weapon_path(table[role].sidearm)
		paths[main_path] = paths.get(main_path, []) + [role]
		paths[side_path] = paths.get(side_path, [])

	# ---------- part 1: the stat sheet ----------
	check("RoleCombat names five weapons (four mains and the sidearm)", paths.size() == 5, str(paths.keys().map(key_of)))
	for path: String in paths:
		var key := key_of(path)
		var stats: Resource = load(path) if ResourceLoader.exists(path) else null
		if not check("%s exists at the RoleCombat path" % key, stats is WeaponStats, path):
			continue
		var row: Array = TABLE.get(key, [])
		var pellets: int = num(stats, "pellets", 1)
		check("%s matches the design table: %s torso, %s head, %.2f rounds/s, %d rounds, %d pellet(s)" % [key, row[0], row[1], row[2], row[3], row[4]],
			is_equal_approx(stats.damage_torso, row[0]) and is_equal_approx(stats.damage_head, row[1]) and is_equal_approx(stats.fire_rate, row[2])
			and stats.magazine_size == row[3] and pellets == row[4],
			"%s / %s, %.2f/s, %d rounds, %d pellets" % [stats.damage_torso, stats.damage_head, stats.fire_rate, stats.magazine_size, pellets])
		var biggest := shot_max(stats)
		metric(key + "_shot_max", biggest)
		check("no one-shot: one %s %s does %.0f, under the lowest health (%.0f)" % [key, "keg" if key == "keg_mortar" else "trigger pull", biggest, min_health], biggest < min_health)
		check("%s: a head bonus of x1.5 at most (GAME_DESIGN 7.2)" % key, stats.damage_head <= 1.5 * stats.damage_torso + 0.001)
		var head_hits := hits_to_kill(min_health, biggest)
		var all_head: float = (head_hits - 1) / stats.fire_rate
		metric(key + "_all_head_s", all_head)
		check("%s: the all-head kill on %.0f health takes %.2f s (%d hits), %.2f s or more, from one magazine" % [key, min_health, all_head, head_hits, FLOOR_S],
			all_head >= FLOOR_S - 0.0001 and head_hits <= stats.magazine_size)
		if key == "keg_mortar" or table.values().filter(func(r: Dictionary) -> bool: return rc.weapon_path(r.primary) == path).is_empty():
			continue
		# a direct-fire main: sheet TTK, perfect aim, torso, every pellet in, at the middle of its home band, on 100 health
		for role: StringName in paths[path]:
			var home: Vector2 = table[role].home
			var mid := (home.x + home.y) * 0.5
			var per_shot: float = pellets * stats.damage_torso * share(FALLOFF.get(key, []), mid)
			var hits := hits_to_kill(HP_SHEET, per_shot)
			var ttk: float = (hits - 1) / stats.fire_rate
			metric("%s_sheet_ttk_%dm" % [key, int(mid)], ttk)
			between("%s (%s): sheet TTK at %.1f m, the middle of the home band, on 100 health (%d hits)" % [key, role, mid, hits], ttk, TTK_LO, TTK_HI, " s")

	# the sidearm rule (GAME_DESIGN 5, D20): a sidearm never matches a main at that main's own range. Measured as kill
	# rate (1 / sheet TTK on 100 health) at the middle of the main's home band, both weapons at that distance; the mortar
	# is exempt (area fire, as in gate 7). A literal damage-a-second reading fails against the two-shot long rifle
	# (pistol 60/s, rifle 50/s), so the kill rate is the measure; written in PROGRESS.md and sent to main.
	for role: StringName in table:
		var main_stats: Resource = rc.weapon_or_null(table[role].primary)
		var side_stats: Resource = rc.weapon_or_null(table[role].sidearm)
		if main_stats == null or side_stats == null or num(main_stats, "lobbed", false):
			continue
		var home: Vector2 = table[role].home
		var mid := (home.x + home.y) * 0.5
		var main_ttk := sheet_ttk(main_stats, String(table[role].primary), mid)
		var side_ttk := sheet_ttk(side_stats, String(table[role].sidearm), mid)
		metric("sidearm_vs_%s_kill_rate_share" % table[role].primary, main_ttk / side_ttk)
		check("the sidearm rule: at %.1f m (%s's home middle) the %s kills in %.2f s, the %s in %.2f s: %.0f %% of the main's kill rate, 75 %% or less" % [mid, role, table[role].sidearm, side_ttk, table[role].primary, main_ttk, 100.0 * main_ttk / side_ttk],
			main_ttk / side_ttk <= 0.75 + 0.0001)

	var mortar: Resource = rc.weapon_or_null(rc.KEG_MORTAR)
	if check("the keg mortar exists", mortar != null):
		check("keg mortar: lobbed, 55 at the centre down to 15 at 3.5 m, 8-35 m, 1.0-1.4 s flight, 2.5 s reload",
			num(mortar, "lobbed", false) and is_equal_approx(num(mortar, "blast_radius", 0.0), 3.5) and is_equal_approx(num(mortar, "blast_edge_damage", 0.0), 15.0)
			and is_equal_approx(num(mortar, "min_range", 0.0), 8.0) and is_equal_approx(mortar.max_range, 35.0)
			and num(mortar, "flight_s", Vector2.ZERO).is_equal_approx(Vector2(1.0, 1.4)) and is_equal_approx(mortar.reload_time, 2.5))
	var buss: Resource = rc.weapon_or_null(rc.BLUNDERBUSS)
	if check("the blunderbuss exists", buss != null):
		check("blunderbuss: a 6 deg cone, shells loaded one by one", is_equal_approx(num(buss, "pellet_cone_deg", 0.0), 6.0) and num(buss, "reload_one_by_one", false))
	var rifle: Resource = rc.weapon_or_null(rc.LONG_RIFLE)
	if check("the long rifle exists", rifle != null):
		check("long rifle: zoom 2.5x, 0.35 s to aim, steady when crouched, a wide cone from the hip (2 deg or more) and a tight one aimed (0.3 deg or less)",
			is_equal_approx(num(rifle, "zoom", 1.0), 2.5) and is_equal_approx(num(rifle, "aim_time_s", 0.0), 0.35) and num(rifle, "steady_when_crouched", false)
			and rifle.base_spread_deg >= 2.0 and rifle.base_spread_deg * rifle.ads_spread_scale <= 0.3,
			"hip %.2f deg, aimed %.2f deg" % [rifle.base_spread_deg, rifle.base_spread_deg * rifle.ads_spread_scale])

	# ---------- part 2: the falloff, measured in the engine ----------
	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	var victim := lone_character(BaseCharacter.Team.RED, Vector3(10, 0, 0))
	await frames(3)
	var gun: WeaponBase = shooter.weapons[0]
	(gun.get_node("FX") as WeaponFX).enabled = false
	victim.health_component.max_hp = 10000.0
	var landed: Array = [] # [distance from the origin to each round that struck a body]
	var origin := Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	gun.shot_resolved.connect(func(_from: Vector3, to: Vector3, _n: Vector3, surface: int, _b: bool) -> void:
		if surface == WeaponBase.Surface.CHARACTER:
			landed.append(origin.distance_to(to)))
	var probes := {"blunderbuss": [4.0, 10.0, 14.0, 17.0, 22.0], "peashooter_smg": [10.0, 22.5, 30.0, 40.0], "pug_pistol": [10.0, 20.0, 35.0, 45.0], "long_rifle": [50.0]}
	for key: String in probes:
		var path: String = rc.weapon_path(rc.get_script_constant_map()[key.to_upper().replace("PEASHOOTER_SMG", "PEPPERBOX")])
		if not ResourceLoader.exists(path):
			check("%s falloff measured in the engine" % key, false, "no weapon at " + path)
			continue
		gun.stats = (load(path) as WeaponStats).duplicate()
		var worst := 0.0
		var seen := []
		for d: float in probes[key]:
			victim.global_position = Vector3(d, 0, 0)
			victim.rotation.y = yaw_towards(victim.global_position, Vector3.ZERO)
			await frames(2)
			victim.health_component.reset()
			gun.reset_state()
			landed.clear()
			for f in 30: # past the rest: the round leaves exactly along the aim
				gun.process_weapon(TICK, false)
			gun.fire(origin, (body_point(victim) - origin).normalized(), false, shooter)
			var dealt: float = victim.health_component.max_hp - victim.health_component.current_hp
			var want := 0.0
			for at: float in landed:
				want += gun.stats.damage_torso * share(FALLOFF[key], at)
			worst = maxf(worst, absf(dealt - want))
			seen.append("%.0fm:%.1f/%.1f(%d)" % [d, dealt, want, landed.size()])
		check("%s: the damage of a torso round falls off as the design table says (within 0.05 a round)" % key, worst <= 0.05 and not seen.is_empty(), " ".join(seen))
	shooter.queue_free()
	victim.queue_free()
	await frames(2)
