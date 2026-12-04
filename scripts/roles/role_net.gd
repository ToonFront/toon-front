class_name RoleNet
extends RefCounted
# The crew roles online. The server gives the roles and runs every tool (NetSim runs button 1 from the command's
# action bit NetCmd.TOOL); the clients are told what to draw. Ids 100-109 are this module's (LANES.md):
#
#   EV_ROLE  100  event   who holds which role: one unit a snapshot, round robin, so a late joiner has all in 0.5 s
#   EV_PLACE 101  event   sandbags or a stew pot set down (reliable: it rides RELIABLE_SNAPS snapshots, an id counts it once)
#   EV_SPOT  102  event   a team spotted an enemy, for so long (reliable, like EV_PLACE)
#   PICK     103  packet  client -> server: the role picked on the death screen for the next life
#   EV_KIT   104  event   feature kits: one unit's gadget cooldown and big-moment charge a snapshot, round robin (the HUD's
#                         E and Q cells online); buttons 2 and 3 ride the action bits NetCmd.KIT_2 and KIT_3
#   EV_FX    105  event   feature kits: an ability's effect on a body (KitFx kind, seconds left; reliable, like EV_SPOT)
#
# The server's lines (NetServer) call server_events() and on_pick(); the client's (NetClient) on_event() and the
# action bit; NetProtocol hands events 100-109 to put_event() / get_event(). A grapnel pull is the server's: the client's
# own prediction is corrected to it by the snapshots (no client-side pull yet).

const EV_ROLE: int = 100
const EV_PLACE: int = 101
const EV_SPOT: int = 102
const PICK: int = 103
const EV_KIT: int = 104
const EV_FX: int = 105
## KitFx kinds on the wire (index = the byte)
const FX_KINDS: Array[StringName] = [&"burn", &"pepper", &"barge", &"launch", &"spot", &"heal", &"party", &"dash", &"glint", &"cloak", &"stab", &"cutlass", &"lunge", &"stagger"] # new names are appended (role wave R-1; lane tools' stagger after the integrate kinds): use the name (FX_KINDS.find), never an index
const NO_ROLE: int = 255
const KIND_SANDBAGS: int = 0
const KIND_POT: int = 1
## Feature kits: the kit props a client draws (shown only: the server's copy does the work)
const KIND_BELL: int = 2
const KIND_PEPPER: int = 3
const KIND_BARREL: int = 4
const KIND_FLARE: int = 5
## Lane moments (R-8): kinds 6-9 are the four Big Moment calls, KIND_MOMENT + the Q's index in BigMoment.IDS
const KIND_MOMENT: int = 6

## Server: what was announced already (node -> event id; [unit, team] -> expiry) and the round robin's place
static var _announced: Dictionary = {}
static var _spots_sent: Dictionary = {}
## Server: [unit, kind] -> the physics frame the last EV_FX sent for it ran to
static var _fx_sent: Dictionary = {}
static var _next_role_seat: int = 0
static var _next_kit_seat: int = 0
static var _event_id: int = 0
## Client: event ids already applied
static var _seen: Dictionary = {}

# ---- the wire --------------------------------------------------------------------------------------------------

static func put_event(buf: StreamPeerBuffer, e: Dictionary) -> void:
	match int(e.type):
		EV_ROLE:
			buf.put_u8(e.unit)
			buf.put_u8(e.role)
		EV_PLACE:
			buf.put_u16(int(e.id) & 0xFFFF)
			buf.put_u8(e.kind)
			buf.put_u8(e.unit)
			NetProtocol.put_pos(buf, e.pos)
			buf.put_u16(NetCmd.q_yaw(e.yaw))
		EV_SPOT:
			buf.put_u16(int(e.id) & 0xFFFF)
			buf.put_u8(e.unit)
			buf.put_u8(e.team)
			buf.put_u8(clampi(roundi(float(e.seconds) * 10.0), 0, 255))
		EV_KIT:
			buf.put_u8(e.unit)
			buf.put_u8(e.cd)
			buf.put_u8(e.charge)
		EV_FX:
			buf.put_u16(int(e.id) & 0xFFFF)
			buf.put_u8(e.unit)
			buf.put_u8(e.kind)
			buf.put_u8(clampi(roundi(float(e.seconds) * 10.0), 0, 255))

