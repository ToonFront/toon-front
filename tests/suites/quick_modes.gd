extends "res://tests/lib/net_case.gd"
# M12, quick modes and the Arena (GAME_DESIGN 10 and 21): team deathmatch and king of the hill as mode rules beside
# conquest, chosen by match config (the host's menu, `?mode=` / `mode=`, the server's config), and the Arena they
# are played on. Conquest stays the default and the one public queue.
#   -- part=all|rules|net|arena|sims   (default all)
#   -- sims=N            seeded matches a Quick mode (default 12: half of them with the camps swapped)
#   -- modes=tdm,koth    which modes the sims play
# The map gate (map_defs, static_lint, map_terrain --map arena, perf --map arena) checks the Arena like any map;
# this suite adds what only an Arena has: the rung's size, the hill spots, the spawn shield.
#
# The mode layer is looked up at run time (load), so on a build without it the suite still runs and fails.

const MODES_PATH := "res://scripts/modes/match_modes.gd"
const MapProbe := preload("res://tests/lib/map_probe.gd")
const T := BaseCharacter.Team
## A correct build plays at least 90 % of its Quick matches in the window. With 12 sims and a bar of 9 a correct
## build fails 2.6 % of the time (binomial, p = 0.9); a build at 50 % passes 7 %.
const WINDOW_S := Vector2(180.0, 300.0)
const WINDOW_BAR := 0.75
## Fairness over all the Quick sims (24 by default): a fair map and mode win 50 %. Inside 0.25-0.75 a fair build
## fails 0.7 % of the time (binomial, n = 24); with the camps swapped in half of them, the same band for the west
## camp tells a map that favours a side from a team that does (the map kit's camp-swap test).
const FAIR_BAND := Vector2(0.25, 0.75)

var MM = null # MatchModes (untyped: its functions are called by name)

func run() -> void:
	timeout_sec = float(arg("timeout", 2300.0))
	var part: String = arg("part", "all")
	MM = load(MODES_PATH) if ResourceLoader.exists(MODES_PATH) else null
	if MM == null:
		await base_probe()
		return
	if part in ["all", "rules"]:
		await selection()
		await deathmatch_rules()
		await hill_rules()
	if part in ["all", "net"]:
		await net_config()
	if part in ["all", "arena"]:
		await arena()
	if part in ["all", "sims"]:
		await sims()
	MM.reset()
	NetBoot.options.erase("mode")
	MapRegistry.reset()

# ---- a build without the mode layer: what asking for a Quick mode gives today ----------------------

func base_probe() -> void:
	check("the mode layer is there (scripts/modes/match_modes.gd: MatchModes)", false, "missing")
	for asked: String in ["tdm", "koth"]:
		NetBoot.options["mode"] = asked
		MapRegistry.reset()
		await boot(5)
		var got := "map %s, %d flags, mode %s, tickets %d" % [MapRegistry.active().id, flags().size(), str(gm.get("mode")), gm.blue_tickets]
		check("mode=%s plays %s on a Quick map (the Arena)" % [asked, "team deathmatch" if asked == "tdm" else "king of the hill"], false, got)
		await unboot()
	NetBoot.options.erase("mode")
	MapRegistry.reset()
	await boot(5)
	var rows := main_node.get_node("PauseMenu/Root/Panel/Rows")
	check("the host's menu has a Mode choice", rows.get_node_or_null("ModeRow") != null, "rows: %s" % str(rows.get_children().map(func(n: Node) -> String: return n.name)))
	await unboot()
	check("the Arena is registered and passes its rung (180-300 m2 a player)", false, "maps: %s" % str(MapRegistry.ids()))
	check("Quick matches last 3-5 min in seeded sims (team deathmatch, king of the hill)", false, "no Quick mode to simulate")

# ---- helpers --------------------------------------------------------------------------------------

func mode_node():
	return gm.get("mode") if gm else null

func mode_id() -> StringName:
	var m = mode_node()
	return m.call("id") if m else &"none"

func arena_id() -> StringName:
	var quick: Array = MM.maps_for(&"tdm")
	return quick[0] if not quick.is_empty() else &""

## Boots a match in `mode` ("" = none asked) with the registry back on its default first
func boot_mode(mode: String, rng_seed: int, map: StringName = &"") -> void:
	MM.reset()
	MapRegistry.reset()
	if mode == "":
		NetBoot.options.erase("mode")
	else:
		NetBoot.options["mode"] = mode
	if map != &"":
		MapRegistry.select(map)
	await boot(rng_seed)

