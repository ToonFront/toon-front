extends "res://tests/lib/test_case.gd"
# Feature arms: the keg mortar's keg in the engine (GAME_DESIGN 5, D20 weapon table: "a lobbed keg, 1.0-1.4 s flight, the
# arc shown while aiming; 55 at the centre down to 15 at 3.5 m; 1 each 1.6 s, 3 kegs, then 2.5 s reload; 8 m at least,
# 35 m at most"; the Sapper row: "lobbed over cover"). Server-authoritative (7.2: hitscan stays for every other gun).
# The design numbers below are the spec; the suite never reads them from the weapon. It reaches the arms scripts by
# path, never by class name, so it also runs on a build without the keg (each check then FAILs).

const KEG := "res://scripts/arms/arms_keg.gd"
const ARMS := "res://scripts/arms/arms.gd"
const MORTAR_ID := &"keg_mortar"
const MORTAR := "res://data/weapons/keg_mortar.tres"
const CENTRE := 55.0
const EDGE := 15.0
const RADIUS := 3.5
const NEAR := 8.0
const FAR := 35.0
const FLIGHT := Vector2(1.0, 1.4)
const REFIRE_S := 1.6
const RELOAD_S := 2.5
const KEGS := 3

const LABELS := [
	"Arms.equip makes a weapon the keg mortar: its own copy of the stats and a full magazine of 3",
	"the aim's pitch sets the range: aimed for 8, 20 and 35 m the keg lands within 0.3 m of that flat distance",
	"the range band: aimed 60 deg down it lands at 8 m, 60 deg up at 35 m (within 0.3 m)",
	"flight time: 1.0 s at 8 m, growing linearly to 1.4 s at 35 m (within one tick)",
	"burst falloff: 55 at the centre, 35 at 1.75 m, 15 at 3.5 m, none at 3.6 m (within 0.5)",
	"enemies only: a mate 0.5 m from the burst takes nothing",
	"line of sight: a wall between the burst and a body takes the blast",
	"lobbed over cover: aimed 20 m out, the keg clears a 1.2 m wall 1.5 m short and hits a crouched unit behind it for 50 or more",
	"the rate: kegs leave 1.6 s apart, 3 of them, then a 2.5 s reload (within 2 ticks)",
	"server authority: a keg fired on a net client (its rays answer through the NetClient) only shows its arc",
	"EV_KEG reads back from a snapshot: shooter, burst point (3.4 mm), flight (0.01 s)",
]

var K: GDScript
var shooter: BaseCharacter
var gun: WeaponBase
var origin := Vector3.ZERO
var scenery: Array = []
var units: Array = []

