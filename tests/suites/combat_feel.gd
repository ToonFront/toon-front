extends "res://tests/lib/test_case.gd"
# Combat feel, GAME_DESIGN 7.1-7.3 and the combat report's section 4:
#   1. the first round after a pause is exact (0.25 s, or 1.5 refire times when longer: the pistol at full rate is no
#      pause), held fire keeps its bloom (15 m: paused 100 % torso, held 45-65 %); online the pause is counted in
#      command numbers, so the client's tracer and the server's round agree even when a command is lost
#   2. the time-to-kill rules: duel TTK (bot aim, 15 m, median of 60) 1.8-2.4 s, all-head floor 0.5 s for every
#      weapon (the Blazing Barrel's burn counted), skill ratio (bot-aim over perfect-aim TTK at 15 m) 1.25-1.6
#   3. no random damage: a lint over the damage path, and every round deals the stat sheet's number
#   4. the damage-direction arc, the blocked-shot puff and the kill marker, staged offline and through the net
#      client's own event handlers (EV_HIT, EV_KILL, EV_SHOT as the server sends them)
# The new classes are reached by name (get, node groups) so this file also runs on a build without them and fails
# there line by line instead of not compiling.

const TRIALS := 60
# The duel TTK, skill ratio and held-fire checks: at 60 runs every SMG spread flipped on seeds (21-30 % of blocks
# failed, the median is quantised at one refire), at 240 the D20 spread fails 0 of 40 blocks (feature arms probe).
const DUEL_TRIALS := 240
const PAUSE_S := 0.25 # GAME_DESIGN 7.2: "after 0.25 s without firing the cone is 0 deg"
const PAUSED_EVERY_TICKS := 18 # 0.3 s: the design's check fires one round every 0.3 s
const PISTOL_PAUSED_EVERY_TICKS := 31 # 0.52 s: the pistol's pause is 1.5 refire times (30 ticks at 3 a second, D20)
const ARC_TOLERANCE_DEG := 10.0
const RAND_TOKEN := "(?<![A-Za-z0-9_])(randf|randi|randfn|randf_range|randi_range|rand_range|RandomNumberGenerator)(?![A-Za-z0-9_])|_rng\\b|\\brng\\."

# ---- helpers ----------------------------------------------------------------------------

# Bot aim for the TTK rules: the base commit's normal sheet (aim error 0.35 m, head 25 %), frozen here so a change to
# the live bot sheets (the bots lane) does not move these numbers. At merge it can point at the bots lane's frozen
# reference duel sheet instead.
# (A copy of the loaded sheet, not BotDifficulty.new(): a sheet made in a --script run before the .tres files load
# leaves them loading as plain Resources.)
static func reference_bot_aim() -> BotDifficulty:
	var sheet := BotBrain.DEFAULT_DIFFICULTY.duplicate() as BotDifficulty
	sheet.aim_error_radius = 0.35
	sheet.head_aim_chance = 0.25
	return sheet

# A method's answer, or null on a build that has no such method (this suite also runs on the base commit)
static func ask(obj: Object, method: String) -> Variant:
	return obj.call(method) if obj.has_method(method) else null

func lone_pair(dist: float) -> Array:
	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 0))
	var victim := lone_character(BaseCharacter.Team.RED, Vector3(dist, 0, 0))
	victim.rotation.y = yaw_towards(victim.global_position, shooter.global_position)
	return [shooter, victim]

func angle_deg(a: Vector3, b: Vector3) -> float:
	return rad_to_deg(a.normalized().angle_to(b.normalized()))

# One victim, trigger held (or pressed once a round for a semi-automatic) until the victim dies, as balance.gd
# measures it. `sheet` = the bot difficulty that aims; null = perfect aim at the centre of mass. `head` = perfect aim
# at the head. `burn` = the Blazing Barrel is on and the victim's burn ticks run. Returns [seconds, hits, shots].
func kill_run(shooter: BaseCharacter, victim: BaseCharacter, weapon: WeaponBase, sheet: BotDifficulty, head: bool = false, burn: bool = false) -> Array:
	victim.health_component.reset()
	victim.burn_ticks_remaining = 0
	weapon.reset_state()
	var hits := 0
	var shots := 0
	var origin := shooter.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	for f in 900:
		weapon.process_weapon(TICK, true)
		if burn:
			victim.process_abilities_and_buffs(TICK)
			if victim.health_component.is_dead:
				return [f / 60.0, hits, shots]
		if weapon.can_fire():
			var aim := victim.global_position + Vector3(0, victim.head_height if head else victim.aim_height, 0)
			if sheet:
				aim = BotBrain.sample_aim_point(victim, sheet)
			var hp0: float = victim.health_component.current_hp
			var r: Dictionary = weapon.fire(origin, (aim - origin).normalized(), burn, shooter)
			shots += 1
			if victim.health_component.current_hp < hp0:
				hits += 1
				if burn and r.get("target") == victim:
					victim.apply_burn_debuff(shooter)
			if victim.health_component.is_dead:
				return [f / 60.0, hits, shots]
	return [-1.0, hits, shots]

