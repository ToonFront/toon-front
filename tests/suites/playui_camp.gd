extends "res://tests/lib/net_case.gd"
# Lane playui, item 3 (play-test 1: "change role while in the spawn area", as in Team Fortress 2). Conquest: up and
# inside your own team's camp (MapDef.camp_radius round the base), [B] opens the role row, A / D moves the mark, [B]
# takes it: at once, in the camp, full health, tool and gadget cooldowns kept, charge 0, the magazines' share carried,
# one change each 3 s. Anywhere else a pick is for the next life. The server decides (RoleNet.on_pick); online with a
# real server and two real clients, one of them forging a pick from outside its camp. Bots never do it.
# part=offline or part=online runs one half.

const Ui := preload("res://tests/lib/ui_rects.gd")
const Busy := preload("res://tests/lib/death_busy.gd")
const MENU := &"role_menu"
const WAIT_S := 3.0 # main's rule: one applied change each 3 s
const PROBE := "probe=res://tests/lib/camp_probe.gd"

var p: Player
var foe_team: BaseCharacter.Team
var radius := 0.0
var st: RoleState
var row: RoleRow
var hud: HUD

func run() -> void:
	timeout_sec = 330.0
	var part := str(arg("part", ""))
	root.size = Vector2i(1366, 768)
	if part != "online":
		await _offline()
		await _bots()
		await _other_mode()
	if part != "offline":
		await _online()

func _start() -> void:
	MatchModes.reset()
	MapRegistry.reset()
	await boot(5)
	await freeze_ai()
	p = player()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	foe_team = BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE
	radius = MapRegistry.active().camp_radius
	st = Roles.state(p)
	hud = main_node.get_node("HUD")
	row = hud.get_node("RoleRow")
	await sim_seconds(2.0)

func _camp(team: int) -> Vector3:
	return gm.base_position(team)

## `metres` from the team's base, towards the middle of the map
func _at(team: int, metres: float) -> Vector3:
	var c := _camp(team)
	return c + Vector3(-signf(c.x) * metres, 0.3, 0.0)

func _stand(team: int, metres: float) -> void:
	place(p, _at(team, metres), p.rotation_degrees.y)
	await frames(3)

func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func _press(action: StringName, hold: int = 2) -> void:
	var key: InputEventKey = null
	for e in InputMap.action_get_events(action):
		if e is InputEventKey:
			key = (e as InputEventKey).duplicate()
			break
	if key.keycode == KEY_NONE:
		key.keycode = key.physical_keycode
	key.pressed = true
	Input.parse_input_event(key)
	await frames(hold)
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	await frames(2)

func _hint() -> Label:
	for l: Label in hud.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and l.text.contains("Change role"):
			return l
	return null

func _other(id: StringName, step: int = 1) -> StringName:
	return Roles.ORDER[wrapi(Roles.ORDER.find(id) + step, 0, Roles.ORDER.size())]

func _pick_packet(id: StringName) -> StreamPeerBuffer:
	var buf := StreamPeerBuffer.new()
	buf.data_array = PackedByteArray([Roles.ORDER.find(id)])
	return buf

## A change by the keys, from a settled state: [B], D, [B]
func _by_keys() -> void:
	await _press(MENU)
	await _press(&"move_right")
	await _press(MENU)

func _rested() -> void:
	st.next_role = null
	await sim_seconds(WAIT_S + 0.2)

