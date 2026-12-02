extends "res://tests/lib/test_case.gd"
# Lane playfix (play-test 2, the design owner, 2026-12-01).
#   a) "While waiting to respawn it auto-select the next role on the list": a player who chooses nothing on the death
#      screen comes back as the role it played (offline, and on the server for a seat a human took). A choice on the
#      death screen and the camp's change still work.
#   b) "you walk around with a box in front of you at all times": a tool's placement preview shows only while that
#      tool is selected or being placed, never just because it is off cooldown.
# part=role | preview (a comma list runs several; default all)

var R: GDScript = null

func run() -> void:
	timeout_sec = 300.0
	R = load("res://scripts/roles/roles.gd")
	var parts := str(arg("part", "role,preview")).split(",")
	if parts.has("role"):
		await check_role_keeps()
	if parts.has("preview"):
		await check_preview()

# ---- a) the role keeps over a respawn ---------------------------------------------------------------------------

## Kills `unit` and waits for its respawn (no input meanwhile). False: it did not come back in time.
func _die_and_back(unit: BaseCharacter, killer: BaseCharacter) -> bool:
	unit.health_component.take_damage(1.0e6, false, killer)
	await frames(2)
	var waited := 0
	while unit.health_component.is_dead and waited < 60 * 20:
		await physics_frame
		waited += 1
	await frames(2)
	return not unit.health_component.is_dead

func check_role_keeps() -> void:
	await boot(3)
	await freeze_ai()
	var p := player()
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var layer: GDScript = load("res://scripts/roles/role_layer.gd")
	# offline: the player plays each role, dies, touches nothing, comes back
	var kept := []
	var lost := []
	for id: StringName in R.ORDER:
		R.assign(p, id)
		layer.player_choice = id # as a pick on the row leaves it
		var before: StringName = R.of(p).id
		var back := await _die_and_back(p, foe)
		var after: StringName = R.of(p).id
		print("role keep offline: before %s, after %s (back %s, auto_pick %s)" % [before, after, back, R.state(p).auto_pick])
		(kept if back and after == before else lost).append("%s->%s" % [before, after])
	check("a) offline: a player who chooses nothing on the death screen comes back as the role it played (each role)", lost.is_empty() and kept.size() == R.ORDER.size(),
		"kept %s, lost %s" % [str(kept), str(lost)])
	# the server's seat a human took (NetServer._seat: the bot's brain off, BotTag human): the same rule
	var seat: BaseCharacter = null
	for unit: BaseCharacter in team_units(BaseCharacter.Team.BLUE):
		if unit != p and brain_of(unit):
			seat = unit
			break
	brain_of(seat).set_physics_process(false)
	BotTag.set_human(seat, true)
	var seat_kept := []
	var seat_lost := []
	for id: StringName in R.ORDER:
		R.assign(seat, id)
		R.state(seat).auto_pick = true # the bot's own flag stays on the seat until its human picks (RoleNet.on_pick)
		var before: StringName = R.of(seat).id
		var back := await _die_and_back(seat, foe)
		var after: StringName = R.of(seat).id
		print("role keep server seat: before %s, after %s (back %s, mates %s)" % [before, after, back, str(R.census(team_units(seat.team).filter(func(u): return u != seat)))])
		(seat_kept if back and after == before else seat_lost).append("%s->%s" % [before, after])
	check("a) online: the server's seat a human took and never picked on comes back as the role it played (each role)", seat_lost.is_empty() and seat_kept.size() == R.ORDER.size(),
		"kept %s, lost %s" % [str(seat_kept), str(seat_lost)])

	# a choice on the death screen still gives it: offline by the move key, online by the PICK packet
	R.assign(p, &"cook")
	layer.player_choice = &"cook"
	p.health_component.take_damage(1.0e6, false, foe)
	await frames(3)
	var row := main_node.find_child("RoleRow", true, false) as RoleRow
	var ev := InputEventAction.new()
	ev.action = &"move_right"
	ev.pressed = true
	Input.parse_input_event(ev)
	await frames(2)
	ev = ev.duplicate()
	ev.pressed = false
	Input.parse_input_event(ev)
	var marked: StringName = row.next_role().id if row and row.next_role() else &""
	var waited := 0
	while p.health_component.is_dead and waited < 60 * 20:
		await physics_frame
		waited += 1
	await frames(2)
	var back_p := not p.health_component.is_dead
	print("role pick offline: cook, D on the death screen marked %s, next life %s" % [marked, R.of(p).id])
	check("a) offline: D on the death screen (Cook -> Sapper) still gives the Sapper next life", back_p and marked == &"sapper" and R.of(p).id == &"sapper", "marked %s, next life %s" % [marked, R.of(p).id])
	R.assign(seat, &"cook")
	R.state(seat).auto_pick = true
	seat.health_component.take_damage(1.0e6, false, foe)
	await frames(2)
	var buf := StreamPeerBuffer.new()
	buf.data_array = RoleNet.pick_packet(R.ORDER.find(&"boarder"))
	buf.seek(1)
	var seats: Array = [seat]
	RoleNet.on_pick(seats, 0, buf)
	while seat.health_component.is_dead:
		await physics_frame
	await frames(2)
	print("role pick server seat: cook, PICK boarder while down, next life %s" % R.of(seat).id)
	check("a) online: the PICK packet while down (Cook -> Boarder) still gives the Boarder next life", R.of(seat).id == &"boarder", str(R.of(seat).id))
	# bots keep their own rule: a bot that doubles a role moves into the missing one at its respawn (RolePicker)
	BotTag.set_human(seat, false)
	R.state(seat).auto_pick = true
	var mates := team_units(seat.team).filter(func(u): return u != seat)
	var missing: StringName = &""
	for id: StringName in R.ORDER:
		if R.census(mates)[id] == 0:
			missing = id
			break
	var doubled: StringName = R.ORDER[0] if missing != R.ORDER[0] else R.ORDER[1]
	R.assign(seat, doubled)
	if missing == &"":
		for id: StringName in R.ORDER: # make a gap: the one mate that holds a role alone takes the doubled one
			var holders := mates.filter(func(u): return R.of(u).id == id)
			if holders.size() == 1 and holders[0] != p:
				R.assign(holders[0], doubled)
				missing = id
				break
	R.state(seat).auto_pick = true
	var bot_back := await _die_and_back(seat, foe)
	print("role bot: %s with %s missing -> %s" % [doubled, missing, R.of(seat).id])
	check("a) bots keep their rule: a bot moves into its side's missing role at its respawn", bot_back and missing != &"" and R.of(seat).id == missing, "%s, missing %s -> %s" % [doubled, missing, R.of(seat).id])
	layer.player_choice = &"boarder"
	await unboot()

