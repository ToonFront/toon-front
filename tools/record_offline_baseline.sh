#!/usr/bin/env bash
# Writes tests/net_offline_baseline.json from the current tree: the offline game's numbers that the netcode must not
# move. Run it on a tree WITHOUT the change under test (the base), and again whenever the offline game changes on
# purpose (a map, a bot, a weapon number).
#
#   tools/record_offline_baseline.sh [logs dir of a kept full run]
#
# It plays the first minute of seeds 1 and 2 (tests/suites/net_unit.gd replays those two on every run), and the same
# two minutes with `commander=off` (the bots deciding alone: tests/suites/commander.gd replays those in its check B
# run; they are the minutes of the game before it had commanders, and must not change with the commander). With the
# logs of `tests/run_all.sh --seeds 6 --keep` (the "kept:" path + /logs) it also stores every full match of that run,
# for tools/compare_offline_baseline.py.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
godot="${GODOT:-godot}"
logs="${1:-}"
"$godot" --headless --import --path . >/dev/null 2>&1 || true
tmp="$(mktemp)"
tmp_off="$(mktemp)"
for s in 1 2; do
  # (a one-minute match fails the suite's own full-match checks: its exit code says nothing here)
  { "$godot" --headless --fixed-fps 60 --path . --script res://tests/suites/sim_match.gd -- seed=$s scenario=bots max_minutes=1 2>&1 || true; } | grep '^MATCH' >> "$tmp"
  { "$godot" --headless --fixed-fps 60 --path . --script res://tests/suites/sim_match.gd -- seed=$s scenario=bots max_minutes=1 commander=off 2>&1 || true; } | grep '^MATCH' >> "$tmp_off"
done
python3 - "$tmp" "$logs" "${BASE_REV:-$(git rev-parse --short HEAD 2>/dev/null || echo unknown)}" "$tmp_off" <<'PY'
import json, sys, glob, os, datetime
minute_file, logs, rev, off_file = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
out = {"note": "The offline game's numbers (tree %s, recorded %s). one_minute: the default game, a scripted commander "
       "for each team; tests/suites/net_unit.gd replays those two minutes on every run. one_minute_uncommanded: the "
       "same with commander=off (the game before it had commanders); tests/suites/commander.gd replays them. "
       "tools/compare_offline_baseline.py holds a kept full run against full_match. "
       "Re-record with tools/record_offline_baseline.sh." % (rev, datetime.date.today()),
       "one_minute": {}, "one_minute_uncommanded": {}, "full_match": {}}
KEEP = ("seed", "duration", "kills", "tickets", "flips", "winner", "tickets_log")
for line in open(minute_file):
    m = json.loads(line[6:])
    out["one_minute"]["seed_%d" % m["seed"]] = {k: m[k] for k in ("seed", "tickets", "kills", "flips", "tickets_log")}
for line in open(off_file):
    m = json.loads(line[6:])
    out["one_minute_uncommanded"]["seed_%d" % m["seed"]] = {k: m[k] for k in ("seed", "tickets", "kills", "flips", "tickets_log")}
if logs:
    for path in sorted(glob.glob(os.path.join(logs, "sim_match_*.log"))):
        for line in open(path, errors="replace"):
            if line.startswith("MATCH "):
                m = json.loads(line[6:])
                out["full_match"]["%s_%d" % (m["scenario"], m["seed"])] = {k: m[k] for k in KEEP}
with open("tests/net_offline_baseline.json", "w") as f:
    f.write(json.dumps(out, indent=1) + "\n")
print("tests/net_offline_baseline.json: %d first minutes, %d full matches" % (len(out["one_minute"]), len(out["full_match"])))
PY
rm -f "$tmp" "$tmp_off"
[ "$(grep -c '"seed_' tests/net_offline_baseline.json)" -ge 4 ] || { echo "record_offline_baseline.sh: the two first minutes were not recorded" >&2; exit 1; }
