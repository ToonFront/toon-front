extends "res://tests/lib/net_case.gd"
# The child game processes of the net suites (servers, clients) must not use the player's user:// folder. A client
# that finishes a match records it in user://front.cfg (FrontMatch); on the shared folder every test run of every
# lane counted there (the player's file showed matches=443) and every run read what the others wrote.
# In-process suites are already safe: test_case blanks GameSettings.config_path and FrontProfile follows it.

func run() -> void:
	timeout_sec = 60.0
	net_setup("userdir")
	var proc := spawn("probe", [], ["--script", "res://tests/lib/userdir_probe.gd"])
	var child_dir := ""
	var deadline := Time.get_ticks_msec() + 30000
	while child_dir == "" and Time.get_ticks_msec() < deadline:
		await wall_wait(0.25)
		var text := FileAccess.get_file_as_string(proc.log)
		for line in text.split("\n"):
			if line.begins_with("USERDIR "):
				child_dir = line.trim_prefix("USERDIR ").strip_edges()
	check("the child process reported its user folder", child_dir != "", "log " + str(proc.log))
	var own := OS.get_user_data_dir()
	check("a child game process gets its own user folder, not the player's",
		child_dir != own and child_dir.begins_with(work_dir), "child %s, player %s" % [child_dir, own])
	# a net suite that starts no child (cart_sim) has no userdata folder: finish() must not list it (an engine error,
	# so run_all counts the suite red; gateS2 2026-11-24). The engine error itself is what run_all's err column counts.
	var none := work_dir.path_join("userdata_never_made")
	_remove_tree(none)
	check("the clean-up skips a user folder no child made", not DirAccess.dir_exists_absolute(none), none)
