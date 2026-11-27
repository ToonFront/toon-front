extends "res://tests/suites/quick_modes.gd"
# CI shards of quick_modes (tests/ci/plan.py): its seeded matches split over jobs, judged by the suite's own sims().
# Three roles, one script (the suite file is unchanged):
#   -- part=sims shard=I/K      a shard: plays only the matches with index k % K == I (k counts the sims loop:
#                               modes outer, seeds inner) and prints each as "SHARDROW {json}". Its own PASS/FAIL
#                               lines judge stubs and mean nothing; only its SHARDROW, SHARD and engine-error lines
#                               are used.
#   -- part=all nosims=1        the rules, net and arena parts, live; no match (the shards play them)
#   -- part=sims rows=DIR       the merge: plays nothing; each match returns the row a shard recorded in DIR/*.log,
#                               and sims() runs its own window, stall, stuck, cap and fairness checks over all of them.
#                               A missing row returns an unfinished stub and fails "every Quick match came back".
# The quick_modes verdict is the nosims log plus the merge log: the same checks, the same count, as one local run.
# `sims=` and `modes=` must be the same in every role (the defaults are).

var _k := -1
var _rows := {}
var _missing: Array = []
var _played_here := 0

func sims() -> void:
	if str(arg("nosims", "")) == "1":
		print("INFO  ci shards: sims skipped here (played by the shards, judged by the merge)")
		return
	var rows_dir := str(arg("rows", ""))
	if rows_dir != "":
		_load_rows(rows_dir)
	await super.sims()
	var shard := str(arg("shard", ""))
	if shard != "":
		print("SHARD %s played %d of %d matches" % [shard, _played_here, _k + 1])
	if rows_dir != "":
		print("INFO  ci shards: %d of %d Quick matches came back from the shards (%d rows in %s)" % [_k + 1 - _missing.size(), _k + 1, _rows.size(), rows_dir])
		if not _missing.is_empty():
			check("ci shards: every Quick match came back from a shard", false, "missing %s" % str(_missing))


func one_match(mode: String, rng_seed: int, map: StringName) -> Dictionary:
	_k += 1
	var key := "%s:%d" % [mode, rng_seed]
	var shard := str(arg("shard", ""))
	if shard != "":
		var at := shard.split("/")
		if _k % at[1].to_int() != at[0].to_int():
			return _stub()
		var r := await super.one_match(mode, rng_seed, map)
		_played_here += 1
		print("SHARDROW %s" % JSON.stringify({"k": _k, "key": key, "result": r}))
		return r
	if str(arg("rows", "")) != "":
		await process_frame
		if not _rows.has(key):
			_missing.append(key)
			return _stub()
		return _rows[key]
	return await super.one_match(mode, rng_seed, map)

func _stub() -> Dictionary:
	return {"duration": 0.0, "ended": false, "blue_won": false, "by_cap": false, "kills": 0, "stuck": 0, "outside": 0, "tickets": [0, 0]}

func _load_rows(dir: String) -> void:
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".log"):
			continue
		var fa := FileAccess.open(dir.path_join(f), FileAccess.READ)
		while fa and not fa.eof_reached():
			var line := fa.get_line()
			if not line.begins_with("SHARDROW "):
				continue
			var row: Dictionary = JSON.parse_string(line.substr(9))
			var r: Dictionary = row.result
			# JSON numbers come back as floats: give the counters their int type again
			for c in ["kills", "stuck", "outside"]:
				r[c] = int(r[c])
			r.tickets = [int(r.tickets[0]), int(r.tickets[1])]
			_rows[row.key] = r
