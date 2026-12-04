extends "res://tests/lib/test_case.gd"
# Team levels and perks (GAME_DESIGN 6, milestone M6), everything that does not need whole matches:
#   1. the table (lane perkpick: each unit its own pick): 11 cards, 3 general and 8 role cards (one minor and one major
#      a role), minors one number by 15 % or less, majors an ability behaving differently, never raw damage, the bots'
#      order names each general card and "role" once
#   2. the all-head rule across the whole perk table: no perk set makes any weapon's all-head time shorter than it is
#      without perks (stat sheet and measured, the Blazing Barrel's burn counted); the absolute numbers are metrics
#   3. duel TTK at level 3 against level 1 on the frozen reference bot sheet (combat_feel.gd): in 1.8-2.4 s, for every
#      level-3 perk set, both ways round
#   4. the XP bar: the trickle floor, the rubber band, never two levels behind, XP from kills, assists and flags
#   5. the pick: each unit's own offer of two, a bot picks at once, a human's one tap (a card or the keys 3 / 4), the
#      timeout takes the default; a perk is on its holder only, also after a respawn; each kept perk staged doing its job
#      (the new role cards are perkpick.gd's, the bytes per seat perkpick_net.gd's)
#   6. the HUD's crew bar (its own node, clear of the other HUD blocks), the commander's seam, perks=off
#   7. the causal perk gate's result on file (tools/perks_gate.sh) was made with this perk table and passed
# The new classes are reached by path, so this file also runs on a build without them and fails there line by line.
# The whole-match numbers (the causal gate, the gap share, the level clock) are tools/perks_gate.sh's.

const CF := preload("res://tests/suites/combat_feel.gd")
const TRIALS := 60
const TL_PATH := "res://scripts/perks/team_levels.gd"
const PT_PATH := "res://scripts/perks/perk_table.gd"
const UP_PATH := "res://scripts/perks/unit_perks.gd"
const MINOR_BAR := 0.15 ## main's ruling P-2 (2026-12-03)
const TABLE_PATH := "res://data/perks/perk_table.tres"
const RESULT_PATH := "res://tests/perks_gate_result.json"
const BLUE := BaseCharacter.Team.BLUE
const RED := BaseCharacter.Team.RED

var TL: Script = null
var PT: Script = null
var UP: Script = null
var table: Resource = null

func run() -> void:
	timeout_sec = 400.0
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	TL = load(TL_PATH) if ResourceLoader.exists(TL_PATH) else null
	PT = load(PT_PATH) if ResourceLoader.exists(PT_PATH) else null
	table = load(TABLE_PATH) if ResourceLoader.exists(TABLE_PATH) else null
	UP = load(UP_PATH) if ResourceLoader.exists(UP_PATH) else null
	if not check("the perk code and table exist (scripts/perks/team_levels.gd, perk_table.gd, data/perks/perk_table.tres)",
			TL != null and PT != null and table != null, "team_levels %s, perk_table %s, table %s" % [TL != null, PT != null, table != null]):
		for label in ["the table: 11 cards, 3 general and 8 role cards", "the all-head rule across the perk table", "duel TTK at level 3 against level 1",
				"the XP bar: floor, rubber band, never two levels behind", "the pick: offers, bots, one tap, timeout", "the HUD's crew bar",
				"the commander's seam", "the causal perk gate's result on file"]:
			check(label, false, "no perk system on this build")
		return
	_table_rules()
	await _ttk_rules()
	await _xp_bar()
	await _picks()
	await _behaviours()
	await _hud_and_seams()
	_gate_on_file()

# ---- 1. the table ------------------------------------------------------------------------------

func perks() -> Array:
	return table.get("perks")

func of_tier(tier: int) -> Array:
	return perks().filter(func(p) -> bool: return p.tier == tier)

## The perk sets whose effect on a weapon is worth measuring: none, each general minor, a general minor with the general
## major, and EVERY role card at once (more than any unit can hold: a role card changes no weapon number, so this set
## must measure like no perks at all)
func perk_sets() -> Array:
	var general: Array = perks().filter(func(p) -> bool: return p.pool == PerkDef.Pool.GENERAL)
	var sets: Array = [[]]
	for minor in general.filter(func(p) -> bool: return p.tier == 2):
		sets.append([minor])
		for major in general.filter(func(p) -> bool: return p.tier == 3):
			sets.append([minor, major])
	sets.append(perks().filter(func(p) -> bool: return p.pool == PerkDef.Pool.ROLE))
	return sets

func names(perk_set: Array) -> String:
	return "+".join(perk_set.map(func(p) -> String: return String(p.id))) if not perk_set.is_empty() else "no perks"