func hud() -> HUD:
	return main_node.get_node("HUD") as HUD

func kill(unit: BaseCharacter, by: BaseCharacter = null) -> void:
	unit.health_component.take_damage(unit.health_component.current_hp + 1000.0, false, by)

# A bot's goal beside a mate who fights there is a support walk (OrderGoal._support: 1.6 m beside the mate), not the old
# hill: true when a living mate in combat stands within the support's own "beside" (spacing + slack, 3 m) of the goal
func beside_a_fight(unit: BaseCharacter, goal: Vector3) -> bool:
	for c in characters():
		var mate := c as BaseCharacter
		var brain := brain_of(c)
		if mate != unit and mate.team == unit.team and not mate.health_component.is_dead and brain and brain.current_state == BotBrain.State.COMBAT \
				and flat(mate.global_position, goal) <= OrderGoal.SUPPORT_SPACING + OrderGoal.SUPPORT_SLACK:
			return true
	return false

func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

# ---- choosing a mode ------------------------------------------------------------------------------

func selection() -> void:
	await boot_mode("", 5)
	var def := MapRegistry.active()
	var m = mode_node()
	check("no mode asked: conquest on the first map of the conquest rotation, its rules as before (3 flags, the map's tickets less 5 spawns, 8.5 s respawn, 1 ticket a spawn, respawn on held flags)",
		m != null and mode_id() == &"conquest" and def.id == MapRegistry.ids()[0] and flags().size() == 3 and gm.blue_tickets == def.tickets - 5
		and is_equal_approx(m.respawn_delay(), GameManager.RESPAWN_DELAY) and m.spawn_penalty() == GameManager.SPAWN_PENALTY and m.spawns_on_flags(),
		"mode %s on %s, %d flags, tickets %d" % [mode_id(), def.id, flags().size(), gm.blue_tickets])
	await unboot()

	var quick: Array = MM.maps_for(&"tdm")
	var rotation := MapRegistry.ids()
	check("three modes (conquest, team deathmatch, king of the hill); the Quick ones have their own maps, none in the conquest rotation (the one public queue; no new queue)",
		MM.ids() == [&"conquest", &"tdm", &"koth"] and not quick.is_empty() and MM.maps_for(&"koth") == quick and MM.maps_for(&"conquest") == rotation
		and quick.all(func(id: StringName) -> bool: return not rotation.has(id) and not MM.plays(MapRegistry.get_def(id), &"conquest")),
		"modes %s; quick maps %s; rotation %s" % [str(MM.ids()), str(quick), str(rotation)])

	for asked: String in ["tdm", "koth"]:
		await boot_mode(asked, 5)
		check("mode=%s (the page's ?mode= and the command line both land in NetBoot.options): that mode on the Arena" % asked,
			mode_id() == StringName(asked) and MapRegistry.active().id == arena_id() and (main_node.get_node("Map") as MapRoot).def.id == arena_id(),
			"mode %s on %s" % [mode_id(), MapRegistry.active().id])
		await unboot()
	await boot_mode("bogus", 5)
	check("an unknown mode name plays conquest on the conquest rotation", mode_id() == &"conquest" and MapRegistry.active().id == rotation[0], "%s on %s" % [mode_id(), MapRegistry.active().id])
	await unboot()
	await boot_mode("", 5, arena_id())
	check("the Arena named with no mode (map=arena, the map suites' --map) plays its first mode, team deathmatch", mode_id() == &"tdm", str(mode_id()))
	await unboot()
	await boot_mode("conquest", 5, arena_id())
	check("conquest asked on the Arena moves to the conquest rotation", mode_id() == &"conquest" and rotation.has(MapRegistry.active().id), "%s on %s" % [mode_id(), MapRegistry.active().id])
	await unboot()

	# the host's menu (offline the player is the host): a Mode choice in the pause menu
	await boot_mode("", 5)
	var menu := main_node.get_node("PauseMenu") as PauseMenu
	var row := menu.get_node_or_null("Root/Panel/Rows/ModeRow")
	var option := row.get_node_or_null("Option") as OptionButton if row else null
	var labels: Array = []
	if option:
		for i in option.item_count:
			labels.append(option.get_item_text(i))
	check("the host's menu: offline the pause menu has a Mode choice above Restart, on the match's mode, listing the modes (MatchModes ORDER + FEATURED)",
		option != null and row.get_index() < menu.restart_button.get_index() and option.item_count == (MM.ORDER + MM.FEATURED).size() and option.selected == 0, str(labels))
	if option:
		option.item_selected.emit(2)
		await frames(5)
		main_node = current_scene
		gm = main_node.get_node("GameManager")
		await frames(5)
		check("picking King of the hill there starts a fresh match in that mode, on the Arena", mode_id() == &"koth" and MapRegistry.active().id == arena_id() and flags().size() == 1,
			"%s on %s, %d flags" % [mode_id(), MapRegistry.active().id, flags().size()])
		# the end of a Quick match: Play Again (and the Results screen's one-tap requeue, MatchModes.requeue) stays in it
		gm.red_tickets = 0
		gm.check_game_over()
		await frames(3)
		(main_node.get_node("GameOverScreen") as GameOverScreen).play_again_button.pressed.emit()
		await frames(5)
		main_node = current_scene
		gm = main_node.get_node("GameManager")
		await frames(5)
		var again := mode_id() == &"koth" and MapRegistry.active().id == arena_id()
		MM.requeue(self)
		await frames(5)
		main_node = current_scene
		gm = main_node.get_node("GameManager")
		await frames(5)
		check("Play Again after a Quick match, and the requeue seam (MatchModes.requeue), stay in the mode on a map of that mode",
			again and mode_id() == &"koth" and MapRegistry.active().id == arena_id() and not gm.is_game_over, "%s on %s" % [mode_id(), MapRegistry.active().id])
	await unboot()
	MM.reset()

