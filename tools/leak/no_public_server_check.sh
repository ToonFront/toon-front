#!/usr/bin/env bash
# No tool reaches the public server (lane websoak, 2026-11-27; main's ruling 2). The door is the main scene and it
# sends a wake ping to FrontConfig.server_url() the moment it shows; with no ?server=, no offline=1 and no
# TF_NO_PUBLIC_SERVER that is the project setting front/server_url: the hosted match server. So any tool that opens the
# game (a page of a web build, or a native run of the main scene) can wake and join the live server without saying so.
#
# This check never touches the live server. It makes a CANARY copy of the tree whose front/server_url is a listener on
# 127.0.0.1 (this script's own), builds that copy for the web, runs each tool against it the way the tool is used, and
# counts the connections the listener got: a tool must make 0. Two controls must make at least 1 (a native run of the
# main scene and a page, both with nothing that turns the public server off), or the check is blind and exits 1.
# It also reads the tools: every script that starts Chrome carries --host-resolver-rules "MAP * ~NOTFOUND" (the page
# can resolve only this machine), which is the second lock, not the first.
#
#   usage (from the lane root, through the slot gate; needs an imported staged copy, tools/leak/web_soak_build.sh makes one):
#     tools/leak/no_public_server_check.sh [staged src = .runs/websoak/src] [--rebuild] [--only a,b]
#   The canary copy and its web build live in .runs/canary (built once, about 3 minutes; --rebuild makes them again).
#   exit 0 = every tool made 0 connections and both controls made some; 3 = a tool reached the address; 1 = blind or no build
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
staged=".runs/websoak/src"; rebuild=0; only=""
while [ $# -gt 0 ]; do case "$1" in --rebuild) rebuild=1 ;; --only) only=",$2,"; shift ;; *) staged="$1" ;; esac; shift; done
[ -d "$staged/.godot" ] || { echo "no_public_server_check.sh: $staged is not an imported copy (run tools/leak/web_soak_build.sh)" >&2; exit 1; }
godot="${GODOT:-godot}"
port="${CANARY_PORT:-9699}"
can="$PWD/.runs/canary"; src="$can/src"; web="$src/build_web"; logs="$can/logs"; hits="$can/hits.log"
mkdir -p "$src" "$logs"

# ---- the canary copy: the staged copy's import cache, this tree's files, the public server = our listener
rsync -a --exclude build_web --exclude build --exclude soak "$staged/" "$src/"
rsync -a --exclude .runs --exclude .git --exclude build --exclude build_web ./ "$src/"
sed -i "s|^front/server_url=.*|front/server_url=\"ws://127.0.0.1:$port\"|" "$src/project.godot"
grep -q "^front/server_url=\"ws://127.0.0.1:$port\"" "$src/project.godot" || { echo "no_public_server_check.sh: the canary address was not set" >&2; exit 1; }
if [ "$rebuild" = 1 ] || [ ! -s "$web/index.wasm" ] || ! grep -qx "$port" "$can/web_port" 2>/dev/null; then
  gate_l=0; grep -q '^const GATE_L := true' "$src/scripts/front/front_config.gd" && gate_l=1
  (cd "$src" && "$godot" --headless --import --path . >/dev/null 2>&1; TF_GATE_L=$gate_l bash tools/web_build.sh) > "$logs/build.log" 2>&1
  [ -s "$web/index.wasm" ] || { echo "no_public_server_check.sh: the canary web build failed (see $logs/build.log)" >&2; exit 1; }
  echo "$port" > "$can/web_port"
fi

# ---- the listener: one line a connection
: > "$hits"
node -e 'const net = require("net"), fs = require("fs");
  net.createServer((s) => { fs.appendFileSync(process.argv[2], Date.now() + " " + s.remoteAddress + "\n"); s.on("error", () => {}); s.end(); })
    .listen(Number(process.argv[1]), "127.0.0.1");' "$port" "$hits" &
cpid=$!
trap 'kill $cpid 2>/dev/null' EXIT
for i in $(seq 1 40); do ss -ltn 2>/dev/null | grep -q "127.0.0.1:$port " && break; sleep 0.25; done
ss -ltn | grep -q "127.0.0.1:$port " || { echo "no_public_server_check.sh: no listener on $port" >&2; exit 1; }

fail=0; blind=0
# probe <name> <want: 0 | 1 (a control)> <a line the log must have, as proof the tool ran ('' = none)> <seconds> <command...>
probe() {
  local name="$1" want="$2" proof="$3" secs="$4"; shift 4
  [ -n "$only" ] && [ "${only#*,$name,}" = "$only" ] && [ "$want" = 0 ] && return 0
  local before after n ran="ran"
  before=$(wc -l < "$hits")
  env -u TF_NO_PUBLIC_SERVER timeout "$secs" "$@" > "$logs/$name.log" 2>&1; local rc=$?
  sleep 1
  after=$(wc -l < "$hits"); n=$((after - before))
  if [ -n "$proof" ] && ! grep -qE "$proof" "$logs/$name.log"; then ran="NOT PROVEN to run: no '$proof' in $logs/$name.log"; fi
  if [ "$want" = 1 ]; then
    if [ "$n" -ge 1 ]; then echo "PASS  control $name: $n connections to the canary (the check can see a tool that reaches the public server)"
    else echo "FAIL  control $name: 0 connections to the canary: the check is blind (rc $rc, $logs/$name.log)"; blind=1; fi
  elif [ "$ran" != "ran" ]; then echo "FAIL  $name: $ran (rc $rc, $n connections)"; blind=1
  elif [ "$n" -eq 0 ]; then echo "PASS  $name: 0 connections to the public server's address (rc $rc)"
  else echo "FAIL  $name: $n connections to the public server's address (rc $rc, $logs/$name.log)"; fail=1; fi
}
smoke_port=$((9700 + 20 * ${TF_SLOT:-0} + 19))

# ---- controls: nothing turns the public server off
probe native_main_scene 1 '' 120 "$godot" --headless --path "$src" --quit-after 600
probe web_page_plain 1 '' 120 node tools/web/frame_time.mjs --dir "$web" --query offline=0 --warmup 4 --seconds 3 --out "$logs/control.json"

# ---- native tools
probe check_sh 0 '' 300 bash "$src/tools/check.sh"
probe suite_front_door 0 '^(PASS|FAIL|ok|not ok|TOTAL)' 240 "$godot" --headless --fixed-fps 60 --path "$src" --script tests/suites/front_door.gd
probe suite_phone_online 0 '^(PASS|FAIL|ok|not ok|TOTAL)' 240 "$godot" --headless --fixed-fps 60 --path "$src" --script tests/suites/phone_online.gd
probe snapshot_party 0 '' 120 "$godot" --headless --path "$src" --script tools/snapshot_party.gd

# ---- web tools, each as it is used (short)
probe frame_time_door 0 '"first_frame' 150 node tools/web/frame_time.mjs --dir "$web" --warmup 4 --seconds 3 --out "$logs/ft_door.json"
probe frame_time_play 0 '"first_frame' 180 node tools/web/frame_time.mjs --dir "$web" --play --play-wait 30 --warmup 2 --seconds 4 --out "$logs/ft_play.json"
probe phone_gate 0 'phone_gate' 240 env PHONE_GATE_SECONDS=6 PHONE_GATE_OUT="$logs/phone_gate" bash tools/web/phone_gate.sh "$web"
probe packs_smoke 0 '' 240 node tools/web/packs_smoke.mjs --dir "$web" --out "$logs/packs_smoke" --settle 3
probe map_web_smoke 0 '' 150 node tools/map_kit/web_smoke.mjs "$web" "$logs/web_smoke.png" 25 "$smoke_port"
probe web_soak_offline 0 'WEBSOAK|never showed|web_soak' 150 node tools/leak/web_soak.mjs --dir "$web" --minutes 0.5 --out "$logs/web_soak.json"

# ---- the second lock, read from the tools: Chrome can resolve only this machine
for f in $(grep -rlE "remote-debugging-port" tools tests --include=*.mjs --include=*.sh --include=*.py --include=*.gd 2>/dev/null | grep -v no_public_server_check.sh); do
  if grep -qE "host-resolver-rules=.?MAP .*~NOTFOUND" "$f"; then echo "PASS  $f: Chrome resolves only 127.0.0.1 and localhost"
  else echo "FAIL  $f: starts Chrome without --host-resolver-rules \"MAP * ~NOTFOUND\""; fail=1; fi
done
# every page address a shell tool builds names its server
for f in tools/net_web_check.sh; do
  bad=$(grep -nE '^page ' "$f" | grep -vcE 'server=wss?://(127\.0\.0\.1|localhost|lanhost\.test)' || true)
  [ "$bad" = 0 ] && echo "PASS  $f: every page carries ?server= on this machine" || { echo "FAIL  $f: $bad pages with no local ?server="; fail=1; }
done

echo "NOPUBLIC canary=ws://127.0.0.1:$port hits=$(wc -l < "$hits") fail=$fail blind=$blind logs=$logs"
[ "$blind" = 1 ] && exit 1
[ "$fail" = 1 ] && exit 3
exit 0
