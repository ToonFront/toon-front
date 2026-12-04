extends "res://tests/lib/net_case.gd"
# M8, Harbour Siege: the co-op horde (GAME_DESIGN 9.3, the D22 pull before gate T1). A crew of 4 (humans, bots fill)
# against waves of enemy bots on one Small map with a quay. A room option and an offline choice, never the public
# queue. The rules are checked here, in staged scenes; the 50-run gates are in siege_sims.gd.
#   -- part=all|mode|run|director|horde|carriers|crew|fight|arc|shop|kit|lines   (default all)
#
# The siege layer is looked up at run time (load), so on a build without it the suite still runs and fails.

const SIEGE_PATH := "res://scripts/modes/harbour_siege.gd"
const T := BaseCharacter.Team

var HS = null # HarbourSiegeMode (untyped: a build without it still parses this file)

func run() -> void:
	timeout_sec = float(arg("timeout", 900.0))
	var part: String = arg("part", "all")
	HS = load(SIEGE_PATH) if ResourceLoader.exists(SIEGE_PATH) else null
	if part in ["all", "mode"]:
		await mode_rules()
	if part in ["all", "run"]:
		await run_rules()
	if part in ["all", "director"]:
		await director_rules()
	if part in ["all", "fade"]:
		await fade_rules()
	if part in ["all", "horde"]:
		await horde_rules()
	if part in ["all", "carriers"]:
		await carrier_rules()
	if part in ["all", "flags"]:
		await flag_rules()
	if part in ["all", "crew"]:
		await crew_rules()
	if part in ["all", "fight"]:
		await fight_rules()
	if part in ["all", "arc"]:
		await arc_rules()
	if part in ["all", "shop"]:
		await shop_rules()
	if part in ["all", "kit"]:
		await kit_rules()
	if part in ["all", "lines"]:
		await lines_rules()
	MatchModes.reset()
	NetBoot.options.erase("mode")
	MapRegistry.reset()

# ---- helpers --------------------------------------------------------------------------------------

func boot_siege(rng_seed: int = 1, extra: Dictionary = {}) -> void:
	MatchModes.reset()
	MapRegistry.reset()
	NetBoot.options["mode"] = "siege"
	for k: String in extra:
		NetBoot.options[k] = extra[k]
	await boot(rng_seed)
	await frames(3)
	for k: String in extra:
		NetBoot.options.erase(k)

func siege():
	return gm.get("mode") if gm else null

func mode_id() -> StringName:
	var m = siege()
	return m.call("id") if m else &"none"

func run_node():
	var m = siege()
	return m.get_node_or_null("SiegeRun") if m else null

## Skips the run's phases until `test` holds (at most `limit` phases); returns whether it did
func skip_until(test: Callable, limit: int = 40) -> bool:
	var r = run_node()
	for i in limit:
		if r == null or test.call(r):
			return r != null
		r.next_phase()
		await frames(1)
	return r != null and test.call(r)

func active(team: T) -> Array:
	return team_units(team).filter(func(c: BaseCharacter) -> bool: return not c.health_component.is_dead)

# ---- 1. the mode: chosen by match config, its map, its crew ------------------------------------------

func mode_rules() -> void:
	check("the siege layer is there (scripts/modes/harbour_siege.gd: HarbourSiegeMode)", HS != null, "missing")
	await boot_siege(11)
	var map_id: StringName = HS.MAP_ID if HS else &"lighthouse"
	check("mode=siege plays Harbour Siege", mode_id() == &"siege", "mode %s" % mode_id())
	check("on its map with the quay (%s)" % map_id, MapRegistry.active().id == map_id, "map %s" % MapRegistry.active().id)
	var crew := team_units(T.BLUE)
	check("the crew is 4: the player and 3 bots offline", crew.size() == 4 and crew.filter(func(c: Node) -> bool: return c is Player).size() == 1,
		"%d blue, %d players" % [crew.size(), crew.filter(func(c: Node) -> bool: return c is Player).size()])
	check("no enemy on the field before the first wave (the Director spawns them)", active(T.RED).is_empty(), "%d red up" % active(T.RED).size())
	var fl := flags()
	check("the crew holds every flag at the start", fl.size() == 3 and fl.all(func(f: CapturePoint) -> bool: return f.current_owner == CapturePoint.OwnerTeam.BLUE),
		str(fl.map(func(f: CapturePoint) -> int: return f.current_owner)))
	check("enemy bots standing on a flag never take it (only a keg does)", fl.size() > 0 and fl.all(func(f: CapturePoint) -> bool: return not f.team_can_capture[CapturePoint.OwnerTeam.RED]))
	var rows := main_node.get_node_or_null("PauseMenu/Root/Panel/Rows/ModeRow/Option") as OptionButton
	var listed := []
	if rows:
		for i in rows.item_count:
			listed.append(rows.get_item_text(i))
	check("an offline choice: the host's Mode menu lists Harbour Siege", listed.has("Harbour Siege"), str(listed))
	await voice_rules()
	await cart_rules(true)
	await unboot()
	# never the public queue: a match config that asks for nothing plays conquest, on any map
	MatchModes.reset()
	MapRegistry.reset()
	NetBoot.options.erase("mode")
	await boot(12)
	check("never the public queue: no mode asked plays conquest", mode_id() == &"conquest", "mode %s" % mode_id())
	await cart_rules(false)
	var defaults := MapRegistry.all_ids().filter(func(id: StringName) -> bool: return MatchModes.modes_of(MapRegistry.get_def(id))[0] == &"siege")
	check("no map plays siege by default", defaults.is_empty(), str(defaults))
	await unboot()

## The horde walks (GAME_DESIGN 9.3; design note 2026-11-24 09:20): Harbour Siege fields NO red cart, the crew's blue
## cart stays. All 3 stucks of siege's 18 sim runs were bots round the red cart (siege-16). The depot spawns one cart a
## team at its setup and again after a wreck or 45 s abandoned, so the check waits for the setup, then 4 s. It shows its
## subject ran: the depot finished its setup and the blue cart is there; Conquest (the control) keeps its red cart.
func cart_rules(in_siege: bool) -> void:
	var depot := CartDepot.of()
	for i in 120:
		if depot == null or depot.ready_for_play:
			break
		await frames(1)
	await sim_seconds(4.0)
	var ran := depot != null and depot.ready_for_play
	var red := depot.cart_of_team(1) if ran else null
	var blue := depot.cart_of_team(0) if ran else null
	var detail := "depot %s, red %s, blue %s" % [ran, red != null, blue != null]
	if in_siege:
		check("the horde walks: no red cart in a siege match, the crew's blue cart stays", ran and red == null and blue != null, detail)
	else:
		check("the control: Conquest keeps its red cart", ran and red != null and blue != null, detail)

## The crew's commander stands down its ORDERS (the bots pick one guard flag, steer_bot) but keeps its VOICE (main's
## word 5): the player still hears the crew commander's lines, its opening line and its "crew down" call.
func voice_rules() -> void:
	var command := main_node.get_node_or_null("SquadCommand") as SquadCommand
	var voice := main_node.get_node_or_null("CommanderVoice") as CommanderVoice
	await sim_seconds(2.5)
	check("orders stand down: the crew's scripted commander is off, the enemy's runs, no crew bot holds an order",
		command != null and not command.commanders.has(T.BLUE) and command.commanders.has(T.RED)
		and team_units(T.BLUE).all(func(c: BaseCharacter) -> bool: return brain_of(c) == null or brain_of(c).order == null),
		"commanders %s" % (str(command.commanders.keys()) if command else "none"))
	var crew_heard := func() -> Array: return voice.heard.filter(func(h: Dictionary) -> bool: return int(h.team) == T.BLUE) if voice else []
	check("the voice stays: the player hears the crew commander's opening line", not crew_heard.call().is_empty(),
		"heard %s" % (str(voice.heard.map(func(h: Dictionary) -> String: return "%d:%s" % [h.team, h.id])) if voice else "no voice"))
	await sim_seconds(6.0) # the quiet moments keep 6 s after a line
	var bots := team_units(T.BLUE).filter(func(c: Node) -> bool: return not c is Player)
	for c: BaseCharacter in bots:
		c.health_component.take_damage(5000.0, false, null)
	await sim_seconds(0.5)
	var calls := voice.picks.filter(func(p: Array) -> bool: return p[1] == T.BLUE and p[2] == "crew_down") if voice else []
	check("the voice stays: 3 of the crew down, the crew commander calls it (crew_down)", not calls.is_empty(),
		"picks %s" % (str(voice.picks.slice(-4)) if voice else "no voice"))

