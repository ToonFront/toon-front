extends "res://tests/lib/test_case.gd"
# Lane cutlass (ruling M-28, spec _rolepick/knife_q_spec.md section 8; the design owner's answers of 2026-12-03 win): the
# Corsair's Q, the CUTLASS RUN. T1-T17, T22 and the human-attacker fair-death check (MAIN'S RULINGS 12-03). Each check
# FAILS first with its planted fault (`-- plant=<name>`, CutlassRun.plant / MomentBot.plant); T22 FAILS on the base
# (the BLACKOUT row). The rule loads by path, so the suite parses on the base and FAILS there. No RNG of its own: the
# bot's reaction draws are BotBrain's (T14 prints the floor it met, not a draw).

const RUN := "res://scripts/roles/kit/cutlass_run.gd"
const BOTF := "res://scripts/roles/kit/cutlass_bot.gd"
const P0 := Vector3(0, 0.05, 0)
const X := Vector3(1, 0, 0)
const ROLES: Array[StringName] = [&"lookout", &"boarder", &"cook", &"sapper"]
const REACTION_FLOOR_S := 0.28 ## bot_contract B1
const MIN_HEALTH := 80.0 ## RoleCombat.MIN_HEALTH: no front hit reaches it (D-8)
const TIERS := ["easy", "normal", "hard", "touch"]

var CR: GDScript = null
var CB: GDScript = null
var plant: StringName = &""
var corsair: BaseCharacter = null
var cst: RoleState = null
var v: Dictionary = {} ## role -> a red body with that role
var vst: Dictionary = {} ## role -> its RoleState
var human: BaseCharacter = null
var mate: BaseCharacter = null
var board: SpotBoard = null
var _park := 0

func face(u: Node3D, at: Vector3) -> void:
	u.rotation.y = yaw_towards(u.global_position, at)

func at_deg(metres: float, deg: float, y := 0.0) -> Vector3:
	return Vector3(cos(deg_to_rad(deg)) * metres, y, sin(deg_to_rad(deg)) * metres)

## Every test body far apart and far away (none in a lock cone, none known to a bot)
func park_all() -> void:
	_park = 0
	for n in get_nodes_in_group("characters"):
		_park += 1
		(n as Node3D).global_position = Vector3(300.0 + _park * 40.0, 0.0, 300.0)

func revive(u: BaseCharacter) -> void:
	u.health_component.reset()
	var s := Roles.state(u)
	if s:
		s.remove_meta(&"stagger_left")
		if &"stagger_left" in s: s.set(&"stagger_left", 0.0) # lane tools in the tree: the field, not the shim's meta
		s.party_left = 0.0

func clear_moments() -> void:
	for g in [&"big_moments", PepperCloud.GROUP]:
		for n in get_nodes_in_group(g):
			n.free()

func step(states: Array, n := 1) -> void:
	for i in n:
		for s in states:
			KitAbilities.step(s, TICK)

## A new run on the Corsair (the old one ended); `skip` steps past the wind-up
func fresh_run(skip := true) -> Object:
	CR.finish(cst)
	clear_moments()
	revive(corsair)
	corsair.global_position = P0
	face(corsair, P0 + X)
	cst.moment_charge = cst.role.moment.charge
	cst.use_moment(RoleTools.eye(corsair), X)
	if skip:
		step([cst], 60)
	return CR.of(corsair)

## Steps the Corsair until his lunge has landed (or the run is gone)
func fly(st: RoleState = null) -> void:
	var s := st if st else cst
	var u: BaseCharacter = s.unit
	for i in 40:
		var r: Object = CR.of(u)
		if r == null or not r.flying:
			return
		step([s])

## A run with a lunge ready (a fresh one when needed), the gap waited out
func ready_run() -> Object:
	var r: Object = CR.of(corsair)
	if r == null or r.lunges_left <= 0 or r.age > 5.2:
		r = fresh_run()
	while r != null and r.gap > 0.0:
		step([cst])
		r = CR.of(corsair)
	return r if r != null else fresh_run()

## One lunge of the Corsair at `foe` 3 m along +X, the foe's back to him or his face; what it did
func lunge_at(foe: BaseCharacter, back: bool) -> Dictionary:
	ready_run()
	park_all()
	corsair.global_position = P0
	face(corsair, P0 + X)
	foe.global_position = Vector3(3, 0, 0)
	face(foe, Vector3(10, 0, 0) if back else P0)
	var hp: float = foe.health_component.current_hp
	var pressed: bool = CR.press(corsair, X)
	fly()
	return {"pressed": pressed, "dmg": hp - foe.health_component.current_hp, "dead": foe.health_component.is_dead}

