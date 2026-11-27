extends RefCounted
# PROBE (integrate w2, 2026-11-26): a usec tally that a patched copy of a game script calls around a suspect
# (tools/perf/w2_patch.py writes the wrappers into a SNAPSHOT, never into a lane's tree). balance_probe prints it.
static var usec: Dictionary = {}
static var calls: Dictionary = {}

static func add(key: String, us: int) -> void:
	usec[key] = int(usec.get(key, 0)) + us
	calls[key] = int(calls.get(key, 0)) + 1

static func dump(tag: String) -> void:
	for k: String in usec.keys():
		print("TALLY %s %s usec=%d calls=%d us_per_call=%.2f" % [tag, k, usec[k], calls[k], float(usec[k]) / maxf(1.0, calls[k])])
	usec.clear()
	calls.clear()
