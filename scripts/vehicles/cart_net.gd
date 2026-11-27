class_name CartNet
extends RefCounted
# The mule cart online (M13; NET.md "How it works"). The server decides the carts and the kegs; the snapshot carries
# them as events of the cart lane's block (50-59) in its shared list, so neither the packet format nor the protocol
# version changes:
#   EV_CART      every snapshot, each cart: id, team and state bits, position, yaw, speed, fall speed, the three
#                seats (unit ids, 255 = empty). 18 bytes; two carts add 36 bytes to a snapshot of about 220.
#   EV_KEG       every snapshot, each keg on the ground: id, team and armed bits, position. 9 bytes.
#   EV_KEG_BLOW  a keg blew here (for the bang): rides in 3 snapshots in a row like a kill, counted once.
# The driver predicts its ride like its own body: its commands step the cart through NetSim.step on both ends (the
# seat's `carry`), and when the server's answer for a command differs, NetClient's reconciliation calls `rewind`,
# which puts the cart where the server had it before the unanswered commands are run again. Every other cart is
# drawn interpolated in the past with the units (CartView), and its riders are held on their seats.
# USE rides the command's action byte (NetCmd.USE); the server runs it (NetSim.step), the client does not guess it.

const EV_CART: int = 50
const EV_KEG: int = 51
const EV_KEG_BLOW: int = 52
const F_RED: int = 1
const F_WRECKED: int = 2
const F_FLOOR: int = 4
const K_RED: int = 1
const K_ARMED: int = 2
const NO_SEAT: int = 255
const RELIABLE_TICKS: int = 9 # three snapshots at one every third tick

static var _blows: Array = [] # [until_tick, event]: the server's keg blasts still being repeated
static var _blow_id: int = 0
static var _keg_id: int = 0

# ---- the wire ---------------------------------------------------------------------------------------

static func write_event(buf: StreamPeerBuffer, e: Dictionary) -> void:
	match int(e.type):
		EV_CART:
			buf.put_u8(e.id)
			buf.put_u8(e.flags)
			NetProtocol.put_pos(buf, e.pos)
			buf.put_u16(NetCmd.q_yaw(e.yaw))
			buf.put_16(clampi(roundi(e.speed * 256.0), -32767, 32767))
			buf.put_16(clampi(roundi(e.vy * 256.0), -32767, 32767))
			for seat: int in e.seats:
				buf.put_u8(seat)
		EV_KEG:
			buf.put_u8(e.id)
			buf.put_u8(e.flags)
			NetProtocol.put_pos(buf, e.pos)
		EV_KEG_BLOW:
			buf.put_u16(e.id & 0xFFFF)
			NetProtocol.put_pos(buf, e.pos)

## Reads an event of the block after its type byte into `e`; false: an id of the block this build does not know
static func read_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	match int(e.type):
		EV_CART:
			e["id"] = buf.get_u8()
			e["flags"] = buf.get_u8()
			e["pos"] = NetProtocol.get_pos(buf)
			e["yaw"] = NetCmd.dq_yaw(buf.get_u16())
			e["speed"] = buf.get_16() / 256.0
			e["vy"] = buf.get_16() / 256.0
			e["seats"] = [buf.get_u8(), buf.get_u8(), buf.get_u8()]
		EV_KEG:
			e["id"] = buf.get_u8()
			e["flags"] = buf.get_u8()
			e["pos"] = NetProtocol.get_pos(buf)
		EV_KEG_BLOW:
			e["id"] = buf.get_u16()
			e["pos"] = NetProtocol.get_pos(buf)
		_:
			return false
	return true

# ---- the server -------------------------------------------------------------------------------------

## A seated unit's pose in its snapshot row (NetServer): NetProtocol.POSE_DRIVE at the reins, POSE_RIDE_1 and
## POSE_RIDE_2 on the shooters' seats (4 + the seat). A unit on foot keeps the row as it is.
static func put_pose(row: Dictionary, unit: BaseCharacter) -> void:
	if unit.ride == null or not is_instance_valid(unit.ride):
		return
	var seat: int = (unit.ride as MuleCart).seats.find(unit)
	if seat >= 0:
		row["pose"] = NetProtocol.POSE_DRIVE + seat

