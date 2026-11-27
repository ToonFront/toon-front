extends "res://tests/lib/test_case.gd"
# Shared base for the netcode suites that run real processes: a headless match server and headless clients from
# this same project, on localhost, each writing JSON lines to its own report file and its console to its own log.
# They run in real time (no --fixed-fps), are stopped by the PIDs started here, and end themselves after
# `quit_after` seconds in case this suite dies first. A child's log with an engine error fails the suite.

const NOISE := ["Parameter \"m\" is null", "mesh_storage.h", "resources still in use at exit", "ObjectDB instances leaked",
	"RID allocations of type", "resource_loader.cpp", "file_access.cpp", "Leaked instance", "Orphan StringName", "   at: ",
	# webrtc-native (libdatachannel) when it closes a channel whose other end is already gone (a killed test client)
	"SctpTransport::sendReset"]

var work_dir := ""
var procs: Array = [] # {pid, log, report, name}

func net_setup(tag: String) -> void:
	var tmp := OS.get_environment("TMPDIR")
	work_dir = (tmp if tmp != "" else "/tmp").path_join("toonfront-net-%s-%d" % [tag, OS.get_process_id()])
	DirAccess.make_dir_recursive_absolute(work_dir)
	print("NET logs and reports: ", work_dir)
	# OS.execute hands its arguments to a shell that would expand $! itself: the spawn lives in a script file
	var f := FileAccess.open(work_dir.path_join("spawn.sh"), FileAccess.WRITE)
	f.store_string("#!/usr/bin/env bash\n# spawn.sh <log> <program> [args...]: start it in the background, print its PID\nlog=\"$1\"; shift\n\"$@\" > \"$log\" 2>&1 < /dev/null &\necho $!\n")
	f.close()

## The first port in [lo, hi] nothing listens on, or -1
func free_port(lo: int, hi: int) -> int:
	for port in range(lo, hi + 1):
		var probe := TCPServer.new()
		if probe.listen(port) == OK:
			probe.stop()
			return port
	return -1

## Starts `godot --headless --path <this project> -- <args>`; its console goes to <name>.log
func spawn(proc_name: String, args: Array, engine_args: Array = []) -> Dictionary:
	var log_path := work_dir.path_join(proc_name + ".log")
	var report := work_dir.path_join(proc_name + ".jsonl")
	# its own user:// (Godot reads XDG_DATA_HOME): a client records each match in user://front.cfg, never the player's
	var argv := [work_dir.path_join("spawn.sh"), log_path, "env", "XDG_DATA_HOME=" + work_dir.path_join("userdata"), OS.get_executable_path(), "--headless"] + engine_args + ["--path", ProjectSettings.globalize_path("res://"), "--"]
	for a in args + ["report=" + report]:
		argv.append(str(a))
	var out: Array = []
	OS.execute("bash", PackedStringArray(argv), out)
	var pid := str(out[0]).strip_edges().to_int()
	check("%s starts (pid %d)" % [proc_name, pid], pid > 1)
	var proc := {"pid": pid, "log": log_path, "report": report, "name": proc_name}
	if pid > 1:
		procs.append(proc)
	return proc

## The Cove unless `extra` names a map: a child must not follow the settings file of whoever runs the suite
## Starts any program the same way (its console to <name>.log; it has no report file)
func spawn_program(proc_name: String, argv: Array) -> Dictionary:
	var log_path := work_dir.path_join(proc_name + ".log")
	var full := [work_dir.path_join("spawn.sh"), log_path]
	for a in argv:
		full.append(str(a))
	var out: Array = []
	OS.execute("bash", PackedStringArray(full), out)
	var pid := str(out[0]).strip_edges().to_int()
	check("%s starts (pid %d)" % [proc_name, pid], pid > 1)
	var proc := {"pid": pid, "log": log_path, "report": work_dir.path_join(proc_name + ".jsonl"), "name": proc_name}
	if pid > 1:
		procs.append(proc)
	return proc

func start_server(port: int, extra: Array = [], proc_name: String = "server") -> Dictionary:
	var map_arg: Array = [] if extra.any(func(a: Variant) -> bool: return str(a).begins_with("map=")) else ["map=cove"]
	return spawn(proc_name, ["server", "port=%d" % port, "quit_after=%d" % int(timeout_sec + 30)] + map_arg + extra)

func start_client(port: int, extra: Array, proc_name: String, host: String = "127.0.0.1") -> Dictionary:
	return spawn(proc_name, ["connect=ws://%s:%d" % [host, port], "quit_after=%d" % int(timeout_sec + 30)] + extra)