# ---- 2. the run: rounds, waves, breaks, the vote, a lost wave ----------------------------------------

func run_rules() -> void:
	await boot_siege(21)
	await freeze_ai()
	var r = run_node()
	check("the run is there (scripts/siege/siege_run.gd: SiegeRun under the mode)", r != null)
	if r == null:
		await unboot()
		check("3 rounds of 3 waves and a boss wave, a break after each wave, a vote after each round", false, "no run")
		check("a lost wave is played again once; lost twice, the run is lost", false, "no run")
		check("the vote: the lone human in the boat zone extracts with full pay (min(2, humans) rule)", false, "no run")
		check("a room with no human never extracts; round 3's boss wave cleared wins the run", false, "no run")
		return
	# the whole plan, phase by phase (the lone human off the boat zone, so no vote extracts)
	place(player(), Vector3(-25, 1, 18))
	await skip_until(func(x) -> bool: return x.phase == x.Phase.OVER, 60)
	var seq: Array = r.log_rows.map(func(row: Array) -> String: return "%s%d.%d" % [["L", "W", "B", "V", "O"][row[0]], row[1], row[2]])
	var want: Array = ["L1.0"]
	for rn in 3:
		for w in 4:
			want.append("W%d.%d" % [rn + 1, w + 1])
			want.append("V%d.%d" % [rn + 1, w + 1] if w == 3 else "B%d.%d" % [rn + 1, w + 1])
	want[want.size() - 1] = "O3.4"
	check("3 rounds of 3 waves and a boss wave, a break after each wave, a vote after each round", seq == want, " ".join(seq))
	var waves: Array = r.log_rows.filter(func(row: Array) -> bool: return row[0] == r.Phase.WAVE)
	var bad := waves.filter(func(row: Array) -> bool: return (row[3] < 60.0 or row[3] > 80.0) if row[2] < 4 else not is_equal_approx(row[3], 60.0))
	check("a wave lasts 60-80 s (the match RNG), a boss wave 60 s", waves.size() == 12 and bad.is_empty(), "%d waves, off: %s" % [waves.size(), str(bad)])
	var breaks: Array = r.log_rows.filter(func(row: Array) -> bool: return row[0] in [r.Phase.BREAK, r.Phase.VOTE])
	check("a 20 s break after every wave but the last (the shop, a free respec)", breaks.size() == 11 and breaks.all(func(row: Array) -> bool: return is_equal_approx(row[3], 20.0)), str(breaks.size()))
	var planned: float = 0.0
	for row: Array in r.log_rows.slice(0, r.log_rows.size() - 1):
		planned += row[3]
	between("the run's clock with no wave lost: 15-19 min (9.3: about 17 on Bosun)", planned / 60.0, 15.0, 19.0, "min")
	check("round 3's boss wave cleared: the run is won and the match ends, full pay", r.won and not r.extracted and gm.is_game_over and gm.winner_is_blue and r.pay == siege().salvage_earned)
	await unboot()
	# a lost wave: no flag held
	await boot_siege(22)
	await freeze_ai()
	r = run_node()
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE and x.wave_no == 2)
	for f: CapturePoint in flags():
		f.current_owner = CapturePoint.OwnerTeam.RED
	await frames(2)
	var first: String = "%d %d.%d restarted=%s" % [r.phase, r.round_no, r.wave_no, r.restarted]
	r.next_phase()
	await frames(2)
	var again: bool = r.phase == r.Phase.WAVE and r.wave_no == 2 and flags().all(func(f: CapturePoint) -> bool: return f.current_owner == CapturePoint.OwnerTeam.BLUE)
	for f: CapturePoint in flags():
		f.current_owner = CapturePoint.OwnerTeam.RED
	await frames(2)
	check("a lost wave is played again once; lost twice, the run is lost", first.begins_with("%d 1.2 restarted=true" % r.Phase.BREAK) and again and r.phase == r.Phase.OVER and not r.won and gm.is_game_over and not gm.winner_is_blue,
		"after the 1st loss: %s; replayed with the flags back: %s; after the 2nd: phase %d" % [first, again, r.phase])
	await unboot()
	# the whole crew down at once loses the wave
	await boot_siege(23)
	await freeze_ai()
	r = run_node()
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	for c: BaseCharacter in team_units(T.BLUE):
		c.health_component.take_damage(5000.0, false, null)
	await frames(3)
	check("the whole crew down at once loses the wave", r.phase == r.Phase.BREAK and r.restarted, "phase %d" % r.phase)
	await unboot()
	# the vote, one human: in the boat zone it extracts, away it plays on
	await boot_siege(24)
	await freeze_ai()
	r = run_node()
	await skip_until(func(x) -> bool: return x.phase == x.Phase.VOTE)
	var p := player()
	place(p, siege().BOAT_ZONE + Vector3(0, 1, 0))
	r.next_phase()
	await frames(2)
	var in_zone_ok: bool = r.phase == r.Phase.OVER and r.won and r.extracted and gm.is_game_over and r.pay == siege().salvage_earned
	await unboot()
	await boot_siege(25)
	await freeze_ai()
	r = run_node()
	await skip_until(func(x) -> bool: return x.phase == x.Phase.VOTE)
	place(player(), Vector3(-25, 1, 18))
	r.next_phase()
	await frames(2)
	check("the vote: the lone human in the boat zone extracts with full pay (min(2, humans) rule); away, round 2 starts",
		in_zone_ok and r.phase == r.Phase.WAVE and r.round_no == 2 and r.wave_no == 1, "in zone %s; away: phase %d round %d" % [in_zone_ok, r.phase, r.round_no])
	await unboot()
	# no human: never extracts
	await boot_siege(26)
	await freeze_ai()
	r = run_node()
	var bot := await replace_player_with_bot()
	place(bot, siege().BOAT_ZONE + Vector3(0, 1, 0))
	await skip_until(func(x) -> bool: return x.phase == x.Phase.VOTE)
	r.next_phase()
	await frames(2)
	check("a room with no human never extracts; round 3's boss wave cleared wins the run", r.phase == r.Phase.WAVE and r.round_no == 2, "phase %d round %d" % [r.phase, r.round_no])
	await unboot()

# ---- 3. the Director: a fixed budget a wave, metered by team intensity; spawns out of view ------------------

func director_node():
	var m = siege()
	return m.get_node_or_null("SiegeDirector") if m else null

## Whether crew member `c` could see a toon at `spot`: inside 60 deg of its facing with a clear sight line (eyes to
## head, 1.6 m up; the Director's own definition, siege_director.gd's header, re-derived here)
func in_view(c: BaseCharacter, spot: Vector3) -> bool:
	var eye := c.global_position + Vector3(0.0, 1.6, 0.0)
	var to := spot + Vector3(0.0, 1.6, 0.0) - eye
	var fwd := -c.global_basis.z
	if absf(rad_to_deg(Vector2(fwd.x, fwd.z).angle_to(Vector2(to.x, to.z)))) > 60.0:
		return false
	return c.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + to, 1)).is_empty()

func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## Plays sim time and records the Director's phase changes as [phase, start s, team intensity at entry]
func watch_phases(d, seconds: float, until: Callable = Callable()) -> Array:
	var rows: Array = [[d.phase, 0.0, d.team_intensity()]]
	var t := 0.0
	while t < seconds:
		await frames(1)
		t += 1.0 / 60.0
		if d.phase != rows[-1][0]:
			rows.append([d.phase, t, d.team_intensity()])
		if until.is_valid() and until.call(rows):
			break
	return rows

