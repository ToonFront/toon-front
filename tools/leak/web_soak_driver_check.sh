#!/usr/bin/env bash
# The soak driver's match loop, native and fast (lane websoak, 2026-11-27): one client must play match after match.
# From a soak build's staged copy (tools/leak/web_soak_build.sh): a headless client with soak=1 and a short cap_s,
#   offline  via=mix: >= 4 matches in SECONDS, at least one by Stay (a match that follows results with no door) and one
#            by the door;
#   online   against a native server of the same copy (soak=1, ws, 127.0.0.1): >= 4 matches, none by the stall rescue.
# The old driver pressed PLAY online only before match 1: the client went Home after it and the soak had 1 match.
#   usage (from the lane root, through the slot gate):
#     tools/leak/web_soak_driver_check.sh <staged src> [seconds=120]
#   DRV_ONLINE_OPTS="door=1": the online client as the old soak page asked for it (no stay=1); with the old driver that
#   is the fail-first run: 1 match.
#   The online client gets server=ws://... beside connect=, as a page's ?server= gives it (NetBoot.parse): the old
#   driver read `online` from server= alone, so without it the old driver plays its offline loop and rejoins by the door.
#   exit 0 pass, 3 fail
set -u
src="$(realpath "$1")"; secs="${2:-120}"
export TF_NO_PUBLIC_SERVER=1 # never the hosted server
port=$((9700 + 20 * ${TF_SLOT:-0} + 17))
dir="${TMPDIR:-.runs}"; off="$dir/drvcheck_off.log"; on="$dir/drvcheck_on.log"; srv="$dir/drvcheck_srv.log"
fail=0
timeout "$secs" godot --headless --path "$src" -- soak=1 offline=1 cap_s=12 via=mix map=cove > "$off" 2>&1
m=$(grep -c '^\[leaksoak\] phase=match' "$off"); d=$(grep -c '^\[leaksoak\] phase=door n=[1-9]' "$off")
stay=$(grep '^\[leaksoak\] phase=' "$off" | awk '{print $2}' | tr '\n' ' ' | grep -o 'phase=results phase=match' | wc -l)
echo "offline: $m matches, $d doors after a match, $stay matches straight after results (Stay) in ${secs} s ($off)"
[ "$m" -ge 4 ] && [ "$d" -ge 1 ] && [ "$stay" -ge 1 ] && echo "PASS  offline: match after match, by Stay and by the door" || { echo "FAIL  offline: want >= 4 matches, >= 1 door, >= 1 Stay"; fail=1; }
godot --headless --path "$src" -- server port=$port bind=127.0.0.1 transport=ws connect_limit=0 rotate=0 map=cove soak=1 cap_s=12 difficulty=normal > "$srv" 2>&1 &
spid=$!
for i in $(seq 1 240); do ss -ltn 2>/dev/null | grep -q "127.0.0.1:$port " && break; kill -0 $spid 2>/dev/null || break; sleep 0.5; done
timeout "$secs" godot --headless --path "$src" -- soak=1 connect=ws://127.0.0.1:$port server=ws://127.0.0.1:$port transport=ws ${DRV_ONLINE_OPTS:-door=1 stay=1} cap_s=12 > "$on" 2>&1
kill $spid 2>/dev/null; wait $spid 2>/dev/null
m=$(grep -c '^\[leaksoak\] phase=match' "$on"); stall=$(grep -c '^\[leaksoak\] stalled' "$on"); sm=$(grep -c '\[net server\] match [0-9]' "$srv")
echo "online: client $m matches, $stall stall rescues; server $sm matches in ${secs} s ($on, $srv)"
[ "$m" -ge 4 ] && [ "$stall" -eq 0 ] && echo "PASS  online: the client stays for match after match" || { echo "FAIL  online: want >= 4 client matches and no stall"; fail=1; }
[ "$fail" -eq 0 ] && exit 0 || exit 3
