#!/usr/bin/env bash
# Lane native: the spike study of lighthouse/spawn and fog_harbour/course (HANDOFF "Next (agent 4)"): per repeat the conditions
# a (base), b (scale 0.5), c (long rows) in the order a b c, 3 repeats, then the verdict of tools/native/spike_class.py.
# Needs the GPU window of main (.window naming native); stops before a run when .hold exists, the window names another lane, or its time is over.
#   tools/native/spike_study.sh OUTDIR      (about 11 min; writes OUTDIR/{a,b,c}_r{1,2,3}.json + .log, OUTDIR/verdict.txt)
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; cd "$ROOT" || exit 2
OUT=${1:?outdir}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
LANES=$(dirname "$ROOT"); W=$LANES/.window # the work folder is the parent of the working tree
ok_window() {
  [ -e "$LANES/.hold" ] && { echo "STOP: .hold exists"; return 1; }
  grep -q native "$W" 2>/dev/null || { echo "STOP: .window does not name native"; return 1; }
  local until; until=$(grep -oE '[0-9]{2}:[0-9]{2}' "$W" | head -1)
  [ -n "$until" ] && [ "$(date +%H:%M)" \> "$until" ] && { echo "STOP: window over ($until)"; return 1; }
  return 0
}
ONLY=lighthouse/spawn,fog_harbour/course
COMMON="maps=lighthouse,fog_harbour views=spawn trace=1 only=$ONLY"
ok_window || exit 3
# the classifier's GPU fail-first: a planted GPU load must be classed GPU (and prove the window draws)
tools/native/nft.sh maps=lighthouse views=spawn course=0 seconds=6 trace=1 plant=gpu out="$OUT/plant_gpu.json" > "$OUT/plant_gpu.log" 2>&1
echo "plant=gpu rc $?"
for rep in 1 2 3; do
  for cond in a b c; do
    ok_window || { echo "stopped before $cond r$rep"; break 2; }
    case $cond in
      a) EXTRA="seconds=6 course=20" ;;
      b) EXTRA="seconds=6 course=20 scale=0.5" ;;
      c) EXTRA="seconds=14 course=40" ;;
    esac
    tools/native/nft.sh $COMMON $EXTRA out="$OUT/${cond}_r$rep.json" > "$OUT/${cond}_r$rep.log" 2>&1
    echo "$cond r$rep rc $? $(date +%H:%M:%S)"
  done
done
python3 tools/native/spike_class.py --verdict "$OUT"/[abc]_r*.json | tee "$OUT/verdict.txt"
