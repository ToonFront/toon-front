extends Node
# cart_net's probe inside the real client (tests/suites/cart_net.gd starts the client with probe=<this file>; NetClient
# adds it as a child, on the editor binary only). At EVERY snapshot the client applies, it compares the server's cart
# (after the command the snapshot acknowledges) with the client's prediction for that same command, at the driver's
# seat, and reports "cart_probe" rows once a second.
# Why not CartView's own count (scripts/vehicles/cart_net.gd, "cart_stats"): it reads the pending snapshot at the start
# of a physics tick, so it sees only the snapshots NetClient pumped in _process; one pumped at the top of
# _physics_process is applied and its prediction erased in the same call. Its count then measured the client's frame
# pacing (7 to 101 comparisons in 5 s on one build, feature voices 2026-11-24), not the prediction. NetClient.own_snapshot
# fires before _own() for every applied snapshot, whichever pump took it in.
# probe_fault=<metres>: a staged broken prediction. The client's record of its prediction for each acknowledged command
# is moved that far sideways before it is compared (and before _own() reconciles against it): the 5 cm bar must fail.

var client: NetClient
var fault := Vector3.ZERO
var err: Array = []
var err_last: float = -1.0
var since_ms: float = -1.0 # CartView's drive start (its driving_since_ms): the same window as cart_stats
var measured_ack: int = -1
var last_report_ms: float = 0.0

func _ready() -> void:
	client = get_parent() as NetClient
	fault = Vector3(float(str(client.options.get("probe_fault", "0"))), 0.0, 0.0)
	client.own_snapshot.connect(_on_own_snapshot)

func _on_own_snapshot(ack: int) -> void:
	var own: BaseCharacter = client.player
	var cart := own.ride as MuleCart if own and is_instance_valid(own) else null
	var depot := CartDepot.of()
	var view: Node = depot.get_node_or_null("CartView") if depot else null
	if cart == null or cart.puppet or view == null or ack <= measured_ack or not client._predicted.has(ack):
		return
	var newest: Dictionary = view.get("newest")
	if not newest.has(cart.cart_id):
		return
	measured_ack = ack
	var start: float = view.get("driving_since_ms")
	if start != since_ms:
		since_ms = start
		err.clear()
	var guess: Dictionary = client._predicted[ack]
	if fault != Vector3.ZERO:
		guess.pos = (guess.pos as Vector3) + fault
	var e: Dictionary = newest[cart.cart_id]
	var server_seat: Vector3 = Transform3D(Basis(Vector3.UP, e.yaw), e.pos) * MuleCart.SEAT_OFFSETS[MuleCart.DRIVER]
	err_last = server_seat.distance_to(guess.pos)
	err.append(err_last)
	var now: float = Time.get_ticks_msec()
	if now - last_report_ms >= 1000.0:
		last_report_ms = now
		var sorted := err.duplicate()
		sorted.sort()
		client._report({"event": "cart_probe", "driving_s": (now - since_ms) / 1000.0, "err_n": sorted.size(), "err_last": err_last,
			"err_p95": sorted[int(sorted.size() * 0.95)], "err_max": sorted.back(), "fault_m": fault.x})
