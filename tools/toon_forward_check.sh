#!/usr/bin/env bash
# usage: tools/toon_forward_check.sh <tree dir> <png out>   the toon shader on desktop Forward+ (lane breakable, B-10)
# Runs tools/toon_forward_check.gd under a headless mutter on Vulkan; prints its PASS/FAIL line and a second line that
# counts the shader compile errors the engine printed for the toon shader (0 to pass).
cd "$1" || exit 2
log=$(mktemp)
dbus-run-session -- mutter --headless --wayland --virtual-monitor 1366x768 --wayland-display tfc-$$ -- \
  sh -c "env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 TFC_OUT='$2' timeout 120 godot --display-driver x11 --fullscreen --rendering-method forward_plus --path . --script tools/toon_forward_check.gd" > "$log" 2>&1
grep -E "^RENDERER|^(PASS|FAIL) " "$log"
n=$(grep -cE "SHADER ERROR|no matching overloaded function" "$log")
ctx=$(grep -m1 -E "no matching overloaded function" "$log" | cut -c1-120)
[ "$n" = 0 ] && echo "PASS the engine printed no shader compile error [0 lines]" || echo "FAIL the engine printed shader compile errors [$n lines; first: $ctx]"
grep -qE "^PASS toon" "$log" && [ "$n" = 0 ]; rc=$?
rm -f "$log"; exit $rc