func _table_rules() -> void:
	var minors := of_tier(2)
	var majors := of_tier(3)
	var general: Array = perks().filter(func(p) -> bool: return p.pool == PerkDef.Pool.GENERAL)
	var by_role := {}
	for rid in Roles.ORDER:
		by_role[rid] = perks().filter(func(p) -> bool: return p.pool == PerkDef.Pool.ROLE and p.role == rid).map(func(p) -> int: return p.tier)
	check("the table holds 11 cards: 3 general (2 minor, 1 major) and one minor + one major for each of the 4 roles (8 role cards)",
		perks().size() == 11 and general.size() == 3 and general.filter(func(p) -> bool: return p.tier == 2).size() == 2
		and Roles.ORDER.all(func(r) -> bool: return by_role[r].size() == 2 and by_role[r].has(2) and by_role[r].has(3)), "%d cards, general %d, by role %s" % [perks().size(), general.size(), str(by_role)])
	var bad := []
	for p in minors:
		var s: Dictionary = p.scales()
		var small: bool = s.values().all(func(v: float) -> bool: return absf(v - 1.0) <= MINOR_BAR + 1e-6)
		if not ((s.size() == 1 and small and p.behaviours().is_empty()) or (s.is_empty() and not p.behaviours().is_empty())):
			bad.append(p.id)
	check("every minor card changes one number by 15 %% or less, or adds one utility (%d minors; main's ruling P-2)" % minors.size(), bad.is_empty() and minors.size() == 6, str(bad))
	bad = []
	for p in majors:
		if p.behaviours().is_empty() or not p.scales().is_empty():
			bad.append(p.id)
	check("every major card changes how an ability behaves (no plain number; %d majors)" % majors.size(), bad.is_empty() and majors.size() == 5, str(bad))
	var ids := perks().map(func(p) -> String: return String(p.id))
	var order: Array = table.get("bot_order").get("default", [])
	var general_ids: Array = general.map(func(p) -> String: return String(p.id))
	check("the default-card order names every general card and \"role\" exactly once", order.size() == general_ids.size() + 1 and order.count("role") == 1 and general_ids.all(func(i: String) -> bool: return order.count(i) == 1), str(order))
	var unique := {}
	for i in ids:
		unique[i] = true
	check("card ids are unique and each card has a name and a card line (a role card's line resolved against its role)",
		unique.size() == ids.size() and perks().all(func(p) -> bool: return p.display_name != "" and p.text(Roles.def(p.role) if p.pool == PerkDef.Pool.ROLE else null).strip_edges() != ""))
	var weapon_touch: Array = perks().filter(func(p) -> bool: return p.pool == PerkDef.Pool.ROLE and (not is_equal_approx(p.reload_time_scale, 1.0) or p.refill_on_kill or p.bandage_holds_under_fire))
	check("no role card touches a weapon, and Iron Dressing is retired (out of the table)", weapon_touch.is_empty() and PT.by_id(&"iron_dressing") == null, str(weapon_touch.map(func(p) -> StringName: return p.id)))

# ---- 2. the all-head rule, 3. duel TTK ----------------------------------------------------------

# Trigger held until the victim dies (combat_feel.gd's kill_run). sheet = bot aim; null = perfect aim (head = at the head)
func kill_run(shooter: BaseCharacter, victim: BaseCharacter, weapon: WeaponBase, sheet: BotDifficulty, head: bool = false, burn: bool = false) -> Array:
	victim.health_component.reset()
	victim.burn_ticks_remaining = 0
	weapon.reset_state()
	var origin := shooter.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	for f in 900:
		weapon.process_weapon(TICK, true)
		if burn:
			victim.process_abilities_and_buffs(TICK)
			if victim.health_component.is_dead:
				return [f / 60.0]
		if weapon.can_fire():
			var aim := victim.global_position + Vector3(0, victim.head_height if head else victim.aim_height, 0)
			if sheet:
				aim = BotBrain.sample_aim_point(victim, sheet)
			var hp0: float = victim.health_component.current_hp
			var r: Dictionary = weapon.fire(origin, (aim - origin).normalized(), burn, shooter)
			if burn and victim.health_component.current_hp < hp0 and r.get("target") == victim:
				victim.apply_burn_debuff(shooter)
			if victim.health_component.is_dead:
				return [f / 60.0]
	return [-1.0]

## The stat-sheet all-head time of a weapon, with and without the burn (combat_feel.gd's arithmetic)
static func sheet_all_head(stats: WeaponStats) -> Vector2:
	var heads := ceilf(100.0 / stats.damage_head)
	var plain := (heads - 1.0) / stats.fire_rate
	var burn_hit := BaseCharacter.BURN_DAMAGE_PER_SEC * BaseCharacter.BURN_TICK_INTERVAL
	var hp := 100.0
	var t := 0.0
	var next_round := 0.0
	var next_tick := BaseCharacter.BURN_TICK_INTERVAL
	var ticks := 0
	while hp > 0.0:
		if next_tick < next_round and ticks < BaseCharacter.BURN_TICKS:
			t = next_tick
			hp -= burn_hit
			next_tick += BaseCharacter.BURN_TICK_INTERVAL
			ticks += 1
		else:
			t = next_round
			hp -= stats.damage_head
			next_round += 1.0 / stats.fire_rate
	return Vector2(plain, t)