# ---- b) a placement preview only while the tool is selected (F held) --------------------------------------------

const STRIP := Vector3(-25.0, 0.05, -26.0) # the Cove's clear strip along the south lane (MapDef.test_spots)

func _stand(p: Player, id: StringName, aim: Vector3) -> RoleState:
	var state: RoleState = R.assign(p, id)
	place(p, STRIP)
	p.rotation.y = yaw_towards(STRIP, Vector3(aim.x, STRIP.y, aim.z))
	await frames(8) # landed: is_on_floor() is fresh
	state.tool_cooldown = 0.0
	await aim_at(p, aim)
	await frames(2)
	return state

## What of the tool's preview is on screen now: names of the visible preview nodes, and the marker
func _shown(layer: RoleLayer) -> Dictionary:
	var nodes: Array = []
	for n: Node3D in [layer.mark.ghost, layer.mark.footprint]:
		if n.is_visible_in_tree():
			nodes.append(String(n.name))
	if layer.mark.mark == &"pot":
		nodes.append("PotRing")
	return {"nodes": nodes, "mark": layer.mark.mark}

func check_preview() -> void:
	await boot(5)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true) # the player stands and lands; the bots stand still
	p.force_mouse_focus = true
	var layer := main_node.get_node_or_null("RoleLayer") as RoleLayer
	var ahead := STRIP + Vector3(10.0, 0.5, 0.0)
	for id: StringName in [&"sapper", &"cook"]:
		var state := await _stand(p, id, ahead)
		var base_uses := state.tool_uses
		var idle := _shown(layer)
		var room := ToolAim.check(state, layer._player_ray()[0], layer._player_ray()[1])
		print("preview %s, ready (cooldown %.1f, room %s), F not held: %s" % [id, state.tool_cooldown, room.ok, str(idle)])
		check("b) %s: tool ready and room ahead, F not held: no preview shown" % id, room.ok and idle.nodes.is_empty() and idle.mark == &"",
			"shown %s (room %s)" % [str(idle), room.ok])
		Input.action_press(RoleLayer.ACTION)
		await frames(3)
		var held := _shown(layer)
		var uses_held := state.tool_uses - base_uses
		print("preview %s, F held: %s, uses %d" % [id, str(held), uses_held])
		check("b) %s: F held (the tool selected): the preview shows, nothing placed yet" % id, not held.nodes.is_empty() and uses_held == 0, "shown %s, uses %d" % [str(held), uses_held])
		Input.action_release(RoleLayer.ACTION)
		await frames(3)
		var after := _shown(layer)
		print("preview %s, F released: %s, uses %d" % [id, str(after), state.tool_uses - base_uses])
		check("b) %s: F released: placed, and the preview is gone" % id, state.tool_uses - base_uses == 1 and after.nodes.is_empty(), "shown %s, uses %d" % [str(after), state.tool_uses - base_uses])
		# cancelled: F held, then the trigger: nothing placed, the preview gone
		for group in [Sandbags.GROUP, StewPot.GROUP]:
			for n in get_nodes_in_group(group):
				n.queue_free()
		state.tool_cooldown = 0.0
		await frames(2)
		Input.action_press(RoleLayer.ACTION)
		await frames(3)
		var armed := _shown(layer)
		Input.action_press(&"aim")
		await frames(3)
		var cancelled := _shown(layer)
		Input.action_release(&"aim")
		Input.action_release(RoleLayer.ACTION)
		await frames(3)
		var released := _shown(layer)
		var spent := state.tool_uses - base_uses
		print("preview %s, cancel: held %s, aim pressed %s, F released %s, uses %d" % [id, str(armed), str(cancelled), str(released), spent])
		check("b) %s: cancelled (aim pressed while F held): the preview goes and the release places nothing" % id,
			not armed.nodes.is_empty() and cancelled.nodes.is_empty() and released.nodes.is_empty() and spent == 1, "held %s, cancelled %s, released %s, uses %d" % [str(armed), str(cancelled), str(released), spent])
	# a tap places within one tick of the release (the design owner: the heal item is "placed immedietly")
	var taps := {}
	for id: StringName in [&"sapper", &"cook"]:
		for group in [Sandbags.GROUP, StewPot.GROUP]:
			for n in get_nodes_in_group(group):
				n.queue_free()
		var state := await _stand(p, id, ahead)
		var before_uses := state.tool_uses
		Input.action_press(RoleLayer.ACTION)
		await frames(1)
		Input.action_release(RoleLayer.ACTION)
		var ticks := 0
		while state.tool_uses == before_uses and ticks < 30:
			await frames(1)
			ticks += 1
		taps[id] = ticks
	print("preview tap-to-placed ticks after the release: %s" % str(taps))
	check("b) a tap (1 tick down) places within one tick of the release (Sapper, Cook)", taps.values().all(func(t: int) -> bool: return t <= 1), "%s ticks" % str(taps))
	# online the client's command carries the TOOL bit on the same tick: the release for the Sapper, the press for a Lookout
	var client := NetClient.new()
	var bits := {}
	for id: StringName in [&"sapper", &"lookout"]:
		var state := await _stand(p, id, ahead)
		var seen: Array = []
		for step: Array in [["press", true], ["hold", true], ["release", false], ["after", false]]:
			if step[0] == "press":
				Input.action_press(RoleLayer.ACTION)
			elif step[0] == "release":
				Input.action_release(RoleLayer.ACTION)
			await frames(1) # a press counts from the next physics step (Godot 4.3)
			var cmd := NetCmd.new()
			client._read_devices(cmd, p, 1.0 / 60.0)
			if cmd.act(NetCmd.TOOL):
				seen.append(step[0])
		bits[id] = seen
		state.tool_cooldown = 0.0
	client.free()
	print("preview online TOOL bit ticks: %s" % str(bits))
	check("b) online: the command's TOOL bit rides the release for the Sapper and the press for the Lookout, once each",
		bits.get(&"sapper", []) == ["release"] and bits.get(&"lookout", []) == ["press"], str(bits))
	await unboot()
