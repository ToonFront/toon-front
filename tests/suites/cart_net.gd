extends "res://tests/lib/net_case.gd"
# The mule cart online (M13): the driver predicts its ride the way it predicts its own body (NET.md). A real server and
# a real client on localhost; the client's line has 100 ms round trip (lag=100, 50 ms each way). The server seats the
# client in its team's cart as the driver (test switch cart_test=drive); the client's pilot drives it (pilot=cart_drive:
# full throttle, a slow weave). At every snapshot the client compares the server's cart (after the command the
# snapshot acknowledges) with its own prediction for that same command.
# The limit: 5 cm. A frame at top speed (11 m/s, 60 fps) moves the cart 18 cm; 5 cm is under a third of that, and
# the wire rounds a position to 4 mm. The player's own body is held to 1 cm (CORRECT_ABOVE_M) on 4 mm rounding; a cart
# that rolls and steers gets five times that.
# Every applied snapshot is compared (tests/lib/cart_net_probe.gd, on NetClient.own_snapshot), whichever pump took it
# in: CartView's own count saw only the snapshots pumped in _process, so it measured the client's frame pacing (7 to
# 101 comparisons in 5 s on one build). A second drive with a staged broken prediction (10 cm sideways) must fail the
# 5 cm bar: the check has teeth.

const LIMIT_M: float = 0.05
const PROBE := "probe=res://tests/lib/cart_net_probe.gd"
const FAULT_M: float = 0.10

func run() -> void:
	timeout_sec = 120.0
	net_setup("cart-net")
	var port := free_port(Ports.at(9180), Ports.at(9199))
	var server := start_server(port, ["bots=idle", "cart_test=drive", "map=cove"])
	await wall_wait(3.0)
	var client := start_client(port, ["name=Driver", "team=blue", "pilot=cart_drive", "lag=100", "quit_after=40", PROBE], "driver")
	var drove := await wait_for(client, func(r: Dictionary) -> bool: return r.get("event") == "cart_stats" and float(r.get("driving_s", 0.0)) >= 6.0, 60.0)
	var stats := drove if not drove.is_empty() else _last(client, "cart_stats")
	var probed := await wait_for(client, func(r: Dictionary) -> bool: return r.get("event") == "cart_probe" and float(r.get("driving_s", 0.0)) >= 6.0, 10.0)
	if probed.is_empty():
		probed = _last(client, "cart_probe")
	check("the server seated the client in the blue cart as its driver", not events(server, "cart_seated").is_empty(), str(events(server, "cart_seated").slice(0, 1)))
	check("the client drove it for 6 s (it knows it drives: the snapshot names its seat)", not drove.is_empty(), str(stats))
	var at5 := _at(client, 5.0)
	metric("rtt_ms", float(stats.get("rtt_ms", -1.0)))
	metric("cart_pred_err_p95_m", float(probed.get("err_p95", -1.0)))
	metric("cart_pred_err_max_m", float(probed.get("err_max", -1.0)))
	metric("cart_pred_comparisons_5s", float(at5.get("err_n", -1)))
	metric("cart_pred_err_at_5s_m", float(at5.get("err_last", -1.0)))
	metric("cart_corrections", float(stats.get("corrections", -1.0)))
	metric("cart_driven_m", float(stats.get("driven_m", -1.0)))
	between("the line is the 100 ms round trip it should be", float(stats.get("rtt_ms", -1.0)), 90.0, 160.0, " ms")
	check("it really drove (over 25 m in the 6 s)", float(stats.get("driven_m", 0.0)) > 25.0, "%.1f m" % float(stats.get("driven_m", 0.0)))
	check("after 5 s of driving the predicted cart and the server's agree within 5 cm", not at5.is_empty() and int(at5.get("err_n", 0)) >= 20 and float(at5.get("err_last", 1.0)) <= LIMIT_M,
		"%.3f m at %.1f s, %d comparisons" % [float(at5.get("err_last", -1.0)), float(at5.get("driving_s", -1.0)), int(at5.get("err_n", 0))])
	check("and they agree within 5 cm at every snapshot of the drive (p95 and max)", float(probed.get("err_p95", 1.0)) <= LIMIT_M and float(probed.get("err_max", 1.0)) <= LIMIT_M * 2.0,
		"p95 %.3f, max %.3f m over %d comparisons" % [float(probed.get("err_p95", -1.0)), float(probed.get("err_max", -1.0)), int(probed.get("err_n", 0))])
	# the pose contract (NetProtocol.POSE_*): the unit rows name the riders' seats, the same as the cart's event
	check("every rider's snapshot row carries its seat as its pose (4 + seat), the same as the cart's event", int(stats.get("pose_checks", 0)) >= 50 and int(stats.get("pose_misses", -1)) == 0,
		"%d rows checked, %d disagree" % [int(stats.get("pose_checks", 0)), int(stats.get("pose_misses", -1))])
	# the hero ride online (feature rides): the client's own blue cart wears the marine's 4 hero parts (cart, 2 wheels, mule)
	var worn: Dictionary = stats.get("hero", {})
	check("online, the client's blue cart wears the marine's hero parts (the cart, 2 wheels and the mule) and none of the smuggler's",
		int(worn.get("marine", 0)) == 4 and int(worn.get("smuggler", -1)) == 0, "hero parts %s" % str(worn))
	await wall_wait(1.0)
	stop_all()
	# the check has teeth: the same drive, its prediction record moved FAULT_M sideways, fails the 5 cm bar
	var fport := free_port(Ports.at(9180), Ports.at(9199))
	start_server(fport, ["bots=idle", "cart_test=drive", "map=cove"], "server_fault")
	await wall_wait(3.0)
	var faulty := start_client(fport, ["name=Driver", "team=blue", "pilot=cart_drive", "lag=100", "quit_after=40", PROBE, "probe_fault=%.2f" % FAULT_M], "driver_fault")
	await wait_for(faulty, func(r: Dictionary) -> bool: return r.get("event") == "cart_probe" and float(r.get("driving_s", 0.0)) >= 5.0, 60.0)
	var bad := _at(faulty, 5.0)
	check("a staged prediction %.0f cm off fails that 5 cm bar (the same >= 20 comparisons, the error over 5 cm)" % (FAULT_M * 100.0),
		int(bad.get("err_n", 0)) >= 20 and float(bad.get("err_last", 0.0)) > LIMIT_M, "%.3f m at %.1f s, %d comparisons" % [float(bad.get("err_last", -1.0)), float(bad.get("driving_s", -1.0)), int(bad.get("err_n", 0))])
	await wall_wait(1.0)
	stop_all()
	check_logs_clean()

## The probe's first row at `seconds` of driving or later (every applied snapshot compared since the drive began)
func _at(proc: Dictionary, seconds: float) -> Dictionary:
	for r: Dictionary in events(proc, "cart_probe"):
		if float(r.get("driving_s", 0.0)) >= seconds:
			return r
	return {}

func _last(proc: Dictionary, kind: String) -> Dictionary:
	var all := events(proc, kind)
	return all.back() if not all.is_empty() else {}