func _offline() -> void:
	await _start()
	check("conquest, the player up in its own camp (radius %.1f m)" % radius, gm.mode.id() == MatchModes.CONQUEST and not p.health_component.is_dead and radius > 1.0)
	# ---- the hint and the key ----
	await _stand(p.team, radius - 0.5)
	var hint := _hint()
	var key := AccessInput.label_of(AccessInput.binding_of(MENU))
	check("in the camp the hint says [%s] Change role" % key, hint != null and hint.text == "[%s] Change role" % key, hint.text if hint else "no hint")
	await _stand(p.team, radius + 0.5)
	check("a step outside the camp there is no hint", _hint() == null and hint != null, "guard: the hint was there inside: %s" % (hint != null))
	await _press(MENU)
	var opened_out := row.visible
	await _press(MENU if opened_out else &"weapon_1")
	await _stand(p.team, radius - 0.5)
	await _press(MENU)
	var opened := row.visible
	check("[B] opens the role row in the camp and not outside it", opened and not opened_out, "inside %s outside %s" % [opened, opened_out])
	await _look_over("the open row in the camp")
	await _press(MENU)
	check("[B] on an unmoved mark shuts the row and changes nothing", opened and not row.visible)
	await _look_over("the hint in the camp")
	await _press(MENU)
	# ---- the mark, then the taking ----
	var was: StringName = Roles.of(p).id
	st.tool_cooldown = 9.0
	st.gadget_cooldown = 11.0
	st.moment_charge = 5.0
	p.health_component.take_damage(p.health_component.current_hp - 12.0, false, null, body_point(p))
	var gun := p.weapons[0] as WeaponBase
	var side := p.weapons[1] as WeaponBase
	gun.is_reloading = false # the busy screen's reload
	gun.current_ammo = maxi(1, gun.stats.magazine_size / 2)
	var share := float(gun.current_ammo) / gun.stats.magazine_size
	var side_before := float(side.current_ammo) / side.stats.magazine_size
	var at := p.global_position
	await _press(&"move_right", 20)
	check("A / D moves the mark only: the role held and the next life's are as they were, the player stands", opened and Roles.of(p).id == was and st.next_role == null and _flat(p.global_position, at) < 0.3,
		"holds %s, next %s, moved %.2f m" % [Roles.of(p).id, st.next_role.id if st.next_role else &"-", _flat(p.global_position, at)])
	p.rotation.y = 0.6 # P20: the view's yaw is kept
	p.apply_burn_debuff(team_units(foe_team)[0]) # P20: burn and pepper are cleared
	st.pepper_left = 6.0
	await frames(2)
	var yaw_before := p.rotation.y
	var view_before: float = p.camera_pivot.global_rotation.y
	check("guard: the player burns and is peppered before the change", p.is_burning() and st.pepper_left > 5.0 and p.kit_move_scale < 1.0, "burn ticks %d pepper %.1f pace %.2f" % [p.burn_ticks_remaining, st.pepper_left, p.kit_move_scale])
	var kills_before: int = gm.scores[p].deaths
	var tickets: int = gm.blue_tickets if p.team == BaseCharacter.Team.BLUE else gm.red_tickets
	await _press(MENU)
	var want := _other(was)
	check("[B] takes the mark: the role is held at once (%s -> %s), alive, the row shut" % [was, want], Roles.of(p).id == want and not p.health_component.is_dead and not row.visible, "holds %s, row %s" % [Roles.of(p).id, row.visible])
	check("full health of the new role", Roles.of(p).id == want and is_equal_approx(p.health_component.current_hp, p.health_component.max_hp), "%.0f of %.0f" % [p.health_component.current_hp, p.health_component.max_hp])
	check("the tool and gadget cooldowns are kept", Roles.of(p).id == want and st.tool_cooldown > 7.5 and st.gadget_cooldown > 9.5, "tool %.1f gadget %.1f" % [st.tool_cooldown, st.gadget_cooldown])
	check("the moment's charge is 0", Roles.of(p).id == want and st.moment_charge == 0.0, "%.1f" % st.moment_charge)
	var now_share := float(gun.current_ammo) / gun.stats.magazine_size
	check("the magazines carry their share, never more (%.2f -> %.2f, sidearm %.2f)" % [share, now_share, side_before], Roles.of(p).id == want and now_share <= share + 0.001 and now_share > share - 1.0 / gun.stats.magazine_size - 0.001
		and float(side.current_ammo) / side.stats.magazine_size <= side_before + 0.001, "%d of %d" % [gun.current_ammo, gun.stats.magazine_size])
	check("the view's yaw is kept (P20)", Roles.of(p).id == want and absf(angle_difference(p.rotation.y, yaw_before)) < 0.02 and absf(angle_difference(p.camera_pivot.global_rotation.y, view_before)) < 0.02, "%.2f -> %.2f rad" % [yaw_before, p.rotation.y])
	check("burn and pepper are cleared (P20), the pace is whole again", Roles.of(p).id == want and not p.is_burning() and p.burn_attacker == null and st.pepper_left == 0.0 and is_equal_approx(p.kit_move_scale, 1.0) and is_equal_approx(p.kit_spread_scale, 1.0), "burn ticks %d pepper %.1f pace %.2f" % [p.burn_ticks_remaining, st.pepper_left, p.kit_move_scale])
	check("the body stands in the camp, on a free spot", Roles.of(p).id == want and _flat(p.global_position, _camp(p.team)) <= radius and _nearest_other() > 0.9, "%.1f m from the base, next body %.1f m" % [_flat(p.global_position, _camp(p.team)), _nearest_other()])
	check("it costs no death and no ticket", Roles.of(p).id == want and gm.scores[p].deaths == kills_before and (gm.blue_tickets if p.team == BaseCharacter.Team.BLUE else gm.red_tickets) == tickets)
	# ---- one change each 3 s ----
	hint = _hint()
	check("the hint counts the wait", hint != null and hint.text.contains(" in "), hint.text if hint else "no hint")
	var held: StringName = Roles.of(p).id
	row.pick(Roles.ORDER.find(_other(held)))
	await frames(3)
	check("a pick inside the 3 s is for the next life", held == want and Roles.of(p).id == held and st.next_role != null and st.next_role.id == _other(held), "holds %s" % Roles.of(p).id)
	await _press(MENU)
	check("[B] inside the 3 s opens nothing", held == want and not row.visible)
	await _rested()
	await _by_keys()
	check("after 3 s [B], D, [B] changes again", Roles.of(p).id == _other(want), "holds %s" % Roles.of(p).id)
	# ---- the 3 s count taken picks only (P14) ----
	await _rested()
	held = Roles.of(p).id
	row.pick(Roles.ORDER.find(_other(held)))
	var t1: StringName = Roles.of(p).id
	await sim_seconds(1.5)
	row.pick(Roles.ORDER.find(_other(t1)))
	var t2: StringName = Roles.of(p).id
	await sim_seconds(1.7)
	row.pick(Roles.ORDER.find(_other(t1)))
	check("a refused pick does not start the 3 s again (P14)", t1 == _other(held) and t2 == t1 and Roles.of(p).id == _other(t1), "%s, %s, %s" % [t1, t2, Roles.of(p).id])
	await _rested()
	await _stand(p.team, radius + 1.0)
	held = Roles.of(p).id
	row.pick(Roles.ORDER.find(_other(held)))
	var out_held: StringName = Roles.of(p).id
	await _stand(p.team, radius - 0.5)
	row.pick(Roles.ORDER.find(_other(held)))
	check("a pick made outside starts no wait: the same pick inside is taken (P14)", out_held == held and Roles.of(p).id == _other(held), "%s, %s" % [out_held, Roles.of(p).id])
	# ---- ammo: an empty magazine stays empty, and going round all four roles never adds a round's share ----
	var top := 0.0
	var made := 0
	await _rested()
	gun.current_ammo = 0
	gun.is_reloading = false
	held = Roles.of(p).id
	row.pick(Roles.ORDER.find(_other(held)))
	check("an empty magazine is empty after the change", Roles.of(p).id == _other(held) and gun.current_ammo == 0, "%d" % gun.current_ammo)
	gun.current_ammo = maxi(1, gun.stats.magazine_size / 3)
	gun.is_reloading = false
	var first := float(gun.current_ammo) / gun.stats.magazine_size
	for i in 4:
		await _rested()
		gun.is_reloading = false
		var before := float(gun.current_ammo) / gun.stats.magazine_size
		held = Roles.of(p).id
		row.pick(Roles.ORDER.find(_other(held)))
		made += 1 if Roles.of(p).id != held else 0
		top = maxf(top, float(gun.current_ammo) / gun.stats.magazine_size - before)
	check("round all four roles no change adds to a magazine (%d changes, most added %.3f, first share %.2f)" % [made, top, first], made == 4 and top <= 0.001)
	# ---- a card tap takes at once ----
	await _rested()
	await _press(MENU)
	held = Roles.of(p).id
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	row.cards[Roles.ORDER.find(_other(held, 2))].gui_input.emit(click)
	await frames(2)
	check("a click on a card takes that role at once", Roles.of(p).id == _other(held, 2) and not row.visible, "holds %s" % Roles.of(p).id)
	# ---- the row shuts when the player leaves the camp ----
	await _rested()
	await _press(MENU)
	var was_open := row.visible
	await _stand(p.team, radius + 2.0)
	check("the row shuts when the player leaves the camp", was_open and not row.visible)
	# ---- every place a pick must not change the living role: by the row (offline) and by a packet (the server) ----
	for place_name: String in ["outside, 7 m", "the middle of the map", "the enemy's camp"]:
		for by: String in ["row", "packet"]:
			await _rested()
			match place_name:
				"outside, 7 m": await _stand(p.team, radius + 1.0)
				"the middle of the map": await _stand(p.team, absf(_camp(p.team).x))
				_: await _stand(foe_team, 0.0)
			held = Roles.of(p).id
			p.health_component.current_hp = 20.0
			_pick(by, _other(held))
			await frames(3)
			check("%s, by %s: the living role, its health stay, the pick is for the next life" % [place_name, by], Roles.of(p).id == held and p.health_component.current_hp < 40.0
				and st.next_role != null and st.next_role.id == _other(held), "holds %s hp %.0f" % [Roles.of(p).id, p.health_component.current_hp])
	# ---- the server's packet inside the camp ----
	await _rested()
	await _stand(p.team, 2.0)
	held = Roles.of(p).id
	_pick("packet", _other(held))
	check("the server takes a packet from inside the camp", Roles.of(p).id == _other(held), "holds %s" % Roles.of(p).id)
	var seats: Array = characters().filter(func(c: BaseCharacter) -> bool: return c != p) + [p] # the round robin's last seat
	RoleNet._next_role_seat = 0
	var told: Array = []
	for i in 2: # two snapshots: told once, for as long as a reliable event rides
		told.append(RoleNet.server_events(seats, 100 + i, 18).filter(func(ev: Array) -> bool: return int(ev[1].type) == RoleNet.EV_ROLE and int(ev[1].unit) == seats.size() - 1))
	check("the server tells every client in the next snapshot, reliably, once", told[0].size() == 1 and told[0][0][0] == 118 and int(told[0][0][1].role) == Roles.ORDER.find(Roles.of(p).id) and told[0][0][1].role != Roles.ORDER.find(held) and told[1].is_empty(), "%s" % [told])
	held = Roles.of(p).id
	_pick("packet", _other(held))
	check("the server refuses a second packet inside 3 s", made == 4 and Roles.of(p).id == held and st.next_role != null)
	await _rested()
	RoleNet.on_pick([p], -1, _pick_packet(_other(held)))
	RoleNet.on_pick([p], 4, _pick_packet(_other(held)))
	var junk := StreamPeerBuffer.new()
	junk.data_array = PackedByteArray([200])
	RoleNet.on_pick([p], 0, junk)
	check("no seat, a wrong seat and a role that is none change nothing", Roles.of(p).id == held and st.next_role == null)
	# ---- dead in the camp ----
	for by: String in ["row", "packet"]:
		await _rested()
		await _stand(p.team, 2.0)
		p.health_component.take_damage(1000.0, false, null, body_point(p))
		await frames(3)
		held = Roles.of(p).id
		_pick(by, _other(held))
		await frames(3)
		check("dead in the camp, by %s: still dead, the same role, the pick is for the next life" % by, p.health_component.is_dead and Roles.of(p).id == held and st.next_role != null and st.next_role.id == _other(held) and _hint() == null)
		gm._respawn_at.erase(p)
		gm._respawn(p)
		p.set_physics_process(true)
		await frames(3)
		check("and the next life brings it", Roles.of(p).id == _other(held) and not p.health_component.is_dead)
	# ---- the match is over ----
	await _rested()
	await _stand(p.team, 2.0)
	gm.is_game_over = true
	held = Roles.of(p).id
	_pick("packet", _other(held))
	check("after the match a pick changes nothing that lives", Roles.of(p).id == held)
	await unboot()