func _ttk_rules() -> void:
	var shooter := lone_character(BLUE, Vector3(0, 0, 0))
	var victim := lone_character(RED, Vector3(15, 0, 0))
	victim.rotation.y = yaw_towards(victim.global_position, shooter.global_position)
	await frames(3)
	for unit: BaseCharacter in [shooter, victim]:
		for w in unit.weapons:
			(w.get_node("FX") as WeaponFX).enabled = false
	var fixed := ["damage_torso", "damage_head", "fire_rate", "magazine_size", "base_spread_deg", "max_spread_deg", "bloom_shots", "first_shot_pause_s"]
	var before := {}
	for w in shooter.weapons:
		before[w.weapon_name] = fixed.map(func(k: String): return w.stats.get(k))
	var raw := []
	# all-head: stat sheet and measured, every perk set, every weapon
	var base_all := {}
	var worst := {}
	var shorter := []
	for perk_set in perk_sets():
		PT.apply_to_unit(shooter, perk_set)
		for w: WeaponBase in shooter.weapons:
			if fixed.map(func(k: String): return w.stats.get(k)) != before[w.weapon_name] or shooter.health_component.max_hp != 100.0:
				raw.append("%s on %s" % [names(perk_set), w.weapon_name])
			var sheet := sheet_all_head(w.stats)
			var saved := [w.stats.base_spread_deg, w.stats.max_spread_deg]
			w.stats.base_spread_deg = 0.0
			w.stats.max_spread_deg = 0.0
			var measured := INF
			for burn in [false, true]:
				var r: Array = kill_run(shooter, victim, w, null, true, burn)
				if r[0] >= 0.0:
					measured = minf(measured, r[0])
			w.stats.base_spread_deg = saved[0]
			w.stats.max_spread_deg = saved[1]
			var fastest := minf(minf(sheet.x, sheet.y), measured)
			if perk_set.is_empty():
				base_all[w.weapon_name] = fastest
				worst[w.weapon_name] = fastest
			else:
				worst[w.weapon_name] = minf(worst[w.weapon_name], fastest)
				if fastest < base_all[w.weapon_name] - 1e-6:
					shorter.append("%s %s %.3f s" % [names(perk_set), w.weapon_name, fastest])
	PT.apply_to_unit(shooter, [])
	check("no perk is raw damage: damage, fire rate, magazine, spread and health are the same under every perk set", raw.is_empty(), str(raw))
	var numbers := []
	for wname: String in base_all:
		metric("%s_all_head_s_no_perks" % wname.to_snake_case(), base_all[wname])
		metric("%s_all_head_s_fastest_perk_set" % wname.to_snake_case(), worst[wname])
		numbers.append("%s %.3f s without perks, %.3f s at the fastest perk set" % [wname, base_all[wname], worst[wname]])
	check("the all-head rule across the perk table (%d perk sets x %d weapons): no perk set makes a weapon's all-head time shorter than it is without perks" % [perk_sets().size(), base_all.size()],
		shorter.is_empty() and base_all.size() >= 2, "; ".join(numbers) + ("; shorter: " + str(shorter) if not shorter.is_empty() else ""))
	for wname: String in base_all:
		if base_all[wname] < 0.55 - 1e-6:
			known_issue("%s: all-head %.2f s is under the 0.55 s floor without any perk (GAME_DESIGN 7.1; the SMG balance pass is M5, not M6)" % [wname, base_all[wname]])

	# duel TTK on the frozen reference sheet: level 3 against level 1, both ways round, every level-3 set
	var sheet_aim: BotDifficulty = CF.reference_bot_aim()
	var smg_s: WeaponBase = shooter.weapons[0]
	var out_of_band := []
	var lo := INF
	var hi := 0.0
	var median_l1 := 0.0
	for perk_set in perk_sets().filter(func(s: Array) -> bool: return s.size() != 1):
		for way in ["level 3 shoots level 1", "level 1 shoots level 3"]:
			PT.apply_to_unit(shooter, perk_set if way.begins_with("level 3") else [])
			PT.apply_to_unit(victim, [] if way.begins_with("level 3") else perk_set)
			seed(77) # the same draws for every set: a difference comes from the perks alone
			var times: Array = []
			for i in TRIALS:
				var r: Array = kill_run(shooter, victim, smg_s, sheet_aim)
				if r[0] >= 0.0:
					times.append(r[0])
			times.sort()
			var med := percentile(times, 0.5)
			if perk_set.is_empty():
				median_l1 = med
			lo = minf(lo, med)
			hi = maxf(hi, med)
			if med < 1.8 or med > 2.4 or times.size() < TRIALS * 0.9:
				out_of_band.append("%s (%s): %.2f s" % [names(perk_set), way, med])
			if perk_set.is_empty():
				break
	PT.apply_to_unit(shooter, [])
	PT.apply_to_unit(victim, [])
	metric("duel_ttk_median_level1_s", median_l1)
	metric("duel_ttk_median_level3_min_s", lo)
	metric("duel_ttk_median_level3_max_s", hi)
	check("duel TTK at level 3 against level 1 (frozen reference sheet, SMG, 15 m, median of %d): in 1.8-2.4 s for every level-3 perk set, both ways round" % TRIALS,
		out_of_band.is_empty() and lo < INF, "level 1 vs 1 %.2f s; level-3 sets %.2f..%.2f s; out: %s" % [median_l1, lo, hi, str(out_of_band)])
	shooter.queue_free()
	victim.queue_free()
	await frames(2)

# ---- 4. the XP bar -----------------------------------------------------------------------------

func levels() -> Node:
	return main_node.get_node_or_null("TeamLevels") if main_node else null

## Moves the match clock to `t` and lets one physics frame run (the frozen match: nobody moves, the flags are off)
func clock_to(t: float) -> void:
	gm.match_time = t
	await frames(1)

