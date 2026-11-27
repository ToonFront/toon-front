#!/usr/bin/env bash
# The short web soak (lane websoak, 2026-11-27): one arm, under 6 minutes, to run after every merge.
# Desktop, offline, one map: four 60 s matches back to back in one headless Chrome tab (results -> door -> PLAY), with
# the bars of tools/leak/web_soak_bars.mjs: the level between matches (door to door, after a forced GC), the slope in
# a match, the frame time of the last match against match 2, and the AudioBuffers made after match 1.
#   usage (from the lane root, through the slot gate; build first with tools/leak/web_soak_build.sh):
#     tools/leak/web_soak_short.sh [soak build_web = .runs/websoak/src/build_web] [more web_soak.mjs options]
#   --plant js,gl,audio,nodes,slow as an extra option: the planted leaks; the run must then exit 3.
#   exit 0 = every bar passed; 3 = a bar failed; 1 = too few matches or no frame; 4 = the page crashed
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
dir="${1:-.runs/websoak/src/build_web}"; shift || true
[ -s "$dir/index.wasm" ] || { echo "web_soak_short.sh: no soak build in $dir (run tools/leak/web_soak_build.sh)" >&2; exit 1; }
mkdir -p .runs
# the runtime must carry the sample table's budget (Godot 4.3 never gives an AudioBuffer back): no browser, 1 s
node tools/leak/audio_evict_check.mjs "$dir/index.js" | grep -E "^FAIL|AUDIOEVICT" ; [ "${PIPESTATUS[0]}" = 0 ] || exit 3
exec node tools/leak/web_soak.mjs --dir "$dir" --minutes 5.6 --cap 60 --sample-s 5 --via door --map cove --min-matches 3 \
  --out "${WEB_SOAK_SHORT_OUT:-.runs/web_soak_short.json}" "$@"
