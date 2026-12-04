#!/usr/bin/env bash
# Runs one job of the CI plan (tests/ci/plan.py) and leaves its logs in ci-logs/ for upload.
#
#   tests/ci/unit.sh pack   ID ONLY [J]                        tests/run_all.sh --only ONLY -j J (default 2)
#   tests/ci/unit.sh direct ID SCRIPT TMO ROLE EXPECT COUNT ARGS one suite run with arguments, as run_all.sh runs it
#
# direct, ROLE judge: the log is the verdict (tests/report.py, the same rules as run_all.sh).
# direct, ROLE part:  the log feeds a merge job; it passes when the run ended in time and printed at least COUNT
#                     lines matching EXPECT (its own PASS/FAIL lines judge a part of a pooled sample: not a verdict).
# In ARGS, {rows} becomes $ROWS (the folder of part logs a merge job downloaded) and {rows_list} the comma list of
# the *.log files in it. GODOT names the Godot 4.3 binary. Exit code: 0 = pass.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || exit 2
GODOT="${GODOT:-godot}"
# A port block for suites that listen (tests/lib/ports.gd), as _slot.sh gives a local run: unset, job 1 of a -j 2 pack
# lands on other suites' absolute ports (rooms_pool 9400 vs rooms_screen's Ports.at(9200), 2026-12-02). A job is one
# runner, so any value 1-12 keeps a pack's suites apart; the matrix index spreads it.
[ -n "${TF_SLOT:-}" ] || export TF_SLOT=$(( ${TF_JOB_INDEX:-0} % 12 + 1 ))
OUT="$ROOT/ci-logs"; mkdir -p "$OUT"
KIND="$1"; ID="$2"; shift 2

if [ "$KIND" = pack ]; then
  ONLY="$1"; J="${2:-2}"
  export TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
  tests/run_all.sh --only "$ONLY" -j "$J" --keep 2>&1 | tee "$OUT/$ID.console.txt"
  RC=${PIPESTATUS[0]}
  KEPT="$(sed -n 's/^kept: //p' "$OUT/$ID.console.txt" | tail -n 1)"
  [ -n "$KEPT" ] && [ -d "$KEPT/logs" ] && cp -r "$KEPT/logs" "$OUT/$ID" && cp -r "$ROOT/tests/reports" "$OUT/$ID/reports" 2>/dev/null
  exit "$RC"
fi

[ "$KIND" = direct ] || { echo "unit.sh: unknown kind $KIND" >&2; exit 2; }
SCRIPT="$1"; TMO="$2"; ROLE="$3"; EXPECT="$4"; COUNT="$5"; ARGS="${6:-}"
if [[ "$ARGS" == *"{rows"* ]]; then
  [ -d "${ROWS:-}" ] || { echo "unit.sh: $ID needs ROWS, the folder of part logs" >&2; exit 2; }
  LIST="$(find "$ROWS" -maxdepth 1 -name '*.log' | sort | paste -sd, -)"
  ARGS="${ARGS//\{rows_list\}/$LIST}"; ARGS="${ARGS//\{rows\}/$ROWS}"
fi

echo "== import"
for attempt in 1 2 3 4; do  # the glTF import of Godot 4.3 sometimes crashes once (tests/run_all.sh, the same retry)
  timeout 240 "$GODOT" --headless --import --path . > "$OUT/_import.log" 2>&1 && break
  echo "import attempt $attempt crashed, retrying"; rm -rf .godot
  [ "$attempt" = 4 ] && { tail -n 20 "$OUT/_import.log"; exit 2; }
done

echo "== $ID: $SCRIPT -- $ARGS (timeout $TMO s, $ROLE)"
START=$(date +%s)
# shellcheck disable=SC2086  # ARGS holds several key=value words, as run_all.sh passes them
timeout "$TMO" "$GODOT" --headless --fixed-fps 60 --path . --script "$SCRIPT" -- $ARGS > "$OUT/$ID.log" 2>&1
RC=$?
echo "$RC $ID" >> "$OUT/_exit.txt"
echo "== $ID ended with $RC after $(( $(date +%s) - START )) s"
grep -E "^(FAIL|RESULT|SKIP|SHARD |INFO  ci shards)" "$OUT/$ID.log" | tail -n 40

if [ "$ROLE" = part ]; then
  [ "$RC" = 124 ] && { echo "== $ID: timed out after $TMO s"; exit 1; }
  N=$(grep -cE "$EXPECT" "$OUT/$ID.log")
  echo "== $ID: $N of $COUNT expected rows ($EXPECT)"
  [ "$N" -ge "$COUNT" ] || exit 1
  exit 0
fi
mkdir -p "$OUT/reports"
python3 tests/report.py "$OUT" "$OUT/reports"