# The text of `func name(` in `source` up to the next top-level declaration ("" when there is none)
static func function_body(source: String, fname: String) -> String:
	var rx := RegEx.create_from_string("(?m)^(static )?func %s\\(" % fname)
	var m := rx.search(source)
	if m == null:
		return ""
	var end := RegEx.create_from_string("(?m)^(static func |func |class |const |var |signal |@export|@onready|enum )").search(source, m.get_end())
	return source.substr(m.get_start(), (end.get_start() if end else source.length()) - m.get_start())

# The argument text of every call of `callee(` in `source`, up to the matching parenthesis
static func call_args(source: String, callee: String) -> Array:
	var out: Array = []
	var at := source.find(callee + "(")
	while at >= 0:
		var i := at + callee.length() + 1
		var depth := 1
		var start := i
		while i < source.length() and depth > 0:
			var ch := source[i]
			if ch == "(":
				depth += 1
			elif ch == ")":
				depth -= 1
			i += 1
		out.append(source.substr(start, i - 1 - start))
		at = source.find(callee + "(", i)
	return out

# The damage path, by file and function: where a damage value is made, carried or applied
const DAMAGE_PATH := {
	"res://scripts/weapon_base.gd": ["fire"],
	"res://scripts/hit_box.gd": ["receive_damage"],
	"res://scripts/health_component.gd": ["take_damage"],
	"res://scripts/base_character.gd": ["fire_weapon", "apply_burn_debuff", "process_abilities_and_buffs"],
	"res://scripts/net/net_server.gd": ["_run_commands"],
}

# Lint: no random call in a damage-path function, and none in the arguments of any take_damage / receive_damage
# call in `sources` (path -> text). Returns the violations as "path:func" / "path:call(args)".
static func random_damage_violations(sources: Dictionary) -> Array:
	var rand := RegEx.create_from_string(RAND_TOKEN)
	var bad: Array = []
	for path: String in sources:
		var text: String = sources[path]
		for fname: String in DAMAGE_PATH.get(path, []):
			var body := function_body(text, fname)
			if body == "":
				bad.append("%s: %s() not found (update DAMAGE_PATH)" % [path, fname])
			elif rand.search(body):
				bad.append("%s:%s" % [path, fname])
		for callee in ["take_damage", "receive_damage", ".heal"]:
			for args: String in call_args(text, callee):
				if rand.search(args):
					bad.append("%s:%s(%s)" % [path, callee, args])
	return bad

