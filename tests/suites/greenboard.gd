extends "res://tests/lib/net_case.gd"
# Lane greenboard (wave 4, 2026-11-27): the checks behind the base reds it removed. Each failed on the base build
# (4954800) first, and prints what it drove, so a PASS shows its subject ran.
#   voice_lines: GibberishVoice.stream_for made a new AudioStreamWAV for every line spoken (a web build keeps every
#     buffer it was given). A line heard again must reuse its buffer: 200 lines, 40 distinct texts -> <= 40 streams.
#   exit_load: at the results the story layer reads the next map on a worker thread; a process that quit while that
#     load ran printed parse errors (CI: commander_voice sim_announcer, "warehouse.tscn:11") and left Variants in the
#     engine's pools ("Pages in use exist at exit"). A child plays to the results and quits in the next frame.
#   no_assets_plan: public CI without the private assets (46024641034) ran quick_modes, cart_sim and sim_match_bots_2,
#     which cannot pass without them. plan.py --no-assets must leave each out and name the files it lacks.

func run() -> void:
	timeout_sec = 180.0
	if str(arg("mode", "")) == "exit_load":
		await _exit_load_child()
		return
	_voice_lines()
	_no_assets_plan()
	await _exit_load()

## The parent: two child processes; one quits while the next map loads, one after the next map was read and held.
## Their consoles must hold no error.
func _exit_load() -> void:
	net_setup("greenboard")
	var kids := {}
	for when: String in ["loading", "held"]:
		kids[when] = spawn("exit_" + when, ["mode=exit_load", "when=" + when], ["--fixed-fps", "60", "--script", "res://tests/suites/greenboard.gd"])
	var until := Time.get_ticks_msec() + 150000
	while Time.get_ticks_msec() < until and kids.values().any(func(k: Dictionary) -> bool: return alive(k)):
		await wall_wait(0.5)
	for when: String in kids:
		var child: Dictionary = kids[when]
		var line := ""
		for l in FileAccess.get_file_as_string(child.log).split("\n"):
			if l.begins_with("EXIT_LOAD "):
				line = l
		var bad := log_errors(child)
		var want := "loading=true" if when == "loading" else "held=true"
		check("a match that quits %s quits clean (no parse error, no Variant left in the engine's pools)" % ("while the next map still loads on a worker thread" if when == "loading" else "after the next map was read and held for the next match"),
			line.contains(want) and not alive(child) and bad.is_empty(), "%s; ended %s; errors %s" % [line if line != "" else "no EXIT_LOAD line", not alive(child), str(bad.slice(0, 4))])

## The child: the match ends, the story layer reads the next map; the process quits in the next frame (when=loading)
## or once the layer holds the read map for the next match (when=held)
func _exit_load_child() -> void:
	await boot(1)
	gm.end_match(true)
	await process_frame
	var layer: Node = null
	for n in main_node.find_children("*", "", true, false):
		if n is StoryLayer:
			layer = n
	var path: String = layer.get("_next_path") if layer else ""
	var loading := path != "" and ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS
	var held := false
	if str(arg("when", "loading")) == "held" and layer:
		var until := Time.get_ticks_msec() + 60000
		while Time.get_ticks_msec() < until and not layer.get("next_ready"):
			await process_frame
		held = bool(layer.get("next_ready"))
	print("EXIT_LOAD layer=%s path=%s loading=%s held=%s" % [layer != null, path, loading, held])

func _voice_lines() -> void:
	GibberishVoice.clear()
	var voice := {"wave": "square", "base_hz": 180.0, "steps": [0.0, 2.0, 4.0]}
	var made := {}
	var first_bytes := -1
	for n in 200:
		var text := "Line number %d, hold the cart." % (n % 40)
		var stream := GibberishVoice.stream_for(text, voice)
		made[stream.get_instance_id()] = true
		if n == 0:
			first_bytes = stream.data.size()
	check("200 lines of 40 distinct texts make at most 40 voice streams (a line heard again reuses its buffer)",
		made.size() <= 40 and first_bytes > 0, "%d streams for 200 lines; the first line has %d bytes" % [made.size(), first_bytes])
	var loud := GibberishVoice.stream_for("Hold the cart.", voice, -6.0)
	var plain := GibberishVoice.stream_for("Hold the cart.", voice)
	var again := GibberishVoice.stream_for("Hold the cart.", voice, -6.0)
	var a := absi(plain.data.decode_s16(400)) + absi(plain.data.decode_s16(1200))
	var b := absi(again.data.decode_s16(400)) + absi(again.data.decode_s16(1200))
	check("a line with a gain is its own buffer, and asking twice does not apply the gain twice",
		loud != plain and again == loud and b > 0 and absf(float(b) / a - db_to_linear(-6.0)) < 0.02, "plain %d, -6 dB %d (x%.3f)" % [a, b, float(b) / maxi(1, a)])
	var kept := {}
	for n in 300:
		kept[GibberishVoice.stream_for("Other line %d." % n, voice).get_instance_id()] = true
	check("the kept lines stay capped (300 distinct lines)", GibberishVoice._lines.size() <= GibberishVoice.LINES_KEPT,
		"%d kept, cap %d" % [GibberishVoice._lines.size(), GibberishVoice.LINES_KEPT])
	GibberishVoice.clear()

func _no_assets_plan() -> void:
	var out: Array = []
	var rc := OS.execute("python3", [ProjectSettings.globalize_path("res://tests/ci/plan.py"), "--set", "quick", "--no-assets"], out, true)
	var p = JSON.parse_string(str(out[0])) if rc == 0 else null
	var skipped: Dictionary = p.skipped if p is Dictionary else {}
	var ran: Array = []
	if p is Dictionary:
		for u: Dictionary in p.units + p.merges:
			ran.append(str(u.id))
	for log_name: String in ["quick_modes", "cart_sim", "sim_match_bots_2"]:
		var why := str(skipped.get(log_name, ""))
		var unit_ran := ran.any(func(id: String) -> bool: return id == log_name or id.begins_with(log_name + "."))
		check("a run without the private assets leaves %s out and names the files it lacks" % log_name,
			why.begins_with("ASSETS") and why.contains(".glb") and not unit_ran, "rc %d; skipped: %s; a unit of it planned: %s" % [rc, why.left(90) if why != "" else "no", unit_ran])