func _xp_bar() -> void:
	TL.set("mode_override", "on")
	await boot(5)
	await freeze_ai()
	var tl := levels()
	if not check("a match has a TeamLevels node (wired from Main)", tl != null):
		return
	tl.set_physics_process(true)
	var lvl_seen := []
	tl.leveled.connect(func(team: int, lv: int) -> void: lvl_seen.append([team, lv]))
	check("the match opens at level 1 for both crews with an empty bar", tl.level == [1, 1] and tl.earned == [0.0, 0.0], "%s %s" % [str(tl.level), str(tl.earned)])
	# the floor: zero kills, the trickle alone. (Red's bar is held at blue's: nobody earns anything here.)
	await clock_to(179.97)
	var before_floor: Array = tl.level.duplicate()
	await frames(3)
	var at2: Array = [tl.level_times[0][1], tl.level_times[1][1]]
	await clock_to(359.97)
	await frames(3)
	var at3: Array = [tl.level_times[0][2], tl.level_times[1][2]]
	check("the floor: with zero kills a crew reaches level 2 by 3:00 and level 3 by 6:00 (GAME_DESIGN 6)",
		before_floor == [1, 1] and at2.all(func(t: float) -> bool: return t >= 179.9 and t <= 180.05) and at3.all(func(t: float) -> bool: return t >= 359.9 and t <= 360.05),
		"level 2 at %s s, level 3 at %s s" % [str(at2), str(at3)])
	check("each crew level fires the commander's seam (TeamLevels.leveled) once", lvl_seen.size() == 4 and lvl_seen.has([0, 2]) and lvl_seen.has([1, 3]), str(lvl_seen))
	await unboot()

	await boot(6)
	await freeze_ai()
	tl = levels()
	tl.set_physics_process(true)
	await clock_to(10.0)
	check("the rubber band, level: even crews earn x1.0", is_equal_approx(tl.band(BLUE), 1.0) and is_equal_approx(tl.band(RED), 1.0))
	tl.earn(BLUE, 100.0) # blue to level 2
	await frames(1)
	var e0: Array = tl.earned.duplicate()
	tl.earn(RED, 10.0)
	tl.earn(BLUE, 10.0)
	check("the rubber band (GAME_DESIGN 6): the crew one level behind earns +50 %, the crew ahead -30 %",
		tl.level == [2, 1] and is_equal_approx(tl.earned[RED] - e0[RED], 15.0) and is_equal_approx(tl.earned[BLUE] - e0[BLUE], 7.0),
		"levels %s, red +%.2f, blue +%.2f for 10 earned each" % [str(tl.level), tl.earned[RED] - e0[RED], tl.earned[BLUE] - e0[BLUE]])
	tl.earned[BLUE] = 250.0 # blue straight to level 3 while red is still at 1
	await frames(1)
	check("never two levels behind: when the leader reaches level 3, a crew at level 1 is lifted to level 2 at once",
		tl.level == [3, 2] and tl.total_xp(RED) >= TL.LEVEL_XP[1] - 1e-3, "levels %s, red XP %.1f" % [str(tl.level), tl.total_xp(RED)])
	await unboot()

	# XP from the fight and the flags (frozen match: damage and flags staged by hand)
	await boot(7)
	await freeze_ai()
	tl = levels()
	tl.set_physics_process(false) # (no trickle step in between: earned XP only)
	var blues := team_units(BLUE)
	var reds := team_units(RED)
	var victim: BaseCharacter = reds[0]
	var e1: float = tl.earned[BLUE]
	victim.health_component.take_damage(30.0, false, blues[1])
	victim.health_component.take_damage(30.0, false, blues[2])
	victim.health_component.take_damage(80.0, false, blues[0])
	await frames(1)
	var got: float = tl.earned[BLUE] - e1
	check("a kill earns the killer's crew KILL_XP and each other crewmate who hurt the victim ASSIST_XP (%.1f + 2 x %.1f)" % [TL.KILL_XP, TL.ASSIST_XP],
		is_equal_approx(got, TL.KILL_XP + 2.0 * TL.ASSIST_XP), "%.2f XP" % got)
	var e2: float = tl.earned[RED]
	var f: CapturePoint = flags()[0]
	f.ownership_changed.emit(CapturePoint.OwnerTeam.RED, CapturePoint.OwnerTeam.NEUTRAL)
	check("a flag taken earns the crew CAPTURE_XP (%.1f)" % TL.CAPTURE_XP, is_equal_approx(tl.earned[RED] - e2, TL.CAPTURE_XP), "%.2f" % (tl.earned[RED] - e2))
	f.current_owner = CapturePoint.OwnerTeam.RED
	var e3: float = tl.earned[RED]
	tl.set_physics_process(true)
	await frames(60)
	tl.set_physics_process(false)
	check("a held flag earns its crew HOLD_XP_PER_FLAG_S (%.2f a second; the trickle is not in earned XP)" % TL.HOLD_XP_PER_FLAG_S,
		absf(tl.earned[RED] - e3 - TL.HOLD_XP_PER_FLAG_S) < 0.002, "%.4f in 1 s" % (tl.earned[RED] - e3))
	await unboot()
	TL.set("mode_override", "")

# ---- 5. the pick ------------------------------------------------------------------------------

## The cards a unit holds now (its choices, the role card resolved against its role)
func held(unit: BaseCharacter) -> Array:
	return UP.cards(unit)