func _pick(by: String, id: StringName) -> void:
	if by == "row":
		row.pick(Roles.ORDER.find(id))
	else:
		RoleNet.on_pick([p], 0, _pick_packet(id))

func _nearest_other() -> float:
	var best := INF
	for c: BaseCharacter in characters():
		if c != p and not c.health_component.is_dead:
			best = minf(best, c.global_position.distance_to(p.global_position))
	return best

## The hint, or the open row, meets no other panel (a commander's radio card and a busy screen are up)
func _look_over(label: String) -> void:
	Busy.busy(self, p, team_units(foe_team)[0])
	await frames(4)
	var canvas := root.get_visible_rect().size
	var got := Ui.visible_panels(main_node, canvas)
	var mine := func(it: Dictionary) -> bool: return row.is_ancestor_of(it.node) or it.node is Label and (it.node as Label).text.contains("Change role")
	var subjects: int = got.items.filter(mine).size()
	var hit: Array = []
	for h: Dictionary in Ui.conflicts(got.items, canvas).hit:
		if mine.call(h.a) or mine.call(h.b):
			hit.append("%s x %s %s" % [main_node.get_path_to(h.a.node), main_node.get_path_to(h.b.node), h.cut.size])
	check("%s meets no other panel" % label, subjects > 0 and hit.is_empty(), "subjects %d of %d, %s" % [subjects, got.items.size(), hit])