# ---- team deathmatch --------------------------------------------------------------------------------

func deathmatch_rules() -> void:
	await boot_mode("tdm", 11)
	var def := MapRegistry.active()
	var m = mode_node()
	var h := hud()
	var first: int = m.tickets(def) if m else -1
	check("team deathmatch: no flag on the field, both sides start at the mode's tickets less their five spawns (the bars full at that count), the flag badges are hidden",
		mode_id() == &"tdm" and flags().is_empty() and gm.capture_points.is_empty() and gm.blue_tickets == first - 5 and gm.red_tickets == first - 5
		and is_equal_approx(h.blue_progress_bar.max_value, first) and not (h.flag_a_badge.visible or h.flag_b_badge.visible or h.flag_c_badge.visible),
		"%d flags, tickets %d / %d (mode %d, bar %d)" % [flags().size(), gm.blue_tickets, gm.red_tickets, first, h.blue_progress_bar.max_value])
	var clock := h.get_node_or_null("TopBanner/QuickClock") as Label
	check("a Quick match shows the time it has left under the tickets", clock != null and clock.visible and clock.text == "%d:%02d" % [int(m.time_cap()) / 60, int(m.time_cap()) % 60],
		clock.text if clock else "no clock")
	await freeze_ai()
	var victim: BaseCharacter = team_units(T.RED)[0]
	var shooter: BaseCharacter = team_units(T.BLUE)[1]
	var red0 := gm.red_tickets
	var blue0 := gm.blue_tickets
	kill(victim, shooter)
	await sim_seconds(m.respawn_delay() * 0.5)
	var during := gm.red_tickets
	await sim_seconds(m.respawn_delay() * 0.5 + 0.3)
	check("a death costs its side one ticket when the unit comes back (%.1f s later), at its own camp; the other side loses none" % m.respawn_delay(),
		during == red0 and gm.red_tickets == red0 - 1 and gm.blue_tickets == blue0 and not victim.health_component.is_dead
		and flat(victim.global_position, gm.base_position(T.RED)) <= def.camp_radius,
		"red %d -> %d -> %d, back %.1f m from its camp" % [red0, during, gm.red_tickets, flat(victim.global_position, gm.base_position(T.RED))])
	await unboot()

	# bots with no flag to go for hunt the enemy
	await boot_mode("tdm", 12)
	await replace_player_with_bot()
	var start := {}
	var farthest := {}
	for c in characters():
		start[c] = (c as BaseCharacter).global_position
		farthest[c] = 0.0
	for i in 600:
		await physics_frame
		for c in characters():
			if start.has(c):
				farthest[c] = maxf(farthest[c], flat((c as BaseCharacter).global_position, start[c]))
	var idle: Array = farthest.keys().filter(func(c: BaseCharacter) -> bool: return farthest[c] < 6.0).map(func(c: BaseCharacter) -> String: return "%s %.1f m" % [c.character_name, farthest[c]])
	check("team deathmatch bots go looking for the enemy: in the first 10 s every bot gets 6 m or more from its spawn", mode_id() == &"tdm" and idle.is_empty(), str(idle))
	await unboot()

	# the time cap and sudden death
	await boot_mode("tdm", 13)
	await freeze_ai()
	m = mode_node()
	var cap: float = m.time_cap()
	gm.blue_tickets = 30
	gm.red_tickets = 20
	gm.match_time = cap - 0.05
	await frames(10)
	check("at the time cap (%d:%02d) the side with more tickets wins: the other loses its last ones" % [int(cap) / 60, int(cap) % 60],
		gm.is_game_over and gm.red_tickets == 0 and gm.blue_tickets == 30, "over %s, %d / %d" % [gm.is_game_over, gm.blue_tickets, gm.red_tickets])
	await unboot()
	await boot_mode("tdm", 13)
	await freeze_ai()
	m = mode_node()
	gm.blue_tickets = 25
	gm.red_tickets = 25
	gm.match_time = cap - 0.05
	await sim_seconds(1.0)
	var level: bool = not gm.is_game_over and m.in_sudden_death()
	gm.deduct_spawn_ticket(T.BLUE)
	await frames(3)
	check("level tickets at the cap: sudden death, and the next ticket lost decides it", level and gm.is_game_over and gm.blue_tickets == 0 and gm.red_tickets == 25,
		"sudden death %s, then over %s at %d / %d" % [level, gm.is_game_over, gm.blue_tickets, gm.red_tickets])
	await unboot()

