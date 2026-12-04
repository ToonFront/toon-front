extends SceneTree
# Self-test (moments, agent 12): the pepper_sim freeze. Godot 4.3 hashes an Object Dictionary key by its address
# (variant.cpp recursive_hash) but compares by get_validated_object() (hash_compare -> OP_EQUAL), so all FREED keys
# are equal. Key A freed, key B born at A's address and freed: Dictionary::next() re-finds B as A and `for k in d`
# cycles A,B,A,B... with the main thread at 100 % cpu (the WD STALL mark=w:flags:pc, MAIN state=R).
# Part 1 reproduces it with Object keys and shows instance-id keys do not cycle.
# Part 2 fails while pepper_sim.gd or escort_mode.gd (agent 13) still iterates or indexes a dict by an object, or
# still types a stored cloud as Object (a freed one aborts the assignment: SCRIPT ERROR pepper_sim.gd:132).
# Run: godot --headless --path . --script tools/rolecheck/objkey_cycle_selftest.gd [-- sim=<res path> escort=<res path>]

func _steps(d: Dictionary) -> int:
	var n := 0
	for _k in d:
		n += 1
		if n > 50:
			break
	return n

func _init() -> void:
	var ok := true
	var by_obj := {}
	var by_id := {}
	var a := Node.new()
	by_obj[a] = 1
	by_id[a.get_instance_id()] = 1
	var h := hash(a)
	a.free()
	var b: Node = null
	for i in 1000:
		var n := Node.new()
		if hash(n) == h:
			b = n
			break
		n.free()
	if b == null:
		print("OBJKEY SKIP no address reuse in 1000 tries (part 1 not decided)")
	else:
		by_obj[b] = 2
		by_id[b.get_instance_id()] = 2
		b.free()
		var so := _steps(by_obj)
		var si := _steps(by_id)
		print("OBJKEY engine object_keys steps=%d size=%d (%s) id_keys steps=%d size=%d" % [so, by_obj.size(), "cycles" if so > by_obj.size() else "no cycle", si, by_id.size()])
		if si != by_id.size():
			ok = false
	# Part 2: the source files that held an Object-keyed dict. [file, regex of the old pattern]. Each fails on its base.
	var sim := "res://tools/rolecheck/pepper_sim.gd"
	var escort := "res://scripts/modes/escort_mode.gd"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("sim="):
			sim = arg.substr(4)
		elif arg.begins_with("escort="):
			escort = arg.substr(7)
	var targets := [
		[sim, "for \\w+ in _pc\\s*:|_pc\\[cl\\]|now_in\\[c\\]\\s*=|for c in rec\\.inside|var \\w+\\s*:\\s*Object\\s*=\\s*rec\\.node"],
		[escort, "_slots\\[brain\\]|_slots\\.has\\(brain\\)|for other in _slots\\s*:\\s*\\n?\\s*if is_instance_valid\\(other\\)"],
	]
	for t in targets:
		var src := FileAccess.get_file_as_string(t[0])
		var bad: PackedStringArray = []
		for m in RegEx.create_from_string(t[1]).search_all(src):
			bad.append(m.get_string())
		print("OBJKEY source %s object-keyed uses=%d %s" % [t[0], bad.size(), str(bad)])
		if src == "" or not bad.is_empty():
			ok = false
	print("OBJKEY " + ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)
