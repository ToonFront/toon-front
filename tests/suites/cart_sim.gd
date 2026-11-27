extends "res://tests/lib/net_case.gd"
# The mule cart in whole bot matches (M13): seeded 5 v 5 matches on every map of the rotation, each in its own
# process, one at a time. The bots use the carts by their rule (scripts/vehicles/cart_bot.gd), so these are the
# ordinary matches of the game with the carts in them.
#   (no argument)        the parent: plays seeds x maps matches and judges them together
#   -- match=N map=ID    one match (the child): prints one CARTMATCH line
# What is judged, and why these sample sizes (the binomial rule of the lanes):
#   - vehicle kill share 25 % or less (GAME_DESIGN 10), pooled over all kills of all matches. A kill is a vehicle kill
#     when its killer sits on a cart. With about 80 kills a match and a true share near 10 %, the pooled share of
#     12 matches (about 1,000 kills) passes 25 % with a chance under 1e-6.
#   - first contact is "still" (M13): the carts must not move it. First contact is the first time any unit has an
#     enemy in sight and in range (a bot enters COMBAT), from the start. The same seeds and maps play once more
#     without carts (the bots never board: RideHooks.bot_think off; the child stops at first contact). The carts' move
#     is the difference seed by seed; its mean SIZE must stay under 2.0 s. Plus a sanity band of 10-25 s on the mean
#     with carts.
#     Why not the old absolute band of 15-25 s (feature intfix4, 2026-11-23, design note): it was set on the cart lane's
#     base 46a0e8f, before D20 gave the Lookout a 50 m home range. With D20 a Lookout makes first contact at 36-50 m on
#     Lighthouse and Fog Harbour, so the mean fell to 14.4 s with carts and 13.4 s without them (16.1 s with neutral
#     role bodies): the band judged D20, not the cart. The cart's effect is the difference on the same seeds.
#     Why the mean size and not the signed mean: carts move contact both ways (riders reach the front sooner, boarding
#     costs time), and the signs cancel. Probe (first contact only, 3 maps x 4 seeds, deterministic per seed): as is
#     signed +1.09 s, size 1.10 s; carts at max_speed x3 (33 m/s) signed -1.54 s (under 2.0: the signed mean misses
#     it) but size 2.14 s, with single seeds moved by 4.8-6.2 s. The size fails the x3 tree; the signed mean does not.
#   - the carts are used: in each match each team's cart carries riders.

const KILL_SHARE_MAX: float = 0.25
const FIRST_CONTACT := Vector2(10.0, 25.0) # the sanity band on the mean with carts
const CART_CONTACT_SHIFT_MAX: float = 2.0 # s: the mean size of the carts' move of first contact, seed by seed

func run() -> void:
	if _extra.has("match"):
		await _one_match(int(arg("match", 1)))
		return
	timeout_sec = 4200.0 # 12 matches plus 12 runs to first contact without carts
	var seeds: int = arg("seeds", 4)
	var jobs: int = arg("jobs", 1) # one match at a time: with this parent, 2 Godot processes (the slot rule of LANES.md)
	net_setup("cart-sim")
	var todo: Array = []
	for map_id in MapRegistry.ids():
		for s in range(1, seeds + 1):
			for nocart in [0, 1]:
				todo.append({"seed": s, "map": String(map_id), "nocart": nocart})
	var running: Array = []
	var done: Array = []
	while not todo.is_empty() or not running.is_empty():
		while running.size() < jobs and not todo.is_empty():
			var job: Dictionary = todo.pop_front()
			job["proc"] = spawn_program("cart_%s_%d%s" % [job.map, job.seed, "_nocart" if job.nocart else ""], [OS.get_executable_path(), "--headless", "--fixed-fps", "60", "--path",
				ProjectSettings.globalize_path("res://"), "--script", "res://tests/suites/cart_sim.gd", "--", "match=%d" % job.seed, "map=%s" % job.map, "nocart=%d" % job.nocart])
			running.append(job)
		await wall_wait(1.0)
		for job: Dictionary in running.duplicate():
			if not alive(job.proc):
				running.erase(job)
				done.append(job)
	var matches: Array = []
	var nocart_contacts: Array = []
	var nocart_by_key := {} # "map/seed" -> first contact without carts
	for job: Dictionary in done:
		var f := FileAccess.open(job.proc.log, FileAccess.READ)
		var found = null
		while f != null and not f.eof_reached():
			var line := f.get_line()
			if line.begins_with("CARTMATCH "):
				found = JSON.parse_string(line.substr(10))
		if found is Dictionary and job.nocart:
			nocart_contacts.append(float(found.first_contact_s))
			nocart_by_key["%s/%d" % [job.map, job.seed]] = float(found.first_contact_s)
		elif found is Dictionary:
			matches.append(found)
			print("MATCH %s" % JSON.stringify(found))
		else:
			check("match %s seed %d finished and reported" % [job.map, job.seed], false, job.proc.log)
	var kills := 0
	var vehicle_kills := 0
	var contacts: Array = []
	var unused: Array = []
	var by_map := {}
	for m: Dictionary in matches:
		kills += int(m.kills)
		vehicle_kills += int(m.vehicle_kills)
		contacts.append(float(m.first_contact_s))
		if not by_map.has(m.map):
			by_map[m.map] = []
		by_map[m.map].append(float(m.first_contact_s))
		if int(m.rides_blue) < 1 or int(m.rides_red) < 1:
			unused.append("%s/%d" % [m.map, int(m.seed)])
	var share := vehicle_kills / maxf(1.0, kills)
	metric("matches", matches.size())
	metric("vehicle_kill_share", share)
	metric("first_contact_mean_s", mean(contacts))
	var sq := 0.0
	for c: float in contacts:
		sq += (c - mean(contacts)) ** 2
	metric("first_contact_sd_s", sqrt(sq / maxf(1.0, contacts.size() - 1))) # the sample SD: the false-fail rate in PROGRESS.md
	metric("vehicle_kills", vehicle_kills)
	metric("kills", kills)
	print("first contact by match (s): ", ", ".join(contacts.map(func(c: float) -> String: return "%.1f" % c)))
	contacts.sort()
	metric("first_contact_min_s", contacts[0] if not contacts.is_empty() else -1.0)
	metric("first_contact_max_s", contacts.back() if not contacts.is_empty() else -1.0)
	for map_id: String in by_map:
		metric("first_contact_%s_mean_s" % map_id, mean(by_map[map_id]))
	check("every match played to its end and reported (%d of %d)" % [matches.size() + nocart_contacts.size(), done.size()], matches.size() + nocart_contacts.size() == done.size() and matches.size() >= MapRegistry.ids().size())
	check("the carts are used: in every match each team's cart carried riders", unused.is_empty() and not matches.is_empty(), "unused in %s" % str(unused))
	check("vehicle kill share 25 %% or less over %d matches (%d of %d kills from a cart)" % [matches.size(), vehicle_kills, kills], share <= KILL_SHARE_MAX and kills > 0, "%.1f %%" % (share * 100.0))
	# the carts' move of first contact, seed by seed (the same map and seed with and without carts)
	var moves: Array = []
	for m: Dictionary in matches:
		var key := "%s/%d" % [m.map, int(m.seed)]
		if nocart_by_key.has(key) and float(m.first_contact_s) >= 0.0 and float(nocart_by_key[key]) >= 0.0:
			moves.append(float(m.first_contact_s) - float(nocart_by_key[key]))
	var sizes: Array = moves.map(func(d: float) -> float: return absf(d))
	metric("first_contact_nocart_mean_s", mean(nocart_contacts))
	metric("first_contact_cart_shift_s", mean(moves)) # signed: + the carts make contact later
	metric("first_contact_cart_move_s", mean(sizes))
	print("the carts' move of first contact by match (s): ", ", ".join(moves.map(func(d: float) -> String: return "%+.1f" % d)))
	check("first contact is still: the carts move first contact by under %.1f s (the mean size of the move over %d seeds, the same seeds with and without carts)" % [CART_CONTACT_SHIFT_MAX, moves.size()],
		mean(sizes) < CART_CONTACT_SHIFT_MAX and moves.size() == matches.size() and not moves.is_empty(),
		"%.2f s (signed %+.2f; mean %.2f with, %.2f without)" % [mean(sizes), mean(moves), mean(contacts), mean(nocart_contacts)])
	between("first contact with carts is in the sanity band 10-25 s (the mean over %d matches)" % contacts.size(), mean(contacts), FIRST_CONTACT.x, FIRST_CONTACT.y, " s")