func _picks() -> void:
	TL.set("mode_override", "on")
	await boot(8) # the player stands on blue: its own pick waits for a tap; every other unit is a bot and picks at once
	await freeze_ai()
	var tl := levels()
	tl.set_physics_process(true)
	var offers := []
	var picked := []
	tl.offer_made.connect(func(unit: BaseCharacter, lv: int, offer: Array, human: bool) -> void: offers.append([unit, lv, offer.duplicate(), human]))
	tl.perk_picked.connect(func(unit: BaseCharacter, perk: Resource, by_timeout: bool) -> void: picked.append([unit, perk, by_timeout]))
	tl.earned[RED] = 100.0
	await frames(1)
	var red_units := team_units(RED)
	var red_offers := offers.filter(func(o: Array) -> bool: return o[0].team == RED)
	var own_ok: bool = red_offers.all(func(o: Array) -> bool:
		return o[2].size() == 2 and o[2].all(func(p) -> bool: return p.tier == 2) and o[2][0].pool == 0 and o[2][1].pool == 1 and o[2][1].role == Roles.of(o[0]).id)
	check("level 2 offers each red unit its own two minor cards: a general one and one of its own role (%d offers for %d units)" % [red_offers.size(), red_units.size()],
		red_offers.size() == red_units.size() and own_ok, "; ".join(red_offers.slice(0, 3).map(func(o: Array) -> String: return "%s %s" % [Roles.of(o[0]).id, ids_of(o[2])])))
	var own_pick: bool = picked.all(func(pk: Array) -> bool: return not pk[2] and red_offers.any(func(o: Array) -> bool: return o[0] == pk[0] and (o[2] as Array).has(pk[1])))
	check("a bot picks at once, one card of its own offer (%d picks, none by timeout)" % picked.size(), picked.size() == red_units.size() and own_pick, ids_of(picked.map(func(pk: Array) -> Resource: return pk[1])))
	var reload_bad := red_units.filter(func(u: BaseCharacter) -> bool: return not is_equal_approx(u.weapons[0].stats.reload_time, float(u.weapons[0].stats.get_meta(&"perk_base_reload_time", 1.8)) * UP.scale(u, "reload_time_scale")))
	var qh_count := red_units.filter(func(u: BaseCharacter) -> bool: return UP.scale(u, "reload_time_scale") < 1.0).size()
	metric("quick_hands_holders_red", qh_count)
	check("a pick is on its holder only: every red unit reloads in its base time x its own Quick Hands scale (%d of %d hold it)" % [qh_count, red_units.size()], reload_bad.is_empty(), "%d units off" % reload_bad.size())

	var bar: Node = main_node.get_node_or_null("HUD/PerkBar")
	var me: BaseCharacter = bar.me if bar else null
	tl.earned[BLUE] = 100.0
	await frames(1)
	var mine := offers.filter(func(o: Array) -> bool: return o[0] == me)
	var mates := team_units(BLUE).filter(func(u: BaseCharacter) -> bool: return u != me)
	check("the player's own pick waits (cards up, nothing held) while its %d blue mates, bots, picked at once" % mates.size(),
		mine.size() == 1 and mine[0][3] and held(me).is_empty() and bar != null and bar.cards_box.visible and mates.all(func(u: BaseCharacter) -> bool: return held(u).size() == 1),
		"player offers %d, holds %d, mates holding one: %d" % [mine.size(), held(me).size() if me else -1, mates.filter(func(u: BaseCharacter) -> bool: return held(u).size() == 1).size()])
	var card2: Resource = tl.offer_of(me)[1] if me and tl.offer_of(me).size() == 2 else null
	if bar:
		bar.tap(1)
	await frames(1)
	check("one tap on a card picks it, and the cards go away", card2 != null and held(me) == [card2] and not bar.cards_box.visible, ids_of(held(me)))

	# level 3: the key 4 picks the second card
	tl.earned[BLUE] = 200.0
	await frames(1)
	var key_card: Resource = tl.offer_of(me)[1] if me and tl.offer_of(me).size() == 2 else null
	check("level 3 offers the player two major cards: a general one and its role's", key_card != null and tl.offer_of(me).all(func(p) -> bool: return p.tier == 3) and tl.offer_of(me)[0].pool == 0 and key_card.pool == 1, ids_of(tl.offer_of(me)))
	var press := InputEventKey.new()
	press.physical_keycode = KEY_4
	press.keycode = KEY_4
	press.pressed = true
	Input.parse_input_event(press)
	await frames(2)
	var release := press.duplicate()
	release.pressed = false
	Input.parse_input_event(release)
	await frames(1)
	check("the key 4 picks the second card (one key press)", key_card != null and held(me).size() == 2 and held(me)[1] == key_card, ids_of(held(me)))
	await unboot()

	# the timeout: nobody taps
	await boot(9)
	await freeze_ai()
	tl = levels()
	tl.set_physics_process(true)
	picked.clear()
	tl.perk_picked.connect(func(unit: BaseCharacter, perk: Resource, by_timeout: bool) -> void: picked.append([unit, perk, by_timeout]))
	bar = main_node.get_node_or_null("HUD/PerkBar")
	me = bar.me if bar else null
	await clock_to(20.0)
	tl.earned[BLUE] = 100.0
	await frames(1)
	var default: Resource = tl.default_card(me)
	await clock_to(20.0 + TL.PICK_TIMEOUT_S - 0.1)
	var waited: bool = held(me).is_empty()
	await clock_to(20.0 + TL.PICK_TIMEOUT_S + 0.05)
	check("no tap: after PICK_TIMEOUT_S (%.0f s) the player's default card is taken" % TL.PICK_TIMEOUT_S,
		waited and default != null and held(me) == [default] and picked.any(func(p: Array) -> bool: return p[0] == me and p[2]), "%s by timeout, waited %s" % [ids_of(held(me)), str(waited)])
	# the human leaves the unit while its pick is open (online: the client dropped): the default at once
	tl.earned[BLUE] = 200.0
	await frames(1)
	var open_before: bool = tl.offer_of(me).size() == 2
	var default3: Resource = tl.default_card(me)
	tl.human_on_unit = func(_unit: BaseCharacter) -> bool: return false
	await frames(1)
	check("the human leaves while the unit's pick is open: the default card is taken at once, not after the timeout",
		open_before and held(me).size() == 2 and held(me)[1] == default3 and not picked.back()[2], ids_of(held(me)))
	await unboot()
	TL.set("mode_override", "")

func ids_of(cards: Array) -> String:
	return str(cards.map(func(p) -> String: return String(p.id) if p else "-"))

# ---- each perk doing its job ------------------------------------------------------------------

## A frozen match where every blue unit holds exactly `choices` ({tier: card id or UnitPerks.ROLE}), put on through the real path
func staged(choices: Dictionary) -> Node:
	TL.set("mode_override", "on")
	await boot(11)
	await freeze_ai()
	var tl := levels()
	for unit in team_units(BLUE):
		UP.set_choices(unit, choices)
		tl._apply(unit)
	TL.set("mode_override", "")
	return tl

