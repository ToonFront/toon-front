extends "res://tests/lib/test_case.gd"
# Lane perkpick (2026-12-03: "own pick per player"): at each crew level every unit gets its own offer of two
# cards, card 1 general (any role) and card 2 for its own role; a perk acts on its holder only.
#   1. the table: 3 general cards and one minor + one major a role; the bandage cards are the Cook's only
#   2. every unit its own offer: 1 general + 1 own-role card; a Sapper is never offered a bandage card
#   3. two humans on one crew pick different cards and each keeps its own; a mate's pick does not spill
#   4. the role card follows the role (a bot that re-roles holds the new role's card)
#   5. each new role card staged on its holder, against a holder of the same role without it
#   6. the pick cards say whether a card is general or for the player's role
# The check helpers speak both the old team-wide API and the new per-unit one, so on the old build (8cfa1ab) every
# check runs and fails for the real reason (a team-wide pick), not on a missing method.

const TL_PATH := "res://scripts/perks/team_levels.gd"
const PT_PATH := "res://scripts/perks/perk_table.gd"
const UP_PATH := "res://scripts/perks/unit_perks.gd"
const BLUE := BaseCharacter.Team.BLUE
const RED := BaseCharacter.Team.RED
const ROLE_IDS: Array[StringName] = [&"boarder", &"lookout", &"cook", &"sapper"]
const BANDAGE_FIELDS: Array[String] = ["bandage_cooldown_scale", "bandage_share_radius", "bandage_holds_under_fire"] # (the old cooldown field is gone on head: a slot card now)
const MINOR_BAR := 0.15 ## main's ruling P-2 (2026-12-03): a minor card changes one number by at most 15 %

var TL: Script = null
var PT: Script = null
var UP: Script = null

func run() -> void:
	timeout_sec = 300.0
	TL = load(TL_PATH)
	PT = load(PT_PATH)
	UP = load(UP_PATH) if ResourceLoader.exists(UP_PATH) else null
	_table()
	await _offers()
	await _two_humans()
	await _role_follows()
	await _role_cards()
	await _hud()

# ---- helpers (old and new API) ---------------------------------------------------------------

func per_unit(tl: Node) -> bool:
	return tl.has_method("offer_of")

func levels() -> Node:
	return main_node.get_node_or_null("TeamLevels") if main_node else null

## The cards a unit holds (old build: its crew's picks)
func holds(tl: Node, unit: BaseCharacter) -> Array:
	return UP.cards(unit) if UP and per_unit(tl) else tl.get("picks")[unit.team]

## The open offer a unit sees (old build: its crew's)
func offer_seen(tl: Node, unit: BaseCharacter) -> Array:
	return tl.offer_of(unit) if per_unit(tl) else tl.get("offer")[unit.team]

## A human's tap for `unit` (old build: for its crew)
func tap(tl: Node, unit: BaseCharacter, card: int) -> bool:
	return tl.pick_card(unit, card) if per_unit(tl) else tl.pick_card(unit.team, card)

## True when the script has a function of that name (static ones too; the base build lacks the newer ones)
func has_static(script: Script, method: String) -> bool:
	return script != null and script.get_script_method_list().any(func(m: Dictionary) -> bool: return m.name == method)

func ids(cards: Array) -> String:
	return str(cards.map(func(p) -> String: return String(p.id)))

func is_bandage(perk: Resource) -> bool:
	return BANDAGE_FIELDS.any(func(f: String) -> bool:
		var v: Variant = perk.get(f)
		return v if v is bool else (v is float and not is_equal_approx(v, 1.0 if f.ends_with("scale") else 0.0)))

## A frozen match with blue's five units in the four roles (the player a Sapper) and perks on
func staged_match(rng_seed: int) -> Node:
	TL.set("mode_override", "on")
	await boot(rng_seed)
	await freeze_ai()
	TL.set("mode_override", "")
	var blue := team_units(BLUE)
	var roles: Array[StringName] = [&"sapper", &"boarder", &"lookout", &"cook", &"sapper"]
	for i in blue.size():
		Roles.assign(blue[i], roles[i % roles.size()])
	for i in team_units(RED).size():
		Roles.assign(team_units(RED)[i], ROLE_IDS[i % ROLE_IDS.size()])
	var tl := levels()
	if tl:
		tl.set_physics_process(true)
	return tl

