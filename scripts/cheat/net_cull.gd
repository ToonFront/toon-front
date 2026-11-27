class_name NetCull
extends Node
# net_cheat rules 5 and 6 (GAME_DESIGN 13.2, the M7 row; feature rooms5): the server decides what each client may know.
#   5 culling: a client's snapshot leaves out an enemy it can neither see nor hear. Kept: its own team; everything
#     while the viewer is dead; an enemy within HEAR_M; one that fired in the last FIRED_S; one the viewer's team has
#     spotted (SpotBoard); one in sight now or in the last LINGER_S. Sight: a clear ray on the environment layer from
#     the viewer's eye or either shoulder of its third-person camera to the enemy's head, chest or where it will be in
#     LEAD_S. A wallhack is then left with nothing to show.
#   6 decoy: a client the ReviewQueue has flagged gets, every DECOY_EVERY_S, one enemy for DECOY_S where nobody could
#     see it (behind cover, 12-20 m away, mostly behind the player). An honest player never looks there; a wallhack
#     turns to it, and that turn is counted for the review. The decoy is a culled enemy's row at another position, in
#     that client's packets only: the server's unit does not move and no other client gets it.
# Hooks (scripts/net/net_server.gd): bind_match calls attach(); _send_snapshots calls begin() once a snapshot and
# shared_for() for each client. The client side hides a unit its snapshot leaves out (net_client.gd _draw_others).

const NODE_NAME := "NetCull"
const HEAR_M: float = 24.0
const FIRED_S: float = 1.0
const LINGER_S: float = 0.5
const EYE_H: float = 1.4
const CAM_PIVOT_H: float = 1.45
const CAM_SIDE: float = 0.65
const CAM_BACK: float = 3.0
const HEAD_H: float = 1.6
const CHEST_H: float = 0.9
const LEAD_S: float = 0.2
const LEAD_H: float = 1.2
const ENV_MASK: int = 1
## Rule 6
const DECOY_S: float = 2.0
const DECOY_EVERY_S: float = 20.0
const DECOY_BEARINGS: Array[float] = [180.0, 150.0, 210.0, 120.0, 240.0, 90.0, 270.0] # degrees off the aim
const DECOY_DISTS: Array[float] = [16.0, 13.0, 19.0]
const DECOY_RISE_MAX: float = 3.0
## A decoy spot must be hidden from these eye columns (side offset, height) facing it, as well as from the camera as
## it stands and as it would stand turned to the spot, at these heights of the body
const COVER_EYES: Array[Vector2] = [Vector2(0.0, 1.4), Vector2(0.65, 1.45), Vector2(-0.65, 1.45), Vector2(0.0, 2.5), Vector2(0.0, 4.2)]
const COVER_BODY: Array[float] = [0.3, 0.9, 1.6]
const TURN_DEG: float = 10.0
const TURN_HOLD_S: float = 0.25

var server: Node = null
## peer -> the shared blob it was sent last (the tests read it)
var last: Dictionary = {}
## seat -> {id, pos, until, since, held, turned, checked}: the decoy a flagged client is being shown
var decoys: Dictionary = {}
## seat -> decoys it turned to / decoys it was shown, this match
var turns: Dictionary = {}
var shown: Dictionary = {}
## seat -> [unit rows left out of its snapshots, of those a teammate, a body, one within HEAR_M or in a clear line
## from the eye to its chest] this match: an independent, simpler check of rule 5 (the stats row; net_session wants 0)
var audit: Dictionary = {}

var _state: Dictionary = {}
var _shared := PackedByteArray()
var _now: float = 0.0
var _rows: Dictionary = {} # id -> its row of this snapshot
var _blobs: Dictionary = {} # keep-set -> blob, this snapshot only
var _fired: Dictionary = {} # seat -> server time of its last shot
var _seen: Dictionary = {} # viewer seat -> {enemy seat: sight kept until}
var _next_decoy: Dictionary = {} # flagged seat -> when its next decoy is due