# ---- king of the hill ---------------------------------------------------------------------------------

func hill_rules() -> void:
	await boot_mode("koth", 21)
	var def := MapRegistry.active()
	var m = mode_node()
	var spots: Array = m.spots() if m and m.has_method("spots") else []
	var hill: CapturePoint = flags()[0] if flags().size() == 1 else null
	var h := hud()
	var first: int = m.tickets(def) if m else -1
	check("king of the hill: one hill on the field, on the Arena's first hill spot; both sides start at the mode's tickets less their five spawns (the bars full at that count)",
		mode_id() == &"koth" and hill != null and gm.capture_points.has(hill) and spots.size() >= 2 and hill.global_position.is_equal_approx(spots[0])
		and gm.blue_tickets == first - 5 and gm.red_tickets == first - 5 and is_equal_approx(h.red_progress_bar.max_value, first)
		and h.flag_b_badge.visible and not h.flag_a_badge.visible and not h.flag_c_badge.visible,
		"%d flags at %s, spots %s, tickets %d / %d (mode %d, bar %d)" % [flags().size(), str(hill.global_position) if hill else "-", str(spots), gm.blue_tickets, gm.red_tickets, first, h.red_progress_bar.max_value])
	if hill == null or spots.size() < 2:
		await unboot()
		return
	await freeze_ai()
	hill.set_process(true)
	var holder: BaseCharacter = team_units(T.BLUE)[1]
	place(holder, spots[0] + Vector3(1.0, 0.05, 0.0))
	await sim_seconds(CapturePoint.CAPTURE_TIME_BASE + 0.5)
	var taken := hill.current_owner == CapturePoint.OwnerTeam.BLUE
	var red0 := gm.red_tickets
	var blue0 := gm.blue_tickets
	var bleed: float = m.bleed_seconds()
	await sim_seconds(bleed * 4.0 + 0.1)
	check("a unit alone on the hill takes it in %.0f s; held, the hill bleeds the other side 1 ticket every %.1f s and the holder none" % [CapturePoint.CAPTURE_TIME_BASE, bleed],
		taken and red0 - gm.red_tickets == 4 and gm.blue_tickets == blue0, "taken %s, red %d -> %d, blue %d -> %d" % [taken, red0, gm.red_tickets, blue0, gm.blue_tickets])
	var raider: BaseCharacter = team_units(T.RED)[1]
	place(raider, spots[0] + Vector3(-1.0, 0.05, 0.0))
	await frames(5)
	var red1 := gm.red_tickets
	await sim_seconds(bleed * 3.0)
	check("contested, the hill bleeds nobody", hill.is_contested and gm.red_tickets == red1 and gm.blue_tickets == blue0, "contested %s, red %d -> %d" % [hill.is_contested, red1, gm.red_tickets])
	place(raider, gm.base_position(T.RED))
	var mate: BaseCharacter = team_units(T.BLUE)[2]
	var blue2 := gm.blue_tickets
	kill(mate)
	await sim_seconds(m.respawn_delay() + 0.3)
	check("a death costs its side one ticket when the unit comes back, and the side that holds the hill comes back at its camp, not on the hill",
		gm.blue_tickets == blue2 - 1 and not mate.health_component.is_dead and flat(mate.global_position, gm.base_position(T.BLUE)) <= def.camp_radius,
		"blue %d -> %d, back %.1f m from the camp" % [blue2, gm.blue_tickets, flat(mate.global_position, gm.base_position(T.BLUE))])
	var every: float = m.hill_seconds()
	gm.match_time = every - 0.05
	await frames(5)
	var moved := hill.global_position.is_equal_approx(spots[1]) and hill.current_owner == CapturePoint.OwnerTeam.NEUTRAL and is_zero_approx(hill.capture_progress)
	var red2 := gm.red_tickets
	await sim_seconds(bleed * 2.0 + 0.1)
	check("every %.0f s the hill moves to the next spot, neutral again: the old holder gets nothing until it takes the new one" % every,
		moved and gm.red_tickets == red2, "at %s (want %s), owner %d, red %d -> %d" % [str(hill.global_position), str(spots[1]), hill.current_owner, red2, gm.red_tickets])
	gm.match_time = every * spots.size() + 0.5
	await frames(5)
	check("after the last spot the hill starts over at the first", hill.global_position.is_equal_approx(spots[0]), str(hill.global_position))
	check("the spot the hill stands on is a pure function of the match clock (a client places it from the snapshot's time)",
		(m.spot_at(every * 1.5) as Vector3).is_equal_approx(spots[1]) and (m.spot_at(0.0) as Vector3).is_equal_approx(spots[0]))
	await unboot()

	# bots follow the hill when it moves
	await boot_mode("koth", 22)
	await replace_player_with_bot()
	m = mode_node()
	every = m.hill_seconds()
	await sim_seconds(15.0)
	gm.match_time = every - 2.0
	await sim_seconds(3.0)
	var hill2: CapturePoint = flags()[0]
	var stale: Array = []
	for c in characters():
		var brain := brain_of(c)
		var unit := c as BaseCharacter
		if brain == null or unit.health_component.is_dead or brain.target_flag != hill2 or not brain.current_state in [BotBrain.State.NAVIGATE, BotBrain.State.HOLD_ZONE]:
			continue
		# its way ends at the new ring, or somewhere else for a reason of its own (a mate's side in a fight), never in
		# the old ring: a bot standing guard on the old spot, or still walking to it, is what this catches
		var goal: Vector3 = brain._route.back() if not brain._route.is_empty() else unit.global_position
		if flat(goal, m.spots()[0]) < CapturePoint.CAPTURE_RADIUS and flat(goal, hill2.global_position) > CapturePoint.CAPTURE_RADIUS and not beside_a_fight(unit, goal):
			stale.append("%s still goes to %s (%s)" % [unit.character_name, str(goal.snapped(Vector3.ONE * 0.1)), BotBrain.State.keys()[brain.current_state]])
	check("when the hill moves, no bot that was going for it or holding it keeps the old spot as its goal", hill2.global_position.is_equal_approx(m.spots()[1]) and stale.is_empty(), str(stale))
	await unboot()

	# a client: no rules, but the hill stands where the server's clock says
	MM.reset()
	MapRegistry.reset()
	NetBoot.options["mode"] = "koth"
	paused = false
	seed(23)
	main_node = load(MAIN_SCENE).instantiate()
	gm = main_node.get_node("GameManager")
	gm.net_role = GameManager.NetRole.CLIENT
	root.add_child(main_node)
	current_scene = main_node
	await frames(3)
	m = mode_node()
	var client_hill: CapturePoint = flags()[0] if flags().size() == 1 else null
	gm.match_time = m.hill_seconds() * 1.5 if m else 0.0
	var tickets := [gm.blue_tickets, gm.red_tickets]
	await frames(5)
	check("on a client the hill exists and follows the match clock; the client runs no rules (no bleed, no cap)",
		client_hill != null and m != null and client_hill.global_position.is_equal_approx(m.spots()[1]) and [gm.blue_tickets, gm.red_tickets] == tickets and characters().is_empty(),
		"hill %s" % (str(client_hill.global_position) if client_hill else "none"))
	await unboot()
	NetBoot.options.erase("mode")

