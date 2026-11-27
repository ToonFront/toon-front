extends "res://tests/lib/net_case.gd"
# The wss:// path, with no tunnel: friends over the internet reach a laptop's server through a tunnel that gives a
# wss:// address (it ends the TLS and passes the WebSocket on). Here tests/lib/net_tls_proxy.py stands in for the
# tunnel on localhost with a certificate made for this run; the client is told to trust that certificate
# (tls_ca=<file>) and to stay on the WebSocket (transport=ws), as the page address for friends says.
#   - a client joins through wss://, is seated and plays (snapshots in, commands confirmed, prediction agrees)
#   - with a certificate it was not told to trust it does not connect, and says so
# Needs openssl and python3 on the PATH (both are on a developer machine); skipped with the reason where not.

func run() -> void:
	timeout_sec = 110.0
	var probe: Array = []
	if OS.execute("openssl", ["version"], probe) != 0 or OS.execute("python3", ["--version"], probe) != 0:
		skip("a client joins through wss://", "openssl or python3 is not installed here")
		return
	net_setup("tls")
	var port := free_port(Ports.at(9080), Ports.at(9084))
	var tls_port := free_port(Ports.at(9085), Ports.at(9089))
	if not check("two free ports (server in 9080-9084, TLS in 9085-9089)", port > 0 and tls_port > 0):
		return
	var cert := work_dir.path_join("cert.pem")
	var key := work_dir.path_join("key.pem")
	var made := OS.execute("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert, "-days", "2",
		"-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1"], probe, true)
	if not check("a certificate for localhost, made for this run", made == 0 and FileAccess.file_exists(cert)):
		return
	var server := start_server(port)
	var up := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "listening", 60.0)
	check("the server listens on plain ws://127.0.0.1:%d" % port, not up.is_empty())
	var proxy := spawn_program("tls_proxy", ["python3", ProjectSettings.globalize_path("res://tests/lib/net_tls_proxy.py"), str(tls_port), str(port), cert, key])
	await wall_wait(1.0)
	check("the TLS front listens on %d" % tls_port, alive(proxy) and free_port(tls_port, tls_port) < 0)

	var url := "wss://localhost:%d" % tls_port
	var ann := spawn("ann_wss", ["connect=" + url, "tls_ca=" + cert, "transport=ws", "name=Ann", "pilot=walk", "quit_after=%d" % int(timeout_sec + 30)])
	var stranger := spawn("bob_untrusted", ["connect=" + url, "transport=ws", "name=Bob", "pilot=walk", "quit_after=%d" % int(timeout_sec + 30)])
	var seated := await wait_for(server, func(r: Dictionary) -> bool: return r.get("event") == "seated" and r.get("name") == "Ann", 60.0)
	check("a client that connects to %s is seated" % url, not seated.is_empty())
	await wall_wait(10.0)
	var a := last_stats(ann)
	check("it plays through TLS: 20 snapshots a second (%.1f), commands confirmed (%d), on the WebSocket" % [a.get("snaps", 0) / maxf(1.0, a.get("since_join_s", 1.0)), a.get("acked", 0)],
		a.get("snaps", 0) / maxf(1.0, a.get("since_join_s", 1.0)) > 17.0 and a.get("acked", 0) > 300 and a.get("channel") == "websocket" and not a.get("lost", true))
	metric("rtt_ms_wss", a.get("rtt_ms", -1.0))
	metric("pred_err_p99_m_wss", a.get("pred_err_p99", 9.0))
	check("and its prediction agrees with the server within 2 cm (p99 %.4f m, round trip %.0f ms)" % [a.get("pred_err_p99", 9.0), a.get("rtt_ms", -1.0)],
		a.get("pred_err_n", 0) > 150 and a.get("pred_err_p99", 9.0) < 0.02)
	var b := last_stats(stranger)
	var bob_seated := events(server, "seated").filter(func(r: Dictionary) -> bool: return r.get("name") == "Bob")
	check("a client that was not told to trust the certificate does not get in, and its HUD says the connection is lost",
		bob_seated.is_empty() and b.get("seat", 0) < 0 and b.get("lost", false), "seat %s lost %s" % [b.get("seat"), b.get("lost")])
	stop_all()
	await wall_wait(0.5)
	for proc in [server, ann]:
		var bad := log_errors(proc)
		check("%s: no engine or script error in its console" % proc.name, bad.is_empty(), str(bad.slice(0, 4)))
	if fails == 0:
		DirAccess.remove_absolute(cert)
		DirAccess.remove_absolute(key)
