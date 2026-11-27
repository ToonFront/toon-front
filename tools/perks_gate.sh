#!/usr/bin/env bash
# The perk checks that need whole matches (GAME_DESIGN 6): many seeded bot matches, then tools/perks_gate.py judges.
# Run it through the slot gate, from the project root:
#   tools/perks_gate.sh --seeds 1-300 --arms blue,red [-j 2] [--tag gate] [--lean 1]
#
#   --seeds A-B   the seeds (inclusive); every arm plays every seed, seed by seed, so a run cut short keeps its pairs
#   --arms a,b    natural (both crews level by XP), blue / red (that crew held one level ahead), off (no levels)
#   --tag NAME    the logs go to .runs/perks_gate/NAME/ (one log a match; a match whose log holds its result is
#                 not played again, so a run can be resumed)
#   -j N          matches at a time (the run rules: 2)
#   --lean 0|1    1 (default): the parts nobody watches stop, as on the match server
# Like tests/run_all.sh it plays a scratch copy of the project (the real tree never gets a .godot folder).
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
[ -x "$GODOT" ] || GODOT="$(command -v "$GODOT" 2>/dev/null || true)"
[ -n "$GODOT" ] && [ -x "$GODOT" ] || { echo "Set GODOT to a Godot 4.3 binary"; exit 2; }

SEEDS="1-20"; ARMS="blue,red"; JOBS=2; TAG="pilot"; LEAN=1
while [ $# -gt 0 ]; do
  case "$1" in
    --seeds) SEEDS="$2"; shift 2;;
    --arms) ARMS="$2"; shift 2;;
    --tag) TAG="$2"; shift 2;;
    --lean) LEAN="$2"; shift 2;;
    -j) JOBS="$2"; shift 2;;
    *) echo "unknown option $1"; exit 2;;
  esac
done
[ "$JOBS" -le 2 ] || { echo "-j $JOBS: the run rules allow 2 at most"; exit 2; }
OUT="$ROOT/.runs/perks_gate/$TAG"; mkdir -p "$OUT"
FIRST="${SEEDS%-*}"; LAST="${SEEDS#*-}"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/perks-gate.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cp -r "$ROOT/project.godot" "$ROOT/scenes" "$ROOT/scripts" "$ROOT/shaders" "$ROOT/data" "$ROOT/assets" "$ROOT/tests" "$WORK/"
(cd "$ROOT" && find tools -name '*.gd' -not -path '*/build/*' -exec cp --parents {} "$WORK/" \;)
cd "$WORK" || exit 2
for attempt in 1 2 3 4; do
  timeout 240 "$GODOT" --headless --import --path . > "$OUT/_import.log" 2>&1 && break
  rm -rf .godot
  [ "$attempt" = 4 ] && { echo "import failed 4 times"; tail -20 "$OUT/_import.log"; exit 2; }
done
# a resumed run must play the same perk table and XP rules as the matches already on disk
FP="$(python3 "$ROOT/tools/perks_gate.py" --fingerprint "$WORK")"
if [ -f "$OUT/_fingerprint.txt" ] && [ "$(cat "$OUT/_fingerprint.txt")" != "$FP" ]; then
  echo "the perk table or the XP rules changed since $OUT was started: use a new --tag"; exit 2
fi
echo "$FP" > "$OUT/_fingerprint.txt"
[ -f "$OUT/_commit.txt" ] || { git -C "$ROOT" rev-parse --short HEAD > "$OUT/_commit.txt"; git -C "$ROOT" status --porcelain >> "$OUT/_commit.txt"; } 2>/dev/null

JOBLIST="$WORK/jobs.txt"; : > "$JOBLIST"
for s in $(seq "$FIRST" "$LAST"); do
  for arm in ${ARMS//,/ }; do
    grep -q '^PERKMATCH ' "$OUT/${arm}_$s.log" 2>/dev/null || echo "$s $arm" >> "$JOBLIST"
  done
done
echo "== $(wc -l < "$JOBLIST") matches to play ($JOBS at a time), logs in $OUT"
play() {
  read -r s arm <<< "$1"
  timeout 1500 "$GODOT" --headless --fixed-fps 60 --path . --script tests/suites/perks_sim.gd -- seed="$s" arm="$arm" lean="$LEAN" > "$OUT/${arm}_$s.log" 2>&1
}
export -f play; export GODOT OUT LEAN
START=$(date +%s)
xargs -P "$JOBS" -I{} bash -c 'play "$1"' _ {} < "$JOBLIST"
echo "== played in $(( $(date +%s) - START )) s"
python3 "$ROOT/tools/perks_gate.py" "$OUT"
