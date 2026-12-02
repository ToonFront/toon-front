#!/usr/bin/env bash
# The share clip check's build (lane shareclip, 2026-11-27): the shipped web build (tools/web_build.sh) plus one autoload,
# ShareClipDrive (tools/web/shareclip_driver.gd), which plays one offline match to its results when the page asks with
# clipdrive=1. Built from a copy of the lane in <out>/src, so the working tree and the shipped build never carry the
# driver. The public server's address in the copy is a canary listener on 127.0.0.1 (the check counts its connections: 0).
#   usage (from the lane root, through the slot gate): tools/web/shareclip_build.sh [out]
#   out defaults to .runs/clipbuild; the build lands in <out>/src/build_web.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
out="$(realpath -m "${1:-.runs/clipbuild}")"
src="$out/src"
rm -rf "$src" && mkdir -p "$src"
rsync -a --exclude .runs --exclude .git --exclude build --exclude build_web ./ "$src/"
mkdir -p "$src/clipdrive"
cp tools/web/shareclip_driver.gd "$src/clipdrive/shareclip_driver.gd"
sed -i 's|^Telemetry="\*res://scripts/telemetry.gd"$|&\nShareClipDrive="*res://clipdrive/shareclip_driver.gd"|' "$src/project.godot"
grep -q '^ShareClipDrive=' "$src/project.godot" || { echo "shareclip_build.sh: the autoload line was not added" >&2; exit 1; }
# the public server's address becomes a CANARY listener on this machine (SHARECLIP_CANARY_PORT): the check counts what
# reaches it, and must count 0
canary="ws://127.0.0.1:${SHARECLIP_CANARY_PORT:-47961}"
sed -i "s|^front/server_url=.*|front/server_url=\"$canary\"|" "$src/project.godot"
grep -q "^front/server_url=\"$canary\"\$" "$src/project.godot" || { echo "shareclip_build.sh: the canary address was not set" >&2; exit 1; }
(cd "$src" && godot --headless --import --path . >/dev/null 2>&1 || true)
gate_l=0; grep -q '^const GATE_L := true' "$src/scripts/front/front_config.gd" && gate_l=1
(cd "$src" && TF_GATE_L=$gate_l bash tools/web_build.sh)
[ -s "$src/build_web/index.wasm" ] || { echo "shareclip_build.sh: no build" >&2; exit 1; }
echo "shareclip_build.sh: $src/build_web"
