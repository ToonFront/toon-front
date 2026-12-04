extends "res://tests/lib/test_case.gd"
# The bot contract (GAME_DESIGN 9.1): the rules a headless check can hold today, for every tier sheet.
#   B1  reaction floor: the first shot at a target comes 0.28 s or more after the bot could first see it (time to a
#       first shot: detect, choose, aim; the audit of 2026-11-22), 1,000 times a tier from a standing start, and in a
#       live match (switches, an attacker, back from cover)
#   B2  no eyes in the back: a view cone of about a player's screen (110-120 deg: Godot's 75 deg vertical FOV is 108
#       deg across at 16:9, 119 at 20:9), hearing no farther than a human hears enemy steps; silent enemies 15 m off and
#       outside that cone are not shot for 3 s
#   B6  readable mistakes: a magazine that runs dry with cover near is reloaded in the open by Easy 50 %, Normal 25 %,
#       Hard 5 % of the time
#   B8  unseen recovery: a bot stuck 5 s and on no human's screen is moved on to its next route point; on a screen, never
#   B12 the BOT tag (its server-only part): bots are named as bots in the kill feed, the scoreboard and the online
#       roster, from the human flag the server sets; the tag is never part of the name
#   B15 no hidden swing: the bot tier never changes inside a match
# The numbers are the contract's, written here, not read from the code under test. The limits live in the sheets the game
# hands out (a test instrument such as data/bots/reference_duel.tres keeps its frozen values and is never handed out).

const S := BotBrain.State
const TIERS: Array[String] = ["easy", "normal", "hard", "touch"] # touch: D21, a touch room's bots (last: the others keep their seeds)
## B1: seconds from seeing a new target to the first shot, per tier (Hard 0.30-0.40; Normal and Easy the contract's
## bands moved up by the same 0.08 s), and the floor no tier may pass
const REACTION_BAND := {"easy": Vector2(0.53, 0.78), "normal": Vector2(0.36, 0.50), "hard": Vector2(0.30, 0.40), "touch": Vector2(0.36, 0.50)}
const REACTION_FLOOR_S: float = 0.28
const ACQUISITIONS: int = 1000
const LIVE_SECONDS: float = 50.0
## B2: every tier's view cone (full width); GAME_DESIGN 7.3: a human hears enemy steps about 12 m away on sand (20 m on wood)
const CONE_DEG := Vector2(110.0, 120.0)
const HUMAN_STEP_HEARING_M: float = 12.0
const BEHIND_M: float = 15.0
## B2: an open spot on the Cove with a clear 15 m ring round it (probed: flat ground, every bearing used here in sight)
const RING_CENTRE := Vector3(2.0, 0.0, -28.0)
## B6: share of dry magazines reloaded in the open with cover near, and the trials a tier (600: a fair coin's 2 sd is 4 %)
const OPEN_RELOAD := {"easy": 0.50, "normal": 0.25, "hard": 0.05, "touch": 0.25}
const OPEN_RELOAD_TOLERANCE: float = 0.065
const RELOAD_TRIALS: int = 600
## Five lanes on the open ground south of the bastion: a shooter at x = -12 facing east, its target 15 m on
const LANES_Z: Array[float] = [-32.0, -29.0, -26.0, -23.0, -20.0]

func run() -> void:
	timeout_sec = 600.0
	_sheets()
	await boot(41)
	_handed_out()
	await replace_player_with_bot()
	await _park_all()
	for tier in TIERS:
		await _staged_reactions(tier, _sheet(tier), ACQUISITIONS)
	await _back_from_cover()
	for tier in TIERS:
		await _behind_not_shot(tier, _sheet(tier))
	for tier in TIERS:
		await _open_reloads(tier)
	for i in TIERS.size():
		await _live_reactions(TIERS[i], 50 + i)
	await _unseen_recovery()
	await _tier_constant()
	await _tags()
	await _room_tier()
	await unboot()

func _sheet(tier: String) -> BotDifficulty:
	return load(GameSettings.DIFFICULTY_PATHS[tier]) as BotDifficulty

# ---- the sheets ---------------------------------------------------------------------------

