extends "res://tests/lib/test_case.gd"
# Lane kitfeel (2026-11-29: "the animation takes like two or three seconds (way too long) AND you can shoot while
# that animation is ongoing"). Every read of the lane's own code is by name, so the suite also runs on the lane's base.
#   cap      each ability's drawn action (the body clip, or the left hand off its grip) is seen, and over within 0.6 s
#            (the sapper's wall 0.8 s); no clip is left playing after it. Counted in frames, not read from the data.
#   press    a trigger press ends the action in the frame of the press, also when the gun cannot fire (K4)
#   shot     the shot of that press leaves in the same frame, from the same origin and along the same ray as without
#   remote   a client that draws a unit's shot ends its action in that frame; the round leaves the muzzle its hold draws
#   K5       no action within 0.2 s after a shot; the effect of the ability is instant then too
#   instant  the effect is there in the call that uses the ability (GUARD: the base does this; it must stay)
#   death    a death ends the action in its frame and the respawn resumes nothing (K6)
#   clarity  each cell: key and name, a verb of 2-4 words under it on the same gauge, an icon, the seconds left while it
#            cools; a ground preview whose line lies on the rule's radius; the on-use line, 3 times; none of it when dead
#   net      a client plays the gadget's and the moment's action from event 180: no new id, the same 4 bytes

const CAP_S: float = 0.6
const CAP_WALL_S: float = 0.8
const SEEN_M: float = 0.12 # the left hand is this far off its grip at the key pose, or nobody reads it
const OFF_M: float = 0.06 # more than this over its rest gap: the hand is off the grip
const MUZZLE_M: float = 0.03 # the drawn muzzle against the nearest of the muzzle's resting (idle) frames
const ROLES4: Array[StringName] = [&"boarder", &"cook", &"sapper", &"lookout"]
const SLOTS: Array[String] = ["tool", "gadget", "moment"]
const NO_BODY: Array[String] = ["boarder gadget"] # the barge: the 0.35 s dash is the action, no gesture
const STRIP := Vector3(-25.0, 0.05, -26.0)
const EAST := Vector3(1.0, 0.0, 0.0)

class QuietClient extends NetClient:
	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_DISABLED

var p: Player = null
var bot: BaseCharacter = null
var shots: Array = []

func run() -> void:
	timeout_sec = 480.0
	var clips: GDScript = load("res://scripts/clips/tool_clips.gd")
	print("BRANCH ", "gestures cut (ToolClips.used)" if clips.get_script_constant_map().has("CAP_S") else "base (whole clips)")
	await boot(5)
	await freeze_ai()
	p = player()
	var bots: Array = team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)
	bot = bots[0]
	await land([p] + bots)
	await cap_checks()
	await remote_checks()
	await k5_checks()
	await press_checks()
	await net_checks(bots.slice(0, 4))
	await instant_checks()
	await clarity_checks()
	await death_checks()
	await unboot()
	await grapnel_check()

func land(units: Array) -> void:
	for u: BaseCharacter in units:
		for i in 10:
			u.velocity = Vector3.DOWN * 20.0
			u.move_and_slide()
			if u.is_on_floor():
				break
		u.velocity = Vector3.ZERO
	await frames(10)

# ---- reading what is drawn -----------------------------------------------------------------------------------------

func gap(u: BaseCharacter) -> float:
	return (u.visual.get("_hold") as Object).call("hand_gap").y

## True while unit `u` draws an action: its role's tool clip, or the left hand off the grip
func acting(u: BaseCharacter, rest: float) -> bool:
	var def := Roles.state(u).role
	return u.visual.animation_player.current_animation == def.tool_clip or gap(u) > rest + OFF_M

func emit_use(u: BaseCharacter, slot: int) -> void:
	var st := Roles.state(u)
	match slot:
		0: st.tool_used.emit(st.role.id)
		1: st.gadget_used.emit(st.role.gadget.id)
		2: st.moment_used.emit(st.role.moment.id)

func wear(u: BaseCharacter, role: StringName) -> void:
	Roles.assign(u, role)
	await quiet(u)

## Until `u` has stood still for 30 frames with no action (at most 5 s)
func quiet(u: BaseCharacter) -> void:
	var still := 0
	for i in 300:
		await frames(1)
		var busy := u.has_meta(CharacterVisual.GESTURE_META) or u.visual.animation_player.current_animation == Roles.state(u).role.tool_clip
		still = 0 if busy else still + 1
		if still >= 30:
			return

## The weapon's muzzle in the unit's own space
func muzzle(u: BaseCharacter) -> Vector3:
	return u.global_transform.affine_inverse() * u.current_weapon.muzzle_point.global_position

func cells() -> Array:
	var out := []
	for role in ROLES4:
		for slot in 3:
			out.append([role, slot, "%s %s" % [role, SLOTS[slot]]])
	return out

# ---- the cap -------------------------------------------------------------------------------------------------------