func run() -> void:
	plant = StringName(str(arg("plant", "")))
	CR = load(RUN) as GDScript if ResourceLoader.exists(RUN) else null
	CB = load(BOTF) as GDScript if ResourceLoader.exists(BOTF) else null
	if CR:
		CR.set(&"plant", plant)
	if plant == &"at_once":
		MomentBot.plant = plant
	print("plant '%s'" % plant)

	corsair = lone_character(BaseCharacter.Team.BLUE, P0)
	mate = lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 5))
	for role in ROLES:
		v[role] = lone_character(BaseCharacter.Team.RED, Vector3(50, 0, 0))
	human = load("res://scenes/characters/base_character.tscn").instantiate()
	human.set_script(load("res://tests/lib/human_body.gd"))
	human.team = BaseCharacter.Team.RED
	human.add_to_group("characters")
	root.add_child(human)
	human.set_physics_process(false)
	await frames(3)
	cst = Roles.assign(corsair, &"lookout")
	cst.set_physics_process(false)
	for role in ROLES:
		vst[role] = Roles.assign(v[role], role)
		(vst[role] as Node).set_physics_process(false)
		revive(v[role])
	revive(corsair)
	board = SpotBoard.of(get_root().get_tree())
	park_all()
	await frames(2)

	banner_case() # T22 first: the base names the BLACKOUT here and FAILS it
	if not check("the rule exists (scripts/roles/kit/cutlass_run.gd, cutlass_bot.gd)", CR != null and CB != null, "CutlassRun %s, CutlassBot %s" % [CR != null, CB != null]):
		return
	call_cases()
	await lock_cases()
	hit_cases()
	chain_cases()
	end_cases()
	open_cases()
	stealth_case()
	await bot_cases()
	human_cases()
	CR.finish(cst)
	CR.set(&"plant", &"")
	MomentBot.plant = &""
	clear_moments()

# ---- T22: the banner --------------------------------------------------------------------------------------------

func banner_case() -> void:
	var b := MomentBanner.new()
	root.add_child(b)
	var seen: Array = []
	for viewer in [mate, v[&"lookout"]]:
		(viewer as Node3D).global_position = Vector3(0, 0, 10) # within NEAR_M of the call
		b.player = viewer
		corsair.global_position = P0
		cst.moment_charge = cst.role.moment.charge
		cst.use_moment(RoleTools.eye(corsair), X)
		seen.append([str(b.last.get("title", "")), str(b.last.get("sub", ""))])
		cst.use_moment(RoleTools.eye(corsair), X) # Q again ends the run (the base: nothing)
		clear_moments()
		park_all()
	b.free()
	check("T22: the call names CUTLASS RUN for his crew ('Mark or pepper foes for him') and ENEMY CUTLASS RUN for the other ('Face him. Stay together.')",
		seen[0] == ["CUTLASS RUN", "Mark or pepper foes for him"] and seen[1] == ["ENEMY CUTLASS RUN", "Face him. Stay together."],
		"own %s, enemy %s" % [seen[0], seen[1]])

# ---- T1, T2: the call and the wind-up ----------------------------------------------------------------------------

func call_cases() -> void:
	clear_moments()
	var r: Object = fresh_run(false)
	var recs := get_nodes_in_group(&"big_moments")
	var m := recs[0] as BigMoment if recs.size() == 1 else null
	var def: Dictionary = BigMoment.DEFS.get(&"flare", {})
	var tree := get_root().get_tree()
	var both := m != null and BigMoment.covers(tree, &"flare", P0, corsair.team) and BigMoment.foe_covers(tree, &"flare", P0, v[&"lookout"].team)
	check("T1: Q makes ONE BigMoment record `flare` with the DEFS numbers (6 m / 1.0 s / 6.0 s, follows him); his crew and the foe both get it",
		r != null and m != null and m.id == &"flare" and m.radius == 6.0 and m.windup == 1.0 and m.seconds == 6.0 and m.follow == corsair and both
		and float(def.radius) == CR.RADIUS and float(def.windup) == CR.WINDUP and float(def.seconds) == CR.SECONDS and bool(def.follow),
		"records %d, id %s, %s m / %s s / %s s, follows %s, both teams %s; DEFS %s/%s/%s" % [recs.size(), m.id if m else &"-", m.radius if m else -1.0,
		m.windup if m else -1.0, m.seconds if m else -1.0, m != null and m.follow == corsair, both, def.get("radius"), def.get("windup"), def.get("seconds")])
	# T2: a press each tick from the call; the first lunge
	var foe: BaseCharacter = v[&"lookout"]
	revive(foe)
	foe.global_position = Vector3(3, 0, 0)
	face(foe, P0)
	var first := -1.0
	for i in 90:
		r = CR.of(corsair)
		if r == null:
			break
		CR.press(corsair, X)
		if r.lunges > 0:
			first = i * TICK # match time since the call (the run's own clock is what a plant could fake)
			break
		step([cst])
	check("T2: no lunge in the wind-up: pressing every tick from the call, the first lunge leaves at >= 1.0 s", first >= 1.0 - 0.0005, "first lunge at %.3f s" % first)
	fly()
	park_all()