func _sheets() -> void:
	for tier in TIERS:
		var sheet := _sheet(tier)
		var band: Vector2 = REACTION_BAND[tier]
		check("B1 %s sheet: reaction %.2f-%.2f s is the contract's %.2f-%.2f s, never under %.2f s" % [tier, sheet.reaction_time.x, sheet.reaction_time.y, band.x, band.y, REACTION_FLOOR_S],
			sheet.reaction_time.is_equal_approx(band) and sheet.reaction_time.x >= REACTION_FLOOR_S)
		check("B2 %s sheet: view cone %.0f deg (%.0f-%.0f), hearing %.0f m (a human hears steps %.0f m off)" % [tier, sheet.view_cone_deg, CONE_DEG.x, CONE_DEG.y, sheet.awareness_radius, HUMAN_STEP_HEARING_M],
			sheet.view_cone_deg >= CONE_DEG.x and sheet.view_cone_deg <= CONE_DEG.y and sheet.awareness_radius <= HUMAN_STEP_HEARING_M)

# Every sheet the game can hand a bot keeps the limits: the tiers of the difficulty setting, the friendly squad's sheet,
# the brain's own default; and no game script reaches for the frozen test sheet
func _handed_out() -> void:
	var sheets: Array = ([gm.squad_difficulty] if gm.squad_difficulty else []) + [BotBrain.DEFAULT_DIFFICULTY] + TIERS.map(func(t: String) -> BotDifficulty: return _sheet(t))
	var bad: Array = sheets.filter(func(d: BotDifficulty) -> bool: return d.reaction_time.x < REACTION_FLOOR_S or d.view_cone_deg < CONE_DEG.x or d.view_cone_deg > CONE_DEG.y or d.awareness_radius > HUMAN_STEP_HEARING_M)
	var users: Array = []
	for path in _scripts_under("res://scripts"):
		if "reference_duel" in FileAccess.get_file_as_string(path):
			users.append(path.get_file())
	check("B1/B2: every sheet the game hands a bot (setting tiers, the squad's, the brain's default) keeps the floor and the cone; no game script uses the frozen test sheet",
		bad.is_empty() and users.is_empty(), "outside: %s, users: %s" % [str(bad.map(func(d: BotDifficulty) -> String: return "%s %.2f s %.0f deg" % [d.display_name, d.reaction_time.x, d.view_cone_deg])), str(users)])

func _scripts_under(dir: String) -> Array:
	var out: Array = []
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".gd"):
			out.append(dir.path_join(file))
	for sub in DirAccess.get_directories_at(dir):
		out.append_array(_scripts_under(dir.path_join(sub)))
	return out

# ---- B1: the reaction floor ---------------------------------------------------------------

# Every unit off and out of the way, so a check wakes only the ones it needs
func _park_all() -> void:
	var i := 0
	for c in characters():
		c.set_physics_process(false)
		var brain := brain_of(c)
		if brain:
			brain.set_physics_process(false)
		_make_invulnerable(c)
		place(c, Vector3(55, 0, 30) + Vector3(0, 0, -i * 1.5))
		i += 1
	for f in flags():
		f.set_process(false)
	await frames(3)

func _make_invulnerable(c: BaseCharacter) -> void:
	c.health_component.max_hp = 1.0e6
	c.health_component.current_hp = 1.0e6

func _shooters() -> Array:
	return team_units(BaseCharacter.Team.BLUE).filter(func(c: BaseCharacter) -> bool: return brain_of(c) != null)