func cap_checks() -> void:
	for cell in cells():
		await wear(bot, cell[0])
		var rest := gap(bot)
		if not check("%s: the left hand is on its grip at rest (gap %.3f m)" % [cell[2], rest], rest < 0.2):
			continue
		emit_use(bot, cell[1])
		var first := -1
		var last := -1
		var clip_last := -1
		var most := 0.0
		for i in 260:
			await frames(1)
			if acting(bot, rest):
				first = i if first < 0 else first
				last = i
			if bot.visual.animation_player.current_animation == bot.visual.get("_unit").get_node(RoleState.NODE_NAME).role.tool_clip:
				clip_last = i
			most = maxf(most, gap(bot) - rest)
		var seconds := (last - first + 1) / 60.0 if first >= 0 else 0.0
		var cap := CAP_WALL_S if cell[2] == "sapper tool" else CAP_S
		var what := "drawn for %.2f s of %.1f s (frames %d..%d, clip to %d), hand %.2f m off the grip" % [seconds, cap, first, last, clip_last, most]
		if cell[2] in NO_BODY:
			check("%s GUARD: no gesture, its dash is %.2f s; %s" % [cell[2], KitAbilities.BARGE_SECONDS, what], first < 0 and KitAbilities.BARGE_SECONDS <= CAP_S)
		else:
			check("%s: one key pose, over in time; %s" % [cell[2], what], first >= 0 and seconds <= cap + 0.001 and most >= SEEN_M and not bot.has_meta(CharacterVisual.GESTURE_META))

# ---- a shot drawn on a client --------------------------------------------------------------------------------------

func remote_checks() -> void:
	var client := QuietClient.new()
	client.gm = gm
	client.main = main_node
	main_node.add_child(client)
	client.units[0] = bot
	for cell in cells():
		if cell[2] in NO_BODY:
			continue
		await wear(bot, cell[0])
		var rest := gap(bot)
		var still: Array[Vector3] = []
		for i in 130:
			await frames(1)
			still.append(muzzle(bot))
		emit_use(bot, cell[1])
		await frames(14)
		var was := acting(bot, rest)
		var moved := nearest(muzzle(bot), still)
		var from: Array[Vector3] = []
		var grab := func(at: Vector3, _to: Vector3, _n: Vector3, _s: int, _b: bool) -> void: from.append(bot.global_transform.affine_inverse() * at)
		bot.current_weapon.shot_resolved.connect(grab)
		client._draw_shot({"type": NetProtocol.EV_SHOT, "shooter": 0, "to": bot.global_position + Vector3(0, 1.5, -9), "normal": Vector3.UP, "surface": 0, "blazing": false})
		bot.current_weapon.shot_resolved.disconnect(grab)
		var drawn := muzzle(bot) # what this frame would show, read in the call
		await frames(1) # one frame later the skeleton has been drawn
		var after := acting(bot, rest)
		var off := nearest(from[0], still) if not from.is_empty() else INF
		check("%s, a client draws the unit's shot: the action ends within 1 frame and the round leaves the resting muzzle" % cell[2],
			was and not after and off <= MUZZLE_M and from[0].distance_to(drawn) < 0.001,
			"acting %s -> %s, muzzle %.3f m off rest before the shot, round %.3f m off rest (bar %.2f)" % [was, after, moved, off, MUZZLE_M])
	client.queue_free()
	await frames(1)

func nearest(at: Vector3, among: Array[Vector3]) -> float:
	var best := INF
	for v in among:
		best = minf(best, v.distance_to(at))
	return best

# ---- K5 ------------------------------------------------------------------------------------------------------------

func k5_checks() -> void:
	await wear(bot, &"cook")
	var rest := gap(bot)
	bot.current_weapon.shot_fired.emit(false)
	await frames(6)
	emit_use(bot, 0)
	var seen := 0
	for i in 40:
		await frames(1)
		seen += 1 if acting(bot, rest) else 0
	check("K5: a tool used 0.1 s after a shot draws no action (%d of 40 frames)" % seen, seen == 0)
	await quiet(bot)
	bot.current_weapon.shot_fired.emit(false)
	await frames(15)
	emit_use(bot, 0)
	seen = 0
	for i in 12:
		await frames(1)
		seen += 1 if acting(bot, rest) else 0
	check("K5 GUARD: used 0.25 s after a shot it draws its action (%d of 12 frames)" % seen, seen >= 8)
	await quiet(bot)

# ---- the trigger press ---------------------------------------------------------------------------------------------

func on_fired(_blazing: bool) -> void:
	var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	shots.append([Engine.get_physics_frames(), ShotLine.gun_point(p) - p.global_position, (ray[0] as Vector3) - p.global_position, ray[1]])

## One press of the trigger, set between two ticks: [tick of the press, the shots, acting before, the tick after the
## press at whose end the action was over (9: later), acting one drawn frame later]. Godot 4.3 reports the press's EDGE
## (is_action_just_pressed) in tick 1 and the held state in tick 0, so a semi-automatic gun fires in tick 1.
func press(rest: float) -> Array:
	shots.clear()
	var was := acting(p, rest)
	var frame := Engine.get_physics_frames()
	var over := 9
	Input.action_press("shoot")
	for i in 2:
		if i > 0:
			await frames(1)
		await process_frame # this tick's physics has run
		if over == 9 and not gesturing():
			over = i
	await frames(1)
	var later := acting(p, rest)
	Input.action_release("shoot")
	return [frame, shots.duplicate(true), was, over, later]

## The player's gesture as its state has it (the skeleton is drawn after this)
func gesturing() -> bool:
	var freed: Variant = (p.visual.get("_hold") as Object).get("freed")
	return p.visual.animation_player.current_animation == Roles.state(p).role.tool_clip or (freed != null and float(freed) > 0.0)

