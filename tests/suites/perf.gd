extends "res://tests/lib/test_case.gd"
# Cost and leaks over a long AI match. Run alone (run_all.sh does): parallel suites would skew the timings.
# A headless engine draws nothing, so this measures script + physics + navigation cost, not the GPU.
#   -- quick=1 for a 60 s run instead of a 5 minute one

func run() -> void:
	timeout_sec = 500.0
	var quick: bool = arg("quick", 0) == 1
	var minutes := 1.0 if quick else 5.0
	await boot(61)
	await replace_player_with_bot()
	# nobody must die for good: a game over would end the measurement early, so top the tickets up now and then
	var frames_total := int(minutes * 60.0 * 60.0)
	var phys_ms: Array = []
	var proc_ms: Array = []
	var nav_ms: Array = []
	var node_samples: Array = []
	var obj_samples: Array = []
	var orphan_samples: Array = []
	var mem_samples: Array = []
	var wall0 := Time.get_ticks_usec()
	var frame_ms: Array = []
	var last_us := wall0
	var node0 := 0.0
	var static0 := 0.0
	for i in frames_total:
		await physics_frame
		var now_us := Time.get_ticks_usec()
		if i >= 120:
			frame_ms.append((now_us - last_us) / 1000.0)
		last_us = now_us
		gm.blue_tickets = maxi(gm.blue_tickets, 100)
		gm.red_tickets = maxi(gm.red_tickets, 100)
		if i >= 120:
			phys_ms.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
			proc_ms.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
			nav_ms.append(Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS) * 1000.0)
		if i == 600:
			node0 = Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
			static0 = Performance.get_monitor(Performance.MEMORY_STATIC)
		if i % 600 == 0:
			node_samples.append(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
			obj_samples.append(Performance.get_monitor(Performance.OBJECT_COUNT))
			orphan_samples.append(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
			mem_samples.append(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0)
	var wall := (Time.get_ticks_usec() - wall0) / 1.0e6
	var sim := frames_total / 60.0
	phys_ms.sort()
	frame_ms.sort()
	proc_ms.sort()
	nav_ms.sort()
	metric("sim_seconds", sim)
	metric("wall_seconds", wall)
	metric("speedup_x", sim / wall)
	metric("ms_per_sim_frame_mean", wall * 1000.0 / frames_total)
	metric("frame_wall_ms_p50", percentile(frame_ms, 0.5))
	metric("frame_wall_ms_p99", percentile(frame_ms, 0.99))
	metric("frame_wall_ms_max", frame_ms.back())
	metric("physics_ms_mean", mean(phys_ms))
	metric("physics_ms_p99", percentile(phys_ms, 0.99))
	metric("physics_ms_max", phys_ms.back())
	metric("process_ms_mean", mean(proc_ms))
	metric("navigation_ms_mean", mean(nav_ms))
	metric("nodes_end", node_samples.back())
	metric("nodes_peak", node_samples.max())
	metric("objects_end", obj_samples.back())
	metric("orphan_nodes_end", orphan_samples.back())
	metric("static_memory_mb_end", mem_samples.back())
	metric("static_memory_mb_growth", mem_samples.back() - static0 / 1048576.0)

	# The Performance monitors disagree with the wall clock under --fixed-fps (they read 10 ms where the whole frame
	# took 1 ms), so the wall time between two frames is the gauge. A 60 fps game has 16.7 ms a frame to spend.
	# Wall-clock gauges move with machine load (another process on the box can double them), so the limits are
	# the frame budget itself: logic must take well under a third of a 60 fps frame, and no 1% outlier a whole frame.
	between("a frame of the whole game (10 AI units, physics, navigation, scripts) costs under 6 ms on average (a third of a 16.7 ms frame)", wall * 1000.0 / frames_total, 0.0, 6.0, " ms")
	between("the slowest 1% of frames stay under one 60 fps frame (16.7 ms)", percentile(frame_ms, 0.99), 0.0, 16.7, " ms")
	check("the node count is flat over %.0f minutes of play (tracers and sound players are freed)" % minutes, node_samples.back() <= node0 * 1.25 + 40.0, "%d at 10 s -> %d at the end, peak %d" % [node0, node_samples.back(), node_samples.max()])
	check("no orphan nodes pile up", orphan_samples.back() < 20.0, str(orphan_samples.back()))
	check("static memory does not creep (< 40 MB growth)", mem_samples.back() - static0 / 1048576.0 < 40.0, "%.1f MB" % (mem_samples.back() - static0 / 1048576.0))
	check("the simulation runs faster than real time (>= 2x) even with 10 AI units", sim / wall >= 2.0, "%.1fx" % (sim / wall))