# `count` acquisitions from a standing start: each round every lane's target steps into view 15 m ahead of its shooter
# on the frame the shooter's brain wakes, and the time to the shooter's first round is taken from that frame
func _staged_reactions(label: String, sheet: BotDifficulty, count: int) -> void:
	var shooters: Array = _shooters()
	var targets: Array = team_units(BaseCharacter.Team.RED)
	var lanes := mini(mini(shooters.size(), targets.size()), LANES_Z.size())
	var first_shot: Dictionary = {}
	var hooks: Array = []
	for i in lanes:
		var shooter: BaseCharacter = shooters[i]
		brain_of(shooter).difficulty = sheet
		var hook := func(_blazing: bool) -> void:
			if not first_shot.has(i):
				first_shot[i] = Engine.get_physics_frames()
		for weapon in shooter.weapons:
			weapon.shot_fired.connect(hook)
		hooks.append(hook)
	var times: Array = []
	var no_sight := 0
	var missed := 0
	while times.size() < count:
		first_shot.clear()
		for i in lanes:
			var shooter: BaseCharacter = shooters[i]
			shooter.reset_for_respawn()
			# lane tools: a Sapper shooter digs in the moment it sees the target and its 1.6 m wall (a2) hides the target
			# (easy tier: 51 acquisitions out of sight): the reaction is measured in an open lane, so no wall and no tool
			var rs := Roles.state(shooter)
			if rs:
				rs.tool_cooldown = 999.0
			place(shooter, Vector3(-12.0, 0.0, LANES_Z[i]), -90.0)
			place(targets[i], Vector3(3.0, 0.0, LANES_Z[i]), 90.0)
		for wall in get_nodes_in_group(Sandbags.GROUP):
			wall.free()
		var shown := Engine.get_physics_frames()
		for i in lanes:
			var brain := brain_of(shooters[i])
			brain.reset()
			brain.set_physics_process(true)
		for f in 90:
			await physics_frame
			if first_shot.size() == lanes:
				break
		for i in lanes:
			brain_of(shooters[i]).set_physics_process(false)
			place(targets[i], Vector3(55, 0, 30) + Vector3(0, 0, -i * 1.5))
			if first_shot.has(i):
				times.append((first_shot[i] - shown) / 60.0)
			elif not brain_of(shooters[i]).has_line_of_sight(targets[i]):
				no_sight += 1
			else:
				missed += 1
		if no_sight + missed > 50:
			break
		await frames(1)
	for i in lanes:
		for weapon in (shooters[i] as BaseCharacter).weapons:
			weapon.shot_fired.disconnect(hooks[i])
	times.sort()
	var low: float = times[0] if not times.is_empty() else -1.0
	var median := percentile(times, 0.5)
	var tag := label
	metric("reaction_min_s_" + tag, low)
	metric("reaction_median_s_" + tag, median)
	var under := times.filter(func(t: float) -> bool: return t < REACTION_FLOOR_S - 0.0001).size()
	check("B1 %s: %d acquisitions from a standing start, none under %.2f s" % [label, count, REACTION_FLOOR_S],
		times.size() >= count and under == 0, "%d measured (%d out of sight, %d never fired), %d under, fastest %.3f s, median %.3f s" % [times.size(), no_sight, missed, under, low, median])
	if label in TIERS:
		var band: Vector2 = REACTION_BAND[label]
		# the shot leaves on the first frame the timer has run out: up to 2 frames past the drawn time
		between("B1 %s: the median first shot is inside the tier's %.2f-%.2f s" % [label, band.x, band.y], median, band.x, band.y + 2.0 / 60.0, " s")

# Back from cover the bot meets the same enemy again: that is a new sighting, and it waits its reaction time again (it
# used to keep the target through the reload and fire on the first frame it saw it). The cover scene of ai_bots, a
# sheet with Hard's 0.30-0.40 s that always takes cover; once the bot is out of cover and walking, the enemy steps
# into view 10 m ahead of it.
func _back_from_cover() -> void:
	var hider: BaseCharacter = _shooters()[0]
	var threat: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var brain := brain_of(hider)
	var sheet := _sheet("normal").duplicate() as BotDifficulty
	sheet.reaction_time = Vector2(0.30, 0.40)
	sheet.cover_use = 1.0
	brain.difficulty = sheet
	var threat_at := Vector3(26, 0, -12)
	var hider_at := Vector3(14, 0, -22)
	var first := [-1]
	var hook := func(_blazing: bool) -> void:
		if first[0] == -2:
			first[0] = Engine.get_physics_frames()
	for weapon in hider.weapons:
		weapon.shot_fired.connect(hook)
	var times: Array = []
	for trial in 12:
		brain.set_physics_process(false)
		brain.reset()
		hider.reset_for_respawn()
		place(threat, threat_at)
		place(hider, hider_at, rad_to_deg(yaw_towards(hider_at, threat_at)))
		first[0] = -1
		brain.set_physics_process(true)
		for f in 60:
			await physics_frame
			if brain.current_state == S.COMBAT:
				break
		hider.current_weapon.current_ammo = 0
		var covered := false
		var left := false
		for f in 480:
			await physics_frame
			covered = covered or brain.current_state == S.TAKE_COVER
			if covered and brain.current_state != S.TAKE_COVER:
				left = true
				break
		if not left:
			continue
		await frames(10)
		var ahead := -hider.global_transform.basis.z
		ahead.y = 0.0
		var seen := false
		for dist: float in [10.0, 7.0, 4.5]:
			place(threat, hider.global_position + ahead.normalized() * dist)
			if brain.has_line_of_sight(threat):
				seen = true
				break
		if not seen:
			continue
		var shown := Engine.get_physics_frames()
		first[0] = -2
		for f in 90:
			await physics_frame
			if first[0] >= 0:
				break
		if first[0] >= 0:
			times.append((first[0] - shown) / 60.0)
	brain.set_physics_process(false)
	for weapon in hider.weapons:
		weapon.shot_fired.disconnect(hook)
	place(threat, Vector3(55, 0, 30))
	times.sort()
	check("B1 back from cover: the same enemy met again after the reload costs the bot its reaction time again (0.30 s or more on a 0.30-0.40 s sheet)",
		times.size() >= 6 and times[0] >= 0.30 - 0.0001, "%d of 12 met it again, first rounds after %s s" % [times.size(), str(times.map(func(t: float) -> String: return "%.2f" % t))])