func _behaviours() -> void:
	# Quick Hands: reload 10 % faster, also after a respawn
	var tl: Node = await staged({2: &"quick_hands"})
	var u: BaseCharacter = team_units(BLUE)[1]
	var r0: float = u.weapons[0].stats.reload_time
	u.health_component.take_damage(500.0, false, team_units(RED)[0])
	gm._respawn(u)
	await frames(1)
	check("Quick Hands: the crew's SMG reloads in 1.62 s (1.8 s x 0.9), also after a respawn; the other crew's in 1.8 s",
		is_equal_approx(r0, 1.62) and is_equal_approx(u.weapons[0].stats.reload_time, 1.62) and is_equal_approx(team_units(RED)[0].weapons[0].stats.reload_time, 1.8),
		"%.3f s, after respawn %.3f s" % [r0, u.weapons[0].stats.reload_time])
	await unboot()

	# Field Dressing: the bandage is ready 10 % sooner. Feature kits: the Field Bandage is the Cook's E (its kit cooldown)
	tl = await staged({2: UP.ROLE}) # the Cook's role card (assigned below)
	var cds := []
	for side in [BLUE, RED]:
		var cook: BaseCharacter = team_units(side)[1]
		var st: RoleState = Roles.assign(cook, &"cook")
		cook.health_component.take_damage(50.0, false, null)
		var used := st.use_gadget(cook.global_position, Vector3.FORWARD)
		cds.append([used and st.role.gadget.id == &"field_bandage" and cook.is_bandaging(), st.gadget_ready_in()])
	check("Field Dressing: the Cook's bandage (E) cooldown is 12.6 s (14 s x 0.9); the other crew's Cook's is 14 s",
		cds[0][0] and cds[1][0] and is_equal_approx(cds[0][1], 12.6) and is_equal_approx(cds[1][1], 14.0), "used %s/%s, %.2f s vs %.2f s" % [cds[0][0], cds[1][0], cds[0][1], cds[1][1]])
	await unboot()

	# Heave-Ho: a lone unit takes a neutral flag in 8 s / 1.1
	var took := {}
	for side in [BLUE, RED]:
		tl = await staged({2: &"heave_ho"})
		var flag_b: CapturePoint = flags()[1]
		for c in characters():
			place(c, Vector3(-60 + c.get_index() * 0.1, 0, 40))
		await frames(2)
		var runner: BaseCharacter = team_units(side)[1]
		flag_b.capture_progress = 0.0
		flag_b.current_owner = CapturePoint.OwnerTeam.NEUTRAL
		place(runner, flag_b.global_position + Vector3(1.0, 0.2, 0.0))
		flag_b.set_process(true)
		var n := 0
		while flag_b.current_owner == CapturePoint.OwnerTeam.NEUTRAL and n < 900:
			await physics_frame
			n += 1
		took[side] = n / 60.0
		await unboot()
	check("Heave-Ho: the crew's lone unit takes a flag in about 7.3 s (8 s / 1.1); the other crew's in 8 s",
		absf(took[BLUE] - 8.0 / 1.1) < 0.1 and absf(took[RED] - 8.0) < 0.1, "%.2f s vs %.2f s" % [took[BLUE], took[RED]])

	# Mess Kit (2026-11-26): the Cook's E heals itself and the NEAREST hurt mate within 6 m anyway; the
	# perk adds the SECOND-nearest hurt mate within the same 6 m (one heal range in the game), and no third. Mates at
	# 2 m (nearest), 5.5 m (second: beyond the old 5 m), 5.8 m (third) and 8 m (out of range).
	var mk := {}
	var dists := [2.0, 5.5, 5.8, 8.0]
	for choices in [{3: UP.ROLE}, {}]:
		tl = await staged(choices)
		var b := team_units(BLUE)
		if b.size() < 5:
			check("Mess Kit: a crew of 5 to stage the Cook and four mates", false, "%d units" % b.size())
			await unboot()
			return
		var crew := [1, 2, 3, 4, 0] # the Cook, then the mates at 2, 5.5, 5.8 and 8 m
		var cook_st: RoleState = Roles.assign(b[1], &"cook")
		place(b[1], Vector3(0, 0, 30))
		for k in 4:
			place(b[crew[k + 1]], Vector3(dists[k], 0, 30))
		for x: int in crew:
			b[x].health_component.take_damage(50.0, false, null)
		var used := cook_st.use_gadget(b[1].global_position, Vector3.FORWARD)
		for i in 200:
			for x: int in crew:
				b[x].process_abilities_and_buffs(TICK)
		# HP gained since the 50 damage (a role's max HP is 80 to 120: a gain reads the same on each)
		mk[choices.size()] = [used] + crew.map(func(x: int) -> float: return b[x].health_component.current_hp - (b[x].health_component.max_hp - 50.0))
		await unboot()
	var mw: Array = mk[1] # [used, HP gained by: cook, 2 m, 5.5 m, 5.8 m, 8 m]
	var mwo: Array = mk[0]
	var mk_detail := "HP gained with: cook %+.0f, 2 m %+.0f, 5.5 m %+.0f, 5.8 m %+.0f, 8 m %+.0f; without: cook %+.0f, 2 m %+.0f, 5.5 m %+.0f (used %s/%s)" % [
		mw[1], mw[2], mw[3], mw[4], mw[5], mwo[1], mwo[2], mwo[3], mw[0], mwo[0]]
	check("Mess Kit: both bandages ran (the Cook's E was used and healed the Cook and the nearest mate, 2 m)",
		mw[0] and mwo[0] and mw[1] >= 39.0 and mwo[1] >= 39.0 and mw[2] >= 39.0 and mwo[2] >= 39.0, mk_detail)
	check("Mess Kit: with the perk the Cook's E also heals the SECOND-nearest hurt mate (5.5 m, within the kit's 6 m)",
		mw[3] >= 39.0, mk_detail)
	check("Mess Kit: without the perk the second-nearest mate (5.5 m) is not healed",
		is_zero_approx(mwo[3]), mk_detail)
	check("Mess Kit: only the second mate - a third mate within 6 m (5.8 m) and one at 8 m stay hurt",
		is_zero_approx(mw[4]) and is_zero_approx(mw[5]), mk_detail)
	var mk_def: PerkDef = PT.by_id("mess_kit")
	check("Mess Kit: its range is the Cook kit's heal range (one heal range in the game)",
		is_equal_approx(mk_def.bandage_share_radius, KitAbilities.BANDAGE_MATE_RADIUS), "%.1f m vs %.1f m" % [mk_def.bandage_share_radius, KitAbilities.BANDAGE_MATE_RADIUS])

	# Fresh Powder: a kill refills the gun in the killer's hands
	tl = await staged({3: &"fresh_powder"})
	u = team_units(BLUE)[1]
	var w: WeaponBase = u.current_weapon
	w.current_ammo = 3
	team_units(RED)[0].health_component.take_damage(500.0, false, u)
	await frames(1)
	var red_k: BaseCharacter = team_units(RED)[1]
	red_k.current_weapon.current_ammo = 3
	team_units(BLUE)[2].health_component.take_damage(500.0, false, red_k)
	await frames(1)
	check("Fresh Powder: after a kill the killer's magazine is full (30); the other crew's killer still has 3",
		w.current_ammo == w.stats.magazine_size and red_k.current_weapon.current_ammo == 3, "%d vs %d" % [w.current_ammo, red_k.current_weapon.current_ammo])
	await unboot()