# ---- 1. the table ------------------------------------------------------------------------------

func _table() -> void:
	var perks: Array = PT.table().perks
	var pool_known := perks.size() > 0 and perks[0].get("pool") != null
	var general := perks.filter(func(p) -> bool: return pool_known and p.pool == 0)
	var per_role := {}
	for rid in ROLE_IDS:
		per_role[rid] = perks.filter(func(p) -> bool: return pool_known and p.pool == 1 and p.role == rid).map(func(p) -> int: return p.tier)
	check("the table: 3 general cards (2 minor, 1 major) and one minor + one major card for each of the 4 roles",
		general.size() == 3 and general.filter(func(p) -> bool: return p.tier == 2).size() == 2 and ROLE_IDS.all(func(r) -> bool: return per_role[r].size() == 2 and per_role[r].has(2) and per_role[r].has(3)),
		"general %s, by role %s" % [ids(general), str(per_role)])
	var bandage := perks.filter(is_bandage)
	check("every bandage card is a Cook role card (the bandage is the Cook's gadget)",
		not bandage.is_empty() and bandage.all(func(p) -> bool: return pool_known and p.pool == 1 and p.role == &"cook"), ids(bandage))
	_resolve(perks)

## Main's rulings P-1 and P-2: a role card binds to a kit SLOT and a stat of its role, its line is read from the role at
## runtime, and a minor stays within the 15 % bar. Each is checked on the real cards and on a planted fault.
func _resolve(perks: Array) -> void:
	var role_cards := perks.filter(func(p) -> bool: return p.get("pool") == 1)
	var can: bool = not perks.is_empty() and perks[0].has_method("resolve_error")
	var errors := []
	for card in role_cards:
		var err: String = card.resolve_error(Roles.def(card.role)) if can else "no resolve_error"
		if err != "":
			errors.append(err)
	check("every role card resolves against its role's kit: its slot (F tool, E gadget or Q moment) and stat exist (%d role cards)" % role_cards.size(),
		can and role_cards.size() == 8 and errors.is_empty(), str(errors.slice(0, 4)))
	# planted faults: the resolve rule must be able to say no
	var planted := []
	if can and PT.by_id(&"keen_eye") and PT.by_id(&"double_bags"):
		var lookout := Roles.def(&"lookout")
		var no_slot: Resource = PT.by_id(&"keen_eye").duplicate()
		no_slot.set("slot", &"gadget_two") # a slot that does not exist
		var cd_on_moment: Resource = PT.by_id(&"keen_eye").duplicate()
		cd_on_moment.set("slot", &"moment") # the Q charges: it has no cooldown to scale
		var bare: RoleDef = Roles.def(&"boarder").duplicate()
		bare.moment = null
		var drill: Resource = PT.by_id(&"boarding_drill").duplicate()
		planted = [no_slot.resolve_error(lookout), cd_on_moment.resolve_error(lookout), drill.resolve_error(bare)]
	check("the resolve rule fails a planted fault: an unknown slot, a cooldown on the Q, a Q card on a role without a Q",
		planted.size() == 3 and planted.all(func(e: String) -> bool: return e != ""), str(planted))
	# main's ruling P-4: a "keep two placed" card binds to the role's placed slot, F before E; a role with none fails it
	var twin: Resource = PT.by_id(&"twin_bells")
	var bags: Resource = PT.by_id(&"double_bags")
	var p4 := []
	if can and twin and bags and has_static(twin.get_script(), "placed_slot"):
		var on_boarder: Resource = twin.duplicate() # a role that places nothing (Grapnel, Shoulder Barge)
		on_boarder.set("role", &"boarder")
		var sapper := Roles.def(&"sapper") # places through F (Sandbags) and E (Keg Mine)
		var bell_on_f: Resource = twin.duplicate()
		bell_on_f.set("slot", &"tool")
		var bags_on_e: Resource = bags.duplicate()
		bags_on_e.set("slot", &"gadget")
		p4 = [on_boarder.resolve_error(Roles.def(&"boarder")), bags.resolve_error(sapper), bags_on_e.resolve_error(sapper),
			twin.resolve_error(Roles.def(&"lookout")), bell_on_f.resolve_error(Roles.def(&"lookout"))]
	var p4_ok: bool = p4.size() == 5 and p4[0] != "" and p4[1] == "" and p4[2] != "" and p4[3] == "" and p4[4] != ""
	check("P-4: a \"two placed\" card fails a role with no placed slot (Boarder), resolves to F where F and E both place (Sapper) and to E where only E does (Lookout)",
		p4_ok, "errors: %s" % str(p4) if p4.size() == 5 else "api missing")
	# the line is read from the role: change the role's tool name and cooldown, the card line follows
	var keen: Resource = PT.by_id(&"keen_eye")
	var line := ""
	var moved := ""
	if keen and can:
		var altered: RoleDef = Roles.def(&"lookout").duplicate()
		altered.tool_name = "Corsair Glass"
		altered.tool_cooldown = 16.0
		line = keen.text(Roles.def(&"lookout"))
		moved = keen.text(altered)
	check("the card line is read from the role at runtime: Lookout \"Spyglass ready 15 % sooner (14 s to 11.9 s)\", a role with another tool and 16 s \"Corsair Glass ... (16 s to 13.6 s)\"",
		line == "Spyglass ready 15 % sooner (14 s to 11.9 s)" and moved == "Corsair Glass ready 15 % sooner (16 s to 13.6 s)", "'%s' / '%s'" % [line, moved])
	# the minor bar (P-2): every minor changes numbers by at most 15 %, a major by none
	var over_bar := func(p) -> bool: return p.scales().values().any(func(v: float) -> bool: return absf(1.0 - v) > MINOR_BAR + 0.0001)
	var over := perks.filter(func(p) -> bool: return p.tier == 2 and over_bar.call(p))
	var planted_fat := 0
	if keen:
		var greedy: Resource = keen.duplicate()
		greedy.set("cooldown_scale", 0.8)
		planted_fat = [greedy].filter(over_bar).size()
	check("the minor bar: no minor changes a number by more than 15 %, no major by any, and the bar sees a planted 20 % minor",
		over.is_empty() and planted_fat == 1 and perks.filter(func(p) -> bool: return p.tier == 3 and not p.scales().is_empty()).is_empty(),
		"over the bar: %s; planted 20 %% caught: %d" % [ids(over), planted_fat])