# A whole match on one tier for LIVE_SECONDS: every time a bot takes up a target (the first, a switch, an attacker, the
# same enemy again after cover), the time to its next round
func _live_reactions(tier: String, rng_seed: int) -> void:
	await unboot()
	await boot(rng_seed)
	await replace_player_with_bot()
	var sheet := _sheet(tier)
	var bots: Array = characters().filter(func(c: BaseCharacter) -> bool: return brain_of(c) != null)
	for b in bots:
		brain_of(b).difficulty = sheet
	var held: Dictionary = {} # bot -> the target it was fighting at the end of the last frame (or null)
	var since: Dictionary = {} # bot -> the frame it took that target up, until its first round
	var reactions: Array = []
	var hooks: Array = []
	for b: BaseCharacter in bots:
		var brain := brain_of(b)
		var hook := func(_blazing: bool) -> void:
			var now := Engine.get_physics_frames()
			if held.get(b) != brain.current_target:
				reactions.append(0.0) # taken up and shot at in one frame
				held[b] = brain.current_target
				since.erase(b)
			elif since.has(b):
				reactions.append((now - since[b]) / 60.0)
				since.erase(b)
		for weapon in b.weapons:
			weapon.shot_fired.connect(hook)
		hooks.append(hook)
	for f in roundi(LIVE_SECONDS * 60.0):
		await physics_frame
		var now := Engine.get_physics_frames()
		for b: BaseCharacter in bots:
			var brain := brain_of(b)
			var fighting: Object = brain.current_target if brain.current_state == S.COMBAT and is_instance_valid(brain.current_target) and not b.health_component.is_dead else null
			if fighting != held.get(b):
				held[b] = fighting
				if fighting:
					since[b] = now - 1 # what this frame shows is the state the last frame left
				else:
					since.erase(b)
	for i in bots.size():
		for weapon in (bots[i] as BaseCharacter).weapons:
			weapon.shot_fired.disconnect(hooks[i])
	reactions.sort()
	var under := reactions.filter(func(t: float) -> bool: return t < REACTION_FLOOR_S - 0.0001).size()
	metric("live_acquisitions_" + tier, reactions.size())
	metric("live_reaction_min_s_" + tier, reactions[0] if not reactions.is_empty() else -1.0)
	check("B1 %s, live: in %.0f s of a 5 v 5 every target taken up (first sight, a switch, an attacker, back from cover) waits %.2f s or more for the first round" % [tier, LIVE_SECONDS, REACTION_FLOOR_S],
		reactions.size() >= 15 and under == 0, "%d acquisitions, %d under, fastest %.3f s" % [reactions.size(), under, reactions[0] if not reactions.is_empty() else -1.0])

# ---- B2: no eyes in the back --------------------------------------------------------------