# ---- T3, T4: the lock and the dry click --------------------------------------------------------------------------

func lock_cases() -> void:
	ready_run()
	park_all()
	corsair.global_position = P0
	var a: BaseCharacter = v[&"lookout"]
	var b: BaseCharacter = v[&"boarder"]
	a.global_position = at_deg(5.0, 10.0)
	b.global_position = at_deg(3.0, -14.0) # the other side: B's body is not on the line to A
	var got: BaseCharacter = CR.lock(corsair, X)
	var pick := "A" if got == a else ("B" if got == b else "none")
	park_all()
	corsair.global_position = P0 # park_all moves him too: without this every skip below is "none" for free
	var skips := {}
	b.global_position = at_deg(6.5, 0.0)
	skips["6.5 m"] = CR.lock(corsair, X)
	b.global_position = at_deg(4.0, 20.0)
	skips["20 deg"] = CR.lock(corsair, X)
	b.global_position = Vector3(3, 2.0, 0)
	skips["2 m up"] = CR.lock(corsair, X)
	b.global_position = Vector3(3, 0, 0)
	var crate := StaticBody3D.new()
	crate.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.4, 2.0, 2.0)
	shape.shape = box
	crate.add_child(shape)
	root.add_child(crate)
	crate.global_position = Vector3(1.5, 1.0, 0)
	await physics_frame
	skips["crate"] = CR.lock(corsair, X)
	crate.free()
	var clear_line: BaseCharacter = CR.lock(corsair, X)
	var none := skips.values().all(func(f: Variant) -> bool: return f == null)
	var said := {}
	for k in skips:
		said[k] = "none" if skips[k] == null else "LOCKED"
	check("T3: the lock picks the smallest angle within 15 deg / 6 m on a clear line (A 5 m at 10 deg over B 3 m at -14 deg); skips 6.5 m, 20 deg, behind a crate, 2 m up",
		pick == "A" and none and clear_line == b, "picked %s; %s; the same foe with the crate gone %s" % [pick, said, "locked" if clear_line == b else "none"])
	# T4: a press with no lock
	park_all()
	var r: Object = ready_run()
	var left: int = r.lunges_left
	var pressed: bool = CR.press(corsair, X)
	check("T4: a press with no lock spends no lunge and no gap (a dry click)", not pressed and r.lunges_left == left and r.gap == 0.0 and not r.flying,
		"pressed %s, lunges %d -> %d, gap %.2f" % [pressed, left, r.lunges_left, r.gap])

# ---- T5-T8: the arrival ------------------------------------------------------------------------------------------