func run() -> void:
	K = load(KEG) if ResourceLoader.exists(KEG) else null
	var A: GDScript = load(ARMS) if ResourceLoader.exists(ARMS) else null
	if K == null or A == null:
		for label: String in LABELS:
			check(label, false, "no keg on this build (%s)" % KEG)
		return
	K.manual = true
	block(Vector3(0, -0.5, 0), Vector3(240, 1, 240)) # the ground, top at y = 0
	shooter = lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	await frames(3)
	gun = shooter.weapons[0]
	(gun.get_node("FX") as WeaponFX).enabled = false
	origin = Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)

	# 1. equip
	var shared: Resource = load(MORTAR) if ResourceLoader.exists(MORTAR) else null
	var ok: bool = A.equip(gun, MORTAR_ID)
	check(LABELS[0], ok and shared != null and gun.stats != shared and gun.stats.get("lobbed") == true and gun.stats.magazine_size == KEGS and gun.current_ammo == KEGS,
		"equip %s, lobbed %s, %d of %d" % [ok, gun.stats.get("lobbed"), gun.current_ammo, gun.stats.magazine_size])
	if not ok:
		return

	# 2-4. range and flight
	var worst := 0.0
	var seen: Array = []
	var flight_worst := 0.0
	var flights: Array = []
	for d: float in [NEAR, 20.0, FAR]:
		var keg: Variant = lob(K.aim_dir_for_range(gun.stats, Vector3.RIGHT, d))
		var flat := flat_len(keg.to - keg.from)
		worst = maxf(worst, absf(flat - d))
		seen.append("%.0f:%.2f" % [d, flat])
		var ticks := await fly(keg)
		var want := lerpf(FLIGHT.x, FLIGHT.y, (d - NEAR) / (FAR - NEAR))
		flight_worst = maxf(flight_worst, absf(ticks * TICK - want))
		flights.append("%.0fm %.3f/%.3f s" % [d, ticks * TICK, want])
	check(LABELS[1], worst <= 0.3, " ".join(seen))
	check(LABELS[3], flight_worst <= TICK + 0.0001, ", ".join(flights))
	seen.clear()
	worst = 0.0
	for pair: Array in [[-60.0, NEAR], [60.0, FAR]]:
		var dir := Vector3(cos(deg_to_rad(pair[0])), sin(deg_to_rad(pair[0])), 0)
		var keg: Variant = lob(dir)
		var flat := flat_len(keg.to - keg.from)
		worst = maxf(worst, absf(flat - pair[1]))
		seen.append("%+.0f deg: %.2f m" % [pair[0], flat])
		await fly(keg)
	check(LABELS[2], worst <= 0.3, " ".join(seen))

	# 5-6. the burst: falloff, enemies only
	var keg20: Variant = lob(K.aim_dir_for_range(gun.stats, Vector3.RIGHT, 20.0))
	var at: Vector3 = keg20.to
	var ring := {0.0: Vector3.ZERO, 1.75: Vector3(0, 0, -1.75), 3.5: Vector3(3.5, 0, 0), 3.6: Vector3(0, 0, 3.6)}
	var hurt := {}
	for r: float in ring:
		hurt[r] = unit(BaseCharacter.Team.RED, Vector3(at.x, 0, at.z) + ring[r])
	var mate := unit(BaseCharacter.Team.BLUE, Vector3(at.x - 0.5, 0, at.z))
	await frames(2)
	await fly(keg20)
	var err := 0.0
	seen.clear()
	for r: float in ring:
		var want := 0.0 if r > RADIUS else lerpf(CENTRE, EDGE, r / RADIUS)
		var got := lost(hurt[r])
		err = maxf(err, absf(got - want))
		seen.append("%.2fm %.1f/%.1f" % [r, got, want])
	check(LABELS[4], err <= 0.5, " ".join(seen))
	check(LABELS[5], lost(mate) == 0.0 and lost(shooter) == 0.0, "mate %.1f, shooter %.1f" % [lost(mate), lost(shooter)])
	await clear_units()

	# 7. line of sight: a wall beside the landing point, between the burst and a body 2 m away
	var keg_w: Variant = lob(K.aim_dir_for_range(gun.stats, Vector3.RIGHT, 20.0))
	at = keg_w.to
	block(Vector3(at.x, 1.5, at.z + 1.0), Vector3(2.0, 3.0, 0.3))
	var hidden := unit(BaseCharacter.Team.RED, Vector3(at.x, 0, at.z + 2.0))
	var open := unit(BaseCharacter.Team.RED, Vector3(at.x, 0, at.z - 2.0))
	await frames(2)
	await fly(keg_w)
	var open_want := lerpf(CENTRE, EDGE, 2.0 / RADIUS)
	check(LABELS[6], lost(hidden) == 0.0 and absf(lost(open) - open_want) <= 0.5, "behind the wall %.1f, in the open %.1f/%.1f" % [lost(hidden), lost(open), open_want])
	await clear_units()

	# 8. over cover: a 1.2 m wall 1.5 m short of the landing point, a crouched unit behind it
	var dir20: Vector3 = K.aim_dir_for_range(gun.stats, Vector3.RIGHT, 20.0)
	var muzzle: Vector3 = gun.muzzle_point.global_position if gun.muzzle_point else gun.global_position
	var land := Vector3(muzzle.x + 20.0, 0, muzzle.z)
	block(Vector3(land.x - 1.5, 0.6, land.z), Vector3(0.3, 1.2, 4.0))
	var camper := unit(BaseCharacter.Team.RED, land)
	camper.head_height = 1.0 # crouched (feature moves owns crouch; the blast reads only the body's height)
	camper.aim_height = 0.6
	await frames(2)
	var keg_c: Variant = lob(dir20)
	var short := flat_len(keg_c.to - land)
	await fly(keg_c)
	check(LABELS[7], short <= 0.5 and lost(camper) >= 50.0, "burst %.2f m from the landing point, camper lost %.1f" % [short, lost(camper)])
	await clear_units()

	# 9. the rate: trigger held 8 s
	var launches: Array = []
	var tick := [0]
	var on_launch := func(_at: Vector3, _f: float) -> void: launches.append(tick[0])
	gun.connect("keg_launched", on_launch)
	gun.reset_state()
	for f in 480:
		tick[0] = f
		gun.process_weapon(TICK, true)
		if gun.can_fire():
			gun.fire(origin, dir20, false, shooter)
		K.step_all(TICK)
	gun.disconnect("keg_launched", on_launch)
	for f in 120: # the last kegs of the rate test are still in flight: let them burst before the next check
		K.step_all(TICK)
	await frames(2)
	var gaps: Array = []
	for i in range(1, launches.size()):
		gaps.append((launches[i] - launches[i - 1]) * TICK)
	var want_gaps := [REFIRE_S, REFIRE_S, RELOAD_S, REFIRE_S]
	var rate_ok := gaps.size() >= 4
	for i in mini(4, gaps.size()):
		rate_ok = rate_ok and absf(gaps[i] - want_gaps[i]) <= 2.0 * TICK + 0.0001
	check(LABELS[8], rate_ok, "gaps " + ", ".join(gaps.map(func(g: float) -> String: return "%.3f" % g)))
	await frames(2)

	# 10. server authority: a client's keg only shows its arc
	var stub := GDScript.new()
	stub.source_code = "extends RefCounted\nfunc _client_resolve(_q, _a):\n\treturn {}\n"
	stub.reload()
	var client: RefCounted = stub.new()
	var keg_n: Variant = lob(dir20, Callable(client, "_client_resolve"))
	var made := keg_n != null # read before the flight: a burst keg frees itself, and a freed object reads as null
	var victim := unit(BaseCharacter.Team.RED, Vector3(keg_n.to.x, 0, keg_n.to.z) if made else Vector3(20, 0, 0))
	await frames(2)
	var ticks := await fly(keg_n)
	check(LABELS[9], made and ticks > 0 and lost(victim) == 0.0, "keg %s, burst after %d ticks, a unit at the burst lost %.1f" % [made, ticks, lost(victim)])
	await clear_units()

	# 11. EV_KEG on the wire
	var ev: int = (load("res://scripts/net/net_protocol.gd") as GDScript).get_script_constant_map().get("EV_KEG", -1)
	var shared_snap := NetProtocol.snapshot_shared({"blue": 1, "red": 1, "over": false, "winner_blue": false, "flags": [], "units": [], "events": [], "scores": []})
	var sent := {"type": ev, "shooter": 5, "to": Vector3(21.37, 0.05, -7.81), "flight": 1.18}
	var buf := NetProtocol.reader(NetProtocol.snapshot(1, 99, 0, 1000, shared_snap, {}, [sent]))
	buf.get_u8()
	var s := NetProtocol.read_snapshot(buf)
	var back: Dictionary = s.events[0] if s.events.size() == 1 else {}
	check(LABELS[10], ev == 120 and back.get("type") == ev and back.get("shooter") == 5 and (back.get("to", Vector3.INF) as Vector3).distance_to(sent.to) <= 0.0034 * sqrt(3.0)
		and absf(back.get("flight", 0.0) - 1.18) <= 0.01, str(back))

	K.manual = false
	shooter.queue_free()
	for b: Node in scenery:
		b.queue_free()
	await frames(2)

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