## The server's culler (made once; a new match clears what it knew of the old one)
static func attach(srv: Node) -> NetCull:
	var cull := of(srv)
	if cull == null:
		cull = NetCull.new()
		cull.name = NODE_NAME
		cull.server = srv
		srv.add_child(cull)
	cull.last.clear()
	cull.decoys.clear()
	cull.turns.clear()
	cull.shown.clear()
	cull.audit.clear()
	cull._fired.clear()
	cull._seen.clear()
	cull._next_decoy.clear()
	return cull

static func of(srv: Node) -> NetCull:
	if srv == null:
		return null
	return srv.get_node_or_null(NODE_NAME) as NetCull

## Once a snapshot, before the clients' sends: `state` is what snapshot_shared encoded into `shared`
func begin(state: Dictionary, shared: PackedByteArray) -> void:
	_state = state
	_shared = shared
	_now = _clock()
	_blobs.clear()
	_rows.clear()
	for row: Dictionary in state.get("units", []):
		_rows[int(row.id)] = row
	for shot: Dictionary in server._shots:
		if shot.has("shooter"):
			_fired[int(shot.shooter)] = _now
	for seat: int in decoys.keys():
		_tend(seat)
	_schedule()

## The shared part of the snapshot this client gets: all of it, or the units it may know of (plus its decoy)
func shared_for(c: Object) -> PackedByteArray:
	var seat: int = int(c.get("seat"))
	var viewer := _unit(seat)
	var blob := _shared
	if viewer != null and not viewer.health_component.is_dead:
		var eyes := _eyes_of(viewer)
		var keep: Array[int] = []
		for id: int in _rows:
			if _keeps(seat, viewer, eyes, id):
				keep.append(id)
		var d: Dictionary = decoys.get(seat, {})
		if not d.is_empty() and keep.has(int(d.id)):
			decoys.erase(seat) # the borrowed enemy is in sight for real now
			d = {}
		if keep.size() < _rows.size():
			_audit(seat, viewer, keep)
		if not d.is_empty():
			blob = _encode(keep, d)
		elif keep.size() < _rows.size():
			var key := str(keep)
			if not _blobs.has(key):
				_blobs[key] = _encode(keep, {})
			blob = _blobs[key]
	last[c.get("peer")] = blob
	return blob

## The stats row's "cull" of a peer: [left out, left out wrongly] this match (NetServer._report_stats)
static func audit_into(srv: Node, seat: int, row: Dictionary) -> void:
	var cull := of(srv)
	if cull != null:
		row["cull"] = cull.audit.get(seat, [0, 0])

func _audit(seat: int, viewer: BaseCharacter, keep: Array[int]) -> void:
	var a: Array = audit.get(seat, [0, 0])
	audit[seat] = a
	var eye := viewer.global_position + Vector3(0.0, EYE_H, 0.0)
	for id: int in _rows:
		if keep.has(id):
			continue
		a[0] += 1
		var u := _unit(id)
		if u == null or int(u.team) == int(viewer.team) or u.health_component.is_dead or u.global_position.distance_to(viewer.global_position) <= HEAR_M \
				or _any_clear([eye], [u.global_position + Vector3(0.0, CHEST_H, 0.0)]):
			a[1] += 1

## Rule 6: shows a flagged client a decoy now (true when it has one); an unflagged client never gets one
func decoy_now(seat: int) -> bool:
	_now = _clock()
	if not _flagged(seat):
		return false
	return decoys.has(seat) or _place_decoy(seat)

# ---- rule 5 -------------------------------------------------------------------------------------

func _keeps(seat: int, viewer: BaseCharacter, eyes: Array, id: int) -> bool:
	var enemy := _unit(id)
	if enemy == null or int(enemy.team) == int(viewer.team) or enemy.health_component.is_dead:
		return true # teammates, and a body (its death was in the kill feed)
	if enemy.global_position.distance_to(viewer.global_position) <= HEAR_M:
		return true
	if _now - float(_fired.get(id, -INF)) <= FIRED_S:
		return true
	if SpotBoard.noticed(enemy, int(viewer.team)):
		return true
	var seen: Dictionary = _seen.get(seat, {})
	_seen[seat] = seen
	if _sees(eyes, enemy):
		seen[id] = _now + LINGER_S
		return true
	return _now < float(seen.get(id, -1.0))