# ---- 2. every unit its own offer ----------------------------------------------------------------

func _offers() -> void:
	var tl := await staged_match(21)
	var offers := []
	tl.offer_made.connect(func(who, lv, offer, _human) -> void: offers.append([who, lv, offer.duplicate()]))
	for lv_xp in [100.0, 200.0]:
		tl.earned[BLUE] = lv_xp
		tl.earned[RED] = lv_xp
		await frames(1)
		for u in team_units(BLUE): # the player's own pick waits: take card 0 so the next level is offered
			if not offer_seen(tl, u).is_empty():
				tap(tl, u, 0)
		await frames(1)
	var own := offers.filter(func(o: Array) -> bool: return o[0] is BaseCharacter)
	var n_units := characters().size()
	check("every unit gets its own offer at each crew level (%d units x 2 levels)" % n_units, own.size() == n_units * 2,
		"%d per-unit offers, %d team offers" % [own.size(), offers.size() - own.size()])
	var bad := []
	for o: Array in own:
		var role := Roles.of(o[0])
		var cards: Array = o[2]
		var ok: bool = cards.size() == 2 and cards[0].pool == 0 and cards[0].tier == o[1] and cards[1].pool == 1 and cards[1].role == role.id and cards[1].tier == o[1]
		if not ok:
			bad.append("%s %s" % [role.id, ids(cards)])
	check("each offer is card 1 general and card 2 of the unit's own role, both of the level's tier", not own.is_empty() and bad.is_empty(), str(bad.slice(0, 4)))
	# the old build: the offer to the player's crew, as a Sapper sees it
	var sapper_offers := own.filter(func(o: Array) -> bool: return Roles.is_role(o[0], &"sapper")).map(func(o: Array) -> Array: return o[2])
	if own.is_empty():
		sapper_offers = offers.filter(func(o: Array) -> bool: return o[0] is int and o[0] == BLUE).map(func(o: Array) -> Array: return o[2])
	var bandage_seen := sapper_offers.filter(func(c: Array) -> bool: return c.any(is_bandage))
	var sappers := characters().filter(func(u: BaseCharacter) -> bool: return Roles.is_role(u, &"sapper")).size()
	check("a Sapper is never offered a bandage card (%d Sapper offers seen, %d Sappers x 2 levels)" % [sapper_offers.size(), sappers],
		not own.is_empty() and bandage_seen.is_empty() and sapper_offers.size() == sappers * 2, "%d offers held a bandage card: %s" % [bandage_seen.size(), str(bandage_seen.map(ids))])
	await unboot()