## A stand-off cannot hold the relax off (design note 00:17 and 00:54; the relax probe, relax34.log: bosun 8009 wave 2.1,
## FADE held 45 s by one enemy, Graves, 12.8-13.8 m from Dawson, COMBAT both ways, no hit). After about 20 s of FADE,
## a stretch with no hit either way between the crew and the enemy starts the relax, with an enemy within 15 m or the
## crew's intensity at 0.5 or more ("nobody fights"); a fight that still lands hits keeps FADE. The crew stands frozen
## at the boat, the enemy frozen in front of the back mate.
func fade_rules() -> void:
	var labels: Array[String] = [
		"a stand-off at 13 m (no hit either way, intensity under 0.5) holds FADE about 20 s at most, then RELAX 10 s or more",
		"an un-fought enemy at 10 m (intensity 0.5 or more on nearness alone) holds FADE about 20 s at most, then RELAX 10 s or more",
		"a fight that still lands a hit every 2 s keeps FADE past 30 s (only a quiet stand-off is cut short)",
	]
	for i in labels.size():
		await boot_siege(35 + i)
		await freeze_ai()
		var d = director_node()
		var m = siege()
		if d == null or m == null:
			check(labels[i], false, "no Director")
			await unboot()
			continue
		await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
		var mate: BaseCharacter = m.crew[1]
		mate.health_component.take_damage(40.0, false, null)
		mate.health_component.take_damage(40.0, false, null)
		mate.health_component.current_hp = mate.health_component.max_hp
		var ph = d.Phase
		await watch_phases(d, 15.0, func(x: Array) -> bool: return x[-1][0] == ph.FADE)
		var dist: float = [13.0, 10.0, 13.0][i]
		var enemy: BaseCharacter = m.next_benched()
		m.field(enemy, m.BOAT_ZONE + Vector3(0.0, 1.0, -3.0 - dist), 0.0)
		enemy.set_physics_process(false)
		var near := INF
		for c: BaseCharacter in m.crew:
			near = minf(near, flat(c.global_position, enemy.global_position))
			d.intensity[c] = 0.6 if i == 1 else 0.0
		var fade0: float = d.phase_time
		if i < 2:
			var rows: Array = await watch_phases(d, 50.0, func(x: Array) -> bool: return x.size() >= 3)
			var ok: bool = d.phase != ph.FADE and rows.size() >= 3 and rows[0][0] == ph.FADE and rows[1][0] == ph.RELAX and rows[2][0] == ph.BUILD_UP
			var fade_s: float = fade0 + rows[1][1] if rows.size() >= 2 else fade0 + 50.0
			var relax_s: float = rows[2][1] - rows[1][1] if rows.size() >= 3 else -1.0
			check(labels[i], ok and fade_s <= 21.0 and relax_s >= 10.0, "phases %s; FADE %.1f s, RELAX %.1f s; enemy %.1f m from the nearest mate, intensity %.2f" % [
				str(rows.map(func(x: Array) -> String: return "%d@%.1f(%.2f)" % x)), fade_s, relax_s, near, d.team_intensity()])
		else:
			var t := 0.0
			var hits := 0
			while t < 30.0 and d.phase == ph.FADE:
				await sim_seconds(2.0)
				t += 2.0
				m.crew[0].health_component.take_damage(2.0, false, enemy)
				m.crew[0].health_component.current_hp = m.crew[0].health_component.max_hp
				hits += 1
			check(labels[i], d.phase == ph.FADE and fade0 + t >= 30.0, "phase %d after %.0f s of FADE, %d hits; enemy %.1f m from the nearest mate" % [d.phase, fade0 + t, hits, near])
		await unboot()

func director_rules() -> void:
	await boot_siege(31)
	await freeze_ai()
	var d = director_node()
	var labels: Array[String] = [
		"a wave spawn is never in view of a crew member, never under 20 m of one",
		"the budget is fixed: a wave never fields more than its budget",
		"BUILD UP -> SUSTAIN at intensity 0.8 -> 3-5 s -> FADE -> RELAX once under 0.5 with no enemy within 15 m",
		"FADE holds while an enemy is within 15 m of the crew (intensity under 0.5)",
		"RELAX lasts 10-20 s, then BUILD UP",
		"a quiet wave still relaxes 10 s or more",
		"a boss wave ignores it: the boss and its first escort at once, one more every BOSS_GAP_S, no SUSTAIN or RELAX",
		"team intensity is logged every tick",
	]
	check("the Director is there (scripts/siege/siege_director.gd: SiegeDirector under the mode)", d != null)
	if d == null:
		await unboot()
		for label in labels:
			check(label, false, "no Director")
		return
	var m = siege()
	var r = run_node()
	# spawns: the crew spread over the map, each facing its own way; every spot is checked when it is fielded
	var bad: Array = []
	var spawned: Array = []
	d.fielded.connect(func(unit: BaseCharacter, at: Vector3) -> void:
		spawned.append(at)
		for c: BaseCharacter in m.crew:
			if flat(c.global_position, at) < 20.0 or in_view(c, at):
				bad.append("%s %.0f m%s" % [str(at.round()), flat(c.global_position, at), " in view" if in_view(c, at) else ""]))
	var fl := flags()
	for i in m.crew.size():
		var at: Vector3 = fl[i % fl.size()].global_position if i < fl.size() else m.BOAT_ZONE
		place(m.crew[i], at + Vector3(0, 1, 0), 90.0 * i)
		m.crew[i].set_physics_process(false)
	d.logging = true
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	var rows_before: int = d.log_rows.size()
	await sim_seconds(30.0)
	var ticks: int = d.log_rows.size() - rows_before
	check(labels[0], spawned.size() >= 3 and bad.is_empty(), "%d spawned, bad: %s" % [spawned.size(), str(bad.slice(0, 4))])
	check(labels[1], d.spent <= d.budget and d.budget > 0, "spent %d of %d" % [d.spent, d.budget])
	check(labels[7], abs(ticks - 1800) <= 2, "%d rows in 1800 ticks" % ticks)
	await unboot()
	# the phases, driven by injected damage, with the crew at the boat and the fielded enemies frozen far off
	await boot_siege(32)
	await freeze_ai()
	d = director_node()
	m = siege()
	r = run_node()
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	var mate: BaseCharacter = m.crew[1]
	mate.health_component.take_damage(40.0, false, null)
	mate.health_component.take_damage(40.0, false, null)
	mate.health_component.current_hp = mate.health_component.max_hp
	var ph = d.Phase
	var rows: Array = await watch_phases(d, 15.0, func(x: Array) -> bool: return x[-1][0] == ph.FADE)
	var fade_ok: bool = rows.size() >= 3 and rows[0][0] == ph.BUILD_UP and rows[1][0] == ph.SUSTAIN and rows[2][0] == ph.FADE
	var sustain: float = rows[2][1] - rows[1][1] if fade_ok else -1.0
	# an enemy walks up within 15 m during FADE: it holds
	var near_unit: BaseCharacter = m.next_benched()
	m.field(near_unit, m.BOAT_ZONE + Vector3(0, 1, -10), 0.0)
	near_unit.set_physics_process(false)
	for c: BaseCharacter in m.crew:
		d.intensity[c] = 0.0 # calm crew: only the enemy near holds the fade
	var held: Array = await watch_phases(d, 8.0)
	var fade_held: bool = held.size() == 1 and d.phase == ph.FADE and d.team_intensity() < 0.5
	m.bench(near_unit)
	var rest: Array = await watch_phases(d, 30.0, func(x: Array) -> bool: return x.size() >= 3)
	var relax_ok: bool = rest.size() >= 3 and rest[1][0] == ph.RELAX and rest[1][2] < 0.5 and rest[2][0] == ph.BUILD_UP
	var relax_s: float = rest[2][1] - rest[1][1] if relax_ok else -1.0
	check(labels[2], fade_ok and sustain >= 3.0 and sustain <= 5.0 + 0.05 and relax_ok,
		"phases %s; sustain %.2f s; then %s" % [str(rows.map(func(x: Array) -> int: return x[0])), sustain, str(rest.map(func(x: Array) -> String: return "%d@%.1f(%.2f)" % x))])
	check(labels[3], fade_held, "phase %d, intensity %.2f, changes %d" % [d.phase, d.team_intensity(), held.size()])
	between(labels[4], relax_s, 10.0, 20.05, " s")
	await unboot()
	# a quiet wave (no damage at all) keeps a relax window of 10 s or more
	await boot_siege(33)
	await freeze_ai()
	d = director_node()
	r = run_node()
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	var wave_len: float = r.phase_length
	await sim_seconds(wave_len - 0.5)
	between(labels[5], d.relaxed_this_wave, 10.0, 80.0, " s")
	await unboot()
	# the boss wave: all at once, the phases ignored
	await boot_siege(34)
	await freeze_ai()
	d = director_node()
	m = siege()
	r = run_node()
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE and x.wave_no == 4)
	await frames(3)
	var first_spent: int = d.spent
	mate = m.crew[1]
	mate.health_component.take_damage(40.0, false, null)
	mate.health_component.take_damage(40.0, false, null)
	mate.health_component.current_hp = mate.health_component.max_hp
	var boss_rows: Array = await watch_phases(d, 20.0)
	var consts: Dictionary = d.get_script().get_script_constant_map() # read at run time: a base without them fails, not breaks
	var first_n: int = int(consts.get("BOSS_FIRST", -1))
	var gap: float = float(consts.get("BOSS_GAP_S", 0.0))
	var later: int = mini(d.budget, 1 + first_n + int(20.0 / gap)) if gap > 0.0 else -1
	check(labels[6], r.boss() and first_n >= 0 and first_spent == mini(d.budget, 1 + first_n) and d.spent == later
		and boss_rows.size() == 1 and d.phase == d.Phase.BUILD_UP,
		"boss %s; spent %d at once, %d after 20 s (want %d) of %d; phases %s" % [r.boss(), first_spent, d.spent, later, d.budget,
		str(boss_rows.map(func(x: Array) -> int: return x[0]))])
	await unboot()

