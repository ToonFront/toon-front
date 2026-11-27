#!/bin/bash
# The comeback wagon's arc runs (D22, feature escort): seeded sim_match children on each map of the rotation, two at a time,
# for tests/suites/wagon_sim.gd to judge. Run it through the slot gate from the tree to test (one slot, 2 Godot at once):
#   tools/wagon_arc.sh <out.log> <first seed> <last seed> [arms]
#   arms: a list of scenario:wagon (default "human:on bots:on bots:off")
# Each child's output is filtered to its MATCH and WAGON lines, after a "RUN scenario wagon map seed" line.
set -u
out="$1"; first="$2"; last="$3"; arms="${4:-human:on bots:on bots:off}"
godot="${GODOT:-godot}"
maps="cove lighthouse fog_harbour"
jobs=$(mktemp -p "${TMPDIR:-.}" wagon_jobs.XXXX)
for s in $(seq "$first" "$last"); do for m in $maps; do for a in $arms; do echo "${a%%:*} ${a##*:} $m $s"; done; done; done > "$jobs"
: > "$out"
one() { # scenario wagon map seed
  local res
  res=$(timeout 1500 "$godot" --headless --fixed-fps 60 --path . --script res://tests/suites/sim_match.gd -- seed=$4 scenario=$1 map=$3 wagon=$2 2>&1 | grep -E '^(MATCH|WAGON) ')
  { flock 9; printf 'RUN %s %s %s %s\n%s\n' "$1" "$2" "$3" "$4" "$res" >> "$OUT"; } 9>>"$OUT.lock"
}
export -f one; export godot OUT="$out"
xargs -P 2 -L 1 bash -c 'one "$@"' _ < "$jobs"
rm -f "$jobs" "$out.lock"
echo "EXIT 0" >> "$out"