# ---- 3. two humans on one crew ------------------------------------------------------------------

func _two_humans() -> void:
	var tl := await staged_match(22)
	var blue := team_units(BLUE)
	var h1: BaseCharacter = blue[1] # a Boarder
	var h2: BaseCharacter = blue[2] # a Lookout
	var bot: BaseCharacter = blue[3] # a Cook, a bot
	if per_unit(tl):
		tl.human_on_unit = func(u: BaseCharacter) -> bool: return u == h1 or u == h2
	else:
		tl.human_on_team = func(t: int) -> bool: return t == BLUE
	tl.earned[BLUE] = 100.0
	await frames(1)
	var c1: Array = offer_seen(tl, h1).duplicate()
	var c2: Array = offer_seen(tl, h2).duplicate()
	var waiting: bool = holds(tl, h1).is_empty() and holds(tl, h2).is_empty()
	var bot_before: Array = holds(tl, bot).duplicate() # a bot picks at once: before any human tapped
	tap(tl, h1, 0) # h1 takes the general card
	await frames(1)
	var h2_after_h1: Array = holds(tl, h2).duplicate()
	var h2_still_open: bool = not offer_seen(tl, h2).is_empty()
	tap(tl, h2, 1) # h2 takes its role card
	await frames(1)
	check("two humans on one crew: each has its own pick waiting, with its own role's card (Boarder: a Boarder card, Lookout: a Lookout card)",
		waiting and c1.size() == 2 and c2.size() == 2 and c1[1].get("role") == &"boarder" and c2[1].get("role") == &"lookout", "%s / %s" % [ids(c1), ids(c2)])
	check("the first human's pick does not decide for the second (the second's offer stays open, it holds nothing yet)",
		h2_after_h1.is_empty() and h2_still_open, "second holds %s, open %s" % [ids(h2_after_h1), str(h2_still_open)])
	check("each keeps its own pick: the Boarder holds card 1 (general), the Lookout card 2 (its role's), and not the other's",
		c1.size() == 2 and c2.size() == 2 and holds(tl, h1) == [c1[0]] and holds(tl, h2) == [c2[1]], "Boarder %s, Lookout %s" % [ids(holds(tl, h1)), ids(holds(tl, h2))])
	var bot_card_ok: bool = holds(tl, bot).size() == 1 and (holds(tl, bot)[0].pool == 0 or holds(tl, bot)[0].get("role") == &"cook")
	check("a bot crewmate (a Cook) picked its own card at once, before any human tapped, from its own offer (general or Cook), and the humans' taps did not change it",
		bot_before.size() == 1 and bot_before == holds(tl, bot) and bot_card_ok, "before %s, after %s" % [ids(bot_before), ids(holds(tl, bot))])
	# Quick Hands acts on its holder only: give h1 Quick Hands through a fresh level-2 choice, h2 keeps its role card
	var qh: Resource = PT.by_id(&"quick_hands")
	var base_reload: float = h2.weapons[0].stats.get_meta(&"perk_base_reload_time", h2.weapons[0].stats.reload_time)
	if per_unit(tl):
		UP.set_choices(h1, {2: &"quick_hands"})
		tl._apply(h1)
	else:
		tl._pick(BLUE, qh, false)
	var h1_scale: float = h1.weapons[0].stats.reload_time / float(h1.weapons[0].stats.get_meta(&"perk_base_reload_time", 1.0))
	check("a perk acts on its holder only: the Quick Hands holder reloads x0.9, its crewmate without it at its base time",
		is_equal_approx(h1_scale, 0.9) and is_equal_approx(h2.weapons[0].stats.reload_time, base_reload), "holder x%.2f, mate %.2f s (base %.2f s)" % [h1_scale, h2.weapons[0].stats.reload_time, base_reload])
	await unboot()