# The bot stands on open ground facing east and is held there, facing east, every frame (an order, a guard's sweep or a
# fight would turn it). Five silent enemies stand 15 m off, outside a 120 deg cone (65 to 180 deg off its facing), for
# 3 s: not one round. Then one steps to 40 deg off its facing: shot (the scene can see a shot).
func _behind_not_shot(label: String, sheet: BotDifficulty) -> void:
	var shooter: BaseCharacter = _shooters()[0]
	var enemies: Array = team_units(BaseCharacter.Team.RED)
	var frozen := sheet.duplicate() as BotDifficulty
	frozen.turn_rate_travel = 0.0
	frozen.turn_rate_combat = 0.0
	frozen.travel_speed_scale = 0.0
	frozen.combat_speed_scale = 0.0
	frozen.retreat_speed_scale = 0.0
	var brain := brain_of(shooter)
	brain.difficulty = frozen
	shooter.reset_for_respawn()
	place(shooter, RING_CENTRE, -90.0)
	var facing := Vector3(1.0, 0.0, 0.0)
	var bearings: Array[float] = [65.0, -80.0, 120.0, -135.0, 180.0] # (100 deg is behind the plaza fountain)
	var in_sight := 0
	for i in enemies.size():
		var at := RING_CENTRE + facing.rotated(Vector3.UP, deg_to_rad(bearings[i % bearings.size()])) * BEHIND_M
		place(enemies[i], at, 0.0)
	# B2 is about an enemy nobody spotted: a spot by the team's Lookout is noticed wherever a bot looks (SpotBoard, D20
	# roles), and the spots of the reaction rounds and of the last tier's control enemy may still run
	for board in get_nodes_in_group(&"role_spot_board"):
		(board.get("spots") as Dictionary).clear()
	await frames(2)
	for e in enemies:
		in_sight += int(brain.has_line_of_sight(e))
	var shots := [0]
	var hook := func(_blazing: bool) -> void: shots[0] += 1
	for weapon in shooter.weapons:
		weapon.shot_fired.connect(hook)
	var kit_log: Array = [] # feature kits: a big moment aimed at foes the bot cannot know of was eyes in the back
	var rs := Roles.state(shooter)
	var on_kit := func(id: StringName) -> void: kit_log.append(str(id))
	if rs:
		rs.gadget_used.connect(on_kit)
		rs.moment_used.connect(on_kit)
	brain.reset()
	brain.set_physics_process(true)
	var noticed := false
	for f in 180:
		await physics_frame
		place(shooter, RING_CENTRE, -90.0)
		noticed = noticed or brain.current_target != null
	var behind_shots: int = shots[0]
	var behind_kit := ", ".join(kit_log)
	if rs:
		rs.gadget_used.disconnect(on_kit)
		rs.moment_used.disconnect(on_kit)
	# the control: the same bot sees and shoots an enemy 40 deg off its facing, 15 m away
	place(enemies[0], RING_CENTRE + facing.rotated(Vector3.UP, deg_to_rad(40.0)) * BEHIND_M, 0.0)
	for f in 90:
		await physics_frame
		place(shooter, RING_CENTRE, -90.0)
	var control_shots: int = shots[0] - behind_shots
	brain.set_physics_process(false)
	for weapon in shooter.weapons:
		weapon.shot_fired.disconnect(hook)
	for i in enemies.size():
		place(enemies[i], Vector3(55, 0, 30) + Vector3(0, 0, -i * 1.5))
	check("B2 %s: %d silent enemies 15 m off and outside a player's screen (65-180 deg off the bot's facing, %d in its line of sight) are not shot for 3 s" % [label, enemies.size(), in_sight],
		in_sight == enemies.size() and behind_shots == 0 and not noticed and control_shots > 0,
		"%d rounds at them, noticed %s, %d rounds at one 40 deg off its facing; %s, kit uses in the 3 s: [%s]" % [behind_shots, noticed, control_shots,
			rs.role.id if rs and rs.role else "no role", behind_kit])

# ---- B6: readable mistakes ----------------------------------------------------------------

