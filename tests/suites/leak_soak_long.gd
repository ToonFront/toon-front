extends "res://tests/suites/leak_soak.gd"
# The long native leak soak (feature leaks, main's ruling 2026-11-26): leak_soak with 13 matches, all on cove. The
# 4-match leak_soak catches >= 0.21 objects/s; this one is the proof for 0.1/s (~360 objects/h): 0.1/s adds ~25
# objects a match against a same-map door sd of ~60 (1.9 %), so 12 matches between door 1 and door 13 clear the 5 %
# objects bar. One map, so every door is held to door 1's bar (leak_soak's same-map check), not only the last.
# Slow (~20 min wall): registered "slow" in tests/suites.d/leaks.list, so not in --quick; the full suite before each
# release runs it. Fail-first: `-- plant=2 plant_rate=0.1` must FAIL the objects door bars; the clean run passes.
# Every leak_soak arg works here; these only change the defaults.

const LONG_DEFAULTS := {"matches": "13", "map": "cove", "wall_match_s": "90"}

func run() -> void:
	for k: String in LONG_DEFAULTS:
		if not _extra.has(k):
			_extra[k] = LONG_DEFAULTS[k]
	if not check("the long soak's map is a registered map (%s)" % _extra.map, MapRegistry.ids().has(StringName(_extra.map))):
		return
	await super.run()