# ---- 4. the role card follows the role ----------------------------------------------------------

func _role_follows() -> void:
	var tl := await staged_match(23)
	var u: BaseCharacter = team_units(BLUE)[4] # a Sapper bot
	var card_before: Array = []
	var card_after: Array = []
	if per_unit(tl):
		UP.set_choices(u, {2: UP.ROLE, 3: UP.ROLE})
		card_before = UP.cards(u)
		Roles.assign(u, &"lookout")
		card_after = UP.cards(u)
	else:
		tl._pick(BLUE, PT.by_id(&"field_dressing"), false) # the old build: the crew's card, whatever the role
		card_before = holds(tl, u).duplicate()
		Roles.assign(u, &"lookout")
		card_after = holds(tl, u).duplicate()
	check("the role card follows the role: a Sapper holding its role cards that re-roles to Lookout holds the Lookout's",
		ids(card_before) == '["quick_fuse", "double_bags"]' and ids(card_after) == '["keen_eye", "twin_bells"]', "%s -> %s" % [ids(card_before), ids(card_after)])
	await unboot()

# ---- 5. the role cards, each on its holder ----------------------------------------------------

## Gives `unit` exactly the cards `by_tier` ({tier: id or "role"}) through the real write path
func give(tl: Node, unit: BaseCharacter, by_tier: Dictionary) -> bool:
	if not per_unit(tl):
		for id in by_tier.values():
			if PT.by_id(id):
				tl._pick(unit.team, PT.by_id(id), false)
		return false
	UP.set_choices(unit, by_tier)
	tl._apply(unit)
	return true