func scripts_under(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for sub in d.get_directories():
		out.append_array(scripts_under(dir.path_join(sub)))
	return out

# ---- run ----------------------------------------------------------------------------------

func run() -> void:
	base_bodies() # D20: this suite measures the base body (100 HP, 6.5 m/s, the SMG)
	seed(77)
	await first_round_rules()
	await ttk_rules()
	await no_random_damage()
	await feedback_staged()

# ---- 1. the first round after a pause -----------------------------------------------------

func first_round_rules() -> void:
	var pair := lone_pair(15.0)
	var shooter: BaseCharacter = pair[0]
	var victim: BaseCharacter = pair[1]
	await frames(3)
	var smg: WeaponBase = shooter.weapons[0]
	var pistol: WeaponBase = shooter.weapons[1]
	for w: WeaponBase in [smg, pistol]:
		(w.get_node("FX") as WeaponFX).enabled = false
	check("the pause before an exact round: SMG 0.25 s (15 ticks), pistol 1.5 refire times (%d ticks, %.2f s)" % [ceili(90.0 / pistol.stats.fire_rate - 0.001), 1.5 / pistol.stats.fire_rate],
		ask(smg, "rest_ticks") == 15 and ask(pistol, "rest_ticks") == ceili(90.0 / pistol.stats.fire_rate - 0.001), "%s / %s" % [ask(smg, "rest_ticks"), ask(pistol, "rest_ticks")])

	# unit level, into the sky (no target): the direction a round leaves along
	var sky := Vector3(0, 200, 0)
	var aim := Vector3(0.3, 0.2, -0.93).normalized()
	var landed: Array = []
	var grab := func(from: Vector3, to: Vector3, _n: Vector3, _s: int, _b: bool) -> void: landed.append(to)
	smg.shot_resolved.connect(grab)
	var rested_worst := 0.0
	var held_moved := 0
	var short_moved := 0
	for i in 200:
		smg.reset_state()
		# a long burst first: the cone is fully open, then the trigger rests PAUSE_S (15 ticks)
		for k in 30:
			smg.process_weapon(TICK, true)
			if smg.can_fire():
				smg.fire(sky, aim, false, shooter)
		for k in 15:
			smg.process_weapon(TICK, false)
		landed.clear()
		smg.fire_cooldown = 0.0
		smg.fire(sky, aim, false, shooter)
		rested_worst = maxf(rested_worst, angle_deg(aim, landed[0] - sky))
		# held: the next round, one refire later (6-7 ticks, 0.1 s at 10 rps), keeps the cone
		for k in ceili(1.0 / (smg.stats.fire_rate * TICK) - 0.001):
			smg.process_weapon(TICK, true)
		smg.fire(sky, aim, false, shooter)
		held_moved += 1 if angle_deg(aim, landed[1] - sky) > 0.01 else 0
		# a pause shorter than PAUSE_S (0.2 s) is no pause
		for k in 12:
			smg.process_weapon(TICK, false)
		smg.fire_cooldown = 0.0
		smg.fire(sky, aim, false, shooter)
		short_moved += 1 if angle_deg(aim, landed[2] - sky) > 0.01 else 0
	smg.shot_resolved.disconnect(grab)
	check("200 rounds after a %.2f s pause (from a full bloom) all leave exactly along the aim" % PAUSE_S, rested_worst < 0.001, "worst %.4f deg" % rested_worst)
	check("held fire keeps its cone: the round one refire later leaves off the aim (at least 190 of 200)", held_moved >= 190, "%d of 200" % held_moved)
	check("a 0.2 s pause is not a pause: that round keeps its cone too (at least 190 of 200)", short_moved >= 190, "%d of 200" % short_moved)
	# the pistol at its full rate (semi-automatic: one press a round, as fast as it fires) is no laser
	landed.clear()
	pistol.shot_resolved.connect(grab)
	var exact_full_rate := 0
	var full_rate_rounds := 0
	for mag in 40:
		pistol.reset_state()
		landed.clear()
		while pistol.current_ammo > 0:
			pistol.process_weapon(TICK, true)
			if pistol.can_fire():
				pistol.fire(sky, aim, false, shooter)
		for k in range(1, landed.size()): # the first round of a fresh magazine has rested: skip it
			full_rate_rounds += 1
			exact_full_rate += 1 if angle_deg(aim, landed[k] - sky) < 0.0005 else 0
	pistol.shot_resolved.disconnect(grab)
	# a round drawn from the 0.8 deg cone lands within 0.0005 deg of the aim once in 1600: at most 2 by chance
	check("the pistol fired at its full rate (one round every %.2f s) is not exact after its first round: at most 2 of %d by chance" % [1.0 / pistol.stats.fire_rate, full_rate_rounds],
		full_rate_rounds >= 250 and exact_full_rate <= 2, "%d exact of %d" % [exact_full_rate, full_rate_rounds])

	# the design's check: 15 m, perfect aim at the centre of mass
	for w: WeaponBase in [smg, pistol]:
		victim.health_component.max_hp = 100000.0
		victim.health_component.reset()
		w.reset_state()
		var origin := shooter.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
		var chest := victim.global_position + Vector3(0, victim.aim_height, 0)
		var torso := 0
		var rounds := 0
		while rounds < TRIALS:
			for k in (PAUSED_EVERY_TICKS if w == smg else PISTOL_PAUSED_EVERY_TICKS):
				w.process_weapon(TICK, false)
			if w.current_ammo <= 0:
				w.finish_reload()
			var r: Dictionary = w.fire(origin, (chest - origin).normalized(), false, shooter)
			rounds += 1
			if r.get("target") == victim and not r.get("is_headshot", false):
				torso += 1
		var tag := "smg" if w == smg else "pistol"
		metric("%s_paused_torso_share_15m" % tag, torso / float(rounds))
		check("15 m, perfect aim, one round every %.2f s: %s lands 100 %% torso (%d rounds)" % [(PAUSED_EVERY_TICKS if w == smg else PISTOL_PAUSED_EVERY_TICKS) / 60.0, w.weapon_name, rounds], torso == rounds, "%d of %d" % [torso, rounds])
	victim.health_component.max_hp = 100.0
	victim.health_component.reset()

	# held fire at 15 m, perfect aim: rounds until the kill, as balance measures it
	var hits := 0
	var shots := 0
	for i in DUEL_TRIALS:
		var r: Array = kill_run(shooter, victim, smg, null)
		hits += r[1]
		shots += r[2]
	var held_rate := hits / maxf(1.0, shots)
	metric("smg_held_hit_rate_perfect_15m", held_rate)
	between("15 m, perfect aim, trigger held: the SMG lands 45-65 % (the cone, not the player, still costs rounds)", held_rate, 0.45, 0.65)
	shooter.queue_free()
	victim.queue_free()
	await frames(2)
	await net_pause_agrees()

# Online: a client (prediction) and the server run the same commands through NetSim.step. The server never gets one
# command of the pause. The round after it must be exact on both ends: the pause counts command numbers, not the
# ticks each end happened to run (the tracer takes the server's line, NET.md).
func net_pause_agrees() -> void:
	var client_unit := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 0))
	var server_unit := lone_character(BaseCharacter.Team.BLUE, Vector3(0, 0, 40))
	await frames(3)
	for u: BaseCharacter in [client_unit, server_unit]:
		(u.weapons[0].get_node("FX") as WeaponFX).enabled = false
	var client_seat := NetSim.Seat.new()
	var server_seat := NetSim.Seat.new()
	var rest: int = ask(client_unit.weapons[0], "rest_ticks") if client_unit.weapons[0].has_method("rest_ticks") else 15
	var last_shot := -1
	var resume := -1
	var lost := -1
	var pairs: Array = [] # [seq, client dir, server dir, aim]
	for seq in range(1, 60):
		var cmd := NetCmd.new()
		cmd.seq = seq
		cmd.aim_yaw = 0.3
		cmd.aim_pitch = 0.2
		cmd.origin_offset = Vector3(0, 1.2, 0)
		var holding := seq <= 8 or (resume > 0 and seq >= resume)
		cmd.buttons = NetCmd.FIRE_HELD if holding else 0
		cmd.quantise()
		var c: Dictionary = NetSim.step(client_unit, cmd, client_seat, TICK, false)
		var srv: Dictionary = {} if seq == lost else NetSim.step(server_unit, cmd, server_seat, TICK, true)
		if not c.is_empty() and seq <= 8:
			last_shot = seq
		if seq == 8:
			resume = last_shot + rest
			lost = last_shot + 5
		if not c.is_empty() and not srv.is_empty() and seq >= resume and resume > 0:
			pairs.append([seq, (c.position - c.origin).normalized(), (srv.position - srv.origin).normalized(), cmd.aim_direction()])
	var first: Array = pairs[0] if not pairs.is_empty() else [0, Vector3.ZERO, Vector3.ONE, Vector3.UP]
	check("net: the round after a %d-command pause leaves exactly along the aim on the client and on the server, though the server lost one command of it" % rest,
		first[0] == resume and angle_deg(first[1], first[3]) < 0.001 and angle_deg(first[2], first[3]) < 0.001,
		"seq %d (resume %d, lost %d): client %.4f deg, server %.4f deg off" % [first[0], resume, lost, angle_deg(first[1], first[3]), angle_deg(first[2], first[3])])
	var same := pairs.filter(func(r: Array) -> bool: return angle_deg(r[1], r[2]) < 0.001).size()
	check("net: and the client's tracer and the server's round take one line for the next rounds too", pairs.size() >= 3 and same == pairs.size(), "%d of %d" % [same, pairs.size()])
	client_unit.queue_free()
	server_unit.queue_free()
	await frames(2)

