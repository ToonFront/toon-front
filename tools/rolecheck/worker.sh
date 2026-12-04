#!/usr/bin/env bash
# One slot's share of a batch (tools/rolecheck/batch.sh): its jobs, 2 Godot processes at a time. RC_SIM picks the sim
# (lane moments: RC_SIM=tools/rolecheck/moment_sim.gd; batch.sh then waits for its CHARGE line).
set -u
export TF_NO_PUBLIC_SERVER=1
PART="$1"; OUT="$2"
xargs -P 2 -L 1 bash -c 'off="$2"; a=""; [ "$off" != "none" ] && a="off=$off"; timeout 1600 godot --headless --fixed-fps 60 --path . --script ${RC_SIM:-tools/rolecheck/tool_sim.gd} -- map=$0 seed=$1 $a > "'"$OUT"'/$0_$1_$2.log" 2>&1; echo "rc=$?" >> "'"$OUT"'/$0_$1_$2.log"' < "$PART"