# ---- one match (the child) -----------------------------------------------------------------------

func _one_match(rng_seed: int) -> void:
	timeout_sec = 900.0
	await boot(rng_seed)
	var def := MapRegistry.active()
	await replace_player_with_bot()
	var nocart := int(arg("nocart", 0)) == 1 # the carts stand at the camps; no bot boards; the match stops at first contact
	if nocart:
		RideHooks.bot_think = Callable()
	var t0 := Engine.get_physics_frames()
	var first_contact := -1.0
	var first_damage := [-1.0] # (a lambda below writes it: an array, which the lambda shares)
	var kills := [0]
	var vehicle_kills := [0]
	var units := characters()
	for u: BaseCharacter in units:
		u.health_component.died.connect(func(killer: Node) -> void:
			var k := killer as BaseCharacter
			if k and k.team != u.team:
				kills[0] += 1
				if k.get("ride") != null:
					vehicle_kills[0] += 1)
		u.health_component.damage_taken.connect(func(_amount: float, _head: bool, attacker: Node) -> void:
			if first_damage[0] < 0.0 and attacker is BaseCharacter and (attacker as BaseCharacter).team != u.team:
				first_damage[0] = (Engine.get_physics_frames() - t0) / 60.0)
	var rides := [0, 0]
	var seated_before := {}
	var driven_s := [0.0, 0.0]
	var max_frames := 15 * 60 * 60
	var frame := 0
	while not gm.is_game_over and frame < max_frames and not (nocart and first_contact >= 0.0):
		await physics_frame
		frame += 1
		if first_contact < 0.0:
			for u: BaseCharacter in units:
				var brain := brain_of(u)
				if brain and not u.health_component.is_dead and brain.current_state == BotBrain.State.COMBAT and brain.current_target != null:
					first_contact = frame / 60.0
					break
		if frame % 6 == 0:
			for u: BaseCharacter in units:
				var on: bool = u.get("ride") != null and not u.health_component.is_dead
				if on and not seated_before.get(u, false):
					rides[u.team] += 1
				seated_before[u] = on
				if on and u.get("ride").call("driver") == u:
					driven_s[u.team] += 0.1
	var row := {"seed": rng_seed, "map": String(def.id), "duration_s": frame / 60.0, "ended": gm.is_game_over, "winner_blue": gm.is_game_over and gm.red_tickets <= 0,
		"first_contact_s": first_contact, "first_damage_s": first_damage[0], "kills": kills[0], "vehicle_kills": vehicle_kills[0],
		"rides_blue": rides[0], "rides_red": rides[1], "driven_blue_s": driven_s[0], "driven_red_s": driven_s[1], "nocart": nocart}
	print("CARTMATCH " + JSON.stringify(row))
	if nocart:
		check("first contact without carts came", first_contact >= 0.0)
	else:
		check("the match ends by tickets", gm.is_game_over, "%.0f s" % (frame / 60.0))