# ---- 2. time to kill ----------------------------------------------------------------------

func ttk_rules() -> void:
	var pair := lone_pair(15.0)
	var shooter: BaseCharacter = pair[0]
	var victim: BaseCharacter = pair[1]
	await frames(3)
	var smg: WeaponBase = shooter.weapons[0]
	var pistol: WeaponBase = shooter.weapons[1]
	for w: WeaponBase in [smg, pistol]:
		(w.get_node("FX") as WeaponFX).enabled = false

	var medians := {}
	for sheet in [null, reference_bot_aim()]:
		var times: Array = []
		for i in DUEL_TRIALS:
			var r: Array = kill_run(shooter, victim, smg, sheet)
			if r[0] >= 0.0:
				times.append(r[0])
		times.sort()
		medians[sheet == null] = percentile(times, 0.5)
	var bot_ttk: float = medians[false]
	var perfect_ttk: float = medians[true]
	metric("smg_ttk_median_bot_15m", bot_ttk)
	metric("smg_ttk_median_perfect_15m", perfect_ttk)
	between("duel TTK: bot aim, 15 m, median of %d runs is in the 1.8-2.4 s band (GAME_DESIGN 7.1)" % DUEL_TRIALS, bot_ttk, 1.8, 2.4, " s")
	var ratio := bot_ttk / maxf(0.01, perfect_ttk)
	metric("skill_ratio_15m", ratio)
	between("skill ratio at 15 m: bot-aim TTK over perfect-aim TTK is 1.25-1.6 (aim counts, but not everything)", ratio, 1.25, 1.6)

	# the all-head floor: stat sheet arithmetic, with and without the Blazing Barrel's burn
	var burn_hit := BaseCharacter.BURN_DAMAGE_PER_SEC * BaseCharacter.BURN_TICK_INTERVAL
	for w: WeaponBase in [smg, pistol]:
		var heads := ceilf(100.0 / w.stats.damage_head)
		var sheet_ttk := (heads - 1.0) / w.stats.fire_rate
		# with the burn: rounds at k / rate, burn ticks every interval after the first round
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
				hp -= w.stats.damage_head
				next_round += 1.0 / w.stats.fire_rate
		metric("%s_all_head_ttk_sheet" % w.stats.display_name.to_snake_case(), sheet_ttk)
		check("all-head floor, stat sheet: %s needs %d headshots, %.2f s, burn counted %.2f s: 0.50 s or more" % [w.weapon_name, int(heads), sheet_ttk, t],
			sheet_ttk >= 0.5 - 1e-6 and t >= 0.5 - 1e-6)
		# and measured in the engine: exact aim at the head, as fast as the weapon fires, the barrel lit
		var saved := [w.stats.base_spread_deg, w.stats.max_spread_deg]
		w.stats.base_spread_deg = 0.0
		w.stats.max_spread_deg = 0.0
		var fastest := INF
		for burn in [false, true]:
			var r: Array = kill_run(shooter, victim, w, null, true, burn)
			if r[0] >= 0.0:
				fastest = minf(fastest, r[0])
		w.stats.base_spread_deg = saved[0]
		w.stats.max_spread_deg = saved[1]
		check("all-head floor, measured: %s with every round a headshot (and with the burn) kills in 0.50 s or more" % w.weapon_name, fastest >= 0.5 - 1e-6 and fastest < INF, "%.3f s" % fastest)
	shooter.queue_free()
	victim.queue_free()
	await frames(2)