func hit_cases() -> void:
	# T5: back lunge = KO on every role at full HP, also a Boarder in a live party (0.7x)
	var kos := {}
	for role in ROLES:
		revive(v[role])
		kos[role] = lunge_at(v[role], true).dead
	revive(v[&"boarder"])
	(vst[&"boarder"] as RoleState).party_left = 5.0
	kos["boarder in a party"] = lunge_at(v[&"boarder"], true).dead
	revive(v[&"boarder"])
	check("T5: a back lunge at arrival is a KO on all four roles at full HP, also a Boarder in a live party (0.7x guard)",
		kos.values().all(func(k: Variant) -> bool: return k == true), "KO %s" % [kos])
	# T6: the foe turns to face him in the flight
	var foe: BaseCharacter = v[&"lookout"]
	revive(foe)
	ready_run()
	park_all()
	corsair.global_position = P0
	face(corsair, P0 + X)
	foe.global_position = Vector3(3, 0, 0)
	face(foe, Vector3(10, 0, 0))
	var hp: float = foe.health_component.current_hp
	CR.press(corsair, X)
	face(foe, corsair.global_position) # he turns in the 0.1 s flight
	fly()
	check("T6: the turn counter: back turned at the press, facing him at the arrival: a front hit, alive",
		not foe.health_component.is_dead and is_equal_approx(hp - foe.health_component.current_hp, 60.0), "alive %s, damage %.0f" % [not foe.health_component.is_dead, hp - foe.health_component.current_hp])
	revive(foe)
	# T7: 60 / marked 69 / party 42; the stagger once a run
	var tank: BaseCharacter = v[&"sapper"]
	tank.health_component.max_hp = 1000.0
	revive(tank)
	fresh_run()
	var first: Dictionary = lunge_at(tank, false)
	var tst: RoleState = vst[&"sapper"]
	var stag1 := float(tst.get(&"stagger_left") if &"stagger_left" in tst else tst.get_meta(&"stagger_left", 0.0)) # lane tools: KitAbilities.stagger's field
	var was_staggered := BigMoment.staggered(tank)
	step([tst], 37)
	var gone := not BigMoment.staggered(tank)
	var second: Dictionary = lunge_at(tank, false)
	var stag2 := BigMoment.staggered(tank)
	tank.health_component.max_hp = 1000.0
	revive(tank)
	board.mark(tank, corsair.team, 8.0, corsair)
	fresh_run()
	var marked: Dictionary = lunge_at(tank, false)
	board.marks.erase(tank)
	board.spots.erase(tank)
	revive(tank)
	tst.party_left = 5.0
	var party: Dictionary = lunge_at(tank, false)
	revive(tank)
	check("T7: a front lunge does 60, marked 69, a party member 42; it staggers 0.6 s once a victim a run: a second front lunge on him does its 60 and no new stagger",
		is_equal_approx(first.dmg, 60.0) and is_equal_approx(marked.dmg, 69.0) and is_equal_approx(party.dmg, 42.0) and was_staggered and is_equal_approx(stag1, 0.6)
		and gone and is_equal_approx(second.dmg, 60.0) and not stag2,
		"%.0f / marked %.0f / party %.0f; stagger %.2f s (staggered %s, over after 0.6 s %s); the second lunge %.0f, staggered again %s"
		% [first.dmg, marked.dmg, party.dmg, stag1, was_staggered, gone, second.dmg, stag2])
	# T8: no front lunge reaches MIN_HEALTH
	var worst := 0.0
	var worst_at := ""
	for role in ROLES:
		for mk in [false, true]:
			revive(v[role])
			if mk:
				board.mark(v[role], corsair.team, 8.0, corsair)
			var d: float = lunge_at(v[role], false).dmg
			board.marks.erase(v[role])
			board.spots.erase(v[role])
			revive(v[role])
			if d > worst:
				worst = d
				worst_at = "%s%s" % [role, " marked" if mk else ""]
	check("T8: the one-shot rule: no front lunge does >= %.0f (MIN_HEALTH) on any role, marked or not (the exceptions stay two: the back knife, the back lunge)" % MIN_HEALTH,
		worst > 0.0 and worst < MIN_HEALTH, "the most a front lunge did: %.0f (%s)" % [worst, worst_at])

# ---- T9, T11: the chain, no charge -------------------------------------------------------------------------------

func chain_cases() -> void:
	var kc := KitCharge.new()
	var r: Object = fresh_run()
	var trail: Array = []
	var charge_after: Array = []
	for i in 5:
		var foe: BaseCharacter = v[ROLES[i % 4]]
		revive(foe)
		while r.gap > 0.0:
			step([cst])
		var hp: float = foe.health_component.current_hp
		var hit: Dictionary = lunge_at(foe, true)
		if hit.dead:
			kc._on_hurt(hp, false, corsair, foe)
			kc._on_unit_killed(foe, corsair, false)
		r = CR.of(corsair)
		trail.append("%s:%d" % ["KO" if hit.dead else "alive", r.lunges_left if r else -1])
		charge_after.append(cst.moment_charge)
		revive(foe)
		if r == null:
			break
	check("T9: every lunge KO refunds a lunge, NO CAP (the design owner 12-03): five back KOs in one run leave 3 lunges after each, 5 refunds",
		trail.size() == 5 and trail.all(func(t: Variant) -> bool: return t == "KO:3") and r != null and r.refunds == 5,
		"after each KO (KO:lunges left) %s, refunds %d" % [trail, r.refunds if r else -1])
	check("T11: no charge in the run: KOs in a run add 0 to the Q (KitCharge's hurt and kill points)",
		charge_after.size() >= 3 and charge_after.all(func(c: Variant) -> bool: return float(c) == 0.0), "charge after each KO %s" % [charge_after])
	kc.free()
	CR.finish(cst)

# ---- T10: the end rules ------------------------------------------------------------------------------------------