# ---- 6. HUD, seams, off -----------------------------------------------------------------------

func _hud_and_seams() -> void:
	TL.set("mode_override", "on")
	await boot(12)
	await freeze_ai()
	var tl := levels()
	tl.set_physics_process(true)
	await clock_to(90.0)
	await frames(2)
	var bar: Node = main_node.get_node_or_null("HUD/PerkBar")
	check("the crew bar is its own node under the HUD (HUD/PerkBar) and shows the crew's level and its fill",
		bar != null and "level 1" in bar.crew_label.text and absf(bar.bar.value - tl.bar_fill(BLUE)) < 0.01 and absf(tl.bar_fill(BLUE) - 0.5) < 0.01,
		"%s, fill %.2f" % [bar.crew_label.text if bar else "-", bar.bar.value if bar else -1.0])
	if bar:
		tl.earned[BLUE] = 100.0
		await frames(2)
		var hud: HUD = main_node.get_node("HUD")
		var blocks := []
		for name in ["TopBanner", "KillFeed", "BottomLeft", "BottomRight", "BottomCenter", "Announcer", "ZoneStatus", "RespawnLabel"]:
			var c := hud.get_node_or_null(name) as Control
			if c:
				blocks.append([name, c.get_global_rect()])
		var mm := hud.find_children("*", "Minimap", true, false)
		if not mm.is_empty():
			blocks.append(["Minimap", (mm[0] as Control).get_global_rect()])
		var overlaps := []
		var mine := {"crew block": bar.crew_rect(), "cards": bar.cards_rect()}
		for key: String in mine:
			for blk: Array in blocks:
				if (mine[key] as Rect2).intersects(blk[1]):
					overlaps.append("%s on %s" % [key, blk[0]])
		var canvas := Rect2(Vector2.ZERO, Vector2(1280, 720))
		check("the crew block and the pick cards stay on the 1280 x 720 canvas and clear of the HUD's blocks and the minimap",
			overlaps.is_empty() and canvas.encloses(bar.crew_rect()) and canvas.encloses(bar.cards_rect()) and blocks.size() >= 6,
			"crew %s, cards %s, overlaps %s" % [str(bar.crew_rect()), str(bar.cards_rect()), str(overlaps)])
	var answered := tl.get_signal_connection_list("leveled").filter(func(c: Dictionary) -> bool: return c.callable.get_object() is SquadCommand or c.callable.get_object() is ScriptedCommander)
	check("the commander's seam is open and unanswered in M6: nothing of the commander listens to TeamLevels.leveled (M8 answers)",
		tl.has_signal("leveled") and answered.is_empty(), "%d commander listeners" % answered.size())
	await unboot()

	await _net_checks()

	TL.set("mode_override", "off")
	await boot(12)
	check("perks=off: no TeamLevels and no crew bar in the match (the game before M6)",
		levels() == null and main_node.get_node_or_null("HUD/PerkBar") == null)
	await unboot()
	TL.set("mode_override", "")

# ---- online: the ids, the bytes, the client's copy ---------------------------------------------

