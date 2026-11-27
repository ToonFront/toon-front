#!/usr/bin/env bash
# Prints the job lines tests/run_all.sh would run, without running Godot. It runs a copy of run_all.sh cut at its
# markers (ROOT=, WORK=, JOBLIST=, run_job()), so the list always follows the runner: its drop-ins (tests/suites.d),
# the "slow" flags, the --quick seeds and the serial lines. tests/ci/plan.py cuts the CI matrix from this output.
#
#   tests/ci/joblist.sh [run_all options: --quick, --only a,b, --seeds N, --scenario S]
#
# Output: "J name|args|log|timeout_s" for a parallel job, "S name|args|log|timeout_s" for a serial one.
set -u
TREE="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="$TREE/tests/run_all.sh"
for m in '^ROOT=' '^WORK=' '^JOBLIST=' '^run_job\(\)'; do
  [ "$(grep -cE "$m" "$SRC")" = 1 ] || { echo "joblist: $SRC has no single line matching $m: the cut would be wrong" >&2; exit 2; }
done
T="$(mktemp -d "${TMPDIR:-/tmp}/tf-joblist.XXXXXX")"
trap 'rm -rf "$T"' EXIT
W=$(grep -nE '^WORK=' "$SRC" | cut -d: -f1); J=$(grep -nE '^JOBLIST=' "$SRC" | cut -d: -f1); R=$(grep -nE '^run_job\(\)' "$SRC" | cut -d: -f1)
{
  sed -n "1,$((W - 1))p" "$SRC" | sed -E "s|^ROOT=.*|ROOT=\"$TREE\"|"
  echo 'WORK="$TF_JL_WORK"; LOGS="$WORK/logs"; mkdir -p "$LOGS" "$WORK/tools"; cd "$WORK" || exit 2'
  sed -n "${J},$((R - 1))p" "$SRC"
  echo 'sed "s/^/J /" "$JOBLIST"; sed "s/^/S /" "$SERIAL"; exit 0'
} > "$T/list.sh"
TF_JL_WORK="$T/work" GODOT=/bin/true bash "$T/list.sh" "$@" | grep -E '^[JS] '
exit "${PIPESTATUS[0]}"
