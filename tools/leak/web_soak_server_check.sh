#!/usr/bin/env bash
# The online web soak's server side, alone (feature leaks, 2026-11-26): a native server from a soak build's staged copy
# with soak=1 and a short cap_s, no client, for SECONDS. The LeakSoak driver must end each match in the net room and
# let the room rotate: at least 3 "[net server] match N" lines, and never "[leaksoak] phase=door" (the client's steps
# once sent the server to the door 8 s after each match, where it played offline matches and dropped its clients).
#   usage (from the lane root, through the slot gate):
#     tools/leak/web_soak_server_check.sh <staged src> [seconds=90]
#   exit 0 pass, 3 fail, 1 no server
set -u
src="$(realpath "$1")"; secs="${2:-90}"
port=$((9700 + 20 * ${TF_SLOT:-0} + 19))
log="$(mktemp -p "${TMPDIR:-.runs}" srvcheck.XXXX.log)"
timeout "$secs" godot --headless --path "$src" -- server port=$port bind=127.0.0.1 transport=ws connect_limit=0 rotate=1 \
  soak=1 cap_s=10 difficulty=normal > "$log" 2>&1
matches=$(grep -c '\[net server\] match [0-9]' "$log"); doors=$(grep -c '^\[leaksoak\] phase=door' "$log")
echo "web_soak_server_check: $matches net matches, $doors door phases in ${secs} s (log $log)"
[ "$matches" -gt 0 ] || { echo "FAIL  the server never started a match"; exit 1; }
if [ "$matches" -ge 3 ] && [ "$doors" -eq 0 ]; then echo "PASS  the server's matches end in its room and the room rotates"; exit 0; fi
echo "FAIL  the server left its room (door phases $doors) or did not rotate (matches $matches, want >= 3)"; exit 3