func _bots() -> void:
	await _start()
	var changed := {}
	for c: BaseCharacter in characters():
		if c != p:
			var s := Roles.state(c)
			s.role_changed.connect(func(_r: RoleDef) -> void: changed[c] = true)
			s.next_role = Roles.def(_other(Roles.of(c).id)) # a pick for its next life waits
			place(c, _at(c.team, 2.0))
	await sim_seconds(4.0)
	var waiting := characters().filter(func(c: BaseCharacter) -> bool: return c != p and Roles.state(c).next_role != null).size()
	check("bots in their camp keep the role they hold until their next life", changed.is_empty() and waiting == characters().size() - 1 and waiting > 5, "%d waiting, changed %d" % [waiting, changed.size()])
	await unboot()

## The Quick modes and the siege keep their next-life picks (P14)
func _other_mode() -> void:
	for mode: StringName in [MatchModes.KOTH, MatchModes.TDM, MatchModes.SIEGE]:
		NetBoot.options["mode"] = mode
		await _start()
		await _stand(p.team, 2.0)
		var held: StringName = Roles.of(p).id
		_pick("packet", _other(held))
		await _press(MENU)
		check("%s: no hint, no row, a pick is for the next life" % mode, gm.mode.id() == mode and _hint() == null and not row.visible and Roles.of(p).id == held and st.next_role != null, "mode %s" % gm.mode.id())
		await unboot()
	NetBoot.options.erase("mode")
	MatchModes.reset()
	MapRegistry.reset() # the siege's map