## The viewer's eye and the two shoulder points of its camera (pivot + yaw, then pitch, times (+-side, 0, back))
static func eyes_at(pos: Vector3, yaw: float, pitch: float) -> Array:
	var turn := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
	var pivot := pos + Vector3(0.0, CAM_PIVOT_H, 0.0)
	return [pos + Vector3(0.0, EYE_H, 0.0), pivot + turn * Vector3(CAM_SIDE, 0.0, CAM_BACK), pivot + turn * Vector3(-CAM_SIDE, 0.0, CAM_BACK)]

func _eyes_of(viewer: BaseCharacter) -> Array:
	return eyes_at(viewer.global_position, viewer.rotation.y, float(viewer.get_meta(UnitState.META_PITCH, 0.0)))

func _sees(eyes: Array, enemy: BaseCharacter) -> bool:
	var at := enemy.global_position
	var points := [at + Vector3(0.0, HEAD_H, 0.0), at + Vector3(0.0, CHEST_H, 0.0), at + enemy.velocity * LEAD_S + Vector3(0.0, LEAD_H, 0.0)]
	return _any_clear(eyes, points)

func _any_clear(eyes: Array, points: Array) -> bool:
	var space := get_viewport().find_world_3d().direct_space_state
	for e: Vector3 in eyes:
		for p: Vector3 in points:
			if space.intersect_ray(PhysicsRayQueryParameters3D.create(e, p, ENV_MASK)).is_empty():
				return true
	return false

func _encode(keep: Array[int], decoy: Dictionary) -> PackedByteArray:
	var units: Array = []
	for row: Dictionary in _state.get("units", []):
		if keep.has(int(row.id)):
			units.append(row)
	if not decoy.is_empty() and _rows.has(int(decoy.id)):
		var fake: Dictionary = (_rows[int(decoy.id)] as Dictionary).duplicate()
		fake["pos"] = decoy.pos
		units.append(fake)
	var state := _state.duplicate()
	state["units"] = units
	return NetProtocol.snapshot_shared(state)

# ---- rule 6 -------------------------------------------------------------------------------------

func _flagged(seat: int) -> bool:
	var review := ReviewQueue.of(server)
	return review != null and review.flags.has(seat)

## Every flagged, seated client gets a decoy DECOY_EVERY_S after its flag, then every DECOY_EVERY_S
func _schedule() -> void:
	for c: Object in server.clients.values():
		var seat: int = int(c.get("seat"))
		if seat < 0 or not _flagged(seat):
			_next_decoy.erase(seat)
			continue
		if not _next_decoy.has(seat):
			_next_decoy[seat] = _now + DECOY_EVERY_S
		elif _now >= float(_next_decoy[seat]) and not decoys.has(seat) and not _place_decoy(seat):
			_next_decoy[seat] = _now + 1.0 # no cover or no hidden enemy now: try again in a second

func _place_decoy(seat: int) -> bool:
	var viewer := _unit(seat)
	if viewer == null or viewer.health_component.is_dead:
		return false
	var eyes := _eyes_of(viewer)
	var borrowed := -1
	for id in server.seats.size():
		var enemy := _unit(id)
		if enemy != null and int(enemy.team) != int(viewer.team) and not enemy.health_component.is_dead and not _keeps(seat, viewer, eyes, id):
			borrowed = id
			break
	if borrowed < 0:
		return false
	var spot := _decoy_spot(viewer)
	if spot == Vector3.INF:
		return false
	decoys[seat] = {"id": borrowed, "pos": spot, "until": _now + DECOY_S, "since": _now, "held": 0.0, "turned": false, "checked": _now}
	shown[seat] = int(shown.get(seat, 0)) + 1
	_next_decoy[seat] = _now + DECOY_EVERY_S
	var review := ReviewQueue.of(server)
	if review:
		review.on_decoy(seat)
	return true

