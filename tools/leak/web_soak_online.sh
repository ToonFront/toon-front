#!/usr/bin/env bash
# The online web soak (feature leaks, 2026-11-25): a native match server from the soak build's staged copy, then
# tools/leak/web_soak.mjs against it, then the server stops. One slot holds both (one Godot, one Chrome).
#   usage (from the lane root, through the slot gate):
#     tools/leak/web_soak_online.sh <staged src> <web_soak.mjs args, without --server>
#   The server listens on 127.0.0.1:9700 + 20 * TF_SLOT + 18 (the lane's server_soak block, one port past it), plays
#   bot matches with soak=1 (each ends at --cap seconds; every match on --map, so the frame-time bar compares like with like) and writes its stats rows to <out>.server.jsonl.
set -u
src="$(realpath "$1")"; shift
out=""; prev=""; cap=150; map=cove
for a in "$@"; do [ "$prev" = "--out" ] && out="$a"; [ "$prev" = "--cap" ] && cap="$a"; [ "$prev" = "--map" ] && map="$a"; prev="$a"; done
export TF_NO_PUBLIC_SERVER=1 # never the hosted server
port=$((9700 + 20 * ${TF_SLOT:-0} + 18))
log="${out:-.runs/web_online}.server.log"
godot --headless --path "$src" -- server port=$port bind=127.0.0.1 transport=ws connect_limit=0 stats_log=10 rotate=0 map=$map \
  soak=1 cap_s=$cap difficulty=normal report="$(realpath -m "${out:-.runs/web_online}").server.jsonl" > "$log" 2>&1 &
spid=$!
for i in $(seq 1 240); do
  ss -ltn 2>/dev/null | grep -q "127.0.0.1:$port " && break
  kill -0 $spid 2>/dev/null || { echo "web_soak_online.sh: the server died (see $log)"; exit 1; }
  sleep 0.5
done
ss -ltn | grep -q "127.0.0.1:$port " || { echo "web_soak_online.sh: no server on $port after 120 s"; kill $spid; exit 1; }
node tools/leak/web_soak.mjs --server "ws://127.0.0.1:$port" "$@"; rc=$?
kill $spid 2>/dev/null; wait $spid 2>/dev/null
# a server that went to the door played offline and dropped the page: the run is no evidence
grep -q '^\[leaksoak\] phase=door' "$log" && { echo "web_soak_online.sh: the server left its room for the door (see $log)"; rc=5; }
exit $rc