## Reads the body of event `e` (its type is read). False: not one of ours (the caller stops reading the list).
static func get_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	match int(e.type):
		EV_ROLE:
			e["unit"] = buf.get_u8()
			e["role"] = buf.get_u8()
		EV_PLACE:
			e["id"] = buf.get_u16()
			e["kind"] = buf.get_u8()
			e["unit"] = buf.get_u8()
			e["pos"] = NetProtocol.get_pos(buf)
			e["yaw"] = NetCmd.dq_yaw(buf.get_u16())
		EV_SPOT:
			e["id"] = buf.get_u16()
			e["unit"] = buf.get_u8()
			e["team"] = buf.get_u8()
			e["seconds"] = buf.get_u8() / 10.0
		EV_KIT:
			e["unit"] = buf.get_u8()
			e["cd"] = buf.get_u8()
			e["charge"] = buf.get_u8()
		EV_FX:
			e["id"] = buf.get_u16()
			e["unit"] = buf.get_u8()
			e["kind"] = buf.get_u8()
			e["seconds"] = buf.get_u8() / 10.0
		_:
			return false
	return true

static func pick_packet(role_index: int) -> PackedByteArray:
	return PackedByteArray([PICK, role_index])

# ---- the server ------------------------------------------------------------------------------------------------

## Button 1 from a command (NetSim, on the server): the tool along the command's view
static func use_tool(unit: BaseCharacter, cmd: NetCmd) -> void:
	var state := Roles.state(unit)
	if state:
		state.use_tool(RoleTools.eye(unit), cmd.aim_direction())

## Feature kits: button 2 (E) and button 3 (Q) from the command's action bits, on the server
static func use_gadget(unit: BaseCharacter, cmd: NetCmd) -> void:
	var state := Roles.state(unit)
	if state:
		state.use_gadget(RoleTools.eye(unit), cmd.aim_direction())

static func use_moment(unit: BaseCharacter, cmd: NetCmd) -> void:
	var state := Roles.state(unit)
	if state:
		state.use_moment(RoleTools.eye(unit), cmd.aim_direction())

## Feature kits: the EV_KIT body of one unit: [cooldown in tenths of a second, charge in percent of the full moment]
static func kit_bytes(state: RoleState) -> Array:
	var full: float = state.role.moment.charge if state.role and state.role.moment else 1.0
	return [clampi(roundi(state.gadget_ready_in() * 10.0), 0, 255), clampi(floori(state.moment_charge / full * 100.0), 0, 100)]

## A client picked a role (packet PICK): its next life's, or, up in its own camp, the one it holds now (RoleCamp)
static func on_pick(seats: Array, seat: int, buf: StreamPeerBuffer) -> void:
	var index := buf.get_u8() if buf.get_available_bytes() > 0 else NO_ROLE
	if seat < 0 or seat >= seats.size() or index >= Roles.ORDER.size() or not is_instance_valid(seats[seat]):
		return
	var state := Roles.state(seats[seat])
	if state:
		state.auto_pick = false # a human's seat: the human picks
		state.next_role = Roles.def(Roles.ORDER[index])
		if state.next_role != state.role and RoleCamp.allowed(seats[seat]):
			RoleCamp.take(seats[seat], state.next_role)