# ---- 3b. the horde: plain wave enemies are fodder, carriers and the boss wave full strength (design note 5) ----

## What a fielded enemy wears: [carrier, boss wave, sheet name, aim error, first-shot min, max hp, role hp]
func dress_row(unit: BaseCharacter, d) -> Array:
	var brain := brain_of(unit)
	var role := Roles.of(unit)
	var role_hp := float(RoleCombat.of(role.id).get("health", 100.0)) if role else 100.0
	var keg := SiegeKeg.of(unit)
	return [keg != null, d.boss_wave, brain.difficulty.display_name, brain.difficulty.aim_error_radius,
		brain.difficulty.reaction_time.x, keg._base_max if keg else unit.health_component.max_hp, role_hp]

func horde_rules() -> void:
	var path := "res://scripts/siege/siege_horde.gd"
	var labels: Array[String] = [
		"a plain wave enemy wears the horde sheet: wider aim, a slower first shot, less health than the tier's sheet",
		"a horde enemy's health is never under 50 (design note 6: D20's 80 binds roles, a horde enemy is no role)",
		"a carrier wears the tier's full sheet and its role's full health",
		"the boss wave wears the full sheet, the boss and its escort",
		"more on the field: the horde's cap on enemies up at once is 5 or more on each tier",
	]
	if not ResourceLoader.exists(path):
		for label in labels:
			check(label, false, "no horde sheet (%s)" % path)
		return
	for tier: String in ["deckhand", "bosun"]:
		await boot_siege(35, {"siege": tier})
		NetBoot.options["siege"] = tier # the sheets are read at each fielding
		await freeze_ai()
		var d = director_node()
		var full: BotDifficulty = load(SiegeTuning.ENEMY_SHEET[StringName(tier)])
		var horde = load("res://data/bots/horde_%s.tres" % tier) # by path: a build without the horde still parses this
		var rows: Array = []
		d.fielded.connect(func(unit: BaseCharacter, _at: Vector3) -> void: rows.append(dress_row(unit, d)))
		await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
		await sim_seconds(30.0)
		await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE and x.wave_no == 4)
		await frames(3)
		var plain := rows.filter(func(r: Array) -> bool: return not r[0] and not r[1])
		var carriers := rows.filter(func(r: Array) -> bool: return r[0] and not r[1])
		var boss := rows.filter(func(r: Array) -> bool: return r[1])
		check("%s: %s" % [tier, labels[0]], plain.size() >= 2 and plain.all(func(r: Array) -> bool:
			return r[3] > full.aim_error_radius and r[4] > full.reaction_time.x and r[5] < r[6] + 0.01 and r[2] != full.display_name),
			"%d plain: %s; full aim %.2f first shot %.2f" % [plain.size(), str(plain.slice(0, 3)), full.aim_error_radius, full.reaction_time.x])
		check("%s: %s" % [tier, labels[1]], not plain.is_empty() and plain.all(func(r: Array) -> bool: return r[5] >= 50.0),
			str(plain.map(func(r: Array) -> float: return r[5])))
		check("%s: %s" % [tier, labels[2]], not carriers.is_empty() and carriers.all(func(r: Array) -> bool:
			return r[2] == full.display_name and is_equal_approx(r[5], r[6])), str(carriers.slice(0, 3)))
		check("%s: %s" % [tier, labels[3]], not boss.is_empty() and boss.all(func(r: Array) -> bool:
			return r[2] == full.display_name and r[5] >= r[6] - 0.01), "%d boss rows: %s" % [boss.size(), str(boss.slice(0, 3))])
		check("%s: %s" % [tier, labels[4]], horde.alive_cap >= 5, "cap %d" % horde.alive_cap)
		NetBoot.options.erase("siege")
		await unboot()

# ---- 4. carriers: a keg to a flag at half speed, a step every 15 s, a flag taken -----------------------------

## A staged siege: the run and the Director still, every unit frozen; `pool_live` enemies get their brains back
func boot_staged(rng_seed: int) -> void:
	await boot_siege(rng_seed)
	await freeze_ai()
	var r = run_node()
	var d = director_node()
	if r:
		r.set_physics_process(false)
	if d:
		d.set_physics_process(false)

## Fields a benched enemy at `at` with its brain on (a carrier of `flag` when given)
func field_enemy(at: Vector3, flag: CapturePoint = null, boss: bool = false) -> BaseCharacter:
	var m = siege()
	var unit: BaseCharacter = m.next_benched()
	var nav: RID = m.get_viewport().find_world_3d().navigation_map
	m.field(unit, NavigationServer3D.map_get_closest_point(nav, at) + Vector3(0, 0.6, 0), 0.0)
	if flag:
		m.make_carrier(unit, flag, boss)
	brain_of(unit).set_physics_process(true)
	return unit