func press_checks() -> void:
	p.force_mouse_focus = true
	p.set_physics_process(true)
	for cell in cells():
		if cell[2] in NO_BODY:
			continue
		await wear(p, cell[0])
		var w := p.current_weapon # a role may bring its own gun
		w.shot_fired.connect(on_fired)
		await frames(60)
		var rest := gap(p)
		w.finish_reload()
		var plain := await press(rest) # without the action
		await frames(90)
		w.finish_reload()
		emit_use(p, cell[1])
		await frames(12)
		var on := await press(rest)
		check("%s: the press ends the action in its frame, on the player's own screen" % cell[2], on[2] and on[3] <= 1 and not on[4] and (on[1].is_empty() or on[3] <= on[1][0][0] - on[0]),
			"acting before %s, over in tick %d (9: not), the shot in tick %s, one frame later %s" % [on[2], on[3], str(on[1][0][0] - on[0]) if on[1] else "-", on[4]])
		var same: bool = plain[1].size() == 1 and on[1].size() == 1 and plain[1][0][0] - plain[0] == on[1][0][0] - on[0]
		var d := [0.0, 0.0, 0.0]
		if same:
			for k in 3:
				d[k] = (plain[1][0][k + 1] as Vector3).distance_to(on[1][0][k + 1])
		check("%s GUARD: the shot is in the same frame, from the same origin, along the same ray as with no action" % cell[2], same and d.max() < 0.002,
			"shots %d / %d, frame +%s / +%s, gun %.4f m, ray start %.4f m, direction %.4f" % [plain[1].size(), on[1].size(),
			str(plain[1][0][0] - plain[0]) if plain[1] else "-", str(on[1][0][0] - on[0]) if on[1] else "-", d[0], d[1], d[2]])
		await quiet(p)
		w.finish_reload()
		emit_use(p, cell[1])
		await frames(12)
		w.current_ammo = 3
		w.is_reloading = true
		w.reload_timer = 5.0
		w.fire_cooldown = 0.5
		var dry := await press(rest)
		check("%s: a press that cannot fire (reload, cooldown) ends the action in its frame too" % cell[2], dry[2] and dry[3] <= 1 and not dry[4] and dry[1].is_empty(),
			"acting before %s, over in tick %d (9: not), later %s, shots %d" % [dry[2], dry[3], dry[4], dry[1].size()])
		w.is_reloading = false
		w.fire_cooldown = 0.0
		w.finish_reload()
		w.shot_fired.disconnect(on_fired)
	p.set_physics_process(false)

# ---- online --------------------------------------------------------------------------------------------------------

## The events of a snapshot, through the real codec, as the client reads them
func over_the_wire(events: Array) -> Dictionary:
	var own := {"vel": Vector3.ZERO, "coyote": 0.0, "jump_buffer": 0.0, "was_on_floor": true, "weapon": 0, "ammo": [30, 7],
		"reloading": false, "reload_left": 0.0, "cooldown": 0.0, "bloom": 0.0, "bandage_cd": 0.0, "blazing_cd": 0.0, "blazing_left": 0.0, "respawn_left": 0.0}
	var shared := NetProtocol.snapshot_shared({"blue": gm.blue_tickets, "red": gm.red_tickets, "over": false, "winner_blue": false, "draw": false,
		"flags": [], "units": [], "events": events.map(func(e: Array) -> Dictionary: return e[1]), "scores": []})
	var buf := NetProtocol.reader(NetProtocol.snapshot(1, 100, 0, roundi(gm.match_time * 1000.0), shared, own, []))
	buf.get_u8()
	return NetProtocol.read_snapshot(buf)

func net_checks(units: Array) -> void:
	for i in units.size():
		Roles.assign(units[i], ROLES4[i])
	for u: BaseCharacter in units:
		await quiet(u)
	var server := NetServer.new() # not in the tree: only its seats, tick and event ids are used
	server.seats.assign(units)
	server.tick = 100
	var client := QuietClient.new()
	client.gm = gm
	client.main = main_node
	main_node.add_child(client)
	for i in units.size():
		client.units[i] = units[i]
	var none := ClipNet.server_events(server)
	for slot: int in [1, 2]:
		for u: BaseCharacter in units:
			if slot == 1: Roles.state(u).gadget_uses += 1
			else: Roles.state(u).moment_uses += 1
		var events := ClipNet.server_events(server)
		var again := ClipNet.server_events(server)
		var kinds := events.map(func(e: Array) -> String: return "%d:%d:%d" % [e[1].type, e[1].unit, e[1].role])
		var want := range(units.size()).map(func(i: int) -> String: return "180:%d:%d" % [i, Roles.ORDER.find(ROLES4[i]) + Roles.ORDER.size() * slot])
		check("online, %s: the server makes one event 180 a use, its role byte role + %d x slot, none before a use or twice" % [SLOTS[slot], Roles.ORDER.size()],
			none.is_empty() and again.is_empty() and kinds == want, "%s, wanted %s" % [str(kinds), str(want)])
		var bytes := StreamPeerBuffer.new()
		for e: Array in events:
			ClipNet.put_event(bytes, e[1])
		check("online, %s GUARD: an event is 4 bytes, as before, and an old client drops it (role byte >= %d)" % [SLOTS[slot], Roles.ORDER.size()],
			bytes.get_size() == 4 * events.size() and events.all(func(e: Array) -> bool: return int(e[1].role) >= Roles.ORDER.size() and int(e[1].role) < 256), "%d bytes, %d events" % [bytes.get_size(), events.size()])
		var rests := units.map(gap)
		var snap := over_the_wire(events)
		client._events(snap.events, snap.tick, true)
		await frames(11)
		var seen := range(units.size()).map(func(i: int) -> bool: return acting(units[i], rests[i]))
		var wanted := range(units.size()).map(func(i: int) -> bool: return not ("%s %s" % [ROLES4[i], SLOTS[slot]]) in NO_BODY)
		check("online, %s: the client draws the action of %s (the barge has none)" % [SLOTS[slot], str(ROLES4)], seen == wanted, "seen %s" % str(seen))
		await frames(30)
		var late := range(units.size()).map(func(i: int) -> bool: return acting(units[i], rests[i]))
		client._events(over_the_wire(events).events, snap.tick + NetServer.SNAP_EVERY, true) # its repeat, once the first is over
		await frames(11)
		var twice := range(units.size()).map(func(i: int) -> bool: return acting(units[i], rests[i]))
		check("online, %s GUARD: all is over %.2f s after the event, and its repeat starts nothing" % [SLOTS[slot], 41 / 60.0], not late.has(true) and not twice.has(true), "%s, repeat %s" % [str(late), str(twice)])
	server.free()
	client.queue_free()
	await frames(1)

