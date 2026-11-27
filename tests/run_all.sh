#!/usr/bin/env bash
# Toon Front test runner: one command, every suite, one verdict.
#
#   GODOT=/path/to/godot-4.3 tests/run_all.sh [--only a,b] [--seeds N] [--quick] [--keep] [-j N] [--skin NAME] [--map ID]
#
#   --only a,b   run just these suites (names from tests/suites/, or "acceptance")
#   --seeds N    number of full-match simulations (default 6; --quick = 2)
#   --quick      skip the slow work (2 sims, shorter perf run, the drop-ins marked "slow")
#   --keep       keep the scratch copy and logs, and print their path
#   -j N         parallel jobs (default: half the cores)
#   --skin NAME  run with one character model for everyone, in the scratch copy only:
#                robot = hide all of assets/characters (the fallback skin: the game must play and pass without them);
#                a folder under assets/characters (marine, smuggler) = hide its siblings, so both teams wear that model
#   --scenario S the seeded sims' scenario: bots (default, a fair 5 v 5) or human (the offline setup: the player's seat
#                an Easy bot among Normal bots; tests/suites/sim_match.gd)
#   --map ID     play the map suites (map_terrain, sim_match, determinism, perf) on this map (default: cove, the
#                first of scripts/map_registry.gd). static_lint and map_defs check every map whatever this says; the
#                other suites use the Cove's walls and spots as their fixtures and always run on the Cove.
#
# It copies the project to a scratch directory, imports it there (the real tree never gets a
# .godot folder from a test run), runs the suites in parallel, runs the perf suite alone
# (parallel load would skew its timings), then tests/report.py reads the logs.
# Exit code: 0 = all green, 1 = a check failed, an engine error was logged, or a suite crashed.
set -u
export TF_NO_PUBLIC_SERVER=1 # gate L: no suite, nor a process one starts, reads the public server (FrontConfig.public_server)
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# GODOT may be a path or a bare command name (GODOT=godot); either way resolve it to an executable
GODOT="${GODOT:-godot}"
[ -x "$GODOT" ] || GODOT="$(command -v "$GODOT" 2>/dev/null || true)"
[ -n "$GODOT" ] && [ -x "$GODOT" ] || { echo "Set GODOT to a Godot 4.3 binary (https://github.com/godotengine/godot/releases/tag/4.3-stable)"; exit 2; }

ONLY=""; SEEDS=6; SCENARIO=bots; QUICK=0; KEEP=0; SKIN=""; MAP=""; JOBS=$(( $(nproc) / 2 )); [ "$JOBS" -lt 1 ] && JOBS=1
while [ $# -gt 0 ]; do
  case "$1" in
    --only) ONLY="$2"; shift 2;;
    --seeds) SEEDS="$2"; shift 2;;
    --quick) QUICK=1; SEEDS=2; shift;;
    --keep) KEEP=1; shift;;
    --skin) SKIN="$2"; shift 2;;
    --map) MAP="$2"; shift 2;;
    --scenario) SCENARIO="$2"; shift 2;;
    -j) JOBS="$2"; shift 2;;
    *) echo "unknown option $1"; exit 2;;
  esac
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/toonfront-tests.XXXXXX")"
LOGS="$WORK/logs"; mkdir -p "$LOGS"
cp -r "$ROOT/project.godot" "$ROOT/scenes" "$ROOT/scripts" "$ROOT/shaders" "$ROOT/data" "$ROOT/assets" "$ROOT/tests" "$WORK/"
# the tool scripts are entry points (static_lint counts them as users of a script): only their .gd, never tools/*/build
(cd "$ROOT" && find tools -name '*.gd' -not -path '*/build/*' -exec cp --parents {} "$WORK/" \;)
# the webrtc-native extension, where tools/fetch_webrtc.sh installed it (untracked; without it: WebSocket only)
[ -f "$ROOT/addons/webrtc_native/webrtc_native.gdextension" ] && mkdir -p "$WORK/addons" && cp -r "$ROOT/addons/webrtc_native" "$WORK/addons/"
cd "$WORK" || exit 2
if [ "$SKIN" = "robot" ]; then
  rm -rf "$WORK/assets/characters"
  echo "== skin: robot (every character model is hidden for this run)"