# The cover scene of ai_bots: an enemy in the bastion courtyard in view round the end of the west wall, the wall and a
# rock within the bot's cover search. The magazine runs dry RELOAD_TRIALS times: how often does the bot reload in the open?
func _open_reloads(tier: String) -> void:
	var hider: BaseCharacter = _shooters()[0]
	var threat: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var brain := brain_of(hider)
	brain.difficulty = _sheet(tier)
	var threat_at := Vector3(26, 0, -12)
	var hider_at := Vector3(14, 0, -22)
	place(threat, threat_at)
	place(hider, hider_at, rad_to_deg(yaw_towards(hider_at, threat_at)))
	await frames(2)
	var cover_near := brain._plan_route_to_cover(threat.global_position)
	var in_open := 0
	var to_cover := 0
	for i in RELOAD_TRIALS:
		brain.set_physics_process(false)
		brain.reset()
		hider.reset_for_respawn()
		place(hider, hider_at, rad_to_deg(yaw_towards(hider_at, threat_at)))
		var weapon := hider.current_weapon
		weapon.current_ammo = 0
		weapon.start_reload()
		brain.current_target = threat
		brain.current_state = S.COMBAT
		brain.set_physics_process(true)
		await frames(2)
		if brain.current_state == S.TAKE_COVER:
			to_cover += 1
		elif brain.current_state == S.COMBAT:
			in_open += 1
	brain.set_physics_process(false)
	place(threat, Vector3(55, 0, 30))
	var share := in_open / maxf(1.0, in_open + to_cover)
	var want: float = OPEN_RELOAD[tier]
	metric("open_reload_share_" + tier, share)
	check("B6 %s: with cover near, a dry magazine is reloaded in the open %.0f %% of the time (+/- %.1f points)" % [tier, want * 100.0, OPEN_RELOAD_TOLERANCE * 100.0],
		cover_near and in_open + to_cover >= RELOAD_TRIALS * 0.95 and absf(share - want) <= OPEN_RELOAD_TOLERANCE,
		"%.1f %% of %d (cover found: %s)" % [share * 100.0, in_open + to_cover, cover_near])

# ---- B8: unseen recovery ------------------------------------------------------------------

# A box of test walls (layer 1, 0.4 m thick, 2.5 m tall) round a spot on open ground: the navigation mesh does not know
# it, so a bot inside walks into a wall on its way to a far flag and cannot get out
func _box_of_walls(centre: Vector3) -> StaticBody3D:
	var box := StaticBody3D.new()
	box.name = "B8TestBox"
	box.collision_layer = 1
	for side: Vector3 in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
		var wall := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(0.4, 2.5, 2.4) if side.x != 0.0 else Vector3(2.4, 2.5, 0.4)
		wall.shape = shape
		wall.position = side * 1.0 + Vector3(0, 1.25, 0)
		box.add_child(wall)
	box.position = centre
	return box

func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

# The bot in the box wants to walk to the flag farthest away. With the player's back to it, it is moved on to its next
# route point once it has stood stuck 5 s (not sooner). Boxed again with the player's camera on it: it never moves in
# 8 s; the player turns away and it is moved on at once.
func _unseen_recovery() -> void:
	SquadCommand.mode_override = "off" # no order may make it stand: it must want to walk
	await unboot()
	await boot(81)
	SquadCommand.mode_override = ""
	await freeze_ai()
	var p := player()
	var bot: BaseCharacter = _shooters()[0]
	var i := 0
	for c in characters():
		if c != bot and c != p:
			place(c, Vector3(55, 0, 30) + Vector3(0, 0, -i * 1.5))
			i += 1
	var centre := Vector3(-8.0, 0.0, -28.0)
	# 8 m south of the box: yaw 180 faces it (north, the way to every flag too), yaw 0 turns the player's back on both
	var watch_from := Vector3(-8.0, 0.0, -36.0)
	var far: CapturePoint = null
	for flag_point in flags():
		if far == null or _flat(flag_point.global_position, centre) > _flat(far.global_position, centre):
			far = flag_point
	var brain := brain_of(bot)
	var box := _box_of_walls(centre)
	main_node.add_child(box)
	await frames(2)
	var runs: Array = [] # [frames until moved (-1 = never), distance from its route point after]
	for watched_first in [false, true]:
		brain.set_physics_process(false)
		brain.reset()
		place(bot, centre, -90.0)
		place(p, watch_from, 180.0 if watched_first else 0.0)
		brain.go_to_flag(far)
		var goal: Vector3 = brain._route[0] if not brain._route.is_empty() else Vector3.INF
		brain.set_physics_process(true)
		var widest := 0.0
		if watched_first:
			for f in 480:
				await physics_frame
				widest = maxf(widest, _flat(bot.global_position, centre))
			runs.append(widest)
			place(p, watch_from, 0.0)
		var moved_at := -1
		for f in 600:
			await physics_frame
			if _flat(bot.global_position, centre) > 2.0:
				moved_at = f
				break
		runs.append([moved_at, _flat(bot.global_position, goal) if goal.is_finite() else INF])
	brain.set_physics_process(false)
	box.queue_free()
	var unseen: Array = runs[0]
	check("B8: a bot stuck in a box, out of every human's view, is moved on to its next route point after 5 s of trying (not sooner)",
		unseen[0] >= roundi(5.0 * 60.0) and unseen[0] <= roundi(6.5 * 60.0) and unseen[1] < 1.0, "moved after %.2f s, %.2f m from its route point" % [unseen[0] / 60.0, unseen[1]])
	var watched: Array = runs[2]
	check("B8: on the player's screen it never moves (8 s in the box); the moment the player turns away it is moved on",
		runs[1] < 1.2 and watched[0] >= 0 and watched[0] <= 30 and watched[1] < 1.0, "widest %.2f m from the box centre while watched, moved %.2f s after the turn, %.2f m from its route point" % [runs[1], watched[0] / 60.0, watched[1]])

