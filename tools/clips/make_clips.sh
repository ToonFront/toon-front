#!/usr/bin/env bash
# The clip factory: bot matches in, ready-to-post vertical and landscape clips out. It only makes files;
# posting them is a human's job.
#
#   tools/clips/make_clips.sh <n_matches> <out_dir> [--map <id>] [--top K] [--seed0 S] [-j N] [--keep-raw] [--reuse-recs]
#                             [--history <file>]
#   --reuse-recs  keep the recordings already in <out>/recs and skip step a (re-plan and re-render only)
#   --history     the clips made so far (default <out>/clip_history.json): no hook or caption of the last 30 comes
#                 again. Give every batch the same file.
#
#   a) plays n seeded bot matches headless, each recorded whole        <out>/recs/match_<seed>.tfr
#   b) finds the moments in all of them and picks the best K for variety, each with a seeded style (camera, hook,
#      caption, layout, colours) that passes the variety gate (tools/clips/clip_styles.gd)  <out>/plan.json
#   c) renders each in a real window under a headless mutter with Movie Maker, 1080x1920 and 1920x1080
#                                                                       <out>/raw/<n>_<orient>.avi (deleted unless --keep-raw)
#   d-f) cuts, captions, end card, -14 LUFS, H.264 + AAC, the quality gate, the JSON, the contact sheet
#                                                                       <out>/clips/<id>_<orient>.mp4 + .json,
#                                                                       <out>/clips/rejected/, <out>/clips/contact_sheet.png
# Keep <out_dir> under build/ (ignored by git): recordings and videos never go into the repository.
# Needs: godot 4.3 (GODOT=...), mutter, dbus-run-session, ffmpeg with libx264, python3 with Pillow.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GODOT="${GODOT:-godot}"
[ $# -ge 2 ] || { sed -n 2,16p "$0"; exit 2; }
N="$1"; OUT="$(realpath -m "$2")"; shift 2
MAP=""; TOP=6; SEED0=1; JOBS=4; KEEP=0; REUSE=0; HISTORY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --map) MAP="$2"; shift 2;;
    --top) TOP="$2"; shift 2;;
    --seed0) SEED0="$2"; shift 2;;
    -j) JOBS="$2"; shift 2;;
    --keep-raw) KEEP=1; shift;;
    --reuse-recs) REUSE=1; shift;;
    --history) HISTORY="$(realpath -m "$2")"; shift 2;;
    *) echo "unknown option $1"; exit 2;;
  esac
done
HISTORY="${HISTORY:-$OUT/clip_history.json}"
mkdir -p "$OUT/recs" "$OUT/raw"
rm -rf "$OUT/clips"; mkdir -p "$OUT/clips"
cd "$ROOT"
"$GODOT" --headless --import --path . > "$OUT/import.log" 2>&1 || true
T0=$(date +%s)

export GODOT ROOT OUT MAP
if [ "$REUSE" = 1 ] && ls "$OUT"/recs/*.tfr > /dev/null 2>&1; then
  echo "== a) reusing $(ls "$OUT"/recs/*.tfr | wc -l) recordings in $OUT/recs"
else
echo "== a) $N bot matches (seeds $SEED0..$((SEED0 + N - 1)), $JOBS at a time${MAP:+, map $MAP})"
seq "$SEED0" $((SEED0 + N - 1)) | xargs -P "$JOBS" -I{} bash -c '
  "$GODOT" --headless --fixed-fps 60 --path "$ROOT" --script tools/clips/sim_record.gd -- seed={} out="$OUT/recs/match_{}.tfr" ${MAP:+map=$MAP} > "$OUT/recs/match_{}.log" 2>&1 \
    || echo "   match {} did not finish cleanly (see $OUT/recs/match_{}.log)"
  grep -h "^RECORDED" "$OUT/recs/match_{}.log" | sed "s|^|   |" || true'
fi
T1=$(date +%s)

echo "== b) highlights and the plan (top $TOP)"
"$GODOT" --headless --path . --script tools/clips/plan_clips.gd -- recs="$OUT/recs" out="$OUT/plan.json" top="$TOP" history="$HISTORY" 2>&1 | grep -E "^(PLAN|CLIP|SKIP|VARIETY)" | sed "s|^|   |"
COUNT=$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$OUT/plan.json")
[ "$COUNT" -gt 0 ] || { echo "no moment worth a clip"; exit 1; }
T2=$(date +%s)

echo "== c) rendering $COUNT clips x 2 orientations (Movie Maker, 60 fps)"
render() { # orientation width height
  dbus-run-session -- mutter --headless --wayland --virtual-monitor "$2x$3" --wayland-display "tf-replay-$1-$$" -- sh -c "
    for i in \$(seq 0 $((COUNT - 1))); do
      s=\$(date +%s)
      env -u WAYLAND_DISPLAY '$GODOT' --display-driver x11 --path '$ROOT' --resolution $2x$3 --fullscreen --fixed-fps 60 \
        --write-movie '$OUT/raw/'\${i}_$1.avi --script tools/clips/render_clip.gd -- \
        plan='$OUT/plan.json' index=\$i orient=$1 meta='$OUT/raw/'\${i}_$1.json > '$OUT/raw/'\${i}_$1.log 2>&1
      echo \"   \$i $1 rendered in \$((\$(date +%s) - s)) s\"
    done" 2>/dev/null
}
render vertical 1080 1920 &
render landscape 1920 1080 &
wait
T3=$(date +%s)

echo "== d-f) finishing and the quality gate"
python3 tools/clips/finish_clips.py "$OUT/plan.json" "$OUT/raw" "$OUT/clips" --history "$HISTORY" | sed "s|^|   |"
[ "$KEEP" = 1 ] || rm -f "$OUT"/raw/*.avi
T4=$(date +%s)
echo "== done in $((T4 - T0)) s (matches $((T1 - T0)) s, plan $((T2 - T1)) s, render $((T3 - T2)) s, finish $((T4 - T3)) s)"
echo "   clips: $OUT/clips   contact sheet: $OUT/clips/contact_sheet.png"
