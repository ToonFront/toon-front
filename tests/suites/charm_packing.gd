extends "res://tests/lib/test_case.gd"
# Feature charm, step 1: "sent packing" (GAME_DESIGN 4.1): nobody dies. A beaten toon goes in a puff (Marines: starch;
# Smugglers: tea leaves) and leaves its hat spinning on the ground; the hat settles and stays until it is cleaned up.
#   1 every KO makes exactly one puff and one hat of its team; the body leaves the ground (its model is hidden)
#   2 the hat flies and spins, settles on the ground and stays; reduced motion: no spin, no flight, the hat still lands
#   3 the hat cap per device class: the oldest hat goes first
#   4 the frame cost per device class: draw calls, transparent surfaces, particles, update time (budgets below)
#   5 a full bot match: every KO one puff and one hat, no body on the ground, the cap holds every frame
#   6 the flash gate over a KO storm in front of the camera
# The feature is found by its group (duck-typed), so on a build without it every check FAILs with a number.

const FlashProbe := preload("res://tests/lib/flash_probe.gd")
const PACKING_PATH := "res://scripts/charm/sent_packing.gd"
## Budgets per device class (DeviceClass.Kind order: desktop, chromebook, android, ios). GAME_DESIGN 14.1 gives the web
## about 400 draw calls in the busiest view and the low tier 20 transparent surfaces a view; the running jokes may take
## a small share: 10 draw calls (2.5 %) and 8 transparent surfaces on a desktop, 6 and 3 on the weak classes.
const DRAW_BUDGET: Array[int] = [10, 6, 6, 6]
const TRANSPARENT_BUDGET: Array[int] = [8, 3, 3, 3]
const PARTICLE_BUDGET: Array[int] = [200, 48, 30, 30]
## The update may take 1 % of a 20 ms frame on average (a loaded test machine; a real frame does far less work)
const UPDATE_BUDGET_US: float = 200.0
## A hat with no cap would pile up: at least this many must stay on a desktop, so the joke is seen
const MIN_DESKTOP_HATS: int = 8

var _kos: Array = [] # [victim, match time]

func run() -> void:
	base_bodies()
	await boot(11)
	await freeze_ai()
	var gull := get_first_node_in_group("hat_gull")
	if gull: # the controlled sections count exact hats: no theft there (the full match below keeps the gull)
		gull.set("active", false)
	gm.unit_killed.connect(func(victim: BaseCharacter, _k: BaseCharacter, _h: bool) -> void: _kos.append([victim, gm.match_time]))
	check("the sent-packing script exists (%s)" % PACKING_PATH, ResourceLoader.exists(PACKING_PATH))
	await section_one_ko()
	await section_settle()
	await section_cap()
	await section_frame_cost()
	await section_flash()
	await unboot()
	await section_full_match()

func packing() -> Node:
	return get_first_node_in_group("sent_packing")

func stat(key: String) -> int:
	var node := packing()
	return int(node.get(key)) if node else 0

func hats() -> Array:
	var node := packing()
	return node.get("hats") if node else []

func ko(victim: BaseCharacter, killer: BaseCharacter) -> void:
	victim.health_component.take_damage(10000.0, false, killer, Vector3.INF)

func revive(unit: BaseCharacter) -> void:
	gm.blue_tickets = maxi(gm.blue_tickets, 50)
	gm.red_tickets = maxi(gm.red_tickets, 50)
	gm._respawn_at.erase(unit)
	gm._respawn(unit)

func ground_y(at: Vector3) -> float:
	var hit := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 3.0, at + Vector3.DOWN * 30.0, 1))
	return hit.position.y if not hit.is_empty() else at.y

# ---- 1 one KO --------------------------------------------------------------------------------

func section_one_ko() -> void:
	var blue: BaseCharacter = team_units(BaseCharacter.Team.BLUE)[1]
	var red: BaseCharacter = team_units(BaseCharacter.Team.RED)[1]
	for victim: BaseCharacter in [blue, red]:
		var killer := red if victim == blue else blue
		var puffs0 := stat("puffs_made")
		var hats0 := stat("hats_made")
		ko(victim, killer)
		await sim_seconds(0.7) # feature deaths: the body falls first; the puff comes 0.5 s after the KO (DeathClips.PUFF_S)
		var made: Array = hats().filter(func(h: Dictionary) -> bool: return h.get("owner", 0) == victim.get_instance_id())
		var team_ok := made.size() == 1 and int(made[0].team) == victim.team
		check("a KO of a %s makes exactly one puff and one hat of its team" % ("Marine" if victim.team == 0 else "Smuggler"),
			stat("puffs_made") - puffs0 == 1 and stat("hats_made") - hats0 == 1 and team_ok,
			"puffs +%d, hats +%d, hats of this unit %d" % [stat("puffs_made") - puffs0, stat("hats_made") - hats0, made.size()])
		var shown := victim.visual != null and victim.visual.visible
		check("no body stays on the ground: the beaten %s's model is gone 0.7 s after the KO" %("Marine" if victim.team == 0 else "Smuggler"),
			not shown, "model visible=%s" % shown)
		revive(victim)
		await frames(2)
		check("the model is back when the unit respawns", victim.visual == null or victim.visual.visible)