func _role_cards() -> void:
	var tl := await staged_match(24)
	var blue := team_units(BLUE)
	var red := team_units(RED)
	# two units of each role: blue holds the card, red does not (same role, same frame)
	var pair := func(rid: StringName) -> Array:
		var a: BaseCharacter = blue[1]
		var b: BaseCharacter = red[1]
		Roles.assign(a, rid)
		Roles.assign(b, rid)
		for u in [a, b]:
			place(u, Vector3(-40.0 + (0.0 if u == a else 8.0), 0.2, 30.0))
		return [a, b]
	# Long Rope / Keen Eye: the role tool's cooldown x0.85 (the one hook, RoleState.use_tool)
	var p: Array = pair.call(&"lookout")
	await frames(3)
	give(tl, p[0], {2: &"role"})
	await frames(20)
	var eye := Vector3.UP * 1.5 # each Lookout looks at the other (the Spyglass spends its cooldown only on a spot)
	var used := [Roles.state(p[0]).use_tool(p[0].global_position + eye, (p[1].global_position - p[0].global_position).normalized()),
		Roles.state(p[1]).use_tool(p[1].global_position + eye, (p[0].global_position - p[1].global_position).normalized())]
	var cd := [Roles.state(p[0]).ready_in(), Roles.state(p[1]).ready_in()]
	check("Keen Eye: the holder's Spyglass is ready in 11.9 s (14 s x 0.85); a Lookout without it in 14 s",
		used[0] and used[1] and is_equal_approx(cd[0], 14.0 * 0.85) and is_equal_approx(cd[1], 14.0), "used %s, %.2f s vs %.2f s" % [str(used), cd[0], cd[1]])
	var rope: Resource = PT.role_card(&"boarder", 2) if PT.has_method("role_card") else null
	var fuse: Resource = PT.role_card(&"sapper", 2) if PT.has_method("role_card") else null
	check("Long Rope and Keen Eye bind to the F tool slot, Quick Fuse to the E gadget slot: one cooldown_scale 0.85 each, no named ability",
		rope != null and fuse != null and is_equal_approx(float(rope.get("cooldown_scale")), 0.85) and rope.get("slot") == &"tool" and PT.by_id(&"keen_eye").get("slot") == &"tool"
		and fuse.get("slot") == &"gadget" and rope.scales().size() == 1 and fuse.scales().size() == 1, "%s %s %s" % [str(rope.get("slot")), str(fuse.get("slot")), str(rope.scales()) if rope else "none"])
	# Quick Fuse: the Keg Mine's cooldown x0.85
	p = pair.call(&"sapper")
	await frames(3)
	give(tl, p[0], {2: &"role"})
	for i in 20: # the bodies settle on the floor (their brains are off; the Keg Mine is set on the floor)
		for u: BaseCharacter in p:
			u.step_movement(Vector3.ZERO, 1.0 / 60.0)
		await physics_frame
	used = [Roles.state(p[0]).use_gadget(p[0].global_position, Vector3.FORWARD), Roles.state(p[1]).use_gadget(p[1].global_position, Vector3.FORWARD)]
	cd = [Roles.state(p[0]).gadget_ready_in(), Roles.state(p[1]).gadget_ready_in()]
	check("Quick Fuse: the holder's Keg Mine is ready in 15.3 s (18 s x 0.85); a Sapper without it in 18 s",
		used[0] and used[1] and is_equal_approx(cd[0], 18.0 * 0.85) and is_equal_approx(cd[1], 18.0), "used %s, %.2f s vs %.2f s (floor %s/%s, y %.2f)" % [str(used), cd[0], cd[1], p[0].is_on_floor(), p[1].is_on_floor(), p[0].global_position.y])
	# the "two placed" cards (Double Bags, Twin Bells): the card's SLOT must place a thing. Three placements through the
	# slot leave the holder two standing and a same-role unit without the card one. A card whose slot places nothing
	# (planted: Twin Bells on the Lookout's F tool, the Spyglass) leaves none: the rule sees it.
	var two_placed: Array = PT.table().perks.filter(func(c) -> bool: return c.get("extra_placed") != null and c.extra_placed > 0)
	var results := {}
	for card in two_placed:
		results[card.id] = await _placed_after_three(tl, pair, card.role, card.slot)
	check("the \"two placed\" cards: after three placements through the card's slot the holder keeps two standing, a unit of the role without it keeps one (Double Bags F tool, Twin Bells E gadget)",
		two_placed.size() == 2 and results.values().all(func(r: Array) -> bool: return r == [2, 1]), "standing [holder, without]: %s" % str(results))
	var fault := await _placed_after_three(tl, pair, &"lookout", &"tool")
	check("the resolve test fails a role whose F tool is not placed: Twin Bells pointed at the Lookout's Spyglass leaves %d standing, not 2" % fault[0],
		two_placed.size() == 2 and fault[0] != 2, "standing [holder, without]: %s" % str(fault))
	# Boarding Drill: Boarding Party also readies the holder's Grapnel and Barge
	p = pair.call(&"boarder")
	await frames(3)
	give(tl, p[0], {3: &"role"})
	var after := []
	for u: BaseCharacter in p:
		var st: RoleState = Roles.state(u)
		st.tool_cooldown = 6.0
		st.gadget_cooldown = 6.0
		st.moment_charge = st.role.moment.charge
		var ok: bool = st.use_moment(u.global_position, Vector3.FORWARD)
		after.append([ok, st.ready_in(), st.gadget_ready_in()])
	check("Boarding Drill: after Boarding Party the holder's Grapnel and Barge are ready (0 s); a Boarder without it still waits 6 s",
		after[0] == [true, 0.0, 0.0] and after[1] == [true, 6.0, 6.0], str(after))
	# slot-generic (P-3): the same card on a Boarder whose Q is another ability (the Cook's Pepper Pot) still readies F and E
	var other_q: RoleDef = Roles.def(&"boarder").duplicate()
	other_q.moment = Roles.def(&"cook").moment
	var st0: RoleState = Roles.state(p[0])
	st0.role = other_q
	st0.tool_cooldown = 6.0
	st0.gadget_cooldown = 6.0
	st0.moment_charge = other_q.moment.charge
	var used_q: bool = st0.use_moment(p[0].global_position, Vector3.FORWARD)
	check("Boarding Drill is bound to the Q slot, not to Boarding Party: with Pepper Pot as its Q the holder's Q still readies the Grapnel and the Barge (%s)" % other_q.moment.display_name,
		used_q and st0.ready_in() == 0.0 and st0.gadget_ready_in() == 0.0, "used %s, F %.1f s, E %.1f s" % [str(used_q), st0.ready_in(), st0.gadget_ready_in()])
	await unboot()