## The machine's one-minute load average over its logical cores (0.5 = half of them busy), or -1 where unknown
func machine_load() -> float:
	var f := FileAccess.open("/proc/loadavg", FileAccess.READ)
	if f == null:
		return -1.0
	return f.get_line().get_slice(" ", 0).to_float() / maxf(1.0, OS.get_processor_count())

## A CPU budget (vCPU of this machine). CPU seconds for the same work grow when the machine is crowded (two threads
## share a core, the clock drops), up to about 1.8 times here at load 2.5. So the budget fails the run only when the
## machine is quiet enough to measure it (at most half of the logical cores busy); otherwise the number is listed
## with the load it was measured under (WARN) and the run goes on.
func cpu_check(label: String, vcpu: float, budget: float, enough_samples: bool = true) -> bool:
	var load := machine_load()
	metric("machine_load_per_core", load)
	var quiet := load >= 0.0 and load <= 0.5
	return gated("%s [machine load %.2f a core: %s]" % [label, load, "a quiet machine, the budget counts" if quiet else "crowded, listed only"],
		enough_samples and vcpu < budget, quiet or not enough_samples)

## True when a TCP connection to host:port is accepted within a second
func accepts(host: String, port: int) -> bool:
	var tcp := StreamPeerTCP.new()
	if tcp.connect_to_host(host, port) != OK:
		return false
	var until := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < until:
		tcp.poll()
		if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTING:
			break
		OS.delay_msec(10)
	var ok := tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED
	tcp.disconnect_from_host()
	return ok

func stop(proc: Dictionary) -> void:
	# never a pid of 0 or 1: kill(0) would end this suite's whole process group
	if proc.get("pid", 0) > 1 and alive(proc):
		OS.kill(proc.pid)
	proc["stopped"] = true

func stop_all() -> void:
	for proc in procs:
		stop(proc)

func finish() -> void:
	stop_all()
	# keep the children's logs when something failed (the path is printed above), else tidy up
	if fails == 0 and work_dir != "" and arg("keep", 0) == 0:
		for proc in procs:
			DirAccess.remove_absolute(proc.log)
			DirAccess.remove_absolute(proc.report)
		DirAccess.remove_absolute(work_dir.path_join("spawn.sh"))
		_remove_tree(work_dir.path_join("userdata"))
		DirAccess.remove_absolute(work_dir)
	super.finish()

func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return # a suite that started no child has no userdata folder (listing it logs an engine error)
	for sub in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(sub))
	for file in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)

## OS.is_process_running only knows this process's own children; the spawned ones are bash's
func alive(proc: Dictionary) -> bool:
	return proc.get("pid", 0) > 1 and FileAccess.file_exists("/proc/%d/stat" % proc.pid)

## Waits in real time (this suite runs at a fixed frame rate: frames are not seconds)
func wall_wait(seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		OS.delay_msec(20)
		await process_frame

## Every JSON line of a report so far
func rows(proc: Dictionary) -> Array:
	var out: Array = []
	var f := FileAccess.open(proc.report, FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line()
		if line.strip_edges() == "":
			continue
		var row = JSON.parse_string(line)
		if row is Dictionary:
			out.append(row)
	return out

func events(proc: Dictionary, kind: String) -> Array:
	return rows(proc).filter(func(r: Dictionary) -> bool: return r.get("event") == kind)

func last_stats(proc: Dictionary) -> Dictionary:
	var all := events(proc, "stats")
	return all.back() if not all.is_empty() else {}

## Waits until `test` holds for some row of the report (or the time is up); returns that row or {}
func wait_for(proc: Dictionary, test: Callable, seconds: float) -> Dictionary:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		for row in rows(proc):
			if test.call(row):
				return row
		await wall_wait(0.25)
	return {}

## The engine errors in a child's console (the noise a headless teardown always prints is left out)
func log_errors(proc: Dictionary) -> Array:
	var bad: Array = []
	var f := FileAccess.open(proc.log, FileAccess.READ)
	if f == null:
		return ["no log"]
	while not f.eof_reached():
		var line := f.get_line()
		if not (line.begins_with("ERROR") or line.begins_with("SCRIPT ERROR") or line.begins_with("WARNING") or line.begins_with("USER ERROR")):
			continue
		if NOISE.any(func(n: String) -> bool: return line.contains(n)):
			continue
		bad.append(line.strip_edges())
	return bad

func check_logs_clean() -> void:
	for proc in procs:
		var bad := log_errors(proc)
		check("%s: no engine or script error in its console" % proc.name, bad.is_empty(), str(bad.slice(0, 4)))