# ---- 2 the hat flies, spins and settles ---------------------------------------------------------

func section_settle() -> void:
	for reduced: bool in [false, true]:
		AccessSettings.reduced_motion = reduced
		var victim: BaseCharacter = team_units(BaseCharacter.Team.RED)[2]
		place(victim, Vector3(10.0, ground_y(Vector3(10.0, 0.0, -6.0)) + 0.05, -6.0))
		await frames(2)
		var hats0 := stat("hats_made")
		ko(victim, null)
		for w in 60: # feature deaths: the hat comes with the puff, 0.5 s after the KO
			await frames(1)
			if stat("hats_made") > hats0:
				break
		var hat: Dictionary = hats().back() if not hats().is_empty() else {}
		var yaws: Array = []
		var heights: Array = []
		for i in 150:
			yaws.append(float(hat.get("yaw", 0.0)))
			heights.append(float((hat.get("pos", Vector3.ZERO) as Vector3).y))
			await frames(1)
		var turned := absf(float(yaws[30]) - float(yaws[1]))
		var rise := float(heights.max()) - float(heights[0]) if not heights.is_empty() else 0.0
		var floor_y := ground_y(victim.global_position)
		var rest: Vector3 = hat.get("pos", Vector3.INF)
		if reduced:
			check("reduced motion: the hat does not spin or fly (it turns %.2f rad, rises %.2f m) but still lands where the KO was" % [turned, rise],
				not hat.is_empty() and turned < 0.01 and rise < 0.01 and absf(rest.y - floor_y) < 0.15)
		else:
			check("the hat spins in the air (it turns 1 rad or more in its first half second)", turned >= 1.0, "%.2f rad" % turned)
			check("the hat pops up off the head before it falls (rises 0.2 m or more)", rise >= 0.2, "%.2f m" % rise)
		check("%sthe hat settles on the ground within 2.5 s (rest height off the ground under 0.15 m) and lies still" % ("reduced motion: " if reduced else ""),
			str(hat.get("state", "")) == "rest" and absf(rest.y - floor_y) < 0.15 and absf(float(yaws[-1]) - float(yaws[-10])) < 0.001,
			"state=%s, off the ground %.2f m" % [hat.get("state", "none"), rest.y - floor_y if rest.is_finite() else INF])
		await sim_seconds(5.0)
		check("%sthe settled hat stays (still there 5 s later)" % ("reduced motion: " if reduced else ""), hats().has(hat) and not hat.is_empty())
		revive(victim)
		await frames(2)
	AccessSettings.reduced_motion = false

# ---- 3 the hat cap per device class --------------------------------------------------------------

func storm(count: int, sample: Callable = Callable()) -> void:
	var blues: Array = team_units(BaseCharacter.Team.BLUE)
	var reds: Array = team_units(BaseCharacter.Team.RED)
	for i in count:
		var victim: BaseCharacter = (reds if i % 2 == 0 else blues)[i % 4 + 1]
		ko(victim, null)
		for f in 6:
			await frames(1)
			if sample.is_valid():
				sample.call()
		revive(victim)
		await frames(1)

func section_cap() -> void:
	var node := packing()
	var caps: Array = []
	for kind in DeviceClass.NAMES.size():
		DeviceClass.current = kind as DeviceClass.Kind
		if node:
			node.call("clear_hats")
		var cap: int = int(node.call("hat_cap")) if node else 0
		caps.append(cap)
		var first := stat("hats_made")
		await storm(cap + 6)
		var ids: Array = hats().map(func(h: Dictionary) -> int: return int(h.id))
		var newest: Array = range(stat("hats_made") - cap, stat("hats_made"))
		check("%s: the hat cap holds after %d KOs (%d hats, cap %d) and the oldest went first" % [DeviceClass.NAMES[kind], cap + 6, ids.size(), cap],
			cap > 0 and ids.size() == cap and ids == newest and stat("hats_made") - first == cap + 6, "ids %s" % str(ids))
	DeviceClass.current = DeviceClass.Kind.DESKTOP
	check("a desktop keeps %d hats or more, a weak class no more than a desktop" % MIN_DESKTOP_HATS,
		not caps.is_empty() and int(caps[0]) >= MIN_DESKTOP_HATS and caps.all(func(c: int) -> bool: return c <= int(caps[0])), str(caps))

# ---- 4 the frame cost per device class ---------------------------------------------------------------