## Three placements through `slot` (SLOT_TOOL: button 1, SLOT_GADGET: button 2) of a `role_id` pair, the first holding
## its role card of tier 3: how many things of the unit stand after, [holder, the one without the card]
func _placed_after_three(tl: Node, pair: Callable, role_id: StringName, slot: StringName) -> Array:
	var p: Array = pair.call(role_id)
	for i in 20: # the bodies settle on the floor (their brains are off)
		for u: BaseCharacter in p:
			u.step_movement(Vector3.ZERO, 1.0 / 60.0)
		await physics_frame
	give(tl, p[0], {3: &"role"})
	var out := []
	for u: BaseCharacter in p:
		var st: RoleState = Roles.state(u)
		var group: StringName = Sandbags.GROUP if slot == &"tool" else SignalBell.GROUP
		var before := get_nodes_in_group_of(group, u)
		for step in 3:
			st.tool_cooldown = 0.0
			st.gadget_cooldown = 0.0
			if slot == &"tool":
				st.use_tool(u.global_position, [Vector3.FORWARD, Vector3.LEFT, Vector3.BACK][step])
			else:
				st.use_gadget(u.global_position, Vector3.FORWARD)
			await frames(1)
		out.append(get_nodes_in_group_of(group, u) - before) # the slot's own kind, those this round placed (earlier rounds' things still stand)
	return out

func get_nodes_in_group_of(group: StringName, unit: BaseCharacter) -> int:
	return get_nodes_in_group(group).filter(func(n: Node) -> bool: return n.get_meta(&"placed_by", null) == unit and not n.is_queued_for_deletion()).size()

# ---- 6. the HUD ----------------------------------------------------------------------------------

func _hud() -> void:
	var tl := await staged_match(25)
	var bar: Node = main_node.get_node_or_null("HUD/PerkBar")
	tl.earned[BLUE] = 100.0
	await frames(2)
	var title: String = bar.cards_title.text if bar else ""
	var texts: Array = bar.cards.map(func(b: Button) -> String: return b.text) if bar else []
	check("the player's own pick: header \"CREW LEVEL 2  -  PICK ONE\", card 1 says \"ANY ROLE\", card 2 \"SAPPER ONLY\" (the player is a Sapper)",
		bar != null and bar.cards_box.visible and title == "CREW LEVEL 2  -  PICK ONE" and texts.size() == 2 and "ANY ROLE" in texts[0] and "SAPPER ONLY" in texts[1], "%s %s" % [title, str(texts)])
	# the camp's "[B] Change role" hint sits under the cards' clock bar: it hides while the cards are open
	var hint: Label = main_node.get_node_or_null("HUD/CampRoleHint")
	var hidden_open: bool = hint != null and not hint.visible
	if bar:
		tl.pick_card(player(), 0)
		await frames(3)
	var back: bool = hint != null and hint.visible
	check("the camp hint \"Change role\" hides while the pick cards are open and shows again after the pick",
		hint != null and hidden_open and back, "hidden while open %s, shown after the pick %s" % [hidden_open, back])
	await unboot()
	# a unit freed with its offer open (the headless sim swaps the human seat for a bot; a human may drop): the offer goes, the loop runs on
	tl = await staged_match(26)
	tl.earned[BLUE] = 100.0
	await frames(2)
	var old_player: BaseCharacter = player()
	var had_offer: bool = tl.unit_offer.has(old_player)
	await replace_player_with_bot()
	await frames(5)
	var stale: int = tl.unit_offer.keys().filter(func(k: Variant) -> bool: return not is_instance_valid(k)).size()
	check("a unit freed with its offer open leaves unit_offer (no freed key, the loop goes on)", had_offer and stale == 0, "had offer %s, freed keys left %d" % [had_offer, stale])
	await unboot()
	# a freed key planted beside a live open offer: team_open must still see the live offer and raise no engine error
	tl = await staged_match(27)
	tl.earned[BLUE] = 100.0
	await frames(2)
	var live: Dictionary = tl.unit_offer.duplicate()
	tl.unit_offer.clear()
	var ghost := Node.new()
	tl.unit_offer[ghost] = null # first in the dictionary, so Array.any meets the freed key before the live one
	ghost.free()
	for u in live:
		tl.unit_offer[u] = live[u]
	var still_open: bool = tl.team_open(BLUE)
	check("team_open sees the live offer when a freed unit key sits in unit_offer", still_open, "team_open %s, keys %d" % [still_open, tl.unit_offer.size()])
	await unboot()