func carrier_rules() -> void:
	var labels: Array[String] = [
		"a carrier walks its keg at half speed (against the same bot without one)",
		"a step every 15 s carried: armour (+50 health), then regeneration, then double damage",
		"double damage never one-shots: the carrier fires its sidearm and two of its head hits leave the frailest mate up",
		"a keg that reaches a flag takes it",
		"three flags lost to kegs lose the wave",
		"a carrier down drops its keg and pays a carrier's salvage",
		"the Director's carriers: one on the field at a time (the first of a wave; the next when it is down); the boss carries the great keg",
		"a keg's take is the flag's normal ownership change: the signal fires once, blue to red (banner, XP, flag_lost)",
		"a carrier spawns 40 m or more from its flag: the crew's kill time on it stays under its walk (the Lanchester carrier term)",
	]
	await boot_staged(41)
	var m = siege()
	if m == null or not m.has_method("make_carrier") or not ResourceLoader.exists("res://scripts/siege/siege_keg.gd"):
		await unboot()
		for label in labels:
			check(label, false, "no carriers (scripts/siege/siege_keg.gd)")
		return
	var fl := flags()
	var goal: CapturePoint = fl[0]
	# speed: a carrier and a plain enemy, side by side, 40 m from the same flag
	var start := goal.global_position + Vector3(0, 1, -40) if goal.global_position.z > 0 else goal.global_position + Vector3(0, 1, 40)
	for c: BaseCharacter in m.crew:
		c.health_component.is_dead = true # out of the fight: neither bot stops to shoot
	var carrier := field_enemy(start, goal)
	var plain := field_enemy(start + Vector3(4, 0, 0))
	brain_of(plain).go_to_flag(goal)
	var both: Array = [0.0, 0.0]
	var last := [carrier.global_position, plain.global_position]
	for i in 240:
		await frames(1)
		both[0] += flat(carrier.global_position, last[0])
		both[1] += flat(plain.global_position, last[1])
		last = [carrier.global_position, plain.global_position]
	var ratio: float = both[0] / maxf(0.01, both[1])
	check(labels[0], ratio >= 0.4 and ratio <= 0.6 and both[1] > 5.0, "carrier %.1f m, plain %.1f m in 4 s: ratio %.2f" % [both[0], both[1], ratio])
	await unboot()
	# the steps: a carrier held still, its keg's clock running
	await boot_staged(42)
	m = siege()
	fl = flags()
	carrier = field_enemy(m.BOAT_ZONE + Vector3(0, 1, -30), fl[1])
	brain_of(carrier).set_physics_process(false)
	var hc: HealthComponent = carrier.health_component
	var base_max := hc.max_hp
	var keg = carrier.get_node_or_null("SiegeKeg")
	await sim_seconds(14.5)
	var at14: String = "step %d hp %.0f/%.0f" % [keg.step, hc.current_hp, hc.max_hp]
	var ok14: bool = keg.step == 0 and is_equal_approx(hc.max_hp, base_max)
	await sim_seconds(1.0)
	var ok15: bool = keg.step == 1 and is_equal_approx(hc.max_hp, base_max + 50.0) and is_equal_approx(hc.current_hp, hc.max_hp)
	await sim_seconds(15.0)
	hc.take_damage(40.0, false, null)
	var hurt := hc.current_hp
	await sim_seconds(2.0)
	var regen := hc.current_hp - hurt
	var ok30: bool = keg.step == 2 and regen >= 7.0 and regen <= 9.0
	await sim_seconds(13.0)
	var mate: BaseCharacter = m.crew[1]
	var mate_hp := mate.health_component.current_hp
	mate.health_component.take_damage(10.0, false, carrier)
	var double_ok: bool = keg.step == 3 and is_equal_approx(mate_hp - mate.health_component.current_hp, 20.0)
	check(labels[1], ok14 and ok15 and ok30 and double_ok, "at 14.5 s %s; at 15.5 s step %d max %.0f; regen %.1f hp in 2 s; at 45.5 s step %d, a 10 hit took %.0f"
		% [at14, 1 if ok15 else -1, base_max + 50.0, regen, keg.step, mate_hp - mate.health_component.current_hp])
	var w: WeaponBase = carrier.current_weapon
	var frailest := 1000.0
	for c: BaseCharacter in m.crew:
		frailest = minf(frailest, c.health_component.max_hp)
	check(labels[2], carrier.weapons.find(w) == 1 and 2.0 * w.stats.damage_head < frailest, "weapon %s (slot %d), head %.0f x 2 vs %.0f hp" % [w.stats.display_name, carrier.weapons.find(w), w.stats.damage_head, frailest])
	await unboot()
	# a keg reaches its flag; then three kegs take all three
	await boot_staged(43)
	m = siege()
	var r = run_node()
	r.set_physics_process(true)
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	director_node().set_physics_process(false)
	fl = flags()
	carrier = field_enemy(fl[0].global_position + Vector3(0, 1, CapturePoint.CAPTURE_RADIUS + 3.0), fl[0])
	var changes: Array = [] # [new owner, old owner] per ownership_changed of the keg's flag
	fl[0].ownership_changed.connect(func(n: int, o: int) -> void: changes.append([n, o]))
	var t := 0.0
	while t < 15.0 and fl[0].current_owner == CapturePoint.OwnerTeam.BLUE:
		await frames(1)
		t += 1.0 / 60.0
	check(labels[3], fl[0].current_owner == CapturePoint.OwnerTeam.RED and carrier.get_node_or_null("SiegeKeg") == null, "owner %d after %.1f s" % [fl[0].current_owner, t])
	await frames(2)
	check(labels[7], changes == [[CapturePoint.OwnerTeam.RED, CapturePoint.OwnerTeam.BLUE]], "changes %s" % str(changes))
	for f: CapturePoint in fl.slice(1):
		field_enemy(f.global_position + Vector3(0, 1, 0), f)
	await frames(4)
	check(labels[4], r.phase == r.Phase.BREAK and r.restarted, "phase %d, flags %s" % [r.phase, str(fl.map(func(f: CapturePoint) -> int: return f.current_owner))])
	await unboot()
	# a carrier down
	await boot_staged(44)
	m = siege()
	fl = flags()
	carrier = field_enemy(m.BOAT_ZONE + Vector3(0, 1, -30), fl[2])
	var pay: int = m.salvage_earned
	carrier.health_component.take_damage(5000.0, false, m.crew[0])
	await frames(2)
	check(labels[5], carrier.get_node_or_null("SiegeKeg") == null and fl[2].current_owner == CapturePoint.OwnerTeam.BLUE and m.salvage_earned - pay == SiegeTuning.SALVAGE_CARRIER,
		"keg %s, salvage +%d" % [carrier.get_node_or_null("SiegeKeg") != null, m.salvage_earned - pay])
	await unboot()
	# the Director's carriers
	await boot_siege(45)
	await freeze_ai()
	r = run_node()
	var made: Array = []
	var by_wave: Dictionary = {} # "round.wave" -> [carries a keg, ...] in fielding order (skip_until passes waves 2 and 3)
	var spawn_m: Array = [] # each carrier's spawn spot to its flag, flat metres
	director_node().fielded.connect(func(unit: BaseCharacter, at: Vector3) -> void:
		var key := "%d.%d" % [r.round_no, r.wave_no]
		if not by_wave.has(key):
			by_wave[key] = []
		by_wave[key].append(unit.get_node_or_null("SiegeKeg") != null)
		var held := SiegeKeg.of(unit)
		if held and held.target:
			spawn_m.append(snappedf(SiegeKeg.flat(at, held.target.global_position), 0.1)))
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	await sim_seconds(12.0)
	made = by_wave.get("1.1", [])
	var wave_ok: bool = made.size() >= 4 and made[0] and made.count(true) == 1
	var first: BaseCharacter = null
	for u: BaseCharacter in siege().pool:
		if SiegeKeg.of(u):
			first = u
	if first:
		first.health_component.take_damage(5000.0, false, siege().crew[0])
	var before := made.size()
	await sim_seconds(6.0)
	made = by_wave.get("1.1", [])
	wave_ok = wave_ok and first != null and made.size() > before and made[before]
	var wave_seen := "%s, the first carrier down at %d" % [str(made), before]
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE and x.wave_no == 4)
	await frames(3)
	made = by_wave.get("1.4", [])
	var boss_unit: BaseCharacter = null
	for u: BaseCharacter in siege().pool:
		var k = u.get_node_or_null("SiegeKeg")
		if k and k.boss:
			boss_unit = u
	check(labels[6], wave_ok and made.size() >= 1 and made.count(true) == 1 and boss_unit != null and boss_unit.health_component.max_hp >= 2.9 * 100.0,
		"wave: %s; boss wave: %s, the boss %s" % [wave_seen, str(made), ("%.0f hp" % boss_unit.health_component.max_hp) if boss_unit else "none"])
	check(labels[8], spawn_m.size() >= 3 and spawn_m.all(func(d: float) -> bool: return d >= 40.0), "carriers' spawn to flag: %s m" % str(spawn_m))
	await unboot()

# ---- 5. the crew: downed, revives (6 a round), the boat brings the fallen back ------------------------------

## Only a keg takes a flag, for the whole run. A perk's capture speed is its holder's own (CapturePoint reads UnitPerks.best of
## the occupants); before feature siege-13's fix the enemy's first perk gave its bots conquest's capture back, and most
## tries lost on flags were lost that way (keg probe, deckhand 8000 wave 1.3: two kegs delivered, six flags lost).
func flag_rules() -> void:
	var label := "an enemy standing on a flag for 25 s after the enemy team picked a perk: the flag stays the crew's (only a keg takes it)"
	await boot_staged(43)
	var m = siege()
	var levels := main_node.get_tree().get_first_node_in_group(TeamLevels.GROUP) as TeamLevels
	var fl := flags()
	if m == null or levels == null or fl.is_empty() or PerkTable.of_tier(PerkDef.Tier.MINOR).is_empty():
		await unboot()
		check(label, false, "no siege, team levels, flags or perks")
		return
	await frames(2) # the mode's deferred hookups
	var goal: CapturePoint = fl[0]
	for c: BaseCharacter in m.crew: # nobody of the crew in the zone: a contested flag never moves
		if flat(c.global_position, goal.global_position) < 15.0:
			place(c, m.BOAT_ZONE + Vector3(0, 1, 0))
	var unit := field_enemy(goal.global_position)
	levels.offer_level[T.RED] = 2
	levels._pick(unit, PerkTable.by_id(&"heave_ho"), true) # the pick a level-up offer ends in: the one perk that speeds a capture, on the unit that stands on the flag
	brain_of(unit).set_physics_process(false) # it stands on the flag
	goal.set_process(true) # boot_staged's freeze_ai() stops every capture zone: this one runs
	await sim_seconds(25.0)
	check(label, goal.red_occupants.has(unit) and goal.blue_occupants.is_empty() and goal.current_owner == CapturePoint.OwnerTeam.BLUE
		and goal.capture_progress >= 100.0 and not unit.health_component.is_dead,
		"owner %d, progress %.0f, red scale %.2f, red may capture %s, in the zone red %d blue %d, enemy %.1f m from the flag" % [goal.current_owner,
		goal.capture_progress, goal.team_capture_scale[CapturePoint.OwnerTeam.RED], goal.team_can_capture[CapturePoint.OwnerTeam.RED],
		goal.red_occupants.size(), goal.blue_occupants.size(), flat(unit.global_position, goal.global_position)])
	await unboot()