# ---- the effect is instant -----------------------------------------------------------------------------------------

func instant_checks() -> void:
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	for cell in cells():
		if cell[2] == "boarder tool":
			continue # the ledge must be one the map's walkers know: on its own stage (grapnel_check)
		var st := Roles.assign(p, cell[0])
		place(p, STRIP, rad_to_deg(yaw_towards(STRIP, STRIP + EAST)))
		await land([p])
		p.set_physics_process(false)
		st.tool_cooldown = 0.0
		st.gadget_cooldown = 0.0
		st.moment_charge = st.role.moment.charge
		p.health_component.current_hp = p.health_component.max_hp * 0.5
		var dir := EAST
		if cell[2] == "lookout tool":
			place(foe, p.global_position + EAST * 12.0, 0.0)
		await frames(3)
		var before := AbilityState.read(st)
		var ok: bool = st.use_tool(RoleTools.eye(p), dir) if cell[1] == 0 else (st.use_gadget(RoleTools.eye(p), dir) if cell[1] == 1 else st.use_moment(RoleTools.eye(p), dir))
		var now := AbilityState.read(st)
		check("%s GUARD: the effect is there in the call that uses it" % cell[2], ok and AbilityState.took(before, now), "used %s, changed: %s" % [ok, str(AbilityState.diff(before, now))])
		await frames(40)

