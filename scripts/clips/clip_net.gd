class_name ClipNet
extends RefCounted
# Feature clips2 (2026-11-24): a role's tool clip on every peer. The tool runs on the server only (a client's NetSim has
# abilities off), so before this a client saw no boarder throw the grapnel and no lookout raise the spyglass, its own
# body included. The server counts each seat's RoleState.tool_uses at every snapshot; a count that went up is one
# event, and every client plays that seat's tool clip (ToolClips.play_for). The sapper and the cook are skipped:
# RoleNet's EV_PLACE plays their clips already. Hooks, one line each: NetServer._send_snapshots, NetProtocol
# _put_events / _get_events, NetClient._events.
#
#   EV_TOOL_CLIP 180  event  a seat used its tool: {id u16, unit u8 seat, role u8 Roles.ORDER index}. Reliable like
#                            EV_PLACE: it rides RELIABLE_SNAPS snapshots and its id counts it once.

const EV_TOOL_CLIP: int = 180
## The roles whose clip another event plays on a client already (RoleNet.EV_PLACE: sandbags, the stew pot)
const PLACED: Array[StringName] = [&"sapper", &"cook"]
## The server's last count of each unit's tool uses (by instance id): a new unit starts from its count, not from 0
const META_USES: StringName = &"clip_net_uses"

## The server's new tool-clip events: [until_tick, event], as NetServer keeps its shared events
static func server_events(server: NetServer) -> Array:
	var counts: Dictionary = server.get_meta(META_USES, {})
	var out: Array = []
	for seat in server.seats.size():
		if not is_instance_valid(server.seats[seat]):
			continue
		var unit := server.seats[seat]
		var state := unit.get_node_or_null(RoleState.NODE_NAME) as RoleState
		if state == null:
			continue
		var key := unit.get_instance_id()
		var before: int = counts.get(key, state.tool_uses)
		counts[key] = state.tool_uses
		if state.tool_uses > before and state.role and not PLACED.has(state.role.id) and Roles.ORDER.has(state.role.id):
			server._event_id += 1
			out.append([server.tick + NetServer.RELIABLE_SNAPS * NetServer.SNAP_EVERY,
				{"type": EV_TOOL_CLIP, "id": server._event_id, "unit": seat, "role": Roles.ORDER.find(state.role.id)}])
	server.set_meta(META_USES, counts)
	return out

static func put_event(buf: StreamPeerBuffer, e: Dictionary) -> void:
	buf.put_u16(int(e.id) & 0xFFFF)
	buf.put_u8(int(e.unit))
	buf.put_u8(int(e.role))

static func get_event(buf: StreamPeerBuffer, e: Dictionary) -> void:
	e["id"] = buf.get_u16()
	e["unit"] = buf.get_u8()
	e["role"] = buf.get_u8()

## A client: the seat's tool clip, once per event
static func on_event(client: NetClient, e: Dictionary) -> void:
	if client._seen(e.id) or int(e.role) >= Roles.ORDER.size():
		return
	var unit: Variant = client.units.get(int(e.unit))
	if is_instance_valid(unit):
		ToolClips.play_for(unit as BaseCharacter, Roles.ORDER[int(e.role)])