## The cart lane's events for the snapshot NetServer is about to send (it adds them to the shared list)
static func snapshot_events(server: Node) -> Array:
	var out: Array = []
	var depot := CartDepot.of()
	if depot == null:
		return out
	KegMine.on_blow = keg_blown
	if str(server.options.get("cart_test", "")) == "drive":
		_seat_humans_for_test(server, depot)
	for cart in depot.carts:
		if not is_instance_valid(cart) or cart.is_queued_for_deletion():
			continue
		var seat_ids: Array = []
		for unit in cart.seats.slice(0, MuleCart.SEAT_COUNT): # the wire's three seats (a wagon's 4th: WagonNet, 151)
			var id: int = server.seats.find(unit) if unit != null else -1
			seat_ids.append(id if id >= 0 else NO_SEAT)
		out.append({"type": EV_CART, "id": cart.cart_id, "flags": (F_RED if cart.team == 1 else 0) | (F_WRECKED if cart.wrecked else 0) | (F_FLOOR if cart.is_on_floor() else 0),
			"pos": cart.global_position, "yaw": cart.rotation.y, "speed": cart.speed, "vy": cart.velocity.y, "seats": seat_ids})
	for node in server.get_tree().get_nodes_in_group("keg_mines"):
		var keg := node as KegMine
		if keg.spent:
			continue
		if not keg.has_meta(&"net_id"):
			_keg_id = (_keg_id + 1) % 256
			keg.set_meta(&"net_id", _keg_id)
		out.append({"type": EV_KEG, "id": keg.get_meta(&"net_id"), "flags": (K_RED if keg.team == 1 else 0) | (K_ARMED if keg.armed else 0), "pos": keg.global_position})
	_blows = _blows.filter(func(b: Array) -> bool: return b[0] > server.tick)
	for b: Array in _blows:
		out.append(b[1])
	return out

## A keg blew (KegMine.blow): on a server, the bang goes to every client
static func keg_blown(keg: KegMine) -> void:
	var server := keg.get_tree().root.get_node_or_null("NetServer")
	if server == null:
		KegMine.bang(keg.get_parent(), keg.global_position)
		return
	_blow_id = (_blow_id + 1) & 0xFFFF
	_blows.append([server.tick + RELIABLE_TICKS, {"type": EV_KEG_BLOW, "id": _blow_id, "pos": keg.global_position}])

# test switch cart_test=drive (tests/suites/cart_net.gd): a seated human is put at the reins of its team's cart
static func _seat_humans_for_test(server: Node, depot: CartDepot) -> void:
	for c in server.clients.values():
		if c.seat < 0:
			continue
		var unit: BaseCharacter = server.seats[c.seat]
		var cart := depot.cart_of_team(unit.team)
		if unit.ride != null or unit.health_component.is_dead or cart == null or cart.wrecked:
			continue
		if cart.driver():
			cart.leave(cart.driver())
		if cart.board(unit, MuleCart.DRIVER) == MuleCart.DRIVER:
			server._report({"event": "cart_seated", "seat": c.seat, "cart": cart.cart_id, "at": [cart.global_position.x, cart.global_position.z]})

# ---- the client -------------------------------------------------------------------------------------

## A snapshot's event of the cart lane's block reached the client (NetClient._events)
static func client_event(client: Node, e: Dictionary, at_tick: int, fresh: bool) -> void:
	var view := _view(client)
	if view:
		view.take(e, at_tick, fresh)

## NetClient's reconciliation is about to put the own unit back where the server had it: a cart it drives goes back to
## the server's answer of the same snapshot first, so the commands run again from there
static func rewind(client: Node) -> void:
	var view := _view(client)
	if view:
		view.rewind()

static func _view(client: Node) -> CartView:
	var depot := CartDepot.of()
	if depot == null:
		return null
	var view := depot.get_node_or_null("CartView") as CartView
	if view == null:
		view = CartView.new()
		view.name = "CartView"
		view.client = client
		depot.add_child(view)
	return view

## Test pilot (NetPilot "cart_drive"): once at the reins, full throttle and a slow weave
static func pilot_drive(cmd: NetCmd, p: Player, clock: float) -> void:
	if p.ride == null:
		return
	cmd.move = Vector2(sin(clock * 0.9) * 0.6, -1.0)

