extends "res://tests/lib/net_case.gd"
# The WebRTC wire behind the transport seam (native: the webrtc-native GDExtension, tools/fetch_webrtc.sh).
# Without the extension every check here is skipped with that reason: the game runs on WebSocket alone.
#   - a client that can offers a data channel over the WebSocket; the game's packets then take it, the control
#     messages stay on the WebSocket; a client with transport=ws stays on the WebSocket beside it
#   - a server started with transport=ws declines the offer: the client plays on over the WebSocket
#   - prediction and snapshot rate on the channel, and what the server costs with WebRTC peers
# (Over the channel the ICE candidates are this machine's own addresses: no packet leaves it.)

func run() -> void:
	timeout_sec = 150.0
	if not NetTransport.webrtc_available():
		skip("WebRTC data channels (native)", "the webrtc-native extension is not installed here (tools/fetch_webrtc.sh); the game runs on WebSocket")
		return
	net_setup("rtc")
	var port := free_port(Ports.at(9090), Ports.at(9094))
	var port2 := free_port(port + 1, Ports.at(9094))
	if not check("two free ports in 9090-9094", port > 0 and port2 > 0):
		return
	var server := start_server(port)
	var ws_only := start_server(port2, ["transport=ws"], "server_ws_only")
	for s in [server, ws_only]:
		var up := await wait_for(s, func(r: Dictionary) -> bool: return r.get("event") == "listening", 60.0)
		check("%s listens" % s.name, not up.is_empty())
	var ann := start_client(port, ["name=Ann", "pilot=walk", "team=blue"], "ann_webrtc")
	var bob := start_client(port, ["name=Bob", "pilot=walk", "team=red", "pilot_seed=2", "transport=ws"], "bob_websocket")
	var cleo := start_client(port2, ["name=Cleo", "pilot=walk"], "cleo_declined")
	var both := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("humans") == 2, 60.0)
	check("Ann and Bob are seated", not both.is_empty())
	await wall_wait(14.0)

	var a := last_stats(ann)
	var b := last_stats(bob)
	var c := last_stats(cleo)
	check("Ann's game packets take the WebRTC data channel", a.get("channel") == "webrtc" and a.get("bytes", {}).get("rtc_packets", 0) > 500,
		"%s, %d packets on it" % [a.get("channel"), a.get("bytes", {}).get("rtc_packets", 0)])
	check("Bob asked for transport=ws and stays on the WebSocket", b.get("channel") == "websocket" and b.get("bytes", {}).get("rtc_packets", -1) == 0)
	var row := last_stats(server)
	var channels: Array = row.get("peers", {}).values().map(func(p: Dictionary) -> String: return "%s:%s" % [p.name, p.channel])
	check("the server sees the same: Ann on webrtc, Bob on websocket (%s)" % ", ".join(channels), channels.has("Ann:webrtc") and channels.has("Bob:websocket"))
	for s in [[a, "Ann (webrtc)"], [b, "Bob (websocket)"]]:
		var st: Dictionary = s[0]
		check("%s: 20 snapshots a second (%.1f) and the prediction agrees within 2 cm (p99 %.4f m)" % [s[1], st.get("snaps", 0) / maxf(1.0, st.get("since_join_s", 1.0)), st.get("pred_err_p99", 9.0)],
			st.get("snaps", 0) / maxf(1.0, st.get("since_join_s", 1.0)) > 17.0 and st.get("pred_err_n", 0) > 200 and st.get("pred_err_p99", 9.0) < 0.02)
	metric("rtt_ms_webrtc", a.get("rtt_ms", -1.0))
	metric("rtt_ms_websocket", b.get("rtt_ms", -1.0))
	check("Cleo's server runs with transport=ws: it declines her offer and she plays on over the WebSocket", c.get("channel") == "websocket" and c.get("acked", 0) > 300
		and c.get("snaps", 0) > 200 and not c.get("lost", true), "%s, acked %s" % [c.get("channel"), c.get("acked")])
	var busy := rows(server).filter(func(r: Dictionary) -> bool: return r.get("event") == "stats" and r.get("humans", 0) >= 2 and r.get("vcpu", -1.0) >= 0.0)
	var vcpu: Array = busy.map(func(r: Dictionary) -> float: return r.vcpu)
	metric("server_vcpu_two_humans_one_on_webrtc", mean(vcpu))
	cpu_check("the server stays under 0.25 vCPU with a WebRTC peer (%.3f)" % mean(vcpu), mean(vcpu), 0.25, vcpu.size() >= 8)
	stop_all()
	await wall_wait(0.5)
	check_logs_clean()