func stage_box(at: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = size
	body.add_child(shape)
	root.add_child(body)
	body.global_position = at
	return body

func grapnel_check() -> void:
	var floor_body := stage_box(Vector3(0.0, -0.5, 0.0), Vector3(60.0, 1.0, 60.0))
	var ledge := stage_box(Vector3(5.0, 1.5, 0.0), Vector3(4.0, 3.0, 4.0))
	var u := lone_character(BaseCharacter.Team.BLUE, Vector3(1.0, 0.0, 0.0))
	var st := Roles.assign(u, &"boarder")
	await frames(4)
	var before := AbilityState.read(st)
	var ok := st.use_tool(RoleTools.eye(u), (Vector3(3.0, 1.6, 0.0) - RoleTools.eye(u)).normalized())
	var now := AbilityState.read(st)
	check("boarder tool GUARD: the effect is there in the call that uses it", ok and AbilityState.took(before, now), "used %s, changed: %s" % [ok, str(AbilityState.diff(before, now))])
	for node: Node in [u, ledge, floor_body]:
		node.free()

## What an ability may change at once, as numbers
class AbilityState:
	static func read(st: RoleState) -> Dictionary:
		var tree := st.unit.get_tree()
		return {"uses": st.tool_uses + st.gadget_uses + st.moment_uses, "pots": tree.get_nodes_in_group(StewPot.GROUP).size(),
			"walls": tree.get_nodes_in_group(Sandbags.GROUP).size(), "kegs": tree.get_nodes_in_group(KitAbilities.MINE_GROUP).size(),
			"bells": tree.get_nodes_in_group(SignalBell.GROUP).size(), "nodes": tree.get_node_count(), "pull": int(st.pull != null), "barge": int(st.barge != null),
			"party": st.party_left, "cloak": st.get(&"cloak_left"), "heal": st.unit.bandage_ticks_remaining, "spots": spotted(tree)}
	static func spotted(tree: SceneTree) -> int:
		var board := SpotBoard.of(tree)
		return 0 if board == null else tree.get_nodes_in_group("characters").filter(func(u: BaseCharacter) -> bool: return board.is_spotted(u, 1 - u.team)).size()
	static func diff(a: Dictionary, b: Dictionary) -> Array:
		return a.keys().filter(func(k: String) -> bool: return a[k] != b[k]).map(func(k: String) -> String: return "%s %s->%s" % [k, a[k], b[k]])
	static func took(a: Dictionary, b: Dictionary) -> bool:
		return b.uses == a.uses + 1 and a.keys().any(func(k: String) -> bool: return k != "uses" and a[k] != b[k])

# ---- the death (K6) ------------------------------------------------------------------------------------------------

## What is left of an action on `u`: the meta, the hand off its grip, the hand's goal
func leftovers(u: BaseCharacter) -> String:
	var hold := u.visual.get("_hold") as Object
	var freed: Variant = hold.get("freed")
	var out := PackedStringArray()
	if u.has_meta(CharacterVisual.GESTURE_META):
		out.append("meta %.2f s" % float(u.get_meta(CharacterVisual.GESTURE_META)))
	if freed != null and float(freed) > 0.0:
		out.append("hand %.2f off" % float(freed))
	if hold.has_method("reach_left") and float(hold.call("reach_left")) > 0.0:
		out.append("goal %.2f s" % float(hold.call("reach_left")))
	return ", ".join(out)

## One death and respawn of `bot`, with the action of `slot` playing (-1: none): [acting before, what was left while
## dead, frames of 40 after the respawn with something left, the largest hand gap of each of those frames]
func one_death(slot: int, rest: float) -> Array:
	if slot >= 0:
		emit_use(bot, slot)
	await frames(10)
	var was := acting(bot, rest)
	bot.health_component.take_damage(99999.0, false)
	var left := leftovers(bot)
	await frames(3)
	if slot >= 0:
		emit_use(bot, slot) # a late use of the dead draws nothing either
	await frames(3)
	left += leftovers(bot)
	bot.health_component.reset()
	bot.reset_for_respawn()
	var seen := 0
	var gaps: Array[float] = []
	for i in 40:
		await frames(1)
		seen += 1 if leftovers(bot) != "" else 0
		gaps.append(gap(bot))
	await quiet(bot)
	return [was, left, seen, gaps]

func death_checks() -> void:
	for c in bot.health_component.died.get_connections(): # the match's own respawn would move the body in the middle
		if (c.callable as Callable).get_object() == main_node.game_manager:
			bot.health_component.died.disconnect(c.callable)
	for role in ROLES4:
		await wear(bot, role)
		Roles.state(bot).auto_pick = false # a bot picks its role again at a respawn
		bot.health_component.reset()
		await frames(20)
		var rest := gap(bot)
		var plain := await one_death(-1, rest) # the hand's way to the gun after a respawn, with no action before it
		for slot in 3:
			var label := "%s %s" % [role, SLOTS[slot]]
			if label in NO_BODY:
				continue
			var run := await one_death(slot, rest)
			var more := -INF
			for i in 40:
				more = maxf(more, float(run[3][i]) - float(plain[3][i]))
			check("%s: the action ends with the death and the respawn resumes nothing" % label, run[0] and run[1] == "" and run[2] == 0 and more < 0.03 and not bot.health_component.is_dead,
				"acting before %s, left while dead [%s], %d of 40 frames after the respawn, hand %.3f m over a respawn with no action" % [run[0], run[1], run[2], more])

# ---- clarity -------------------------------------------------------------------------------------------------------

const KEYS: Array[String] = ["[F] ", "[E] ", "[Q] "]
const BOXES: Array[String] = ["tool_box", "gadget_box", "moment_box"]

func words(text: String) -> int:
	return text.split(" ", false).size()

## The ability of `slot` worn now: [id, name, verb, line]
func told(st: RoleState, slot: int) -> Array:
	var def := st.role
	var kit: KitAbility = def.gadget if slot == 1 else def.moment
	var id: StringName = load("res://scripts/clips/ability_cues.gd").call("id_of", def.id, slot) if ResourceLoader.exists("res://scripts/clips/ability_cues.gd") else &"?"
	if slot == 0:
		return [id, def.tool_name, str(def.get("tool_verb")), str(def.get("tool_line"))]
	return [id, kit.display_name, str(kit.get("verb")), str(kit.get("line"))]

## The player on the open strip in `role`, every button ready or none, the camera on `aim`
func ready_up(role: StringName, aim: Vector3, gadget_left: float, charge: float) -> RoleState:
	var st := Roles.assign(p, role)
	place(p, STRIP, rad_to_deg(yaw_towards(STRIP, STRIP + EAST)))
	await land([p])
	st.tool_cooldown = 0.0
	st.gadget_cooldown = gadget_left
	st.moment_charge = st.role.moment.charge * charge
	p.health_component.reset()
	await aim_at(p, aim)
	await frames(4)
	return st

func preview_of(layer: Node) -> Node3D:
	return layer.get("preview") as Node3D if layer else null

## What the preview draws now: "none", or "<id> r <radius> (<least>..<most> m from its centre)"; [text, least, most, centre]
func drawn_ring(pv: Node3D) -> Array:
	if pv == null or not pv.visible:
		return ["none", -1.0, -1.0, Vector3.INF]
	var what: Dictionary = pv.get("shown")
	var least := INF
	var most := 0.0
	for pt: Vector3 in pv.get("points"):
		var d := Vector2(pt.x - what.at.x, pt.z - what.at.z).length()
		least = minf(least, d)
		most = maxf(most, d)
	return ["%s %.3f..%.3f m" % [what.id, least, most], least, most, what.at]

func clarity_checks() -> void:
	var layer := main_node.get_node_or_null("RoleLayer")
	var icons: GDScript = load("res://scripts/roles/ability_icons.gd") if ResourceLoader.exists("res://scripts/roles/ability_icons.gd") else null
	p.set_physics_process(false)
	for role in ROLES4:
		var st: RoleState = await ready_up(role, STRIP + EAST * 10.0, 0.0, 1.0)
		for slot in 3:
			var t := told(st, slot)
			var box := layer.get(BOXES[slot]) as Control
			var label := box.get_child(0) as Label
			var verb := box.get_node_or_null("Verb") as Label
			var gauge := (box.get_child(1) as Control).get_global_rect().grow(1.0)
			var two := verb != null and verb.is_visible_in_tree()
			var apart := false
			if two:
				var name_r := Rect2(label.global_position, label.get_minimum_size())
				var verb_r := Rect2(verb.global_position + Vector2(0.0, verb.size.y - verb.get_minimum_size().y), verb.get_minimum_size())
				apart = name_r.end.y <= verb_r.position.y + 0.5 and gauge.encloses(name_r) and gauge.encloses(verb_r)
			var icon: bool = icons != null and icons.call("has", t[0]) and (layer.get("icons") as Array)[slot] == t[0]
			check("%s %s cell: key, name, a verb of 2-4 words and an icon on one gauge, the lines apart; a line of 1-4 words" % [role, SLOTS[slot]],
				label.text.begins_with(KEYS[slot]) and label.text.contains(t[1]) and two and verb.text == t[2] and words(t[2]) in [2, 3, 4] and words(t[3]) in [1, 2, 3, 4] and apart and icon,
				"'%s' / '%s' (%d words), icon %s, apart %s, line '%s'" % [label.text, verb.text if verb else "-", words(t[2]), icon, apart, t[3]])
		for slot in 3: # the icon's place (or the seconds) and the words share no pixel (main's LOOK: "12" stood on "[F]")
			var cell := layer.get(BOXES[slot]) as Control
			var line_a := cell.get_child(0) as Label
			var line_b := cell.get_node_or_null("Verb") as Label
			var icon_r: Rect2 = layer.call("icon_rect", slot) if layer.has_method("icon_rect") else Rect2(0.0, 0.0, 48.0, 48.0)
			var lefts := [line_a.get_character_bounds(0).position.x, line_b.get_character_bounds(0).position.x if line_b else -1.0]
			check("%s %s cell: the words start right of the icon, the icon is >= 28 px" % [role, SLOTS[slot]], layer.has_method("icon_rect") and lefts.min() >= icon_r.end.x and icon_r.size.y >= 28.0,
				"words at %.0f, %.0f, icon %s" % [lefts[0], lefts[1], icon_r])
		var reads: Array = [0, 1, 2].map(func(slot: int) -> float: return layer.call("cell_contrast", slot) if layer.has_method("cell_contrast") else 1.0)
		check("%s cells: the words have >= 4.5:1 on their gauge (F and E: the full gauge; Q: lit and dim, over white)" % role, reads.min() >= 4.5, "%.1f, %.1f, %.1f" % reads)
		st.tool_cooldown = 7.4
		st.gadget_cooldown = 4.2
		await frames(2)
		var left: Variant = layer.get("cooling")
		check("%s cells: while F and E cool, the seconds left stand in place of the icon" % role, left is Array and ceili(left[0]) == 8 and ceili(left[1]) == 5, str(left))
	# --- the ground preview against the rule ---
	var pv := preview_of(layer)
	var ground := STRIP + EAST * 9.0
	var rings := [[&"boarder", STRIP + EAST * 10.0, 0.0, 1.0, KitAbilities.PARTY_RADIUS, &"boarding_party"], [&"cook", ground, 0.0, 1.0, KitAbilities.PEPPER_RADIUS, &"pepper_pot"],
		[&"lookout", ground, 0.0, 1.0, CutlassRun.LOCK_RANGE_M, &"flare"], [&"cook", STRIP + EAST * 10.0, 0.0, 0.0, KitAbilities.BANDAGE_MATE_RADIUS, &"field_bandage"],
		[&"sapper", STRIP + EAST * 2.0, 0.0, 0.0, KitAbilities.MINE_REACH, &"keg_mine"]] # lane deadeye: the Signal Bell row went with the bell (Slip Away has no ground ring)
	for row: Array in rings:
		var st: RoleState = await ready_up(row[0], row[1], row[2], row[3])
		if row[5] == &"field_bandage":
			p.health_component.current_hp = 50.0
			p.bandage_ticks_remaining = 0
		if row[3] > 0.0:
			await fill_moment(st)
		await frames(14)
		var ray: Array = p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
		var want := p.global_position
		if row[5] == &"pepper_pot": # lane cutlass (M-28): the flare row is the Cutlass Run's lock range round the Corsair
			want = KitAbilities.landing(p, ray[0], ray[1], KitAbilities.PEPPER_RANGE)
		var got := drawn_ring(pv)
		check("%s: the ground ring's radius is the rule's %.1f m, round the place the rule uses" % [row[5], row[4]], String(got[0]).begins_with(row[5]) and absf(got[1] - row[4]) < 0.02 and absf(got[2] - row[4]) < 0.02 and (got[3] as Vector3).distance_to(want) < 0.05,
			"drawn %s, off its centre %.3f m" % [got[0], (got[3] as Vector3).distance_to(want)])
		if row[5] == &"field_bandage":
			st.gadget_cooldown = 5.0
			await frames(2)
			check("field_bandage: no ring while it cools down", pv != null and not pv.visible)
		if row[5] == &"boarding_party":
			Input.action_press("shoot")
			await frames(4)
			var held := pv != null and pv.visible
			Input.action_release("shoot")
			await frames(4)
			check("boarding_party: no ring while the trigger is held, it is back after", pv != null and not held and pv.visible, "held %s" % held)
			await party_probe(st)
	for row: Array in [[&"sapper", 1.0, KitAbilities.BARREL_RANGE, KitAbilities.BARREL_REACH, &"blazing_barrel"], [&"boarder", 0.0, KitAbilities.BARGE_DISTANCE, KitAbilities.BARGE_REACH, &"shoulder_barge"]]:
		var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
		var stl: RoleState = await ready_up(row[0], STRIP + EAST * 10.0, 0.0, row[1])
		place(foe, STRIP + Vector3(0.0, 0.0, 30.0), 0.0)
		if row[1] > 0.0:
			await fill_moment(stl)
		await frames(14)
		var alone := drawn_ring(pv)
		var ray2: Array = p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
		var dir := KitAbilities.flat(ray2[1], p)
		place(foe, p.global_position + dir * 4.0, 0.0)
		await frames(14)
		var far := 0.0
		var wide := 0.0
		if pv != null and pv.visible:
			for pt: Vector3 in pv.get("points"):
				far = maxf(far, (pt - p.global_position).dot(dir))
				wide = maxf(wide, absf((pt - p.global_position).dot(dir.cross(Vector3.UP))))
		check("%s: the lane is the rule's %.1f m long and %.1f m to each side%s" % [row[4], row[2], row[3], "; none with no foe in it" if row[4] == &"shoulder_barge" else ""],
			absf(far - row[2]) < 0.02 and absf(wide - row[3]) < 0.02 and (row[4] != &"shoulder_barge" or alone[0] == "none"), "drawn %.3f m, %.3f m; with no foe '%s'" % [far, wide, alone[0]])
		place(foe, STRIP + Vector3(0.0, 0.0, 30.0), 0.0)
	var pot: Array = []
	var mark: Object = layer.get("mark")
	if mark.has_method("pot_ring"):
		for pt: Vector3 in mark.call("pot_ring", STRIP):
			pot.append(Vector2(pt.x - STRIP.x, pt.z - STRIP.z).length())
	check("stew_pot: the pot's ring is the rule's %.1f m" % StewPot.RADIUS, pot.size() == 33 and absf(pot.min() - StewPot.RADIUS) < 0.01 and absf(pot.max() - StewPot.RADIUS) < 0.01)
	await cells_stay_checks(layer)
	await moment_ring_checks(layer, pv)
	await saved_lines_checks(layer)
	await knife_hint_checks(layer)
	# --- the on-use line, three times ---
	if layer.get("lines_seen") is Dictionary:
		(layer.get("lines_seen") as Dictionary).clear()
	for cell in [[&"cook", 0], [&"cook", 1], [&"boarder", 2]]:
		var shown: Array = []
		var line := ""
		for k in 4:
			var st: RoleState = await ready_up(cell[0], STRIP + EAST * 10.0, 0.0, 1.0)
			p.bandage_ticks_remaining = 0
			p.health_component.current_hp = 50.0
			line = told(st, cell[1])[3]
			var ok: bool = layer.call("use_player_tool") if cell[1] == 0 else layer.call("use_player_kit", cell[1] == 2)
			await frames(3)
			var l := layer.get("line_label") as Label
			shown.append("%s%s" % ["used" if ok else "REFUSED", " '%s'" % l.text if l and l.is_visible_in_tree() else ""])
			if k == 0 and cell[1] == 0:
				await sim_seconds(2.5)
				check("the line is gone after 2.5 s", l != null and not l.is_visible_in_tree())
			await sim_seconds(0.2)
			if l:
				layer.set("line_left", 0.0)
		var said := "used '%s'" % line
		check("%s %s: the line of its first 3 uses, none at the 4th" % [cell[0], SLOTS[cell[1]]], shown == [said, said, said, "used"], str(shown))
	# --- the death screen ---
	var st3: RoleState = await ready_up(&"cook", STRIP + EAST * 10.0, 0.0, 1.0)
	if layer.get("lines_seen") is Dictionary:
		(layer.get("lines_seen") as Dictionary).clear()
	p.health_component.current_hp = 50.0
	var used3: bool = layer.call("use_player_kit", false)
	await fill_moment(st3)
	await frames(2)
	var plate := layer.get("why_plate") as Control
	var before := [plate.is_visible_in_tree(), pv != null and pv.visible]
	p.health_component.take_damage(99999.0, false)
	await frames(4)
	var verb_up := 0
	var tall: Array = []
	for b in BOXES:
		var box := layer.get(b) as Control
		var verb := box.get_node_or_null("Verb") as Label
		verb_up += 1 if verb and verb.is_visible_in_tree() else 0
		tall.append((box.get_child(1) as Control).custom_minimum_size.y)
	check("the death screen: no line, no ring, no verb, the cells as tall as before this lane (30, 30, 36)", used3 and before == [true, true] and not plate.is_visible_in_tree() and pv != null and not pv.visible and verb_up == 0 and tall == [30.0, 30.0, 36.0],
		"before the death plate %s ring %s; after plate %s ring %s, verbs %d, gauges %s" % [before[0], before[1], plate.is_visible_in_tree(), pv != null and pv.visible, verb_up, tall])

## Q becomes full now (a step from empty, as in play)
func fill_moment(st: RoleState) -> void:
	st.moment_charge = 0.0
	await frames(2)
	st.moment_charge = st.role.moment.charge
	await frames(2)

## Q's name is wider than its percent: at 16:9 the cells never rise over the HP and ammo panels when Q fills (or cools)
func cells_stay_checks(layer: Node) -> void:
	var was := root.size
	root.size = Vector2i(1280, 720)
	var block := main_node.get_node("HUD/BottomCenter") as Control
	for role in ROLES4:
		var st: RoleState = await ready_up(role, STRIP + EAST * 10.0, 0.0, 0.0)
		await frames(6)
		var empty := block.get_global_rect()
		st.moment_charge = st.role.moment.charge
		await frames(8)
		var full := block.get_global_rect()
		check("%s: the cells stand at the same height with Q empty and Q full (1280 x 720), between the HP and ammo panels" % role,
			is_equal_approx(empty.position.y, full.position.y) and full.position.y > 628.0 and full.position.x > 300.0 and full.end.x < 980.0, "empty %s, full %s" % [empty, full])
	root.size = was
	await frames(4)

## K8 (2026-11-30): Q's ring shows for 1.5 s when Q becomes full, then only the cell glows; no press, no hold
func moment_ring_checks(layer: Node, pv: Node3D) -> void:
	for role in ROLES4:
		var st: RoleState = await ready_up(role, STRIP + EAST * 10.0, 30.0, 0.0)
		var said: Array = []
		for round_no in 2: # it fills, is spent, and fills again
			await fill_moment(st)
			await frames(60)
			said.append(drawn_ring(pv)[0] != "none" and pv.get("shown").id == st.role.moment.id)
			await frames(60)
			var lit := layer.get("moment_label") as Label
			said.append(drawn_ring(pv)[0] == "none" and st.moment_ready() and lit.modulate == layer.get("MOMENT_LIT"))
		check("K8 %s: Q's ring stands 1 s after Q fills and is gone 2 s after, the cell still lit; again at the next fill" % role, said == [true, true, true, true], str(said))
	var cook: RoleState = await ready_up(&"cook", STRIP + EAST * 10.0, 0.0, 0.0)
	await fill_moment(cook)
	await frames(120)
	p.health_component.current_hp = 50.0
	p.bandage_ticks_remaining = 0
	await frames(4)
	check("K8 cook: with Q full and its ring gone, the bandage's ring shows when a body is hurt", String(drawn_ring(pv)[0]).begins_with("field_bandage"), drawn_ring(pv)[0])

## K9 (2026-11-30): the line's count is saved in the settings file, beside its other sections
func saved_lines_checks(layer: Node) -> void:
	var path := OS.get_environment("TMPDIR").path_join("kitfeel_settings_%d.cfg" % OS.get_process_id())
	var config := ConfigFile.new()
	config.set_value("view", "minimap", false)
	config.set_value("kit_lines", "stew_pot", 2)
	config.set_value("kit_lines", "field_bandage", "many") # an edited file
	config.save(path)
	var was := GameSettings.config_path
	GameSettings.config_path = path
	var said: Array = []
	if layer.has_method("load_lines"):
		for visit in 2: # two page loads: the memory is empty, the file is not
			(layer.get("lines_seen") as Dictionary).clear()
			layer.call("load_lines")
			for slot in 2:
				var st: RoleState = await ready_up(&"cook", STRIP + EAST * 10.0, 0.0, 0.0)
				p.bandage_ticks_remaining = 0
				p.health_component.current_hp = 50.0
				var used: bool = layer.call("use_player_tool") if slot == 0 else layer.call("use_player_kit", false)
				await frames(3)
				said.append("%s%s" % [AbilityCues.id_of(st.role.id, slot), "" if not used else " line" if (layer.get("line_label") as Label).is_visible_in_tree() else " none"])
				layer.set("line_left", 0.0)
	GameSettings.config_path = was
	config = ConfigFile.new()
	config.load(path)
	DirAccess.remove_absolute(path)
	check("K9: the line's 3 times are counted over two page loads in the settings file, its other sections kept, a value of another type dropped",
		said == ["stew_pot line", "field_bandage line", "stew_pot none", "field_bandage line"] and config.get_value("kit_lines", "stew_pot", 0) == 3 and config.get_value("kit_lines", "field_bandage", 0) is int and config.get_value("kit_lines", "field_bandage", 0) == 2 and config.get_value("view", "minimap", true) == false,
		"%s; file %s" % [said, config.encode_to_text().replace("\n", " ")])

## Lane deadeye, main's ruling D-16: the Corsair's first 3 lives name the knife key over the tool cell, in the lit line's
## style; the 4th life does not, and a Cook's life never does
func knife_hint_checks(layer: Node) -> void:
	var KH: GDScript = load("res://scripts/roles/knife_hint.gd") if ResourceLoader.exists("res://scripts/roles/knife_hint.gd") else null
	(layer.get("lines_seen") as Dictionary).clear()
	var said: Array = []
	for life in 5:
		await ready_up(&"lookout" if life < 4 else &"cook", STRIP + EAST * 10.0, 0.0, 0.0)
		layer.set("line_left", 0.0)
		p.health_component.is_dead = true
		await frames(2)
		p.health_component.reset()
		await frames(3)
		var l := layer.get("line_label") as Label
		said.append("%s %s" % [Roles.state(p).role.id, ("'%s'" % l.text) if l and l.is_visible_in_tree() else "none"])
		layer.set("line_left", 0.0)
	var want := "'[T] Knife: a KO from behind'"
	check("D-16: the Corsair's first 3 lives name the knife key over the tool cell, the 4th does not, a Cook's never",
		KH != null and said == ["lookout " + want, "lookout " + want, "lookout " + want, "lookout none", "cook none"], str(said))
	(layer.get("lines_seen") as Dictionary).clear()

## The drawn radius against what the rule does: a mate just inside the ring gets the party, one just outside does not
func party_probe(st: RoleState) -> void:
	var mates: Array = team_units(p.team).filter(func(u: BaseCharacter) -> bool: return u != p)
	var r := float(drawn_ring(preview_of(main_node.get_node("RoleLayer")))[1])
	for i in 2:
		(mates[i] as BaseCharacter).global_position = p.global_position + EAST * (r - 0.1 if i == 0 else r + 0.1)
		Roles.state(mates[i]).party_left = 0.0
	st.use_moment(RoleTools.eye(p), EAST)
	await sim_seconds(1.0) # lane moments (M-11): the read moved from 0 s to 1.0 s after the call (the 0.8 s wind-up comes first)
	var got := [Roles.state(mates[0]).party_left > 0.0, Roles.state(mates[1]).party_left > 0.0]
	check("boarding_party: the ring is the rule: a mate 0.1 m inside it gets the party, 0.1 m outside not", r > 0.0 and got == [true, false], "drawn %.2f m, got %s" % [r, got])
	place(mates[0], STRIP + Vector3(0.0, 0.0, 20.0), 0.0)
	place(mates[1], STRIP + Vector3(0.0, 0.0, 22.0), 0.0)