# ---- the server's match config: the mode goes to the client ---------------------------------------------

func net_config() -> void:
	var packet: PackedByteArray = MM.packet(&"koth")
	var packet_id: int = MM.get_script_constant_map().get("PACKET", -1)
	var buf := NetProtocol.reader(packet)
	var kind := buf.get_u8()
	check("the mode packet: id %d (this lane's network block 90-99), then the mode's name; it reads back, and an unknown name reads as none" % packet_id,
		packet_id >= 90 and packet_id <= 99 and kind == packet_id and MM.read_packet(buf) == &"koth"
		and MM.read_packet(NetProtocol.reader(MM.packet(&"nonsense").slice(1))) == &"", str(packet))
	# a client takes the server's mode and never moves the map itself (the server's WELCOME names it)
	MM.reset()
	NetBoot.mode = NetBoot.Mode.CLIENT
	MM.on_server_packet(NetProtocol.reader(MM.packet(&"koth").slice(1)))
	MapRegistry.select(MapRegistry.ids()[0])
	MM.settle()
	var on_conquest_map := [MapRegistry.active().id, MM.active_id(), MM.wrong_mode()]
	MapRegistry.select(arena_id())
	MM.settle()
	var on_arena := [MapRegistry.active().id, MM.active_id(), MM.wrong_mode()]
	NetBoot.mode = NetBoot.Mode.OFFLINE
	MM.reset()
	MapRegistry.reset()
	check("a client plays the server's mode: on the server's map it is that mode; on another map it stays put and knows it is the wrong one (the client then loads the server's map)",
		on_conquest_map[0] == MapRegistry.ids()[0] and on_conquest_map[2] == true and on_arena == [arena_id(), &"koth", false], "%s %s" % [str(on_conquest_map), str(on_arena)])

	# end to end: a server started with mode=koth, and a client that joins it
	net_setup("modes")
	var port := free_port(9640, 9699)
	if port < 0:
		check("a free port for the mode server", false)
		return
	var server := start_server(port, ["mode=koth", "map=cove", "match_seconds=600"])
	var started := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "match", 40.0)
	check("a server started with mode=koth plays king of the hill on the Arena (its map=cove is not a map of that mode)",
		started.get("mode", "") == "koth" and started.get("map", "") == String(arena_id()), str(started))
	var client := start_client(port, ["name=Ann", "map=cove", "mode=tdm"], "client")
	var joined := await wait_for(client, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("acked", 0) > 30 and r.get("map", "") == String(arena_id()), 40.0)
	check("a client that asked for another map and mode plays the server's: king of the hill on the Arena, seated and confirmed",
		joined.get("mode", "") == "koth" and joined.get("map", "") == String(arena_id()) and int(joined.get("units", 0)) == 10, str(joined).left(300))
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()