## The events of this snapshot, as NetServer keeps them: [[until_tick, event], ...]
static func server_events(seats: Array, tick: int, reliable_ticks: int) -> Array:
	var out: Array = []
	if not seats.is_empty():
		_next_role_seat = _next_role_seat % seats.size()
		var unit: BaseCharacter = seats[_next_role_seat]
		var role := Roles.of(unit) if is_instance_valid(unit) else null
		out.append([tick + 1, {"type": EV_ROLE, "unit": _next_role_seat, "role": Roles.ORDER.find(role.id) if role else NO_ROLE}])
		_next_role_seat += 1
		for i in seats.size(): # a change in the camp: now, not in its turn
			var state := Roles.state(seats[i]) if is_instance_valid(seats[i]) else null
			if state and state.announce:
				state.announce = false
				out.append([tick + reliable_ticks, {"type": EV_ROLE, "unit": i, "role": Roles.ORDER.find(state.role.id)}])
		_next_kit_seat = _next_kit_seat % seats.size()
		var kit_unit: BaseCharacter = seats[_next_kit_seat]
		var kit_state := Roles.state(kit_unit) if is_instance_valid(kit_unit) else null
		if kit_state and kit_state.role and kit_state.role.gadget:
			var k := kit_bytes(kit_state)
			out.append([tick + 1, {"type": EV_KIT, "unit": _next_kit_seat, "cd": k[0], "charge": k[1]}])
		_next_kit_seat += 1
	var tree: SceneTree = (seats[0] as Node).get_tree() if not seats.is_empty() and is_instance_valid(seats[0]) else null
	if tree == null:
		prune_spots(null) # nobody seated: the match is over
		KitFx.server_marks.clear()
		_fx_sent.clear()
		return out
	out.append_array(fx_events(seats, tick + reliable_ticks))
	out.append_array(BreakNet.server_events(tree, tick, tick + reliable_ticks)) # lane breakable: broken cover rides EV_PLACE kind 10
	for group_kind: Array in [[Sandbags.GROUP, KIND_SANDBAGS], [StewPot.GROUP, KIND_POT], [SignalBell.GROUP, KIND_BELL],
			[PepperCloud.GROUP, KIND_PEPPER], [BlazingBarrel.GROUP, KIND_BARREL], [Flare.GROUP, KIND_FLARE]]:
		for node in tree.get_nodes_in_group(group_kind[0]):
			if _announced.has(node):
				continue
			_event_id += 1
			_announced[node] = _event_id
			var by: Node = node.get_meta(&"placed_by", node.get(&"by"))
			var pos: Vector3 = node.get(&"land") if node.get(&"land") is Vector3 else (node as Node3D).global_position
			var yaw: float = (node as Node3D).global_rotation.y
			if node.get(&"dir") is Vector3: # the barrel rolls along its dir
				yaw = atan2(-(node.get(&"dir") as Vector3).x, -(node.get(&"dir") as Vector3).z)
			out.append([tick + reliable_ticks, {"type": EV_PLACE, "id": _event_id, "kind": group_kind[1], "unit": seats.find(by),
				"pos": pos, "yaw": yaw}])
	BigMoment.server_events(out, tree, seats, tick + reliable_ticks) # lane moments: the calls (kinds KIND_MOMENT..)
	var board := tree.get_first_node_in_group(SpotBoard.GROUP) as SpotBoard
	if board:
		for unit in board.spots:
			if not is_instance_valid(unit) or not seats.has(unit):
				continue # a unit that left: nothing to send (prune_spots forgets it)
			for team in board.spots[unit]:
				var until: float = board.spots[unit][team]
				var key := [unit, team]
				if _spots_sent.get(key, -1.0) == until or until <= board.clock:
					continue
				_spots_sent[key] = until
				_event_id += 1
				out.append([tick + reliable_ticks, {"type": EV_SPOT, "id": _event_id, "unit": seats.find(unit), "team": team, "seconds": until - board.clock}])
	prune_spots(board)
	for node in _announced.keys():
		if not is_instance_valid(node):
			_announced.erase(node)
	return out

## Server: the effects marked since the last snapshot (KitFx.mark), as reliable EV_FX events. A mark that runs on
## (the pepper cloud renews its mark every frame) is sent again once it reached 0.4 s past what the clients were told.
static func fx_events(seats: Array, until_tick: int) -> Array:
	var out: Array = []
	var now := Engine.get_physics_frames()
	var hz := float(Engine.physics_ticks_per_second)
	for key: Array in KitFx.server_marks.keys():
		var unit = key[0] # untyped: a freed unit in a typed var is an error
		var until: int = KitFx.server_marks[key]
		if not is_instance_valid(unit) or until <= now or not seats.has(unit):
			KitFx.server_marks.erase(key)
			_fx_sent.erase(key)
			continue
		if until - int(_fx_sent.get(key, -100000)) < int(0.4 * hz) and int(_fx_sent.get(key, -100000)) > now:
			continue
		_fx_sent[key] = until
		_event_id += 1
		out.append([until_tick, {"type": EV_FX, "id": _event_id, "unit": seats.find(unit), "kind": FX_KINDS.find(key[1]),
			"seconds": (until - now) / hz + 0.3}])
	for key: Array in _fx_sent.keys():
		if not KitFx.server_marks.has(key):
			_fx_sent.erase(key)
	return out

## Server: forget the spots sent for a unit that left (a gone peer), a match that ended (no board, or a new one) and
## a spot that ran out. The server runs for days: without this the record grows with every peer and match.
static func prune_spots(board: SpotBoard) -> void:
	for key: Array in _spots_sent.keys():
		var unit = key[0] # untyped: a freed unit in a typed var is an error
		if board == null or not is_instance_valid(unit) or not board.spots.has(unit) or not (board.spots[unit] as Dictionary).has(key[1]) \
				or float(board.spots[unit][key[1]]) <= board.clock:
			_spots_sent.erase(key)

## Server: how many spots it remembers as sent (the leak check reads it)
static func spots_sent_count() -> int:
	return _spots_sent.size()

# ---- the client ------------------------------------------------------------------------------------------------