func end_cases() -> void:
	var ends := {}
	var was: Dictionary = (CR.stats.get("ends", {}) as Dictionary).duplicate()
	var was_left: Dictionary = (CR.stats.get("ends_left", {}) as Dictionary).duplicate()
	# the time
	var r: Object = fresh_run(false)
	var t := 0.0
	for i in 500:
		if CR.of(corsair) == null:
			break
		step([cst])
		t += TICK
	ends["time"] = "%.2f s" % t if absf(t - (CR.WINDUP + CR.SECONDS)) < 0.03 else "BAD %.2f s" % t
	# the last lunge
	var tank: BaseCharacter = v[&"sapper"]
	tank.health_component.max_hp = 1000.0
	revive(tank)
	r = fresh_run()
	for i in 3:
		lunge_at(tank, false)
		revive(tank)
		r = CR.of(corsair)
		if r == null:
			break
		while r.gap > 0.0:
			step([cst])
	ends["last lunge"] = "ended" if CR.of(corsair) == null else "ON"
	# death, stagger, ride, pull, Q again
	r = fresh_run()
	corsair.health_component.take_damage(1000.0, false, null)
	step([cst])
	ends["death"] = "ended" if CR.of(corsair) == null else "ON"
	revive(corsair)
	r = fresh_run()
	CR.stagger(corsair, 0.6)
	step([cst])
	ends["stagger"] = "ended" if CR.of(corsair) == null else "ON"
	cst.remove_meta(&"stagger_left")
	if &"stagger_left" in cst: cst.set(&"stagger_left", 0.0) # lane tools: the field
	CR.finish(cst)
	r = fresh_run()
	var seat := Node3D.new()
	root.add_child(seat)
	corsair.ride = seat
	step([cst])
	ends["ride"] = "ended" if CR.of(corsair) == null else "ON"
	corsair.ride = null
	seat.free()
	CR.finish(cst)
	r = fresh_run()
	cst.pull = Grapnel.Pull.new()
	step([cst])
	ends["pull"] = "ended" if CR.of(corsair) == null else "ON"
	cst.pull = null
	CR.finish(cst)
	r = fresh_run()
	var q := cst.use_moment(RoleTools.eye(corsair), X)
	ends["Q again"] = "ended" if CR.of(corsair) == null and not q and cst.moment_charge == 0.0 and CR.lunges_left(corsair) == 0 else "ON"
	check("T10: the run ends at 7 s (wind-up + 6 s), after the last lunge, at death, a stagger, a ride, a grapnel pull, or Q again (nothing comes back, lunges lost)",
		ends.values().all(func(e: Variant) -> bool: return e == "ended" or str(e).begins_with("7.0")), "%s" % [ends])
	revive(tank)
	# spec 9 (main 12-04): the end-reason counter says why each of those runs ended (measure only)
	var now: Dictionary = CR.stats.get("ends", {})
	var now_left: Dictionary = CR.stats.get("ends_left", {})
	var got := {}
	for k: String in ["used", "time_lock", "time_nolock", "death", "stagger", "ride_pull", "role", "q"]:
		got[k] = int(now.get(k, 0)) - int(was.get(k, 0))
	var time_n: int = int(got.time_lock) + int(got.time_nolock)
	var time_left: int = int(now_left.get("time_lock", 0)) + int(now_left.get("time_nolock", 0)) - int(was_left.get("time_lock", 0)) - int(was_left.get("time_nolock", 0))
	var used_left: int = int(now_left.get("used", 0)) - int(was_left.get("used", 0))
	check("T10b: the end-reason counter: time 1 (3 lunges left), last lunge 1 (0 left), death 1, stagger 1, ride + pull 2, Q again 1; no role change",
		not now.is_empty() and time_n == 1 and time_left == CR.LUNGES and int(got.used) == 1 and used_left == 0 and int(got.death) == 1
		and int(got.stagger) == 1 and int(got.ride_pull) == 2 and int(got.q) == 1 and int(got.role) == 0,
		"counted %s, time %d with %d lunges left, last lunge %d with %d left (stats.ends %s)" % [got, time_n, time_left, int(got.used), used_left, now])

# ---- T12: the open foe (and the wind-up edge of BigMoment.live / foe_live, MAIN 22:10) ---------------------------

func open_cases() -> void:
	ready_run()
	park_all()
	corsair.global_position = P0
	var foe: BaseCharacter = v[&"cook"]
	revive(foe)
	var tree := get_root().get_tree()
	var at := at_deg(8.0, 20.0)
	var got := {}
	foe.global_position = at_deg(8.0, 0.0)
	got["plain 8 m 0 deg"] = CR.lock(corsair, X) == foe
	foe.global_position = at
	board.mark(foe, corsair.team, 8.0, corsair)
	got["marked 8 m 20 deg"] = CR.lock(corsair, X) == foe
	board.marks.erase(foe)
	board.spots.erase(foe)
	mate.global_position = at
	var ring: BigMoment = BigMoment.open(mate, &"boarding_party", at, 15.0, 0.8, 8.0)
	ring.age = 1.0
	got["own party ring"] = CR.lock(corsair, X) == foe
	ring.free()
	# the wind-up's last tick: a ring with a 2.0 s wind-up aged 120 ticks (the float sum is 1.9999999999999978): the
	# Q has started (match time 2.0 s), so live() and foe_live() answer for it (the D-17 base red on integrate 64c5b74)
	ring = BigMoment.open(mate, &"boarding_party", at, 15.0, 2.0, 8.0)
	for i in 120:
		ring.age += TICK
	got["ring at its wind-up's end (120 ticks of 2.0 s)"] = CR.lock(corsair, X) == foe
	var edge_live := BigMoment.live(tree, &"boarding_party", at, corsair.team)
	var edge_foe := BigMoment.foe_live(tree, &"boarding_party", at, foe.team)
	ring.free()
	var cloud := PepperCloud.throw(mate, at)
	cloud.global_position = at
	cloud.age = PepperCloud.FLIGHT + BigMoment.WINDUP
	got["own pepper cloud"] = CR.lock(corsair, X) == foe
	cloud.free()
	park_all()
	check("T12: an OPEN foe (marked, in his crew's party ring, in his crew's bursting pepper) locks at 8 m / 20 deg (9 m / 25 deg); a plain foe at 8 m does not",
		not got["plain 8 m 0 deg"] and got["marked 8 m 20 deg"] and got["own party ring"] and got["own pepper cloud"], "locked %s" % [got])
	check("T12 edge (MAIN 22:10): at the wind-up's last tick (age 1.9999999999999978 of 2.0) live() and foe_live() are true and the open foe locks (the wind-up tolerance, 0.0005 s)",
		edge_live and edge_foe and got["ring at its wind-up's end (120 ticks of 2.0 s)"], "live %s, foe_live %s, locked %s" % [edge_live, edge_foe, got["ring at its wind-up's end (120 ticks of 2.0 s)"]])