# ---- B15: no hidden swing -----------------------------------------------------------------

func _tier_constant() -> void:
	GameSettings.set_difficulty("normal")
	await unboot()
	await boot(61)
	var menu: PauseMenu = main_node.get_node("PauseMenu")
	var reds: Array = team_units(BaseCharacter.Team.RED)
	var normal := _sheet("normal")
	var tiers_seen := {}
	menu.difficulty_option.select(2)
	menu.difficulty_option.item_selected.emit(2)
	var victim: BaseCharacter = reds[0]
	victim.health_component.take_damage(victim.health_component.max_hp * 2.0, false, null)
	for s in roundi(GameManager.RESPAWN_DELAY + 2.0):
		await sim_seconds(1.0)
		for r: BaseCharacter in reds:
			tiers_seen[brain_of(r).difficulty.display_name] = true
	var respawned := not victim.health_component.is_dead
	check("B15: Hard chosen in the pause menu mid-match: every enemy bot keeps Normal for the rest of the match, a respawned one too (the tier log)",
		GameSettings.difficulty == "hard" and respawned and tiers_seen.keys() == ["Normal"] and reds.all(func(r: BaseCharacter) -> bool: return brain_of(r).difficulty == normal),
		"tiers seen %s, respawned %s" % [str(tiers_seen.keys()), respawned])
	await unboot()
	await boot(62)
	var next_reds: Array = team_units(BaseCharacter.Team.RED)
	check("B15: the next match starts at the chosen tier (Hard)", next_reds.size() == 5 and next_reds.all(func(r: BaseCharacter) -> bool: return brain_of(r).difficulty.display_name == "Hard"))
	GameSettings.set_difficulty("normal")

# ---- tier per room (GAME_DESIGN 9.1 "Bots: Bosun"; main's decision 2026-11-23): one tier for every bot in the room ----

func _room_tier() -> void:
	GameSettings.set_difficulty("easy")
	await unboot()
	await boot(63)
	var bots: Array = characters().filter(func(c: Node) -> bool: return brain_of(c) != null)
	var tiers := func() -> Array: return bots.map(func(b: BaseCharacter) -> String: return "%d%s" % [b.team, brain_of(b).difficulty.display_name.substr(0, 1)])
	check("tier per room: on the Easy setting all 9 bots spawn Easy, the player's 4 mates too", bots.size() == 9 and tiers.call().all(func(t: String) -> bool: return t.ends_with("E")), str(tiers.call()))
	# the room option at match start (the net server's path) sets every bot, both teams
	GameSettings.set_difficulty("hard")
	gm.apply_enemy_difficulty()
	check("tier per room: the room option at match start (Hard) reaches all 9 bots, both teams", tiers.call().all(func(t: String) -> bool: return t.ends_with("H")), str(tiers.call()))
	# a room that sets its own mates' sheet keeps it (feature front's beginner room sets squad_difficulty)
	gm.squad_difficulty = _sheet("normal")
	gm.apply_enemy_difficulty()
	var blue_ok: bool = bots.all(func(b: BaseCharacter) -> bool: return brain_of(b).difficulty.display_name == ("Normal" if b.team == BaseCharacter.Team.BLUE else "Hard"))
	check("tier per room: a room's own mates' sheet (squad_difficulty) still wins for the player's mates", blue_ok, str(tiers.call()))
	gm.squad_difficulty = null
	GameSettings.set_difficulty("normal")

# ---- B12: the BOT tag ---------------------------------------------------------------------

