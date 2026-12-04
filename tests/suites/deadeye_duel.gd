extends "res://tests/suites/role_matrix.gd"
# Lane deadeye: the Corsair's duel bars (main's ruling D-10, the hunter version of 19:51). A Corsair (80 health, the
# charged Long Rifle, the Stealth and the knife) against a Boarder (125 health, 1.1x pace) who runs straight at him
# over open ground and stops at STOP_M. Feature arms' duel harness (role_matrix: the frozen reference bot aim, both act
# every tick in a random order, a draw is half to each). The Corsair plays the BOT's rules, called from the real files
# (DeadeyeBot.is_prey / stab, Knife.press, the Stealth through RoleState.use_gadget, KitAbilities.step each tick):
#   hunter  prey (DeadeyeBot.is_prey: within HUNT_WITHIN_M, alone or turned away) and E ready: the Stealth; in it he
#           runs in at the run pace x 1.2 and holds his fire; a foe in the knife's reach is stabbed (a lunge out of the
#           Stealth); else he shoots: beyond CHARGE_BEYOND_M the full charge at the head (D-18), nearer the duel
#           rule's weapon pick fired as fast as it goes.
#   nocloak the same without the knife and the Stealth (the reference: what the hunter half adds).
# The Boarder faces him the whole duel, so every stab here is a FRONT stab (60): a back stab is not in this test.
#   near    starts 1-8 m:   the Corsair wins 0.45 to 0.60
#   middle  starts 15-25 m: may fall to 0.35 (the trade): bar 0.35 or more, the number printed
#   far     starts 35-50 m: 0.60 or more
# n = 400 a band and rule: the noise of a share p is sqrt(p (1 - p) / n), 2.5 points at most; printed with each share.

const CHARGE := "res://scripts/roles/rifle_charge.gd"
const DBOT := "res://scripts/roles/deadeye_bot.gd"
const KNIFE := "res://scripts/roles/kit/knife.gd"
const SLIP := "res://scripts/roles/kit/slip_away.gd"
const NEAR := Vector2(1.0, 8.0)
const MIDDLE := Vector2(15.0, 25.0)
const FAR := Vector2(35.0, 50.0)
const DUEL_BANDS := {"near": NEAR, "middle": MIDDLE, "far": FAR}
const BAR_NEAR := Vector2(0.45, 0.60)
const BAR_MIDDLE := 0.35
const BAR_FAR := 0.60
const STOP_M := 3.0 ## the Boarder stops closing here (inside the blunderbuss's full damage)
const CHARGE_BEYOND_M := 25.0 ## main's ruling D-18 (was 15 m in D-2)
const QUICK_UNDER_M := 15.0 ## nearer: the duel rule's weapon pick
const FIRE_RULES := ["nocloak", "hunter"]

var Charge: GDScript = null
var DB: GDScript = null
var KN: GDScript = null
var SA: GDScript = null
var head_sheet: BotDifficulty
var st: RoleState = null
var a: BaseCharacter = null
var b: BaseCharacter = null
var stabs := 0
var knife_kos := 0
var rifle_kos := 0
var cloaks := 0