## The client's side of the carts: interpolation, the riders on their seats, the kegs, the measurements. The NetClient
## is held untyped: NetProtocol names this file, and the net nodes preload character scenes (see CartDepot's note).
class CartView extends Node:
	var client = null
	var frames: Array = [] # [{tick, carts: {id: event}, kegs: {id: event}}] oldest first
	var newest: Dictionary = {} # cart id -> its event in the newest snapshot
	var newest_tick: int = -1
	var keg_props: Dictionary = {} # keg id -> Node3D
	var seen_blows: Dictionary = {}
	# measurements: the driver's own cart, predicted against the server's
	var err: Array = []
	var err_last: float = -1.0
	var driving_since_ms: float = -1.0
	var driven_m: float = 0.0
	var last_server_pos: Vector3 = Vector3.INF
	var measured_ack: int = -1
	var last_report_ms: float = 0.0
	# the riders' poses in the unit rows against the cart's seats, in the same snapshot
	var pose_checks: int = 0
	var pose_misses: int = 0
	var pose_tick: int = -1
	var pose_seats: Dictionary = {} # cart id -> its seats in the snapshot checked before

	func _ready() -> void:
		process_priority = 10 # after NetClient has drawn the units: the riders are put on their seats after that
		process_physics_priority = -1001 # before NetClient's tick consumes the snapshot (the prediction is still there)

	func take(e: Dictionary, at_tick: int, fresh: bool) -> void:
		match int(e.type):
			EV_CART:
				if not fresh:
					return
				_frame(at_tick).carts[e.id] = e
				if at_tick >= newest_tick:
					newest[e.id] = e
					_seat(e)
			EV_KEG:
				if fresh:
					_frame(at_tick).kegs[e.id] = e
			EV_KEG_BLOW:
				if not seen_blows.has(e.id):
					seen_blows[e.id] = true
					KegMine.bang(get_parent(), e.pos)

	func _frame(at_tick: int) -> Dictionary:
		if frames.is_empty() or int(frames.back().tick) < at_tick:
			frames.append({"tick": at_tick, "carts": {}, "kegs": {}})
			while frames.size() > 40:
				frames.pop_front()
			if at_tick > newest_tick:
				newest_tick = at_tick
				newest = {}
		for f: Dictionary in frames:
			if int(f.tick) == at_tick:
				return f
		return {"tick": at_tick, "carts": {}, "kegs": {}}

	func _depot() -> CartDepot:
		return get_parent() as CartDepot

	# The seats as the newest snapshot has them: a cart this client has not got yet is made
	func _seat(e: Dictionary) -> void:
		var depot := _depot()
		var cart := depot.cart_by_id(e.id)
		if cart == null:
			for old in depot.carts.duplicate():
				if old.team == (1 if e.flags & F_RED else 0):
					_forget(old) # a team's next cart: the last one is gone
			cart = MuleCart.create(1 if e.flags & F_RED else 0, true)
			cart.cart_id = e.id
			cart.puppet = true
			depot.adopt(cart)
			cart.reset_at(e.pos, e.yaw)
		if e.flags & F_WRECKED and not cart.wrecked:
			cart.show_wreck()
		var own: BaseCharacter = client.player
		for i in MuleCart.SEAT_COUNT:
			var unit: BaseCharacter = client.units.get(e.seats[i]) if int(e.seats[i]) != NO_SEAT else null
			var was = cart.seats[i]
			if was != null and was != unit and is_instance_valid(was) and was.ride == cart:
				was.ride = null
			cart.seats[i] = unit
			if unit:
				unit.ride = cart
		var drives: bool = own != null and cart.seats[MuleCart.DRIVER] == own
		if drives and cart.puppet:
			driving_since_ms = Time.get_ticks_msec()
			err.clear()
			driven_m = 0.0
			last_server_pos = Vector3.INF
		cart.puppet = not drives
		if drives:
			if last_server_pos.is_finite():
				driven_m += Vector2(e.pos.x - last_server_pos.x, e.pos.z - last_server_pos.z).length()
			last_server_pos = e.pos

	## The newest snapshot's unit rows name each rider's seat in its pose (NetProtocol.POSE_DRIVE + seat, put_pose):
	## the same seats as the cart's event of that snapshot. A remote rider is drawn on its seat either way (_seat).
	## A seat is checked from its rider's second snapshot on it: the test switch cart_test=drive seats the driver while
	## the server writes the cart events, after the unit rows of that snapshot (in play USE seats a unit in its tick).
	func _check_poses() -> void:
		if client._snaps.is_empty() or int(client._snaps.back().tick) != newest_tick or newest_tick == pose_tick:
			return
		pose_tick = newest_tick
		var rows: Dictionary = client._snaps.back().units
		for e: Dictionary in newest.values():
			var before: Array = pose_seats.get(e.id, [])
			pose_seats[e.id] = e.seats.duplicate()
			for i in MuleCart.SEAT_COUNT:
				var id: int = int(e.seats[i])
				if id != NO_SEAT and rows.has(id) and before.size() > i and int(before[i]) == id:
					pose_checks += 1
					if int(rows[id].get("pose", NetProtocol.POSE_STAND)) != NetProtocol.POSE_DRIVE + i:
						pose_misses += 1

	func _forget(cart: MuleCart) -> void:
		for unit in cart.riders():
			if unit.ride == cart:
				unit.ride = null
		_depot().carts.erase(cart)
		cart.queue_free()

	## The own cart back to the server's newest answer (NetClient's reconciliation, scripts/net/net_client.gd)
	func rewind() -> void:
		var own: BaseCharacter = client.player
		var cart := own.ride as MuleCart if is_instance_valid(own) and is_instance_valid(own.ride) else null
		if cart == null or cart.puppet or not newest.has(cart.cart_id):
			return
		var e: Dictionary = newest[cart.cart_id]
		cart.global_position = e.pos
		cart.rotation = Vector3(0.0, e.yaw, 0.0)
		cart.speed = e.speed
		var heading := Vector3(-sin(e.yaw), 0.0, -cos(e.yaw))
		cart.velocity = Vector3(heading.x * e.speed, e.vy, heading.z * e.speed)
		if e.flags & F_FLOOR and not cart.is_on_floor():
			cart.apply_floor_snap()

	# Before NetClient runs this tick's snapshot: the server's cart for the acknowledged command against the client's
	# prediction of that same command, both at the driver's seat (5 cm from the cart's axis)
	func _physics_process(_delta: float) -> void:
		_check_poses()
		var own: BaseCharacter = client.player
		var cart := own.ride as MuleCart if is_instance_valid(own) and is_instance_valid(own.ride) else null
		if cart == null or cart.puppet or client._own_pending.is_empty() or not newest.has(cart.cart_id):
			return
		var ack: int = client._own_pending[2]
		if ack <= measured_ack or not client._predicted.has(ack):
			return
		measured_ack = ack
		var e: Dictionary = newest[cart.cart_id]
		var server_seat: Vector3 = Transform3D(Basis(Vector3.UP, e.yaw), e.pos) * MuleCart.SEAT_OFFSETS[MuleCart.DRIVER]
		err_last = server_seat.distance_to(client._predicted[ack].pos)
		err.append(err_last)
		if err.size() > 4000: # feature leaks: one drive kept every ack, copied and sorted each second
			err = err.slice(2000)
		var now: float = Time.get_ticks_msec()
		if now - last_report_ms >= 1000.0:
			last_report_ms = now
			var sorted := err.duplicate()
			sorted.sort()
			client._report({"event": "cart_stats", "driving_s": (now - driving_since_ms) / 1000.0, "err_n": sorted.size(), "err_last": err_last,
				"err_p95": sorted[int(sorted.size() * 0.95)], "err_max": sorted.back(), "driven_m": driven_m, "rtt_ms": client.rtt_ms,
				"corrections": client.stats.corrections, "pose_checks": pose_checks, "pose_misses": pose_misses, "hero": HeroRide.worn(cart)})

	# Every cart not driven here, drawn where the server had it at the time the units are drawn (render_tick); every
	# rider on its seat; the kegs the newest snapshot names
	func _process(delta: float) -> void:
		if frames.is_empty():
			return
		var t: float = client.render_tick()
		var a: Dictionary = frames[0]
		var b: Dictionary = frames[0]
		for i in frames.size():
			if float(frames[i].tick) <= t:
				a = frames[i]
				b = frames[i + 1] if i + 1 < frames.size() else frames[i]
		var gap: int = int(b.tick) - int(a.tick)
		var alpha := clampf((t - float(a.tick)) / gap, 0.0, 1.0) if gap > 0 else 0.0
		var depot := _depot()
		for cart in depot.carts.duplicate():
			if not is_instance_valid(cart):
				continue
			if not newest.has(cart.cart_id) or client._latest_tick - newest_tick > 30:
				_forget(cart) # the server has it no more (cleared away, or a new one of its team came)
				continue
			if cart.puppet and a.carts.has(cart.cart_id):
				var p: Dictionary = a.carts[cart.cart_id]
				var q: Dictionary = b.carts.get(cart.cart_id, p)
				if (p.pos as Vector3).distance_to(q.pos) > 4.0: # a respawn: no glide across the map
					var src := p if alpha < 0.5 else q
					cart.global_position = src.pos
					cart.rotation = Vector3(0.0, src.yaw, 0.0)
				else:
					cart.global_position = (p.pos as Vector3).lerp(q.pos, alpha)
					cart.rotation = Vector3(0.0, lerp_angle(p.yaw, q.yaw, alpha), 0.0)
				cart.speed = lerpf(p.speed, q.speed, alpha)
				cart.tilt_toward_ground(delta)
			for i in MuleCart.SEAT_COUNT:
				var unit = cart.seats[i]
				if unit != null and is_instance_valid(unit) and not (unit == client.player and i == MuleCart.DRIVER):
					(unit as BaseCharacter).global_position = cart.seat_position(i)
		var kegs: Dictionary = frames.back().kegs
		for id in keg_props.keys():
			if not kegs.has(id):
				(keg_props[id] as Node3D).queue_free()
				keg_props.erase(id)
		for id in kegs:
			if not keg_props.has(id):
				var prop := KegMine.model()
				depot.add_child(prop)
				prop.global_position = kegs[id].pos
				keg_props[id] = prop
