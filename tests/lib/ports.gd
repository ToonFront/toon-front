extends RefCounted
# Test ports for this run (feature frontdoor, 2026-11-23). Each suite keeps its own range of today's ports (9080-9279,
# one block). A run through (TF_SLOT 1-12) moves every range by blocks of its own, and each
# parallel job of tests/run_all.sh (TF_JOB, from xargs --process-slot-var) by one more block, so two lanes in two slots
# and two suites in one slot never ask for the same port. Unset: today's ports.
# Ranges stay below 32768 (Linux's ephemeral ports): slot 12, job 7 ends at 29879. 8 jobs a slot (16 until
# 2026-11-23 18:10, when the gate went adaptive up to 12 slots); run_all.sh -j above 8 would share a block.

const BLOCK := 200 # today's test ports span 9080-9279
const JOBS_PER_SLOT := 8

## How far this run's ports sit from today's
static func offset() -> int:
	var slot := OS.get_environment("TF_SLOT").to_int()
	var job := clampi(OS.get_environment("TF_JOB").to_int(), 0, JOBS_PER_SLOT - 1)
	return (slot * JOBS_PER_SLOT + job) * BLOCK

## Today's port `p` (a literal in a suite), moved to this run's block
static func at(p: int) -> int:
	return p + offset()