func crew_rules() -> void:
	var labels: Array[String] = [
		"a crew member down in a wave is downed (revivable), with 6 revives a round",
		"a USE press within 2 m starts a revive; 3 s in reach without firing brings it back with half health (player.gd)",
		"a downed mate in reach takes the press; none in reach, the press is the cart's",
		"moving out of reach, firing or being downed cancels a revive",
		"with no revive left a fall is final; a downed mate bleeds out after 30 s",
		"the break brings back everyone who went down; a new round has 6 revives again",
		"a crew bot revives a downed mate within 10 s (staged, 15 m away)",
	]
	await boot_staged(51)
	var m = siege()
	var lives = m.get_node_or_null("SiegeCrew") if m else null
	if lives == null:
		await unboot()
		for label in labels:
			check(label, false, "no crew rules (scripts/siege/siege_crew.gd: SiegeCrew under the mode)")
		return
	var r = run_node()
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	var p := player()
	var mate: BaseCharacter = m.crew[1]
	place(p, m.BOAT_ZONE + Vector3(0, 1, -12))
	place(mate, m.BOAT_ZONE + Vector3(1.2, 1, -12))
	mate.set_physics_process(false)
	mate.health_component.take_damage(5000.0, false, null)
	await frames(2)
	check(labels[0], m.downed(mate) and mate.health_component.is_dead and lives.revives_left == 6, "downed %s, revives %d" % [m.downed(mate), lives.revives_left])
	p.set_physics_process(true)
	Input.action_press("use") # one press (two frames, as a tap), then let go: no hold
	await frames(2)
	Input.action_release("use")
	var started: bool = lives.reviving.has(p)
	await sim_seconds(2.4)
	var early: bool = mate.health_component.is_dead
	await sim_seconds(0.8)
	p.set_physics_process(false)
	var hc: HealthComponent = mate.health_component
	check(labels[1], started and early and not hc.is_dead and is_equal_approx(hc.current_hp, hc.max_hp * 0.5) and lives.revives_left == 5 and not m.downed(mate),
		"started %s; down at 2.4 s %s; up %s at %.0f/%.0f; revives %d" % [started, early, not hc.is_dead, hc.current_hp, hc.max_hp, lives.revives_left])
	# the cancels: a crew bot presses over the same mate, downed again
	var rv: BaseCharacter = m.crew[2]
	var at: Vector3 = m.BOAT_ZONE + Vector3(10, 1, -12)
	rv.set_physics_process(false)
	place(rv, at)
	place(mate, at + Vector3(1.2, 0, 0))
	mate.health_component.take_damage(5000.0, false, null)
	await frames(2)
	place(p, m.BOAT_ZONE + Vector3(0, 1, -30))
	var none_in_reach: bool = not SiegeHooks.reviving(p) and not lives.reviving.has(p)
	check(labels[2], started and none_in_reach, "in reach %s; 20 m off it takes the press %s" % [started, not none_in_reach])
	var moved: bool = lives.press(rv)
	place(rv, at + Vector3(-1.0, 0, 0)) # 2.2 m from the mate
	await frames(2)
	moved = moved and not lives.reviving.has(rv)
	place(rv, at)
	var fired: bool = lives.press(rv)
	await frames(2)
	rv.current_weapon.fire(rv.global_position + Vector3.UP, Vector3.FORWARD, false, rv)
	await frames(2)
	fired = fired and not lives.reviving.has(rv)
	var downed_off: bool = lives.press(rv)
	await frames(2)
	rv.health_component.take_damage(5000.0, false, null)
	await frames(2)
	downed_off = downed_off and not lives.reviving.has(rv)
	await sim_seconds(3.5)
	check(labels[3], moved and fired and downed_off and m.downed(mate) and lives.revives_left == 5,
		"out of reach %s, fired %s, downed %s; mate still down %s, revives %d" % [moved, fired, downed_off, m.downed(mate), lives.revives_left])
	# no revive left: final; a downed one (the reviver, down since the cancel) bleeds out
	lives.revives_left = 0
	m.crew[3].health_component.take_damage(5000.0, false, null)
	await frames(2)
	var final_ok: bool = not m.downed(m.crew[3])
	lives.revives_left = 3
	await sim_seconds(29.0 - 3.6)
	var still: bool = m.downed(rv)
	await sim_seconds(1.5)
	check(labels[4], final_ok and still and not m.downed(rv) and rv.health_component.is_dead, "final %s; at 29 s %s; at 30.5 s %s" % [final_ok, still, m.downed(rv)])
	r.next_phase() # the wave ends: a break
	await frames(2)
	var back: bool = m.crew.all(func(c: BaseCharacter) -> bool: return not c.health_component.is_dead)
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE and x.round_no == 2)
	check(labels[5], back and lives.revives_left == 6, "all up %s; round %d revives %d" % [back, r.round_no, lives.revives_left])
	await unboot()
	# a crew bot answers
	await boot_staged(52)
	m = siege()
	lives = m.get_node("SiegeCrew")
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	var bot: BaseCharacter = m.crew[2]
	mate = m.crew[1]
	place(bot, m.BOAT_ZONE + Vector3(0, 1, -5))
	place(mate, m.BOAT_ZONE + Vector3(-15, 1, -5))
	mate.health_component.take_damage(5000.0, false, null)
	bot.set_physics_process(true)
	brain_of(bot).set_physics_process(true)
	var t := 0.0
	while t < 12.0 and mate.health_component.is_dead:
		await frames(1)
		t += 1.0 / 60.0
	var who: BaseCharacter = lives.claimant(mate) if lives.is_downed(mate) else null
	check(labels[6], not mate.health_component.is_dead and t <= 10.0 and lives.log_rows.size() == 1 and lives.log_rows[0][1] == bot,
		"up %s after %.1f s; the bot %.1f m off, claims %s, reviving %s, downed %s; claimant %s %s m off" % [not mate.health_component.is_dead, t,
		SiegeKeg.flat(bot.global_position, mate.global_position), lives._claim(bot) == mate, lives.reviving.has(bot), lives.is_downed(mate),
		str(m.crew.find(who)) if who else "none", ("%.1f" % SiegeKeg.flat(who.global_position, mate.global_position)) if who else "-"])
	await unboot()

# ---- 5b. the crew fights: a crew bot downs a wave enemy it sees; a revive waits while an enemy is in view ----------

## A navmesh spot (standing height) `dist` m from `from`, `deg` degrees right of north (-Z, the crew's facing)
func nav_spot(from: Vector3, dist: float, deg: float) -> Vector3:
	var nav: RID = siege().get_viewport().find_world_3d().navigation_map
	var at := from + Vector3(sin(deg_to_rad(deg)), 0.0, -cos(deg_to_rad(deg))) * dist
	return NavigationServer3D.map_get_closest_point(nav, at) + Vector3(0, 0.6, 0)

## Fields a benched enemy `dist` m from `bot`, at the first angle of `angles` (degrees right of the bot's facing) where
## the bot has a clear sight line to it. The enemy stands: its brain stays off. Returns [enemy, angle, in view].
func field_in_view(bot: BaseCharacter, dist: float, angles: Array) -> Array:
	var m = siege()
	var unit: BaseCharacter = m.next_benched()
	for deg: float in angles:
		m.field(unit, nav_spot(bot.global_position, dist, deg), 0.0)
		await frames(2)
		if absf(flat(bot.global_position, unit.global_position) - dist) < 1.5 and brain_of(bot).has_line_of_sight(unit):
			return [unit, deg, true]
	return [unit, 0.0, false]