func _row_of(unit_name: String) -> Dictionary:
	var hud := main_node.get_node("HUD") as HUD
	for row: Dictionary in hud.scoreboard.rows(BaseCharacter.Team.BLUE) + hud.scoreboard.rows(BaseCharacter.Team.RED):
		if row["name"] == unit_name:
			return row
	return {}

func _tags() -> void:
	await unboot()
	await boot(71)
	await freeze_ai()
	var hud := main_node.get_node("HUD") as HUD
	var p := player()
	var red_bot: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var rows: Array = hud.scoreboard.rows(BaseCharacter.Team.BLUE) + hud.scoreboard.rows(BaseCharacter.Team.RED)
	check("B12 scoreboard: each of the 9 bots' rows carries the BOT tag and the player's none; no name holds the tag",
		rows.size() == 10 and rows.all(func(r: Dictionary) -> bool: return r.get("tag", "<none>") == ("" if r["is_player"] else "BOT") and not "BOT" in str(r["name"])),
		str(rows.map(func(r: Dictionary) -> String: return "%s:%s" % [r["name"], r.get("tag", "<none>")])))
	hud.kill_feed.add_kill(red_bot, p, false)
	var bot_down: Dictionary = hud.kill_feed.entries[0]
	hud.kill_feed.add_kill(p, red_bot, true)
	var player_down: Dictionary = hud.kill_feed.entries[0]
	check("B12 kill feed: a bot killed or killing is tagged BOT, the player is not, and the names stay the names",
		bot_down.get("victim_tag") == "BOT" and bot_down.get("killer_tag") == "" and player_down.get("killer_tag") == "BOT" and player_down.get("victim_tag") == ""
		and bot_down["victim"] == red_bot.character_name and player_down["killer"] == red_bot.character_name, "%s / %s" % [str(bot_down), str(player_down)])
	var drawn: Array = []
	if hud.kill_feed.has_method("row_parts"):
		drawn = (hud.kill_feed.call("row_parts", player_down) as Array).map(func(part: Array) -> String: return str(part[0]))
	check("B12 kill feed: the drawn row reads killer, tag, verb, victim", drawn.size() == 4 and drawn[0] == red_bot.character_name and drawn[1] == " BOT" and JuiceVerbs.verbs_for(red_bot, true).has(str(drawn[2]).strip_edges()) and drawn[3] == p.character_name, str(drawn)) # lane juice: a joke verb from the killer's own list

	# a server: the seat a client takes is a human's (no tag); when the client leaves, the bot is back (tag)
	var server := NetServer.new({"lean": "0"})
	server.bind_match(main_node)
	var guest := NetServer.Client.new()
	guest.peer = 77
	guest.player_name = "Ann"
	guest.team_wish = 1
	server.clients[guest.peer] = guest
	server._seat(guest)
	var seat := guest.seat
	var seated_row := _row_of("Ann")
	var bot_name: String = server._bot_names[server.seats[seat]] if seat >= 0 else ""
	server._drop(guest.peer)
	var freed_row := _row_of(bot_name)
	server.free()
	check("B12 server: a seat a human takes shows no tag; when the human leaves, the bot in it is tagged again",
		seat >= 0 and seated_row.get("tag", "<none>") == "" and freed_row.get("tag", "<none>") == "BOT", "seated %s, freed %s" % [str(seated_row), str(freed_row)])

	# a client: its units come from the server's roster, the human bit decides the tag (no protocol field is added)
	var client := NetClient.new({})
	client.gm = gm
	client.seat = 99 # nobody here is this client: every row becomes a puppet
	client._roster = {90: {"id": 90, "team": 0, "human": true, "name": "Wren"}, 91: {"id": 91, "team": 1, "human": false, "name": "Moss"}}
	client._build_roster()
	var human_row := _row_of("Wren")
	var bot_row := _row_of("Moss")
	check("B12 online roster: a row the server marks human shows no tag, a bot row shows BOT",
		human_row.get("tag", "<none>") == "" and bot_row.get("tag", "<none>") == "BOT", "human %s, bot %s" % [str(human_row), str(bot_row)])
	client._roster[90]["human"] = false
	client._build_roster()
	check("B12 online roster: when the server's roster says the human left, the unit is tagged BOT", _row_of("Wren").get("tag", "<none>") == "BOT")
	for unit: BaseCharacter in client.units.values():
		gm.scores.erase(unit)
		unit.queue_free()
	client.free()