func section_frame_cost() -> void:
	var node := packing()
	for kind in DeviceClass.NAMES.size():
		DeviceClass.current = kind as DeviceClass.Kind
		if node:
			node.call("clear_hats")
		var worst := {"draw": 0, "transparent": 0, "particles": 0}
		var update_us: Array = []
		await storm(24, func() -> void:
			if node == null:
				return
			var cost: Dictionary = node.call("frame_cost")
			for key in worst:
				worst[key] = maxi(worst[key], int(cost[key]))
			update_us.append(float(cost.update_us)))
		var name: String = DeviceClass.NAMES[kind]
		check("%s: the jokes draw %d draw calls at most (budget %d) through a KO storm" % [name, worst.draw, DRAW_BUDGET[kind]],
			node != null and worst.draw <= DRAW_BUDGET[kind] and worst.draw > 0)
		check("%s: %d transparent surfaces at most (budget %d)" % [name, worst.transparent, TRANSPARENT_BUDGET[kind]],
			node != null and worst.transparent <= TRANSPARENT_BUDGET[kind] and worst.transparent > 0)
		check("%s: %d puff particles alive at most (budget %d)" % [name, worst.particles, PARTICLE_BUDGET[kind]],
			node != null and worst.particles <= PARTICLE_BUDGET[kind] and worst.particles > 0)
		var avg := mean(update_us)
		metric("charm_packing_update_us_%s" % name, avg)
		check("%s: the update takes %.0f us a frame on average (budget %.0f)" % [name, avg, UPDATE_BUDGET_US],
			node != null and not update_us.is_empty() and avg <= UPDATE_BUDGET_US)
	DeviceClass.current = DeviceClass.Kind.DESKTOP

# ---- 6 the flash gate ----------------------------------------------------------------------------

func section_flash() -> void:
	var camera := root.get_camera_3d()
	var probe := FlashProbe.new()
	var reds: Array = team_units(BaseCharacter.Team.RED)
	for i in 12:
		var victim: BaseCharacter = reds[i % 4 + 1]
		if camera:
			place(victim, camera.global_position - camera.global_transform.basis.z * 3.0 + Vector3.DOWN * 1.0)
		ko(victim, null)
		for f in 5:
			await process_frame
			probe.sample(self)
		revive(victim)
	for f in 30: # feature deaths: the revive pays the owed puff, so the last one comes after the loop
		await process_frame
		probe.sample(self)
	check("the flash gate: 12 KOs 3 m in front of the camera make %d flashes in a second at most (limit %d)" % [probe.max_flashes_per_second(), FlashProbe.MAX_FLASHES],
		probe.max_flashes_per_second() <= FlashProbe.MAX_FLASHES and packing() != null, str(probe.loudest))

# ---- 5 a full bot match ---------------------------------------------------------------------------

func section_full_match() -> void:
	_kos.clear()
	await boot(int(arg("seed", 5)))
	await replace_player_with_bot()
	gm.unit_killed.connect(func(victim: BaseCharacter, _k: BaseCharacter, _h: bool) -> void: _kos.append([victim, gm.match_time]))
	var node := packing()
	var puffs0 := stat("puffs_made")
	var hats0 := stat("hats_made")
	var cap: int = int(node.call("hat_cap")) if node else 0
	var most_hats := 0
	var bodies_seen := 0
	var minutes := float(arg("max_minutes", 12.0))
	while not gm.is_game_over and gm.match_time < minutes * 60.0:
		await frames(1)
		most_hats = maxi(most_hats, hats().size())
		for c: BaseCharacter in characters():
			if c.health_component.is_dead and c.visual and c.visual.visible:
				var since := gm.match_time - _ko_time(c)
				if since > 0.7: # feature deaths: the fall shows until the puff, 0.5 s after the KO
					bodies_seen += 1
	if not gm.is_game_over:
		await sim_seconds(0.7) # feature deaths: the last KOs' puffs (match_ended pays them on a result)
	var kos := _kos.size()
	check("a full bot match (%d KOs, %.1f min): every KO made exactly one puff and one hat" % [kos, gm.match_time / 60.0],
		kos > 20 and stat("puffs_made") - puffs0 == kos and stat("hats_made") - hats0 == kos,
		"puffs %d, hats %d" % [stat("puffs_made") - puffs0, stat("hats_made") - hats0])
	check("a full bot match: no body stays on the ground (unit-frames with a beaten body shown after 0.7 s: %d)" % bodies_seen,
		bodies_seen == 0 and kos > 0)
	check("a full bot match: the hat cap holds every frame (most hats %d, cap %d)" % [most_hats, cap], cap > 0 and most_hats <= cap and most_hats > 0)
	metric("charm_packing_match_kos", kos)

func _ko_time(c: BaseCharacter) -> float:
	for i in range(_kos.size() - 1, -1, -1):
		if _kos[i][0] == c:
			return float(_kos[i][1])
	return gm.match_time