elif [ -n "$SKIN" ]; then
  [ -d "$WORK/assets/characters/$SKIN" ] || { echo "unknown skin $SKIN (robot, or one of: $(ls "$ROOT/assets/characters" | tr '\n' ' '))"; rm -rf "$WORK"; exit 2; }
  find "$WORK/assets/characters" -mindepth 1 -maxdepth 1 ! -name "$SKIN" -exec rm -rf {} +
  echo "== skin: $SKIN (the other character models are hidden for this run)"
fi
# the private asset files (data/private_assets.txt): without them the suites that need them print SKIP lines
PRIV_ALL=$(grep -cv '^#\|^[[:space:]]*$' data/private_assets.txt 2>/dev/null || echo 0)
PRIV_GONE=$(grep -v '^#' data/private_assets.txt 2>/dev/null | while read -r _ p; do [ -n "$p" ] && [ ! -f "$p" ] && echo "$p"; done | wc -l)
[ "$PRIV_GONE" -gt 0 ] && echo "== private assets: $PRIV_GONE of $PRIV_ALL missing (tools/fetch_assets.sh puts them in place); the checks that need them print SKIP lines"
echo "== import ($WORK)"
# Godot 4.3 sometimes segfaults (signal 11) while importing glTF models whose external texture is missing
# (seen when assets/models/Textures/colormap.png was absent). A fresh import after the crash worked, so retry.
for attempt in 1 2 3 4; do
  timeout 240 "$GODOT" --headless --import --path . > "$LOGS/_import.log" 2>&1 && break
  echo "import attempt $attempt crashed (known flaky glTF import), retrying"
  rm -rf .godot
  [ "$attempt" = 4 ] && { echo "import failed 4 times:"; tail -20 "$LOGS/_import.log"; exit 2; }
done

# name|extra args|log name|wall timeout seconds
JOBLIST="$WORK/jobs.txt"; : > "$JOBLIST"
SERIAL="$WORK/serial.txt"; : > "$SERIAL"
want() { [ -z "$ONLY" ] || [[ ",$ONLY," == *",$1,"* ]]; }
for s in unit_health unit_weapons unit_capture unit_game_manager unit_character ai_bots ui_hud input_player combat_feedback feel match_flow static_lint kit_pieces map_terrain map_defs touch_assist flinch_footsteps minimap_ambience telemetry_consent net_unit commander access; do
  want "$s" && echo "$s||$s|300" >> "$JOBLIST"