# ---- the Arena -------------------------------------------------------------------------------------------

func arena() -> void:
	var id := arena_id()
	var def := MapRegistry.get_def(id)
	if not check("an Arena is registered for the Quick modes", def != null, str(id)):
		return
	var size := Vector2(def.play_half_x * 2.0, def.play_south - def.play_north)
	metric("arena_area_per_player_m2", def.area_per_player(10))
	check("the Arena rung: 180-300 m2 a player at 5 v 5, about 40 x 45 m (each side 38-50 m)",
		def.area_per_player(10) >= 180.0 and def.area_per_player(10) <= 300.0 and size.x >= 38.0 and size.x <= 50.0 and size.y >= 38.0 and size.y <= 50.0,
		"%.0f x %.0f m, %.0f m2 a player" % [size.x, size.y, def.area_per_player(10)])
	var spots: Array = def.get("hill_spots") if def.get("hill_spots") != null else []
	var apart := INF
	for i in spots.size():
		for j in range(i + 1, spots.size()):
			apart = minf(apart, flat(spots[i], spots[j]))
	check("the hill's spots: two or more, all on the middle line (neither camp nearer by the map's mirror), each at least 12 m from the others",
		spots.size() >= 2 and spots.all(func(p: Vector3) -> bool: return absf(p.x) < 0.01 and absf(p.y - def.height(p.x, p.z)) < 0.06) and apart >= 12.0,
		"%s, nearest pair %.1f m" % [str(spots), apart])
	await boot_mode("koth", 31, id)
	await freeze_ai()
	var map := main_node.get_node("Map") as MapRoot
	var space := main_node.get_viewport().world_3d.direct_space_state
	var nav_map := (map.get_node("NavigationRegion3D") as NavigationRegion3D).get_navigation_map()
	var lengths: Array = []
	var bad: Array = []
	for p: Vector3 in spots:
		var snap := NavigationServer3D.map_get_closest_point(nav_map, p)
		var per_camp: Array = []
		for camp: Vector3 in [def.blue_camp, def.red_camp]:
			var path := NavigationServer3D.map_get_path(nav_map, camp, p, true)
			var length := 0.0
			for k in range(1, path.size()):
				length += path[k - 1].distance_to(path[k])
			per_camp.append(length)
			if path.size() < 2 or flat(path[path.size() - 1], p) > 1.0:
				bad.append("%s from %s" % [str(p), str(camp)])
		lengths.append(per_camp)
		if flat(snap, p) > 0.5:
			bad.append("%s off the navmesh" % str(p))
	var even := lengths.all(func(pair: Array) -> bool: return pair[0] > 0.0 and absf(pair[0] - pair[1]) / maxf(pair[0], pair[1]) <= 0.03)
	check("every hill spot is on the navmesh and the walk to it is as long from either camp (within 3 %)", bad.is_empty() and even, "%s %s" % [str(bad), str(lengths)])
	var bare: Array = spots.filter(func(p: Vector3) -> bool: return MapProbe.seen_building(space, p, map, 15.0).is_empty())
	check("standing on any hill spot (eye 1.6 m) you see a building within 15 m: each spot is a place", bare.is_empty(), str(bare))
	# the spawn shield: nobody at one camp sees anybody at the other
	var seen := 0
	var slots: Array = [GameManager.LEADER_SLOT]
	slots.append_array(GameManager.SQUAD_SLOTS)
	for a: Vector2 in slots:
		for b: Vector2 in slots:
			var from := gm.base_position(T.BLUE) + Vector3(a.x, MapProbe.EYE_HEIGHT, a.y)
			var to := gm.base_position(T.RED) + Vector3(-b.x, MapProbe.EYE_HEIGHT, b.y)
			seen += int(space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1)).is_empty())
	check("the spawn shield: from no spawn slot of one camp is any spawn slot of the other in sight (eye 1.6 m, 25 lines)", seen == 0, "%d of 25 lines clear" % seen)
	await unboot()

