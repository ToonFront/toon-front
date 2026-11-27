#!/usr/bin/env bash
# The web soak's build (feature leaks, 2026-11-25): the shipped web build (tools/web_build.sh, its texture limits and packs)
# plus one autoload, LeakSoak (tools/leak/web_soak_driver.gd), which drives door -> match -> results -> door when the
# page asks with soak=1. Built from a copy of the lane in <out>/src, so the working tree and the shipped build never
# carry the driver. The same copy runs the native server for the online soak.
#   usage (from the lane root, through the slot gate): tools/leak/web_soak_build.sh [out]
#   out defaults to .runs/websoak; the build lands in <out>/src/build_web.
#   TEMPLATE_DIR=<dir with web_nothreads_release.zip>: export with that template (feature mobile's patched 4.3) instead.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
out="$(realpath -m "${1:-.runs/websoak}")"
src="$out/src"
rm -rf "$src" && mkdir -p "$src"
rsync -a --exclude .runs --exclude .git --exclude build --exclude build_web ./ "$src/"
mkdir -p "$src/soak"
cp tools/leak/web_soak_driver.gd "$src/soak/leak_soak_driver.gd"
sed -i 's|^Telemetry="\*res://scripts/telemetry.gd"$|&\nLeakSoak="*res://soak/leak_soak_driver.gd"|' "$src/project.godot"
grep -q '^LeakSoak=' "$src/project.godot" || { echo "web_soak_build.sh: the autoload line was not added" >&2; exit 1; }
# A soak never reaches the live server (lane websoak, 2026-11-27): the public queue's address is taken out of the soak
# build, so a page with no ?server= has no server at all (the shipped build would wake and join the hosted one).
sed -i 's|^front/server_url=.*|front/server_url=""|' "$src/project.godot"
! grep -q '^front/server_url="..*"' "$src/project.godot" || { echo "web_soak_build.sh: the public server is still set" >&2; exit 1; }
if [ -n "${TEMPLATE_DIR:-}" ]; then
  sed -i "s|^custom_template/release=.*|custom_template/release=\"$TEMPLATE_DIR/web_nothreads_release.zip\"|" "$src/export_presets.cfg"
  grep -q "custom_template/release=\"$TEMPLATE_DIR" "$src/export_presets.cfg" || { echo "web_soak_build.sh: no custom_template/release line" >&2; exit 1; }
fi
(cd "$src" && godot --headless --import --path . >/dev/null 2>&1 || true)
# web_build.sh wants TF_GATE_L to agree with the game (the legal pages): a soak build follows the game
gate_l=0; grep -q '^const GATE_L := true' "$src/scripts/front/front_config.gd" && gate_l=1
(cd "$src" && TF_GATE_L=$gate_l bash tools/web_build.sh)
[ -s "$src/build_web/index.wasm" ] || { echo "web_soak_build.sh: no build" >&2; exit 1; }
echo "web_soak_build.sh: $src/build_web"