# ---- 3. no random damage --------------------------------------------------------------------

func no_random_damage() -> void:
	var sources := {}
	for path in scripts_under("res://scripts"):
		sources[path] = FileAccess.get_file_as_string(path)
	var bad := random_damage_violations(sources)
	check("lint: no randf / randi / RNG in the damage path (%d functions) or in any take_damage / receive_damage / heal call" % DAMAGE_PATH.values().reduce(func(n, l): return n + l.size(), 0),
		bad.is_empty(), str(bad))
	# the lint bites (its own self-test, on made-up sources): a damage spread in fire(), a random crit in a damage call
	var spread_src := {"res://scripts/weapon_base.gd": "func fire(origin, direction):\n\tdamage_dealt = stats.damage_torso * randf_range(0.9, 1.1)\n"}
	check("and the lint catches a damage spread written into WeaponBase.fire (its own self-test)", random_damage_violations(spread_src).has("res://scripts/weapon_base.gd:fire"))
	var crit_src := {"res://scripts/hit_box.gd": "func receive_damage(amount):\n\tpass\n\nfunc other():\n\thealth_component.take_damage(amount * (3.0 if randf() < 0.05 else 1.0), false)\n"}
	check("and a random crit in any take_damage call", random_damage_violations(crit_src).size() == 1, str(random_damage_violations(crit_src)))
	check("damage numbers are written only in the data files: no script assigns damage_torso or damage_head",
		sources.keys().filter(func(p): return RegEx.create_from_string("\\.damage_(torso|head)\\s*[-+*/]?=[^=]").search(sources[p]) != null).is_empty())

	# runtime: every round that lands deals exactly the sheet's number, with real spread, from both weapons
	var pair := lone_pair(8.0)
	var shooter: BaseCharacter = pair[0]
	var victim: BaseCharacter = pair[1]
	await frames(3)
	victim.health_component.max_hp = 1e9
	victim.health_component.reset()
	var seen := {}
	var off: Array = []
	victim.health_component.damage_taken.connect(func(amount: float, head: bool, _a: Node) -> void: seen[amount] = true)
	for w: WeaponBase in [shooter.weapons[0], shooter.weapons[1]]:
		(w.get_node("FX") as WeaponFX).enabled = false
		w.reset_state()
		var origin := shooter.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
		for i in 400:
			w.process_weapon(TICK, true)
			if w.current_ammo <= 0:
				w.finish_reload()
			w.fire_cooldown = 0.0
			var aim := BotBrain.sample_aim_point(victim, reference_bot_aim())
			var r: Dictionary = w.fire(origin, (aim - origin).normalized(), false, shooter)
			var dealt: float = r.get("damage", 0.0)
			if r.get("target") == victim and dealt != (w.stats.damage_head if r.get("is_headshot") else w.stats.damage_torso):
				off.append(dealt)
	var sheet: Array = [shooter.weapons[0].stats.damage_torso, shooter.weapons[0].stats.damage_head, shooter.weapons[1].stats.damage_torso, shooter.weapons[1].stats.damage_head]
	check("800 rounds with spread and bot aim: every hit deals exactly the stat sheet's torso or head number", off.is_empty() and seen.size() >= 3 and seen.keys().all(func(v): return v in sheet), "off %s, seen %s" % [str(off.slice(0, 5)), str(seen.keys().slice(0, 6))])
	shooter.queue_free()
	victim.queue_free()
	await frames(2)

# ---- 4. the feedback, staged ------------------------------------------------------------------

func arcs_of(hud: HUD) -> Array:
	var arc: Variant = hud.get("damage_arc")
	return arc.call("arcs") if arc != null else []

func kills_shown(hud: HUD) -> int:
	var marker: Variant = hud.get("kill_marker")
	return int(marker.get("shown")) if marker != null else -1

func puffs() -> int:
	var fx := root.get_tree().get_first_node_in_group("blocked_shot_fx")
	return int(fx.get("shown")) if fx else 0

func shoot_once() -> void:
	Input.action_press("shoot")
	await frames(1)
	Input.action_release("shoot")
	await frames(1)