## An event of ours in a snapshot. `units`: seat -> unit as the client draws them. True when it changed a unit's role
## (its magazines carry their share, as on the server: RoleCamp).
static func on_event(units: Dictionary, e: Dictionary) -> bool:
	var unit: BaseCharacter = units.get(int(e.get("unit", NO_ROLE)))
	match int(e.type):
		EV_ROLE:
			if unit == null or not is_instance_valid(unit) or int(e.role) >= Roles.ORDER.size():
				return false
			var id: StringName = Roles.ORDER[int(e.role)]
			if not Roles.is_role(unit, id):
				var carried := RoleCamp.shares(unit)
				Roles.assign(unit, id)
				RoleCamp.load_shares(unit, carried)
				return true
		EV_PLACE:
			if int(e.kind) == BreakNet.KIND: return BreakNet.on_event(e) # lane breakable: a prop's state, no unit, no id
			if _seen_once(e.id) or unit == null or not is_instance_valid(unit):
				return false
			if int(e.kind) >= KIND_BELL:
				_show_kit_prop(unit, int(e.kind), e.pos, float(e.yaw))
				return false
			var tree := unit.get_tree()
			var group: StringName = Sandbags.GROUP if int(e.kind) == KIND_SANDBAGS else StewPot.GROUP
			for node in tree.get_nodes_in_group(group):
				if node.get_meta(&"placed_by", null) == unit:
					node.get_parent().remove_child(node)
					node.queue_free()
			var placed: Node3D = Sandbags.new() if int(e.kind) == KIND_SANDBAGS else StewPot.new()
			placed.set(&"team", unit.team)
			placed.set(&"by", unit)
			placed.set(&"shown_only", true)
			placed.set_meta(&"placed_by", unit)
			unit.get_parent().add_child(placed)
			placed.global_transform = Transform3D(Basis(Vector3.UP, float(e.yaw)), e.pos)
			ToolClips.used(unit, &"sapper" if int(e.kind) == KIND_SANDBAGS else &"cook") # feature install: the placer's clip
		EV_SPOT:
			if _seen_once(e.id) or unit == null or not is_instance_valid(unit):
				return false
			SpotBoard.of(unit.get_tree()).spot(unit, int(e.team), float(e.seconds))
		EV_KIT:
			var kit := Roles.state(unit) if unit != null and is_instance_valid(unit) else null
			if kit and kit.role and kit.role.moment:
				kit.gadget_cooldown = int(e.cd) / 10.0
				kit.moment_charge = int(e.charge) / 100.0 * kit.role.moment.charge
		EV_FX:
			if _seen_once(e.id) or unit == null or not is_instance_valid(unit) or int(e.kind) >= FX_KINDS.size():
				return false
			KitFx.mark(unit, FX_KINDS[int(e.kind)], float(e.seconds))
			if FX_KINDS[int(e.kind)] == &"stagger" and unit is Player and Roles.state(unit) != null: # T-1: the own prediction fires no refused shot
				Roles.state(unit).stagger_left = maxf(Roles.state(unit).stagger_left, float(e.seconds)); unit.kit_no_fire = true
			if FX_KINDS[int(e.kind)] == SlipAway.FX and Roles.state(unit): # lane deadeye: the client predicts the cloak's pace and stab
				Roles.state(unit).cloak_left = float(e.seconds)
	return false

## Client: a kit prop the server made, drawn here (shown_only: the server's copy rings, spots, burns)
static func _show_kit_prop(unit: BaseCharacter, kind: int, pos: Vector3, yaw: float) -> void:
	if kind >= KIND_MOMENT: # lane moments: a Big Moment's call
		BigMoment.shown(unit, kind - KIND_MOMENT, pos)
		return
	var prop: Node3D = null
	match kind:
		KIND_BELL:
			for node in unit.get_tree().get_nodes_in_group(SignalBell.GROUP):
				if node.get(&"by") == unit:
					node.get_parent().remove_child(node)
					node.queue_free()
			prop = SignalBell.place(unit, pos)
		KIND_PEPPER:
			prop = PepperCloud.throw(unit, pos)
		KIND_BARREL:
			prop = BlazingBarrel.roll(unit, Basis(Vector3.UP, yaw) * Vector3.FORWARD)
			prop.global_position = pos
		KIND_FLARE:
			prop = Flare.fire(unit, pos)
	if prop:
		prop.set(&"shown_only", true)

# True when this event id was applied before (the reliable events ride several snapshots)
static func _seen_once(event_id: int) -> bool:
	if _seen.has(event_id):
		return true
	_seen[event_id] = true
	if _seen.size() > 256:
		_seen.erase(_seen.keys()[0])
	return false

## The death screen's pick, sent to the server (no-op offline)
static func send_pick(tree: SceneTree, role: RoleDef) -> void:
	var client := tree.root.get_node_or_null("NetClient") as NetClient
	if client and role:
		client.transport.send(NetTransport.SERVER_PEER, pick_packet(Roles.ORDER.find(role.id)))