# ---- seeded matches ------------------------------------------------------------------------------------

func sims() -> void:
	var n: int = arg("sims", 12)
	var modes: Array = str(arg("modes", "tdm,koth")).split(",", false)
	var id := arena_id()
	var def := MapRegistry.get_def(id)
	if def == null:
		check("an Arena to simulate on", false)
		return
	var camps := [def.blue_camp, def.red_camp]
	var wins_blue := 0
	var wins_west := 0
	var played := 0
	for mode: String in modes:
		var lengths: Array = []
		var in_window := 0
		var by_cap := 0
		var stalled := 0
		var stuck := 0
		var outside := 0
		var kills_pm: Array = []
		for i in n:
			if str(arg("only", "")) != "" and str(arg("only", "")) != "%s:%d" % [mode, 1000 + i]:
				continue # a hunt (2026-12-03): one match of the set, e.g. only=koth:1003
			var swapped := i >= n / 2
			def.blue_camp = camps[1] if swapped else camps[0]
			def.red_camp = camps[0] if swapped else camps[1]
			var r := await one_match(mode, 1000 + i, id)
			def.blue_camp = camps[0]
			def.red_camp = camps[1]
			print("QUICK %s" % JSON.stringify({"mode": mode, "seed": 1000 + i, "swapped": swapped, "result": r}))
			lengths.append(r.duration)
			in_window += int(r.ended and r.duration >= WINDOW_S.x and r.duration <= WINDOW_S.y + 0.5)
			by_cap += int(r.by_cap)
			stalled += int(not r.ended)
			stuck += r.stuck
			outside += r.outside
			kills_pm.append(r.kills / maxf(0.1, r.duration / 60.0))
			if r.ended:
				played += 1
				wins_blue += int(r.blue_won)
				wins_west += int(r.blue_won != swapped)
		lengths.sort()
		metric("%s_duration_median_s" % mode, percentile(lengths, 0.5))
		metric("%s_duration_p10_s" % mode, percentile(lengths, 0.1))
		metric("%s_duration_p90_s" % mode, percentile(lengths, 0.9))
		metric("%s_in_window_share" % mode, in_window / float(n))
		metric("%s_ended_by_cap_share" % mode, by_cap / float(n))
		metric("%s_kills_per_minute" % mode, mean(kills_pm))
		var bar := ceili(WINDOW_BAR * n)
		check("%s: %d or more of %d seeded matches last %d:%02d to %d:%02d (sudden death included)" % [mode, bar, n, int(WINDOW_S.x) / 60, int(WINDOW_S.x) % 60, int(WINDOW_S.y) / 60, int(WINDOW_S.y) % 60],
			in_window >= bar, "%d in the window; lengths %s" % [in_window, str(lengths.map(func(s: float) -> int: return roundi(s)))])
		check("%s: every match ends (no stalemate past 8 min)" % mode, stalled == 0, "%d did not" % stalled)
		check("%s: no bot stands stuck 8 s on its way, nobody leaves the map" % mode, stuck == 0 and outside == 0, "%d stuck samples, %d outside" % [stuck, outside])
		check("%s: a Quick match is decided by its score more often than by the clock (the cap is a backstop)" % mode, by_cap * 2 <= n, "%d of %d reached the cap" % [by_cap, n])
	if played > 0:
		metric("quick_blue_win_share", wins_blue / float(played))
		metric("quick_west_camp_win_share", wins_west / float(played))
		check("fair over %d Quick matches: Blue wins %.2f-%.2f of them, and so does the west camp (half the matches have the camps swapped)" % [played, FAIR_BAND.x, FAIR_BAND.y],
			wins_blue / float(played) >= FAIR_BAND.x and wins_blue / float(played) <= FAIR_BAND.y and wins_west / float(played) >= FAIR_BAND.x and wins_west / float(played) <= FAIR_BAND.y,
			"blue %d, west camp %d of %d" % [wins_blue, wins_west, played])