func feedback_staged() -> void:
	await boot(61)
	var hud: HUD = main_node.get_node("HUD")
	var p := player()
	for c in characters():
		if c != p:
			c.set_physics_process(false)
			var b := brain_of(c)
			if b:
				b.set_physics_process(false)
	for f in flags():
		f.set_process(false)
	var foes: Array = team_units(BaseCharacter.Team.RED)
	var mates: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return c != p)
	for i in foes.size():
		place(foes[i], Vector3(55, 0, 28 - i * 2))
	for i in mates.size():
		place(mates[i], Vector3(55, 0, 10 - i * 2))
	place(p, Vector3(-20, 0.1, -25), -90.0)
	p.force_mouse_focus = true
	for c in characters():
		for w: WeaponBase in c.weapons:
			w.stats.base_spread_deg = 0.0
			w.stats.max_spread_deg = 0.0
	await sim_seconds(0.3)
	var fwd: Vector3 = -p.camera.global_transform.basis.z
	fwd = Vector3(fwd.x, 0, fwd.z).normalized()
	var right := fwd.cross(Vector3.UP).normalized()
	var chest := p.global_position + Vector3(0, p.aim_height, 0)

	# ---------- the damage-direction arc ----------
	check("the HUD has a damage-direction arc", hud.get("damage_arc") != null)
	check("and no arc shows before a hit", arcs_of(hud).is_empty())
	var left_foe: BaseCharacter = foes[0]
	place(left_foe, p.global_position - right * 10.0)
	var back_foe: BaseCharacter = foes[1]
	place(back_foe, p.global_position - fwd * 12.0)
	await frames(2)
	var fire_at := func(shooter: BaseCharacter, point: Vector3) -> Dictionary:
		var w: WeaponBase = shooter.current_weapon
		w.fire_cooldown = 0.0
		var from: Vector3 = shooter.global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
		return w.fire(from, (point - from).normalized(), false, shooter)
	var hit: Dictionary = fire_at.call(left_foe, chest)
	await frames(1)
	var arcs := arcs_of(hud)
	check("a hit from an enemy 90 deg to the left draws one arc", hit.get("target") == p and arcs.size() == 1, "hit %s, %d arcs" % [hit.get("target"), arcs.size()])
	var b_left: float = arcs[0].bearing_deg if arcs.size() == 1 else 999.0
	check("its bearing points at the shooter: -90 deg within %.0f" % ARC_TOLERANCE_DEG, absf(b_left + 90.0) <= ARC_TOLERANCE_DEG, "%.1f deg" % b_left)
	var w12: float = arcs[0].width if arcs.size() == 1 else 0.0
	fire_at.call(back_foe, p.global_position + Vector3(0, p.head_height, 0))
	await frames(1)
	arcs = arcs_of(hud)
	var behind := arcs.filter(func(a): return a.shooter == back_foe)
	var b_back: float = behind[0].bearing_deg if behind.size() == 1 else 999.0
	check("a hit from behind draws a second arc at 180 deg within %.0f" % ARC_TOLERANCE_DEG, arcs.size() == 2 and absf(absf(b_back) - 180.0) <= ARC_TOLERANCE_DEG, "%d arcs, %.1f deg" % [arcs.size(), b_back])
	check("the heavier hit (a 15 headshot over an 11) draws the thicker arc", behind.size() == 1 and float(behind[0].width) > w12 and w12 > 0.0, "%.1f vs %.1f px" % [behind[0].width if behind.size() else 0.0, w12])
	# the arc turns with the view: the player turns 90 deg left, the left shooter is now ahead
	p.rotation.y += PI / 2.0
	await frames(2)
	arcs = arcs_of(hud).filter(func(a): return a.shooter == left_foe)
	check("turning 90 deg toward the shooter brings its arc to the top (0 deg within %.0f)" % ARC_TOLERANCE_DEG, arcs.size() == 1 and absf(arcs[0].bearing_deg) <= ARC_TOLERANCE_DEG, str(arcs.map(func(a): return a.bearing_deg)))
	p.rotation.y -= PI / 2.0
	await sim_seconds(0.5)
	arcs = arcs_of(hud)
	check("half-way it is fading (alpha under 1, over 0)", arcs.size() == 2 and arcs.all(func(a): return a.alpha < 0.95 and a.alpha > 0.05), str(arcs.map(func(a): return a.alpha)))
	await sim_seconds(0.55)
	check("and gone after 1.0 s", arcs_of(hud).is_empty(), str(arcs_of(hud).size()))
	p.apply_burn_debuff(left_foe)
	p.process_abilities_and_buffs(BaseCharacter.BURN_TICK_INTERVAL)
	await frames(1)
	check("a burn tick (no round, no point) draws no arc", arcs_of(hud).is_empty() and p.health_component.current_hp < 100.0 - 15.0 - 11.0 + 0.1)
	p.burn_ticks_remaining = 0
	p.health_component.reset()

	# the same through the net client's handlers: the own unit's hp drops with no attacker (the snapshot), and the
	# shooter's round arrives as EV_SHOT (drawn through its weapon), in either order
	var nc := NetClient.new({})
	nc.gm = gm
	nc.player = p
	nc.seat = 0
	nc.units = {0: p, 7: left_foe, 8: back_foe, 3: mates[0]}
	var ev_shot := func(shooter_id: int, to: Vector3, surface: int) -> void:
		nc._events([{"type": NetProtocol.EV_SHOT, "shooter": shooter_id, "surface": surface, "blazing": false, "to": to, "normal": Vector3.UP}], 0, true)
		while not nc._pending_shots.is_empty():
			nc._draw_shot(nc._pending_shots.pop_front()[1])
	nc._life(p, {"hp": 88.0}, true)
	await frames(6) # the snapshot's hp is ahead of the interpolated picture the shot is drawn on
	check("net: a health drop with no attacker draws no arc yet", arcs_of(hud).is_empty())
	ev_shot.call(7, chest + Vector3(0.3, 0.1, 0.0), WeaponBase.Surface.CHARACTER)
	await frames(1)
	arcs = arcs_of(hud)
	check("net: the EV_SHOT that ended on the player names the shooter: the arc points left (-90 deg within %.0f)" % ARC_TOLERANCE_DEG,
		arcs.size() == 1 and absf(arcs[0].bearing_deg + 90.0) <= ARC_TOLERANCE_DEG, str(arcs.map(func(a): return a.bearing_deg)))
	await sim_seconds(1.1)
	ev_shot.call(8, chest + Vector3(0.0, 0.5, 0.2), WeaponBase.Surface.CHARACTER)
	ev_shot.call(7, mates[0].global_position + Vector3(0, 1, 0), WeaponBase.Surface.CHARACTER) # a round on a mate, far off
	await frames(3)
	nc._life(p, {"hp": 70.0}, true)
	await frames(1)
	arcs = arcs_of(hud)
	check("net: shot first, health drop after: the arc points behind (180 deg within %.0f), not at the round on a mate" % ARC_TOLERANCE_DEG,
		arcs.size() == 1 and absf(absf(arcs[0].bearing_deg) - 180.0) <= ARC_TOLERANCE_DEG, str(arcs.map(func(a): return a.bearing_deg)))
	await sim_seconds(1.1)
	p.health_component.reset()

	# ---------- the blocked-shot puff ----------
	var target: BaseCharacter = foes[2]
	target.health_component.max_hp = 10000.0
	target.health_component.reset()
	place(target, p.global_position + fwd * 16.0 + right * CameraRig.SHOULDER.x)
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 3.0, 0.4)
	shape.shape = box
	wall.add_child(shape)
	main_node.add_child(wall)
	wall.global_position = p.global_position + fwd * 8.0 + Vector3(0, 1.5, 0)
	wall.look_at(wall.global_position + fwd, Vector3.UP)
	await frames(3)
	await aim_at(p, body_point(target))
	var smg: WeaponBase = p.weapons[0]
	smg.current_ammo = 30
	smg.fire_cooldown = 0.0
	var p0 := puffs()
	var hp_before: float = target.health_component.current_hp
	var landed: Array = []
	var grab := func(_from: Vector3, to: Vector3, _n: Vector3, s: int, _b: bool) -> void: landed.append([to, s])
	smg.shot_resolved.connect(grab)
	await shoot_once()
	var fx := root.get_tree().get_first_node_in_group("blocked_shot_fx")
	var on_wall: bool = landed.size() == 1 and landed[0][1] == WeaponBase.Surface.WORLD
	check("staging: the round aimed at an enemy behind a wall hits the wall", on_wall and target.health_component.current_hp == hp_before, str(landed))
	check("a round that cover stops short of an enemy leaves one blocked-shot puff", puffs() == p0 + 1, "%d -> %d" % [p0, puffs()])
	check("the puff is where the round hit the wall", fx != null and on_wall and (fx.get("last_at") as Vector3).distance_to(landed[0][0]) < 0.01)
	await sim_seconds(0.4)
	# the same wall with no enemy behind it: a plain miss, the spark only
	place(target, p.global_position + fwd * 16.0 + right * 6.0)
	await frames(2)
	landed.clear()
	p0 = puffs()
	smg.fire_cooldown = 0.0
	await shoot_once()
	check("a round into the wall with no enemy behind it leaves no puff", landed.size() == 1 and landed[0][1] == WeaponBase.Surface.WORLD and puffs() == p0, "%s, %d -> %d" % [str(landed), p0, puffs()])
	await sim_seconds(0.4)
	place(target, p.global_position + fwd * 16.0 + right * CameraRig.SHOULDER.x)
	await frames(2)
	# net: a mate's round as the server's EV_SHOT, drawn by the client through the mate's weapon
	place(mates[0], p.global_position + right * 3.0)
	mates[0].rotation.y = yaw_towards(mates[0].global_position, target.global_position)
	await frames(2)
	var mate_from: Vector3 = mates[0].global_position + Vector3(0, BotBrain.MUZZLE_HEIGHT, 0)
	var enemy_chest := target.global_position + Vector3(0, target.aim_height, 0)
	var on_cover: Dictionary = p.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(mate_from, enemy_chest, 1))
	p0 = puffs()
	ev_shot.call(3, on_cover.get("position", enemy_chest), WeaponBase.Surface.WORLD)
	check("net: an EV_SHOT that ended on the cover in front of an enemy leaves a puff on the client", not on_cover.is_empty() and puffs() == p0 + 1, "%d -> %d" % [p0, puffs()])
	ev_shot.call(3, mate_from.lerp(enemy_chest, 0.97), WeaponBase.Surface.WORLD)
	check("net: a round reported WORLD that ended on the enemy's body, not on cover (a net client's own hit), leaves none", puffs() == p0 + 1, "%d -> %d" % [p0, puffs()])
	place(target, p.global_position + fwd * 16.0 + right * 6.0)
	await frames(2)
	ev_shot.call(3, on_cover.get("position", enemy_chest), WeaponBase.Surface.WORLD)
	check("net: the same round with the enemy 6 m off its line leaves none", puffs() == p0 + 1, "%d -> %d" % [p0, puffs()])
	place(target, p.global_position + fwd * 16.0 + right * CameraRig.SHOULDER.x)
	place(mates[0], Vector3(55, 0, 10))
	# the enemy in the open: a hit, no puff
	wall.queue_free()
	await frames(3)
	await aim_at(p, body_point(target))
	landed.clear()
	p0 = puffs()
	smg.fire_cooldown = 0.0
	await shoot_once()
	check("a round that hits the enemy leaves no puff", landed.size() == 1 and landed[0][1] == WeaponBase.Surface.CHARACTER and puffs() == p0, "%s, %d -> %d" % [str(landed), p0, puffs()])
	smg.shot_resolved.disconnect(grab)
	await sim_seconds(0.4)

	# ---------- the kill marker ----------
	check("the HUD has a kill marker, a node of its own beside the hit marker", hud.get("kill_marker") != null and hud.get("kill_marker") != hud.hit_marker)
	var km: Variant = hud.get("kill_marker")
	if km != null:
		var head := HitMarker.HEAD_COLOR
		var consts: Dictionary = (km as Object).get_script().get_script_constant_map()
		var kc: Color = consts.get("COLOR", Color.WHITE)
		check("it is a third shape: a ring outside the head X, in a colour that is neither the body's white nor the head's red",
			not (km is HitMarker) and float(consts.get("RADIUS", 0.0)) > HitMarker.HEAD_OUTER and Vector3(kc.r, kc.g, kc.b).distance_to(Vector3(1, 1, 1)) > 0.3
			and Vector3(kc.r, kc.g, kc.b).distance_to(Vector3(head.r, head.g, head.b)) > 0.3)
	var k0 := kills_shown(hud)
	var hits: Array = []
	p.enemy_hit.connect(func(is_head: bool) -> void: hits.append(is_head))
	target.health_component.max_hp = 100.0
	target.health_component.reset()
	await aim_at(p, body_point(target))
	smg.fire_cooldown = 0.0
	await shoot_once()
	check("a hit that does not kill: the hit marker, no kill marker", hits.size() == 1 and kills_shown(hud) == k0 and not target.health_component.is_dead, "hits %s, kills shown %d -> %d" % [str(hits), k0, kills_shown(hud)])
	await sim_seconds(0.3)
	target.health_component.current_hp = 5.0
	smg.fire_cooldown = 0.0
	await shoot_once()
	var showing: bool = km != null and km.call("is_showing")
	check("the killing round: the kill marker shows, once, with the hit marker", target.health_component.is_dead and kills_shown(hud) == k0 + 1 and showing and hits.size() == 2 and hud.hit_marker.modulate.a > 0.5,
		"dead %s, kills shown %d -> %d" % [target.health_component.is_dead, k0, kills_shown(hud)])
	await sim_seconds(1.2) # it holds 0.6 s and is gone by 0.95 s; the bar is 1.2 s (lane killmark, tests/suites/killmark.gd item 2)
	check("and it fades out", km != null and not km.call("is_showing"))
	# a mate's kill is not the player's
	var other: BaseCharacter = foes[3]
	other.health_component.reset()
	# 8 m off the mate on a side its gun sees clear (lane coverline: with the shot skins the drawn BaseWallSouthEast
	# stands 4.6 m east of this mate and takes a round its old box let through)
	for off: Vector3 in [Vector3(8, 0, 0), Vector3(-8, 0, 0), Vector3(0, 0, 8), Vector3(0, 0, -8)]:
		place(other, mates[1].global_position + off)
		await frames(2)
		if ShotLine.through_gun(mates[1], {}, other.global_position + Vector3(0, other.aim_height, 0)).is_empty():
			break
	other.health_component.current_hp = 5.0
	fire_at.call(mates[1], other.global_position + Vector3(0, other.aim_height, 0))
	await frames(2)
	check("a kill by a mate shows no kill marker", other.health_component.is_dead and kills_shown(hud) == k0 + 1, "dead %s, kills shown %d" % [other.health_component.is_dead, kills_shown(hud)])
	# net: the server's EV_KILL naming the own unit as the killer, and one naming another
	nc._events([{"type": NetProtocol.EV_KILL, "id": 4242, "victim": 8, "killer": 0, "headshot": false}], 0, true)
	await frames(1)
	check("net: an EV_KILL with the own unit as the killer shows the kill marker", kills_shown(hud) == k0 + 2, "%d" % kills_shown(hud))
	nc._events([{"type": NetProtocol.EV_KILL, "id": 4242, "victim": 8, "killer": 0, "headshot": false}], 0, true)
	nc._events([{"type": NetProtocol.EV_KILL, "id": 4243, "victim": 7, "killer": 3, "headshot": false}], 0, true)
	await frames(1)
	check("net: a repeated EV_KILL (same id) and a mate's kill show none", kills_shown(hud) == k0 + 2, "%d" % kills_shown(hud))
	gm._respawn_at.erase(back_foe)
	gm._respawn_at.erase(left_foe)
	nc.free()