# ---- T13: the Stealth --------------------------------------------------------------------------------------------

func stealth_case() -> void:
	park_all()
	var r: Object = fresh_run(false)
	var viewer := P0 + Vector3(-10, 1.6, 0)
	var at_call := SlipAway.hidden_from(corsair, viewer)
	step([cst], 60)
	var at_run := SlipAway.hidden_from(corsair, viewer)
	var foe: BaseCharacter = v[&"lookout"]
	revive(foe)
	lunge_at(foe, false)
	var after := SlipAway.hidden_from(corsair, viewer)
	revive(foe)
	check("T13: the Stealth from the call to the first lunge: hidden from a foe 10 m off at the call and after the wind-up, seen after the first lunge",
		at_call and at_run and not after, "at the call %s, after the wind-up %s, after the lunge %s" % [at_call, at_run, after])
	CR.finish(cst)

# ---- T14-T17: the bots -------------------------------------------------------------------------------------------

func bot(team: BaseCharacter.Team, pos: Vector3) -> BaseCharacter:
	var b := load("res://scenes/characters/bot.tscn").instantiate() as BaseCharacter
	b.team = team
	b.add_to_group("characters")
	root.add_child(b)
	b.global_position = pos
	b.set_physics_process(false)
	return b

func brain_in(b: Node) -> BotBrain:
	for child in b.get_children():
		if child is BotBrain:
			return child
	return null

func bot_cases() -> void:
	var bb := bot(BaseCharacter.Team.BLUE, Vector3(-40, 0, 40))
	var rb := bot(BaseCharacter.Team.RED, Vector3(-80, 0, 80))
	await frames(3)
	var brain := brain_in(bb)
	var rbrain := brain_in(rb)
	if not check("the test bots have brains", brain != null and rbrain != null):
		return
	brain.set_physics_process(false)
	rbrain.set_physics_process(false)
	var bst := Roles.assign(bb, &"lookout")
	bst.set_physics_process(false)
	revive(bb)
	b1_case(bb, bst, brain)
	trigger_cases(bb, bst, brain)
	clock_case(bb, bst, brain)
	face_cases(rb, rbrain)
	CR.finish(bst)
	bb.free()
	rb.free()

## T14: each NEW lock target waits the reaction time (B1); the same target pays only the gap
func b1_case(bb: BaseCharacter, bst: RoleState, brain: BotBrain) -> void:
	park_all()
	bb.global_position = P0
	face(bb, P0 + X)
	var a: BaseCharacter = v[&"lookout"]
	var b: BaseCharacter = v[&"boarder"]
	revive(a)
	revive(b)
	a.global_position = Vector3(0, 0, 4) # 90 deg off the aim: never locked
	b.global_position = Vector3(3, 0, 0)
	face(b, P0)
	bst.moment_charge = bst.role.moment.charge
	bst.use_moment(RoleTools.eye(bb), X)
	var r: Object = CR.of(bb)
	if not check("T14: the bot's run started", r != null):
		return
	r.age = CR.WINDUP
	var lows := {}
	var under := 0
	var count := 0
	var same_ok := true
	for tier in TIERS:
		brain.difficulty = load("res://data/bots/%s.tres" % tier)
		var low := INF
		for n in 1000:
			brain.current_target = a
			brain.current_state = BotBrain.State.COMBAT
			brain._reaction_timer = 0.0
			r.flying = false
			r.gap = 0.0
			r.lunges_left = 3
			r.age = CR.WINDUP
			var before: int = r.lunges
			var ticks := -1
			for k in 120:
				brain._reaction_timer = maxf(0.0, brain._reaction_timer - TICK)
				CB.lunge(brain, X)
				if r.lunges > before:
					ticks = k
					break
			var s := ticks * TICK if ticks >= 0 else INF
			count += 1
			if s < REACTION_FLOOR_S - 0.0001:
				under += 1
			low = minf(low, s)
		lows[tier] = "%.3f s" % low
		# the same target again: the gap only (no new reaction)
		r.flying = false
		r.gap = 0.0
		var before2: int = r.lunges
		brain._reaction_timer = 0.0
		CB.lunge(brain, X)
		same_ok = same_ok and r.lunges == before2 + 1
	check("T14: bot B1 in the run: each NEW lock target waits the reaction time, never under %.2f s (%d acquisitions, 1,000 a tier); the same target again lunges at once (the gap only)" % [REACTION_FLOOR_S, count],
		under == 0 and count == 4000 and same_ok, "under the floor %d; the quickest a tier %s; same target at once %s" % [under, lows, same_ok])
	r.flying = false
	CR.finish(bst)