## A real server, a blue client in its camp (the keys), a red one 20 m outside its own (a forged packet)
func _online() -> void:
	net_setup("camp")
	var port := free_port(Ports.at(9221), Ports.at(9226))
	await boot(1)
	var blue := gm.base_position(BaseCharacter.Team.BLUE) + Vector3(0.0, 0.0, 1.0)
	var red := gm.base_position(BaseCharacter.Team.RED)
	red += Vector3(-signf(red.x) * 20.0, 0.0, 0.0)
	await unboot()
	var server := start_server(port, ["place_blue=%.1f,%.1f,-90" % [blue.x, blue.z], "place_red=%.1f,%.1f,90" % [red.x, red.z], "bots=idle", "map=cove", "test_kill=20"])
	var up := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "listening", 60.0)
	if not check("the server listens", not up.is_empty()):
		return
	var a := start_client(port, ["name=Camper", "team=blue", "pilot=idle", "quit_after=80", "lag=100", PROBE, "camp=keys"], "camper")
	var b := start_client(port, ["name=Forger", "team=red", "pilot=idle", "quit_after=80", PROBE, "camp=forge"], "forger")
	var rows := {}
	for who: Array in [["keys", a], ["forge", b]]:
		rows[who[0]] = await wait_for(who[1], func(r: Dictionary) -> bool: return r.get("event") == "camp", 75.0)
		print("camp row %s: %s" % [who[0], JSON.stringify(rows[who[0]])])
	var k: Dictionary = rows["keys"]
	var f: Dictionary = rows["forge"]
	check("online: the client in its camp reads the hint", str(k.get("hint", "")).contains("Change role"), str(k.get("hint", "")))
	check("online: [B], D, [B] in the camp: the server gives the role within 0.5 s", k.get("first") != null and k.get("first") == k.get("want1") and float(k.get("first_s", 9.0)) <= 0.5, "%s -> %s (wanted %s) after %.2f s" % [k.get("start"), k.get("first"), k.get("want1"), float(k.get("first_s", -1.0))])
	check("online: a packet 1 s later changes nothing that lives", k.get("first") == k.get("want1") and k.get("second") == k.get("first") and k.get("first") != null, "%s" % k.get("second"))
	check("online: a packet 4 s later changes the role again", k.get("third") != null and k.get("third") == k.get("want3"), "%s wanted %s" % [k.get("third"), k.get("want3")])
	check("online: the own magazine is the new gun's and does not wobble", k.get("first") == k.get("want1") and int(k.get("ammo_low", -1)) == int(k.get("magazine", 0)) and int(k.get("ammo_high", -1)) == int(k.get("magazine", 0)), "%s..%s of %s" % [k.get("ammo_low"), k.get("ammo_high"), k.get("magazine")])
	check("online: a change to a smaller magazine, full: no pending guess of the old gun takes a round off it", k.get("third") == k.get("want3") and k.get("third") != null and int(k.get("ammo3_low", -1)) == int(k.get("magazine3", 0)), "low %s of %s" % [k.get("ammo3_low"), k.get("magazine3")])
	check("online: the view's yaw is kept", k.get("first") == k.get("want1") and absf(float(k.get("yaw_moved", 9.0))) < 0.02, "%s rad" % k.get("yaw_moved"))
	check("online: the body is in the camp and at full health", float(k.get("from_base", 99.0)) <= 6.0 and float(k.get("hp", 0.0)) >= float(k.get("max_hp", 1.0)) - 1.0 and k.get("first") == k.get("want1"), "%s m, %s of %s" % [k.get("from_base"), k.get("hp"), k.get("max_hp")])
	check("online: the forged pick from outside the camp is refused for 4 s", not f.is_empty() and f.get("after") == f.get("start") and f.get("start") != null and float(f.get("from_base", 0.0)) > 6.0, "%s -> %s at %.1f m" % [f.get("start"), f.get("after"), float(f.get("from_base", 0.0))])
	check("online: and it did arrive: the next life holds it", not f.is_empty() and f.get("next_life") == f.get("want"), "%s wanted %s" % [f.get("next_life"), f.get("want")])
	check_logs_clean()