## One bot match in `mode` on `map` to its end (or 8 minutes): {duration, ended, blue_won, by_cap, kills, stuck, outside}
func one_match(mode: String, rng_seed: int, map: StringName) -> Dictionary:
	await boot_mode(mode, rng_seed, map)
	await replace_player_with_bot()
	var def := MapRegistry.active()
	var m = mode_node()
	var units := characters()
	var kills := [0] # (a lambda changes a captured array, not a captured int)
	for u in units:
		(u as BaseCharacter).health_component.died.connect(func(_killer: Node) -> void: kills[0] += 1)
	var history := {}
	var stuck := 0
	var outside := 0
	var frame := 0
	var max_frames := 8 * 60 * 60
	var capped := false
	var fl := flags()
	while not gm.is_game_over and frame < max_frames:
		await physics_frame
		frame += 1
		capped = capped or m.in_sudden_death() or gm.match_time >= m.time_cap() - 0.02
		if frame % 30 != 0:
			continue
		for u in units:
			var unit := u as BaseCharacter
			var p := unit.global_position
			if absf(p.x) > def.play_half_x + 1.0 or p.z < def.play_north - 1.0 or p.z > def.play_south + 1.0 or p.y < -2.0:
				outside += 1
			var brain := brain_of(unit)
			if brain == null:
				continue
			if not history.has(unit):
				history[unit] = []
			history[unit].append([p, brain.current_state, not unit.health_component.is_dead])
			if history[unit].size() > 16:
				history[unit].pop_front()
			var h: Array = history[unit]
			if h.size() == 16 and h.all(func(e: Array) -> bool: return e[2] and e[1] in [BotBrain.State.NAVIGATE, BotBrain.State.DECIDE_GOAL, BotBrain.State.TAKE_COVER]) \
					and (h[15][0] as Vector3).distance_to(h[0][0]) < 1.0 and not fl.any(func(f: CapturePoint) -> bool: return flat(p, f.global_position) < CapturePoint.CAPTURE_RADIUS):
				stuck += 1
				if stuck <= 3:
					var rd := Roles.of(unit)
					print("STUCK %s t=%.0f %s at %s state %d | role %s team %d | target flag %s, order %s, route %d, cloaked %s" % [mode, gm.match_time, unit.character_name, str(p.snapped(Vector3.ONE * 0.1)), brain.current_state,
						str(rd.id) if rd else "-", unit.team, str(brain.target_flag.name) if brain.target_flag else "-", str(brain.order.kind) if brain.order else "-", brain._route.size(), str(SlipAway.cloaked(unit))])
	var r := {"duration": gm.match_time, "ended": gm.is_game_over, "blue_won": gm.is_game_over and gm.blue_tickets > 0, "by_cap": capped, "kills": kills[0],
		"stuck": stuck, "outside": outside, "tickets": [gm.blue_tickets, gm.red_tickets]}
	await unboot()
	return r
