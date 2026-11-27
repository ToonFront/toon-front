extends "res://tests/suites/cart_sim.gd"
# CI shards of cart_sim (tests/ci/plan.py): its child matches (maps x seeds x cart/no cart) split over jobs, judged by
# the suite's own run() in a merge. The suite file is unchanged; only spawn_program() is wrapped.
#   -- shard=I/K jobs=2   a shard: spawns only the children with index k % K == I (k counts run()'s spawns, in its
#                         order) and prints each child's CARTMATCH line as "SHARDCHILD <name> <line>". Its own
#                         PASS/FAIL lines judge the children it skipped and mean nothing.
#   -- rows=DIR           the merge: spawns nothing; each child "starts" with the log a shard recorded in DIR/*.log,
#                         and run() judges all of them. A child no shard reported fails its own start check and
#                         "match ... finished and reported", as a child that crashed locally does.
# The merge log alone is cart_sim's verdict: the same checks, the same count, as one local run.

var _k := -1
var _mine: Array = []
var _rows := {}

func run() -> void:
	if _extra.has("match"):
		await super.run()
		return
	var rows_dir := str(arg("rows", ""))
	if rows_dir != "":
		_load_rows(rows_dir)
		print("INFO  ci shards: %d child logs came back from the shards (%s)" % [_rows.size(), rows_dir])
	await super.run()
	if str(arg("shard", "")) == "":
		return
	for p: Dictionary in _mine:
		var f := FileAccess.open(p.log, FileAccess.READ)
		while f != null and not f.eof_reached():
			var line := f.get_line()
			if line.begins_with("CARTMATCH "):
				print("SHARDCHILD %s %s" % [p.name, line])
	print("SHARD %s played %d of %d children" % [str(arg("shard", "")), _mine.size(), _k + 1])

func spawn_program(proc_name: String, argv: Array) -> Dictionary:
	_k += 1
	var shard := str(arg("shard", ""))
	if shard != "":
		var at := shard.split("/")
		if _k % at[1].to_int() != at[0].to_int():
			return {"pid": 0, "log": work_dir.path_join(proc_name + ".skipped"), "report": "", "name": proc_name}
		var p := super.spawn_program(proc_name, argv)
		_mine.append(p)
		return p
	if str(arg("rows", "")) != "":
		var path := work_dir.path_join(proc_name + ".log")
		var f := FileAccess.open(path, FileAccess.WRITE)
		for line: String in _rows.get(proc_name, []):
			f.store_line(line)
		f.close()
		# the same check name and outcome as a local start; the pid is a placeholder (no process runs here)
		check("%s starts (pid %d)" % [proc_name, 2 if _rows.has(proc_name) else 0], _rows.has(proc_name))
		return {"pid": 0, "log": path, "report": work_dir.path_join(proc_name + ".jsonl"), "name": proc_name}
	return super.spawn_program(proc_name, argv)

func _load_rows(dir: String) -> void:
	for fn in DirAccess.get_files_at(dir):
		if not fn.ends_with(".log"):
			continue
		var fa := FileAccess.open(dir.path_join(fn), FileAccess.READ)
		while fa and not fa.eof_reached():
			var line := fa.get_line()
			if not line.begins_with("SHARDCHILD "):
				continue
			var rest := line.substr(11)
			var sp := rest.find(" ")
			var name := rest.substr(0, sp)
			if not _rows.has(name):
				_rows[name] = []
			_rows[name].append(rest.substr(sp + 1))