done
want balance && echo "balance||balance|650" >> "$JOBLIST" # 300 live duels: ~375 s under load (w2 P6), its own hang guard 600 s
want combat_feel && echo "combat_feel||combat_feel|400" >> "$JOBLIST" # first-round accuracy, TTK rules, damage lint, arc, puff, kill marker
for s in fairness net_cheat; do want "$s" && echo "$s||$s|300" >> "$JOBLIST"; done # feature fairness: R1/R2 and the server's checks
want acceptance && echo "ACCEPT||acceptance|300" >> "$JOBLIST"
want telemetry_events && echo "telemetry_events||telemetry_events|400" >> "$JOBLIST" # the statistics' events, counts and vote
# the bot contract (B1 reaction floor: 1,000 acquisitions a tier and a live match each, about 3 min of sim)
want bot_contract && echo "bot_contract||bot_contract|700" >> "$JOBLIST"
want replay && echo "replay||replay|400" >> "$JOBLIST"
for s in names provenance; do want "$s" && export TOON_FRONT_ROOT="$ROOT" && echo "$s||$s|120" >> "$JOBLIST"; done # they read the source tree (PLAY.md, the page shell)
want device_class && echo "device_class||device_class|120" >> "$JOBLIST"
# drop-ins: a feature registers its suites in its own file tests/suites.d/<feature>.list, one "suite|timeout_s" a line
# ("#" starts a comment). Parallel lanes add a file here instead of editing this script, so their merges do not collide.
for f in "$ROOT"/tests/suites.d/*.list; do
  [ -f "$f" ] || continue
  # an optional third field "slow" ("suite|timeout_s|slow") keeps the suite out of --quick unless --only names it
  while IFS="|" read -r s t slow; do s="${s%%#*}"; s="${s// /}"; slow="${slow%%#*}"; slow="${slow//[[:space:]]/}"
    [ -n "$s" ] && want "$s" || continue
    [ "$slow" = slow ] && [ "$QUICK" = 1 ] && [ -z "$ONLY" ] && { echo "== slow, not in --quick: $s"; continue; }
    echo "$s||$s|${t:-300}" >> "$JOBLIST"; done < "$f"
done
want safety && { cp -r "$ROOT/tools/web" "$ROOT/tools/web_build.sh" "$WORK/tools/"; echo "safety||safety|420" >> "$JOBLIST"; } # names, report, removal, mute, footer (scripts/safety/)
want web_packs && mkdir -p "$WORK/tools/web" && cp "$ROOT/tools/web/packs.json" "$WORK/tools/web/" && cp "$ROOT/export_presets.cfg" "$WORK/" # the web build's pack rules (feature webload)
want front_wake && cp "$ROOT/export_presets.cfg" "$ROOT/NET.md" "$ROOT/PLAY.md" "$WORK/" # gate L: the setting's docs and the PWA preset (feature gatel)
M=""; [ -n "$MAP" ] && M="map=$MAP" && echo "== map: $MAP (map_terrain, sim_match, determinism, perf)"
[ -n "$MAP" ] && sed -i "s/^map_terrain||map_terrain|/map_terrain|$M|map_terrain|/" "$JOBLIST"
if want sim_match; then
  for i in $(seq 1 "$SEEDS"); do echo "sim_match|seed=$i scenario=$SCENARIO $M|sim_match_${SCENARIO}_$i|600" >> "$JOBLIST"; done
  echo "sim_match|seed=101 scenario=afk $M|sim_match_afk_1|600" >> "$JOBLIST"
fi
want determinism && echo "determinism|$M|determinism|400" >> "$JOBLIST"
want perf && echo "perf|quick=$QUICK $M|perf|400" >> "$SERIAL"
# netcode with real processes (a server and clients on localhost, ports 9080-9099): alone, they measure CPU and time
want net_session && echo "net_session||net_session|240" >> "$SERIAL"
want net_lag && echo "net_lag||net_lag|260" >> "$SERIAL"
want net_rtc && echo "net_rtc||net_rtc|200" >> "$SERIAL"
want net_tls && echo "net_tls||net_tls|160" >> "$SERIAL"
# a whole server match at full speed, then eight humans in real time (about 75 s): not in --quick unless asked by name
want net_cost && { [ "$QUICK" = 0 ] || [ -n "$ONLY" ]; } && echo "net_cost||net_cost|360" >> "$SERIAL"
# check B of the commander: 48 whole bot matches, one side commanded (4 processes at a time, about 40 minutes; the bar
# and its false-fail line: tests/suites/commander.gd): not in --quick unless asked by name
want commander && { [ "$QUICK" = 0 ] || [ -n "$ONLY" ]; } && echo "commander|check=b seeds=24|commander_b|4200" >> "$SERIAL"
# with WebRTC installed net_lag runs on it; the same line on the WebSocket is measured too
[ -d "$WORK/addons/webrtc_native" ] && want net_lag && echo "net_lag|transport=ws|net_lag_ws|260" >> "$SERIAL"

run_job() {
  IFS='|' read -r name args log tmo <<< "$1"
  local script="tests/suites/$name.gd"
  [ "$name" = "ACCEPT" ] && script="tests/acceptance.gd"
  timeout "$tmo" "$GODOT" --headless --fixed-fps 60 --path . --script "$script" -- $args > "$LOGS/$log.log" 2>&1
  echo "$? $log" >> "$LOGS/_exit.txt"
}
export -f run_job; export GODOT LOGS

echo "== suites ($JOBS parallel)"
START=$(date +%s)
xargs -P "$JOBS" --process-slot-var=TF_JOB -I{} bash -c 'run_job "$1"' _ {} < "$JOBLIST"
if [ -s "$SERIAL" ]; then
  echo "== serial (perf, net, commander matches)"
  while read -r line; do run_job "$line"; done < "$SERIAL"
fi
echo "== done in $(( $(date +%s) - START )) s"

python3 "$ROOT/tests/report.py" "$LOGS" "$ROOT/tests/reports"
CODE=$?
[ "$KEEP" = 1 ] && echo "kept: $WORK" || rm -rf "$WORK"
exit $CODE