func run() -> void:
	timeout_sec = 900.0
	n_duels = arg("n", 400)
	RC = load(ROLE_COMBAT)
	K = load(KEG)
	A = load(ARMS)
	R = load(RULES)
	Charge = load(CHARGE) as GDScript if ResourceLoader.exists(CHARGE) else null
	DB = load(DBOT) as GDScript if ResourceLoader.exists(DBOT) else null
	KN = load(KNIFE) as GDScript if ResourceLoader.exists(KNIFE) else null
	SA = load(SLIP) as GDScript if ResourceLoader.exists(SLIP) else null
	sheet = (load(FEEL) as GDScript).reference_bot_aim()
	head_sheet = sheet.duplicate() as BotDifficulty
	head_sheet.head_aim_chance = 1.0
	var has_hunt := DB != null and DB.has_method(&"stab") and DB.has_method(&"is_prey") and KN != null and SA != null
	check("the hunt's rules exist (DeadeyeBot.is_prey / stab, Knife, the Stealth) and the charge rule", has_hunt and Charge != null)
	if has_hunt and float(arg("hunt", 0.0)) > 0.0:
		DB.HUNT_WITHIN_M = float(arg("hunt", 0.0)) # a sweep: the hunt range of this run (no bar is checked then)
	if has_hunt:
		print("INFO the bot's hunt: HUNT_WITHIN_M %.0f, ALONE_M %.0f, CLOAK_AT_M %.0f; the knife %.1f m (lunge %.1f m), front %.0f; the Stealth %.0f s, unseen beyond %.0f m, pace x %.1f" % [
			DB.HUNT_WITHIN_M, DB.ALONE_M, DB.CLOAK_AT_M, KN.REACH_M, KN.LUNGE_REACH_M, KN.FRONT, SA.SECONDS, SA.HIDE_BEYOND_M, SA.PACE])
	var shares := {}
	var only_rules: String = arg("rules", "") # a sweep: `--rules=hunter --bands=near,middle` runs those only (no bar is checked then)
	var only_bands: String = arg("bands", "")
	for rule: String in FIRE_RULES:
		var seed_n := 93000 + FIRE_RULES.find(rule) * 3 * n_duels
		for band: String in DUEL_BANDS:
			if (only_rules != "" and not only_rules.split(",").has(rule)) or (only_bands != "" and not only_bands.split(",").has(band)):
				seed_n += n_duels
				continue
			var span: Vector2 = DUEL_BANDS[band]
			await new_pair() # a band starts on a new pair (see new_pair)
			stabs = 0
			knife_kos = 0
			rifle_kos = 0
			cloaks = 0
			var score := 0.0
			var secs := 0.0
			for k in n_duels:
				seed(seed_n)
				seed_n += 1
				var out := closing_duel(a, b, randf_range(span.x, span.y), rule == "hunter" and has_hunt)
				score += 0.5 + 0.5 * out.x
				secs += out.y
				if k % 25 == 24:
					await frames(1)
			var p := score / n_duels
			shares["%s %s" % [rule, band]] = p
			metric("corsair_vs_boarder_%s_%s" % [rule, band], p)
			var kos := knife_kos + rifle_kos
			print("INFO %-7s %-6s start %2.0f-%2.0f m: the Corsair wins %.3f +/- %.3f (n %d, a duel lasts %.1f s); his KOs: knife %d, gun %d (knife %.0f %%); %d Stealths, %d stabs" % [
				rule, band, span.x, span.y, p, sqrt(p * (1.0 - p) / n_duels), n_duels, secs / n_duels, knife_kos, rifle_kos, 100.0 * knife_kos / maxf(1.0, kos), cloaks, stabs])
	if only_rules != "" or only_bands != "":
		print("INFO a sweep (rules '%s', bands '%s'): the bars are not checked" % [only_rules, only_bands])
		a.queue_free()
		b.queue_free()
		await frames(2)
		return
	var ref := func(band: String) -> String: return "without the knife and the Stealth %.3f" % shares["nocloak " + band]
	check("D-10 near: from 1-8 m the Corsair (the bot's hunt) wins 0.45 to 0.60 against the Boarder", has_hunt and shares["hunter near"] >= BAR_NEAR.x and shares["hunter near"] <= BAR_NEAR.y,
		"%.3f (%s)" % [shares["hunter near"], ref.call("near")])
	check("D-10 middle: from 15-25 m the Corsair wins 0.35 or more (the trade may take it to 0.35-0.45)", has_hunt and shares["hunter middle"] >= BAR_MIDDLE,
		"%.3f (%s)" % [shares["hunter middle"], ref.call("middle")])
	check("D-10 far: from 35-50 m the Corsair wins 0.60 or more", has_hunt and shares["hunter far"] >= BAR_FAR,
		"%.3f (%s)" % [shares["hunter far"], ref.call("far")])
	a.queue_free()
	b.queue_free()
	await frames(2)