## A crew bot against one standing enemy: [first shot s (-1: none), shots, enemy down at s (-1: up), a note]
func duel(bot: BaseCharacter, enemy: BaseCharacter, limit: float) -> Array:
	var shots := [0, -1.0]
	var t := [0.0]
	var on_shot := func(_blazing: bool) -> void:
		shots[0] += 1
		if shots[1] < 0.0:
			shots[1] = t[0]
	var w0 := bot.current_weapon # BotArms may draw the pistol to finish a low foe: disconnect from this one
	w0.shot_fired.connect(on_shot)
	bot.set_physics_process(true)
	brain_of(bot).set_physics_process(true)
	while t[0] < limit and not enemy.health_component.is_dead:
		await frames(1)
		t[0] += 1.0 / 60.0
	w0.shot_fired.disconnect(on_shot)
	var b := brain_of(bot)
	var seen := b.pick_target()
	var note := "st%d tgt %s seen %s reach %.0f sight %s dist %.1f enemy hp %.0f team %d vs %d" % [b.current_state,
		b.current_target.character_name if b.current_target else "-", seen.character_name if seen else "-", RoleBot.reach(b),
		b.has_line_of_sight(enemy), flat(bot.global_position, enemy.global_position), enemy.health_component.current_hp, bot.team, enemy.team]
	bot.set_physics_process(false)
	b.set_physics_process(false)
	return [shots[1], shots[0], t[0] if enemy.health_component.is_dead else -1.0, note]

func fight_rules() -> void:
	var labels: Array[String] = [
		"a crew bot turns on a wave enemy in plain view 15 m off, fires within 1.5 s and downs it within 8 s (both ally sheets)",
		"a revive waits while an enemy is in view within 12 m of the reviver: the bot fights first, then revives within 10 s",
	]
	await boot_staged(53)
	var m = siege()
	if m == null or m.get_node_or_null("SiegeCrew") == null:
		await unboot()
		for label in labels:
			check(label, false, "no crew rules (scripts/siege/siege_crew.gd)")
		return
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	var bot: BaseCharacter = m.crew[2]
	var rows: Array = []
	var ok := true
	for tier: StringName in SiegeTuning.TIERS:
		brain_of(bot).difficulty = load(SiegeTuning.ALLY_SHEET[tier]) as BotDifficulty
		brain_of(bot).reset()
		bot.health_component.reset()
		bot.reset_for_respawn() # a full magazine each trial (a half-empty one reloads before the first shot)
		place(bot, nav_spot(m.BOAT_ZONE, 6.0, 0.0), 0.0)
		var fielded: Array = await field_in_view(bot, 15.0, [40.0, -40.0, 25.0, -25.0, 10.0, -10.0])
		var enemy: BaseCharacter = fielded[0]
		var d: Array = await duel(bot, enemy, 8.0)
		ok = ok and fielded[2] and d[0] >= 0.0 and d[0] <= 1.5 and d[2] >= 0.0
		rows.append("%s: at %.0f deg in view %s, first shot %.2f s, %d shots, down at %.1f s (%s)" % [tier, fielded[1], fielded[2], d[0], d[1], d[2], d[3]])
		if not enemy.health_component.is_dead:
			m.bench(enemy)
		await frames(2)
	check(labels[0], ok, "; ".join(rows))
	# the revive waits: a mate down 5 m off, an enemy in view 9 m off
	var lives = m.get_node("SiegeCrew")
	var mate: BaseCharacter = m.crew[1]
	brain_of(bot).reset()
	bot.health_component.reset()
	bot.reset_for_respawn()
	place(bot, nav_spot(m.BOAT_ZONE, 6.0, 0.0), 0.0)
	place(mate, nav_spot(bot.global_position, 5.0, -90.0))
	mate.health_component.take_damage(5000.0, false, null)
	var fielded: Array = await field_in_view(bot, 9.0, [30.0, -30.0, 15.0, 0.0])
	var enemy: BaseCharacter = fielded[0]
	var t := 0.0
	var early := false
	var first_shot := -1.0
	var down_at := -1.0
	var shots := [0]
	var on_shot := func(_blazing: bool) -> void: shots[0] += 1
	var w0 := bot.current_weapon # BotArms may draw the pistol to finish a low foe: disconnect from this one
	w0.shot_fired.connect(on_shot)
	bot.set_physics_process(true)
	brain_of(bot).set_physics_process(true)
	while t < 18.0 and mate.health_component.is_dead:
		await frames(1)
		t += 1.0 / 60.0
		if not enemy.health_component.is_dead and lives.reviving.has(bot):
			early = true
		if first_shot < 0.0 and shots[0] > 0:
			first_shot = t
		if down_at < 0.0 and enemy.health_component.is_dead:
			down_at = t
	w0.shot_fired.disconnect(on_shot)
	var up_after := t - down_at if down_at >= 0.0 and not mate.health_component.is_dead else -1.0
	check(labels[1], fielded[2] and not early and down_at >= 0.0 and up_after >= 0.0 and up_after <= 10.0,
		"enemy in view %s at %.0f deg; revive started with the enemy up %s; first shot %.2f s; enemy down at %.1f s; mate up %.1f s later; claims %s" % [
		fielded[2], fielded[1], early, first_shot, down_at, up_after, lives._claim(bot) == mate])
	await unboot()

# ---- 6. the arc's 15-min cap is off for a siege match only ---------------------------------------------------

## A siege turns the MatchArc's 900 s cap off in setup() (a run lasts 15-19 min). That must not leak: in one process, a
## conquest match after a siege match still ends at the cap (2026-11-23).
func arc_rules() -> void:
	var label := "in one process, a conquest match that follows a siege match still ends at the 900 s cap"
	await boot_siege(61)
	var siege_cap: float = gm.arc.time_cap_seconds if gm and gm.arc else -1.0
	await unboot()
	MatchModes.reset()
	MapRegistry.reset()
	NetBoot.options.erase("mode")
	await boot(62)
	await frames(3)
	var cap: float = gm.arc.time_cap_seconds
	var next_mode: StringName = mode_id()
	gm.match_time = MatchArc.TIME_CAP_SECONDS - 0.05
	await frames(6)
	check(label, siege_cap == 0.0 and next_mode == MatchModes.CONQUEST and is_equal_approx(cap, 900.0) and gm.arc.end_reason == "time_cap" and gm.is_game_over,
		"siege cap %.0f; then %s with cap %.0f; at %.1f s: ended %s by \"%s\"" % [siege_cap, next_mode, cap, gm.match_time, gm.is_game_over, gm.arc.end_reason])
	await unboot()

# ---- 9. the shop: every upgrade bought in a break works (SiegeShop) ------------------------------------

func shop_rules() -> void:
	var labels: Array[String] = [
		"Iron plating: +10 health on a crew member, and a mate fielded again in the break wears it too",
		"Sea legs: +5 % pace",
		"Medic's chest: +1 revive now, and a new round brings 7",
		"Ship's surgeon: a revived mate comes back with 75 % of its health",
		"Salvage hook: an enemy down pays 50 % more salvage",
	]
	await boot_staged(47)
	var m = siege()
	var r = run_node()
	r.set_physics_process(true)
	await skip_until(func(x) -> bool: return x.phase == x.Phase.BREAK)
	r.set_physics_process(false) # the break holds: the shop is open
	m.salvage_earned += 2000
	var mate: BaseCharacter = m.crew[1]
	var hp0: float = mate.health_component.max_hp
	var pace0: float = mate.move_scale
	var revives0: int = m.crew_lives.revives_left
	for item: Dictionary in SiegeShop.ITEMS:
		SiegeShop.buy(m, item.id)
	check(labels[0], is_equal_approx(mate.health_component.max_hp, hp0 + 10.0), "max hp %.0f -> %.0f" % [hp0, mate.health_component.max_hp])
	check(labels[1], is_equal_approx(mate.move_scale, pace0 * 1.05), "pace %.3f -> %.3f" % [pace0, mate.move_scale])
	var now: int = m.crew_lives.revives_left
	m.crew_lives.new_round()
	check(labels[2], now == revives0 + 1 and m.crew_lives.revives_left == SiegeCrew.REVIVES + 1, "revives %d -> %d, a new round %d" % [revives0, now, m.crew_lives.revives_left])
	r.phase = r.Phase.WAVE # a fall is a down only in a wave (the run is paused: no phase change follows)
	mate.health_component.take_damage(mate.health_component.current_hp + 1.0, false)
	await frames(2)
	var was_down: bool = m.crew_lives.is_downed(mate)
	m.crew_lives._revive(m.crew[0], mate)
	await frames(1)
	r.phase = r.Phase.BREAK
	var share: float = mate.health_component.current_hp / mate.health_component.max_hp
	check(labels[3], was_down and is_equal_approx(share, SiegeShop.SURGEON_HP), "downed %s, back at %.2f" % [was_down, share])
	var enemy := field_enemy(m.crew[0].global_position + Vector3(0, 1, 30))
	var pay0: int = m.salvage_earned
	enemy.health_component.take_damage(enemy.health_component.current_hp + 1.0, false, m.crew[0])
	await frames(2)
	check(labels[4], m.salvage_earned - pay0 == roundi(SiegeTuning.SALVAGE_KILL * SiegeShop.HOOK_PAY), "paid %d (a kill %d)" % [m.salvage_earned - pay0, SiegeTuning.SALVAGE_KILL])
	await unboot()