## T15: the triggers
func trigger_cases(bb: BaseCharacter, bst: RoleState, brain: BotBrain) -> void:
	CR.finish(bst)
	clear_moments()
	park_all()
	bb.global_position = P0
	face(bb, P0 + X)
	brain.difficulty = load("res://data/bots/normal.tres")
	brain.current_state = BotBrain.State.NAVIGATE
	brain.current_target = null
	brain.target_flag = null
	bst.set_meta(CB.HELD, 0.0)
	var f1: BaseCharacter = v[&"lookout"]
	var f2: BaseCharacter = v[&"boarder"]
	revive(f1)
	revive(f2)
	var why := {}
	f1.global_position = Vector3(6, 0, 0)
	face(f1, P0)
	why["one foe at 6 m"] = CB.trigger(brain, bst)
	f2.global_position = Vector3(12, 0, 8)
	why["hunt"] = CB.trigger(brain, bst)
	f2.global_position = Vector3(300, 0, -300)
	bst.set_meta(CB.HELD, MomentBot.HOLD_SECONDS)
	why["held"] = CB.trigger(brain, bst)
	bst.set_meta(CB.HELD, 0.0)
	var cp := (load("res://scenes/environment/capture_point.tscn") as PackedScene).instantiate() as CapturePoint
	root.add_child(cp)
	cp.set_process(false)
	cp.set_physics_process(false)
	cp.global_position = P0
	cp.is_contested = true
	brain.current_state = BotBrain.State.HOLD_ZONE
	brain.target_flag = cp
	why["flag"] = CB.trigger(brain, bst)
	brain.current_state = BotBrain.State.NAVIGATE
	brain.target_flag = null
	cp.free()
	f1.global_position = Vector3(10, 0, 0)
	board.mark(f1, bb.team, 8.0, mate)
	mate.global_position = Vector3(0, 0, 5)
	var call := BigMoment.open(mate, &"boarding_party", mate.global_position, 15.0, 0.8, 8.0)
	why["answer"] = CB.trigger(brain, bst)
	call.free()
	board.marks.erase(f1)
	board.spots.erase(f1)
	park_all()
	var want := {"one foe at 6 m": &"", "hunt": &"hunt", "held": &"held", "flag": &"flag", "answer": &"answer"}
	check("T15: the bot's run fires only on hunt / flag / answer / held, never with no prey and fewer than 2 foes known",
		why == want, "got %s" % [why])