## A spot DECOY_DISTS away at DECOY_BEARINGS off the aim, on the ground, hidden from the viewer (Vector3.INF: none)
func _decoy_spot(viewer: BaseCharacter) -> Vector3:
	var space := get_viewport().find_world_3d().direct_space_state
	var p := viewer.global_position
	for deg: float in DECOY_BEARINGS:
		var b := viewer.rotation.y + deg_to_rad(deg)
		var dir := Vector3(-sin(b), 0.0, -cos(b))
		for dist: float in DECOY_DISTS:
			var q := p + dir * dist
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(q + Vector3(0.0, 3.0, 0.0), q - Vector3(0.0, 6.0, 0.0), ENV_MASK))
			if hit.is_empty():
				continue
			var g := Vector3(q.x, (hit.position as Vector3).y + 0.05, q.z)
			if absf(g.y - p.y) <= DECOY_RISE_MAX and _covered(viewer, g):
				return g
	return Vector3.INF

## No eye column facing `q`, nor the camera as it stands or turned to `q`, sees any body point at `q`
func _covered(viewer: BaseCharacter, q: Vector3) -> bool:
	var p := viewer.global_position
	var flat := Vector3(q.x - p.x, 0.0, q.z - p.z).normalized()
	var right := flat.cross(Vector3.UP)
	var eyes: Array = []
	for e: Vector2 in COVER_EYES:
		eyes.append(p + right * e.x + Vector3(0.0, e.y, 0.0))
	eyes.append_array(_eyes_of(viewer))
	var to_q := atan2(-flat.x, -flat.z)
	var aim := (q + Vector3(0.0, LEAD_H, 0.0) - p - Vector3(0.0, EYE_H, 0.0)).normalized()
	eyes.append_array(eyes_at(p, to_q, 0.0))
	eyes.append_array(eyes_at(p, to_q, asin(clampf(aim.y, -1.0, 1.0))))
	var points: Array = []
	for h: float in COVER_BODY:
		points.append(q + Vector3(0.0, h, 0.0))
	return not _any_clear(eyes, points)

## A live decoy: ends after DECOY_S, when its viewer is gone or dead, or when the viewer could see its spot; counts a
## turn when the viewer's aim stays within TURN_DEG of it for TURN_HOLD_S
func _tend(seat: int) -> void:
	var d: Dictionary = decoys[seat]
	var viewer := _unit(seat)
	if viewer == null or viewer.health_component.is_dead or _now >= float(d.until) or server._client_of(seat) == null:
		decoys.erase(seat)
		return
	var at: Vector3 = d.pos
	if _any_clear(_eyes_of(viewer), [at + Vector3(0.0, HEAD_H, 0.0), at + Vector3(0.0, CHEST_H, 0.0)]):
		decoys.erase(seat)
		return
	var p := viewer.global_position
	var bearing := atan2(-(at.x - p.x), -(at.z - p.z))
	var dt := _now - float(d.checked)
	d.checked = _now
	d.held = float(d.held) + dt if absf(angle_difference(viewer.rotation.y, bearing)) <= deg_to_rad(TURN_DEG) else 0.0
	if not d.turned and float(d.held) >= TURN_HOLD_S:
		d.turned = true
		turns[seat] = int(turns.get(seat, 0)) + 1
		var review := ReviewQueue.of(server)
		if review:
			review.on_turn(seat)

# ---- helpers ------------------------------------------------------------------------------------

func _clock() -> float:
	return float(server.tick) / NetServer.TICK_RATE

func _unit(seat: int) -> BaseCharacter:
	if seat < 0 or seat >= server.seats.size():
		return null
	var u: BaseCharacter = server.seats[seat]
	return u if is_instance_valid(u) else null