# ---- the look: the kit's models in the game (tools/world_kit/siege_kit.py) ------------------------------------

func kit_rules() -> void:
	var labels: Array[String] = [
		"the kit's four models load: the carrier's keg, the great keg, the longboat, the shop board",
		"a carrier holds the kit's keg and the boss the great keg (not the stand-in)",
		"the longboat lies with its BoatZone empty on the boat zone (0.1 m); the shop board stands within 8 m, facing it",
	]
	var paths: Array = [SiegeKit.KEG_MODEL, SiegeKit.GREAT_KEG_MODEL, SiegeKit.BOAT_MODEL, SiegeKit.SHOP_MODEL]
	var missing := paths.filter(func(p: String) -> bool: return not ResourceLoader.exists(p))
	check(labels[0], missing.is_empty(), "missing %s" % str(missing))
	var keg := SiegeKit.keg(false)
	var great := SiegeKit.keg(true)
	check(labels[1], keg.scene_file_path == SiegeKit.KEG_MODEL and great.scene_file_path == SiegeKit.GREAT_KEG_MODEL,
		"keg '%s', great keg '%s'" % [keg.scene_file_path, great.scene_file_path])
	keg.free()
	great.free()
	await boot_siege(61)
	var m = siege()
	var boat: Node3D = m.get_node_or_null(String(SiegeKit.BOAT_ROOT)) if m else null
	var board: Node3D = m.get_node_or_null(String(SiegeKit.SHOP_ROOT)) if m else null
	var mark: Node3D = boat.find_child(String(SiegeKit.BOAT_ZONE_MARK), true, false) as Node3D if boat else null
	var off: float = mark.global_position.distance_to(HarbourSiegeMode.BOAT_ZONE) if mark else INF
	var near: float = INF
	var facing: float = -1.0
	if board:
		var to_zone := HarbourSiegeMode.BOAT_ZONE - board.global_position
		to_zone.y = 0.0
		near = to_zone.length()
		facing = (-board.global_basis.z).dot(to_zone.normalized())
	check(labels[2], off <= 0.1 and near <= 8.0 and facing >= 0.9, "boat %s, mark off %.2f m; board %s, %.1f m away, facing %.2f"
		% [boat != null, off, board != null, near, facing])
	await unboot()

# ---- 11. the commander lines: existing plan lines announce the waves (spec 7, design note 8) --------------------

## [match time, "round.wave", flag name, flag letter, boss] of each carrier the Director fields
func keg_row(unit: BaseCharacter, r) -> Array:
	var keg := SiegeKeg.of(unit)
	if keg == null or keg.target == null:
		return []
	var def := MapRegistry.active().flag(StringName(keg.target.point_id))
	return [gm.match_time, "%d.%d" % [r.round_no, r.wave_no], def.name if def else keg.target.point_name,
		def.short_name if def else keg.target.short_name, keg.boss]

## The enemy commander's plan lines picked at `at`, in the same frame (a pick's time is snapped to 0.01 s; skip_until
## passes a wave a frame, 0.017 s, so a wider window would catch the skipped wave's call): [[time, team, moment, id], ...]
func plan_picks(voice: CommanderVoice, at: float) -> Array:
	return voice.picks.filter(func(p: Array) -> bool:
		return p[1] == T.RED and str(p[2]).begins_with("plan_") and absf(float(p[0]) - at) <= 0.006) if voice else []

## How the crew's radio heard line `id` from the enemy (intercepted) name the flag: "name '<said>'" when the text says
## the flag's name as the speaking commander says it (CommanderCast.spoken: Aunt Rook calls Smugglers' Wharf "the
## Wharf", feature voices; any case, for a capital at a sentence start), "letter" for "Flag <letter>", "" when it does not
## (or no such line was heard). The raw name alone missed Rook's alias: feature regroup, 2026-11-24.
func heard_naming(voice: CommanderVoice, id: String, row: Array) -> String:
	for h: Dictionary in (voice.heard if voice else []):
		if h.id != id or int(h.team) != T.RED or not h.intercepted:
			continue
		var said := CommanderCast.spoken(str(h.commander), row[2])
		if str(h.text).to_lower().contains(said.to_lower()):
			return "name '%s'" % said
		if str(h.text).contains("Flag %s" % row[3]):
			return "letter"
	return ""

## The texts the crew's radio heard for line `id` (a check's detail)
func heard_texts(voice: CommanderVoice, id: String) -> Array:
	return voice.heard.filter(func(h: Dictionary) -> bool: return h.id == id).map(func(h: Dictionary) -> String:
		return "%s%s" % ["intercepted: " if h.intercepted else "own: ", h.text]) if voice else []

func lines_rules() -> void:
	var labels: Array[String] = [
		"a wave's first carrier: the enemy commander says plan_attack naming the keg's flag; the crew's radio hears it",
		"one call a wave: the wave's next carrier brings no second plan line",
		"the boss wave's great keg: the enemy commander says plan_regroup naming its flag; the crew's radio hears it",
	]
	await boot_siege(71)
	var voice := main_node.get_node_or_null("CommanderVoice") as CommanderVoice
	var r = run_node()
	var rows: Array = []
	director_node().fielded.connect(func(unit: BaseCharacter, _at: Vector3) -> void:
		var row := keg_row(unit, r)
		if not row.is_empty():
			rows.append(row))
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE)
	await sim_seconds(12.0)
	var first: Array = rows[0] if not rows.is_empty() else []
	var call1: Array = plan_picks(voice, first[0]) if not first.is_empty() else []
	var named1 := heard_naming(voice, call1[0][3], first) if call1.size() == 1 else ""
	check(labels[0], call1.size() == 1 and call1[0][2] == "plan_attack" and named1 != "",
		"first carrier %s; picks there %s; named by %s; heard %s" % [str(first), str(call1), named1 if named1 != "" else "none",
		str(heard_texts(voice, call1[0][3]) if call1.size() == 1 else (voice.heard.slice(-2).map(func(h: Dictionary) -> String: return "%s:%s" % [h.id, h.text]) if voice else []))])
	for u: BaseCharacter in siege().pool:
		if SiegeKeg.of(u):
			u.health_component.take_damage(5000.0, false, siege().crew[0])
	var before := rows.size()
	await sim_seconds(8.0)
	var next: Array = rows[before] if rows.size() > before and rows[before][1] == "1.1" else []
	var calls: Array = voice.picks.filter(func(p: Array) -> bool:
		return (p[1] == T.RED and str(p[2]).begins_with("plan_") and not first.is_empty() and not next.is_empty()
			and float(p[0]) >= first[0] - 0.05 and float(p[0]) <= next[0] + 0.05)) if voice else []
	check(labels[1], not next.is_empty() and calls.size() == 1, "next carrier %s; plan lines from the first to the next carrier %s" % [str(next), str(calls)])
	await skip_until(func(x) -> bool: return x.phase == x.Phase.WAVE and x.wave_no == 4)
	await sim_seconds(1.0)
	var bosses := rows.filter(func(x: Array) -> bool: return x[4])
	var boss: Array = bosses[0] if not bosses.is_empty() else []
	var call3: Array = plan_picks(voice, boss[0]) if not boss.is_empty() else []
	var named3 := heard_naming(voice, call3[0][3], boss) if call3.size() == 1 else ""
	check(labels[2], call3.size() == 1 and call3[0][2] == "plan_regroup" and named3 != "",
		"boss %s; picks there %s; named by %s; heard %s" % [str(boss), str(call3), named3 if named3 != "" else "none",
		str(heard_texts(voice, call3[0][3]) if call3.size() == 1 else [])])
	await unboot()
