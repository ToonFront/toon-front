#!/usr/bin/env bash
# Lane rolecheck: plays a list of bot matches (tools/rolecheck/tool_sim.gd), 2 at a time inside one slot of the gate,
# CHUNK jobs a slot (then the slot goes back to the queue: first come, first served for the other lanes).
#   tools/rolecheck/batch.sh <jobs file: "map seed off" a line> <out dir> [chunk]
# Run it from a frozen snapshot of the lane (.runs/snap); two drivers at once use the lane's two slots.
# A job whose log already holds its end line (TOOLS; CHARGE when RC_SIM is moment_sim.gd, lane moments) is skipped (a batch can be started again after a stop).
# TIMING WINDOW (LANES.md, 2026-12-01): while the work folder's .window exists no part starts; a part in flight when
# the file appears is stopped at once (only this driver's own descendant PIDs), its half-played logs are deleted, and
# the part is played again after the file is gone. A refused part (_slot.sh rc 3) is retried the same way.
set -u
export TF_NO_PUBLIC_SERVER=1
JOBS="$1"; OUT="$2"; CHUNK="${3:-8}"
case "${RC_SIM:-}" in *moment_sim*) MARK="${RC_MARK:-CHARGE}" ;; *) MARK="${RC_MARK:-TOOLS}" ;; esac; export RC_SIM
LANES="${TF_LANES:-$(dirname "${PWD%%/.runs/*}")}" # the folder that holds the lanes: run from <lanes>/<lane> or <lanes>/<lane>/.runs/snap
WIN="${RC_WIN:-$LANES/.window}"; HOLD="$LANES/.hold"; SLOT="${RC_SLOT:-$LANES/_slot.sh}"
mkdir -p "$OUT" "$PWD/.runs"
todo="$(mktemp -p "$PWD/.runs" todo.XXXX)"

left() { # the jobs of a list whose log has no $MARK line yet
  while read -r map seed off; do
    [ -z "$map" ] && continue
    grep -q "^$MARK " "$OUT/${map}_${seed}_${off}.log" 2>/dev/null || echo "$map $seed $off"
  done < "$1"
}
kids() { local c; for c in $(ps -o pid= --ppid "$1" 2>/dev/null); do kids "$c"; done; echo "$1"; }
blocked() { [ -e "$WIN" ] || [ -e "$HOLD" ]; }

left "$JOBS" > "$todo"
echo "batch: $(wc -l < "$todo") jobs to play, $CHUNK a slot"
split -l "$CHUNK" "$todo" "$todo.part."
for part in "$todo".part.*; do
  while :; do
    left "$part" > "$part.now"
    [ -s "$part.now" ] || break
    while blocked; do sleep 15; done
    "$SLOT" bash tools/rolecheck/worker.sh "$part.now" "$OUT" &
    pid=$!; stopped=0
    echo "part $(basename "$part") driver $$ slot pid $pid ($(wc -l < "$part.now") jobs) $(date +%T)"
    while kill -0 "$pid" 2>/dev/null; do
      if blocked; then
        pids=$(kids "$pid"); kill -STOP $pids 2>/dev/null
        pids="$pids $(kids "$pid")"; kill -TERM $pids 2>/dev/null; kill -CONT $pids 2>/dev/null
        stopped=1; echo "WINDOW: stopped own PIDs $(echo $pids | tr '\n' ' ') $(date +%T)"
        break
      fi
      sleep 5
    done
    wait "$pid"; rc=$?
    if [ "$stopped" = 1 ] || [ "$rc" = 3 ]; then
      while read -r map seed off; do # a half-played log of this part is not a result
        log="$OUT/${map}_${seed}_${off}.log"
        [ -e "$log" ] && ! grep -q "^$MARK " "$log" && rm -f "$log"
      done < "$part.now"
      echo "part paused (rc=$rc stopped=$stopped); waiting for the window to close $(date +%T)"
      sleep 15
      continue
    fi
    break
  done
done
rm -f "$todo" "$todo".part.*
echo "batch done: $(grep -l "^$MARK " "$OUT"/*.log 2>/dev/null | wc -l) logs with $MARK in $OUT"