func _net_checks() -> void:
	var PN: Script = load("res://scripts/perks/perk_net.gd") if ResourceLoader.exists("res://scripts/perks/perk_net.gd") else null
	if not check("the perks' network code exists (scripts/perks/perk_net.gd)", PN != null):
		return
	var taken := [NetProtocol.HELLO, NetProtocol.WELCOME, NetProtocol.REFUSED, NetProtocol.CMDS, NetProtocol.SNAP, NetProtocol.PING,
		NetProtocol.PONG, NetProtocol.ROSTER, NetProtocol.BYE, NetProtocol.EV_KILL, NetProtocol.EV_HIT, NetProtocol.EV_SHOT]
	var ids: Array = PN.ids()
	check("network ids: every id the perks use is in the lane's block 60-69 and no other packet or event has it",
		not ids.is_empty() and ids.all(func(i: int) -> bool: return i >= 60 and i <= 69 and not taken.has(i)), str(ids))
	# a staged server state: blue's seat 0 holds two general cards, seat 1 a role card, red's seat 2 has an open offer with 5.2 s left
	TL.set("mode_override", "on")
	await boot(13)
	await freeze_ai()
	var tl := levels()
	await clock_to(100.0)
	tl.set_physics_process(false) # a staged state: red's offer stays open (red has no human, so it would be picked at once)
	var b0: BaseCharacter = team_units(BLUE)[1]
	var b1: BaseCharacter = team_units(BLUE)[2]
	var r0: BaseCharacter = team_units(RED)[1]
	UP.set_choices(b0, {2: &"heave_ho", 3: &"fresh_powder"})
	UP.set_choices(b1, {2: UP.ROLE})
	tl.level[BLUE] = 3
	tl.level[RED] = 2
	tl.unit_offer[r0] = PT.by_id(&"quick_hands")
	tl.offer_level[RED] = 2
	tl.offer_deadline[RED] = gm.match_time + 5.2
	var seats := [b0, b1, r0]
	var e: Dictionary = PN.state_event(tl, seats)
	var kill := {"type": NetProtocol.EV_KILL, "id": 7, "victim": 2, "killer": 5, "headshot": true}
	var shot := {"type": NetProtocol.EV_SHOT, "shooter": 4, "surface": 1, "blazing": false, "to": Vector3(1, 2, 3), "normal": Vector3.UP}
	var buf := NetProtocol.writer()
	NetProtocol._put_events(buf, [kill, e, shot])
	var bytes := buf.data_array
	var back: Array = NetProtocol._get_events(NetProtocol.reader(bytes))
	var got: Dictionary = back[1] if back.size() == 3 else {}
	check("the crew state survives the bytes between a kill and a shot event: XP, levels, each seat's choices and open offer, and the clock come back (%d bytes)" % (bytes.size()),
		back.size() == 3 and back[0].type == NetProtocol.EV_KILL and back[2].type == NetProtocol.EV_SHOT and got.level == e.level and got.seats == e.seats
		and absf(got.left[RED] - 5.2) < 0.06 and absf(got.xp[BLUE] - e.xp[BLUE]) < 0.06,
		"sent %s, got %s" % [str(e), str(got)])
	# the client's copy takes it
	var copy: Node = TL.new()
	copy.name = "TeamLevelsCopy"
	copy.mirror = true
	copy._match = gm
	var sent := []
	copy.send_pick = func(card: int) -> void: sent.append(card)
	var offered := []
	copy.offer_made.connect(func(unit: BaseCharacter, lv: int, offer: Array, _human: bool) -> void: offered.append([unit, lv, offer.size()]))
	main_node.add_child(copy)
	for u: BaseCharacter in seats:
		UP.set_choices(u, {}) # as a client's units before any state
	copy.apply_state(got, {0: b0, 1: b1, 2: r0})
	await frames(1)
	var fill_ok: bool = absf(copy.total_xp(BLUE) - tl.total_xp(BLUE)) < 0.2
	check("a client's copy takes the server's state: levels, each seat's picks on its own unit, the open offer of the red seat, the XP",
		copy.level == [3, 2] and UP.choices(b0) == {2: &"heave_ho", 3: &"fresh_powder"} and UP.choices(b1) == {2: UP.ROLE} and UP.choices(r0).is_empty()
		and copy.unit_offer.get(r0) == PT.by_id(&"quick_hands") and fill_ok and offered.any(func(o: Array) -> bool: return o[0] == r0 and o[1] == 2 and o[2] == 2),
		"levels %s, b0 %s, b1 %s, r0 offer %s, offered %d" % [str(copy.level), str(UP.choices(b0)), str(UP.choices(b1)), str(copy.unit_offer.get(r0)), offered.size()])
	var copy_on_unit: bool = b0.bandage_holds_under_fire == false and is_equal_approx(b0.weapons[0].stats.reload_time, float(b0.weapons[0].stats.get_meta(&"perk_base_reload_time", b0.weapons[0].stats.reload_time)))
	check("and puts the picks on its units the way the server does (Heave-Ho and Fresh Powder change no reload)", copy_on_unit)
	var tapped: bool = copy.pick_card(r0, 1)
	var packet: PackedByteArray = PN.pick_packet(1)
	check("a tap on a client sends the pick to the server (PERK_PICK, the card) and decides nothing there",
		tapped and sent == [1] and packet.size() == 2 and packet[0] == PN.PERK_PICK and packet[1] == 1 and not UP.choices(r0).has(2), "sent %s, packet %s" % [str(sent), str(packet)])
	await unboot()
	TL.set("mode_override", "")

# ---- 7. the causal perk gate on file ----------------------------------------------------------

## The fingerprint of what the gate measured: the perk files and team_levels.gd's constants (tools/perks_gate.py)
static func table_fingerprint() -> String:
	var parts: Array[String] = []
	var dir := DirAccess.open("res://data/perks")
	var files := Array(dir.get_files()).filter(func(f: String) -> bool: return f.ends_with(".tres")) if dir else []
	files.sort()
	for f: String in files:
		parts.append(f + "\n" + FileAccess.get_file_as_string("res://data/perks/" + f).strip_edges())
	var consts := Array(FileAccess.get_file_as_string(TL_PATH).split("\n")).filter(func(l: String) -> bool: return l.begins_with("const "))
	parts.append("\n".join(consts))
	return "\n---\n".join(parts).sha256_text()

func _gate_on_file() -> void:
	var text := FileAccess.get_file_as_string(RESULT_PATH) if FileAccess.file_exists(RESULT_PATH) else ""
	var result = JSON.parse_string(text) if text != "" else null
	var want := table_fingerprint()
	if not check("the causal perk gate's result is on file (%s, from tools/perks_gate.sh)" % RESULT_PATH, result is Dictionary, "none"):
		return
	check("and it was measured on this perk table and these XP rules (fingerprint)", result.get("fingerprint", "") == want, "%s vs %s" % [str(result.get("fingerprint", "")).left(12), want.left(12)])
	var gate: Dictionary = result.get("gate", {})
	var ci: Array = gate.get("ci95_pts", [0, 0])
	metric("gate_effect_pts", gate.get("effect_pts", 0.0))
	metric("gate_pairs", gate.get("pairs", 0))
	# Bar (main's ruling P-9, 2026-12-03): no snowball (CI upper < +15), and the perks must not hurt their holder
	# (point estimate > -5 and CI lower > -10). The old bar wanted CI lower > 0 (+5.3 on the pre-kit laptop gate).
	var point: float = gate.get("effect_pts", 0.0)
	check("and it passed: the one-level lead's win-share effect has CI upper < +15 (no snowball), point > -5 and CI lower > -10 (perks do not hurt their holder) (%d paired seeds)" % gate.get("pairs", 0),
		ci.size() == 2 and ci[1] < 15.0 and point > -5.0 and ci[0] > -10.0 and result.get("checks", []).all(func(c: Dictionary) -> bool: return c.get("pass", false)),
		"%+.1f points, 95 %% CI %s" % [point, str(ci)])