func unit(team: BaseCharacter.Team, pos: Vector3) -> BaseCharacter:
	var c := lone_character(team, pos)
	c.health_component.reset()
	units.append(c)
	return c

func clear_units() -> void:
	for c: Node in units:
		if is_instance_valid(c):
			c.queue_free()
	units.clear()
	shooter.health_component.reset()
	await frames(2)

func lost(c: BaseCharacter) -> float:
	return c.health_component.max_hp - c.health_component.current_hp

static func flat_len(v: Vector3) -> float:
	return Vector2(v.x, v.z).length()

## One keg from a rested, full gun along `dir` (exact: the first round after a pause has no cone). Returns the keg.
func lob(dir: Vector3, resolver: Callable = Callable()) -> Variant:
	gun.reset_state()
	gun.set("ray_resolver", resolver)
	var r: Dictionary = gun.fire(origin, dir.normalized(), false, shooter)
	gun.set("ray_resolver", Callable())
	return r.get("keg")

## Steps a keg until it bursts; the ticks it flew (-1 when it never burst)
func fly(keg: Variant) -> int:
	if keg == null:
		return -1
	var done := [false]
	keg.connect("burst", func(_at: Vector3, _struck: Array) -> void: done[0] = true)
	for f in 200:
		K.step_all(TICK)
		if done[0]:
			await frames(1)
			return f + 1
	return -1