## T16: a bot's run keeps the human's fair death (20 s clock); clock_all (MAIN'S RULINGS): a HUMAN's run is never limited
func clock_case(bb: BaseCharacter, bst: RoleState, brain: BotBrain) -> void:
	park_all()
	clear_moments()
	human.remove_meta(DeadeyeBot.HUMAN_STAB_AT)
	revive(human)
	bb.global_position = P0
	face(bb, P0 + X)
	bst.moment_charge = bst.role.moment.charge
	bst.use_moment(RoleTools.eye(bb), X)
	step([bst], 60)
	var place_human := func() -> void:
		bb.global_position = P0
		human.global_position = Vector3(4, 0, 0)
		face(human, Vector3(20, 0, 0)) # his back to the bot
		brain.current_target = human
		brain.current_state = BotBrain.State.COMBAT
		brain._reaction_timer = 0.0
	var wait_gap := func() -> void:
		for i in 40:
			var r0: Object = CR.of(bb)
			if r0 == null or r0.gap <= 0.0:
				return
			step([bst])
	var t0: float = board.clock
	place_human.call()
	CB.lunge(brain, X)
	fly(bst)
	var ko0 := human.health_component.is_dead
	revive(human)
	wait_gap.call()
	board.clock = t0 + 10.0
	place_human.call()
	var held0: int = CB.held_for_human
	var r: Object = CR.of(bb)
	var lunges0: int = r.lunges if r else -1
	CB.lunge(brain, X)
	var held: bool = CB.held_for_human == held0 + 1 and r != null and r.lunges == lunges0
	var ko10 := human.health_component.is_dead
	if not held:
		fly(bst)
		ko10 = human.health_component.is_dead
	else:
		CR.press(bb, X) # forced: the arrival still keeps the clock
		fly(bst)
		ko10 = human.health_component.is_dead
	var dmg10 := human.health_component.max_hp - human.health_component.current_hp
	revive(human)
	wait_gap.call()
	board.clock = t0 + 20.0
	place_human.call()
	CB.lunge(brain, X)
	fly(bst)
	var ko20 := human.health_component.is_dead
	revive(human)
	board.clock = t0
	check("T16: the human's fair death holds in a bot's run: a back KO, then 10 s later the bot holds its lunge (and a forced one lands as a front 60), 20 s after the first a KO again",
		ko0 and held and not ko10 and is_equal_approx(dmg10, 60.0) and ko20, "KO at 0 s %s; at 10 s held %s, KO %s (damage %.0f); KO at 20 s %s" % [ko0, held, ko10, dmg10, ko20])
	CR.finish(bst)
	human.remove_meta(DeadeyeBot.HUMAN_STAB_AT)
	human.remove_meta(DeadeyeBot.HUMAN_STABS)

## MAIN'S RULINGS (the design owner 12-03): the 20 s clock limits BOT attackers only; a human's run back-KOs two foes inside 20 s
func human_cases() -> void:
	park_all()
	BotTag.set_human(corsair, true)
	corsair.remove_meta(&"cutlass_plant_stab_at")
	var t0: float = board.clock
	fresh_run()
	revive(human)
	var lone: BaseCharacter = v[&"cook"]
	revive(lone)
	var first: Dictionary = lunge_at(human, true)
	var r: Object = CR.of(corsair)
	while r != null and r.gap > 0.0:
		step([cst])
	var second: Dictionary = lunge_at(lone, true)
	var same_run: bool = CR.of(corsair) == r and r != null
	check("the design owner 12-03: a HUMAN's run is never held by the 20 s clock: two back lunges in one run (clock unchanged) KO a human foe and a bot foe",
		first.dead and second.dead and same_run and board.clock == t0, "human foe KO %s, bot foe KO %s, one run %s, clock +%.1f s" % [first.dead, second.dead, same_run, board.clock - t0])
	revive(human)
	revive(lone)
	human.remove_meta(DeadeyeBot.HUMAN_STAB_AT)
	BotTag.set_human(corsair, false)
	corsair.remove_meta(&"cutlass_plant_stab_at")

## T17: a bot victim hears the call within 20 m and faces the caller after its reaction time
func face_cases(rb: BaseCharacter, rbrain: BotBrain) -> void:
	park_all()
	clear_moments()
	rbrain.difficulty = load("res://data/bots/normal.tres")
	rbrain.current_state = BotBrain.State.NAVIGATE
	rbrain.current_target = null
	var react: float = (rbrain.difficulty.reaction_time.x + rbrain.difficulty.reaction_time.y) * 0.5
	var out := {}
	for metres in [10.0, 25.0]:
		rb.remove_meta(CB.HEARD)
		rb.global_position = Vector3(metres, 0, 0)
		face(rb, Vector3(metres + 10.0, 0, 0)) # his back to the call
		var yaw0 := rb.rotation.y
		fresh_run(false)
		var call_at := corsair.global_position
		var turned_at := -1.0
		for k in 26 + 60:
			CB.face_run(rbrain, TICK)
			if turned_at < 0.0 and absf(angle_difference(rb.rotation.y, yaw0)) > 0.001:
				turned_at = k * TICK
		var to := (call_at - rb.global_position)
		to.y = 0.0
		var fwd := -rb.global_basis.z
		fwd.y = 0.0
		var off := rad_to_deg(fwd.normalized().angle_to(to.normalized()))
		out[metres] = [turned_at, off]
		CR.finish(cst)
	var t10: float = out[10.0][0]
	check("T17: a bot 10 m off hears the call and turns to face it after its reaction time (mean %.2f s), within 20 deg by +60 ticks; a bot 25 m off never turns" % react,
		t10 >= react - 0.0005 and float(out[10.0][1]) <= 20.0 and float(out[25.0][0]) < 0.0,
		"10 m: turned at %.3f s, %.1f deg off the call; 25 m: turned at %.3f s" % [t10, float(out[10.0][1]), float(out[25.0][0])])
	park_all()