## One duel that starts `d` metres apart: Vector2(1 the Corsair wins / -1 the Boarder wins / 0 a draw, its seconds)
func closing_duel(a: BaseCharacter, b: BaseCharacter, d: float, hunter: bool) -> Vector2:
	place_pair(a, b, d)
	var held := {a: &"", b: &""}
	var wa := arm(a, &"lookout", RC.LONG_RIFLE)
	var wb := arm(b, &"boarder", pick(&"boarder", d, RC.TABLE[&"lookout"].health))
	held[a] = RC.LONG_RIFLE
	held[b] = wb.get_meta(A.ID_META)
	a.set_meta(&"rifle_charge", 0.0)
	clear_kegs()
	st.cloak_left = 0.0
	st.gadget_cooldown = 0.0
	st.set(&"stab_left", 0.0)
	st.set(&"lunge_push", Vector3.ZERO)
	var pace: float = BaseCharacter.RUN_SPEED * RC.TABLE[&"boarder"].move
	for f in int(DUEL_LIMIT_S * 60.0):
		var t := f * TICK
		KitAbilities.step(st, TICK) # the Stealth's clock, the knife's wait, a lunge in flight
		var now := a.global_position.distance_to(b.global_position)
		var cloaked: bool = hunter and SA.cloaked(a)
		if cloaked: # the hunt's run in (DeadeyeBot.hunt: toward the foe at the run pace, x 1.2 in the Stealth)
			a.global_position.x += minf(BaseCharacter.RUN_SPEED * SA.PACE * TICK, maxf(0.0, now - 1.0))
			now = a.global_position.distance_to(b.global_position)
		if now > STOP_M:
			b.global_position.x = a.global_position.x + maxf(STOP_M, now - pace * TICK)
			now = a.global_position.distance_to(b.global_position)
		a.rotation.y = yaw_towards(a.global_position, b.global_position)
		swap_to(b, wb, pick(&"boarder", now, RC.TABLE[&"lookout"].health), held)
		var near_rule := now <= QUICK_UNDER_M
		if not cloaked:
			swap_to(a, wa, pick(&"lookout", now, RC.TABLE[&"boarder"].health) if near_rule else RC.LONG_RIFLE, held)
		var order := [0, 1] if randf() < 0.5 else [1, 0]
		for who: int in order:
			if who == 0:
				corsair_act(a, b, wa, t, now, hunter)
			elif SA == null or not SA.hidden_from(a, b.global_position):
				act(b, a, wb, t)
		if a.health_component.is_dead or b.health_component.is_dead:
			var da := a.health_component.is_dead
			return Vector2(0 if da and b.health_component.is_dead else (-1 if da else 1), t)
	return Vector2(0, DUEL_LIMIT_S)

func swap_to(u: BaseCharacter, w: WeaponBase, id: StringName, held: Dictionary) -> void:
	if held[u] != id:
		held[u] = id
		A.equip(w, id) # a fresh magazine, as a drawn weapon has

## One tick of the Corsair: the knife first (in reach), then the Stealth on prey, then the gun (held in the Stealth)
func corsair_act(me: BaseCharacter, foe: BaseCharacter, w: WeaponBase, t: float, now: float, hunter: bool) -> void:
	w.process_weapon(TICK, true)
	if Charge:
		Charge.step(me, true, TICK)
	if me.health_component.is_dead or foe.health_component.is_dead:
		return
	var origin := me.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	if hunter:
		var toward := foe.global_position - me.global_position
		var hit: Dictionary = DB.stab(me, foe, Vector3(toward.x, 0.0, toward.z).normalized())
		if not hit.is_empty():
			stabs += 1
			if foe.health_component.is_dead:
				knife_kos += 1
			return
		if not SA.cloaked(me) and st.gadget_ready_in() <= 0.0 and DB.is_prey(me, foe):
			if st.use_gadget(origin, (foe.global_position - me.global_position).normalized()):
				cloaks += 1
		if SA.cloaked(me):
			return # a round would end the Stealth (DeadeyeBot.hunt holds the fire)
	if not w.can_fire():
		return
	var zoomed := w.stats.zoom > 1.0
	if zoomed and t < w.stats.aim_time_s:
		return
	var full: bool = now > CHARGE_BEYOND_M and Charge != null and Charge.is_rifle(w)
	if full and Charge.of(me) < 1.0:
		return
	var aim := BotBrain.sample_aim_point(foe, head_sheet if full else sheet)
	w.fire(origin, (aim - origin).normalized(), false, me, w.stats.ads_spread_scale if zoomed else 1.0)
	if foe.health_component.is_dead:
		rifle_kos += 1

## A band starts on a new pair of units and a new RoleState. The pair kept something a band leaves behind (not the RoleState's clocks,
## the weapons' sim tick, the rifle charge's shot tick, the bodies' layers, nor the health's flags: each was reset alone on GitHub and
## changed nothing; a new pair did): the same far band read 0.615 played alone and 0.593 played after the middle band (2026-12-03).
## A new pair makes every band read the same in any order and with `bands=`.
func new_pair() -> void:
	if a != null:
		a.queue_free()
		b.queue_free()
		await frames(2)
	a = lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	b = lone_character(BaseCharacter.Team.RED, Vector3(15, 0, 0))
	await frames(3)
	st = Roles.assign(a, &"lookout")
	st.set_physics_process(false) # KitAbilities.step runs once a duel tick, below
