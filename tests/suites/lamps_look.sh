#!/usr/bin/env bash
# Lane lamps: shoots tests/suites/lamps_look.gd on this machine's GPU (gl_compatibility under a headless mutter, as
# tools/look/shoot.sh does). Run from the tree (a frozen snapshot), through the slot gate:
#   tests/suites/lamps_look.sh <outdir abs> <light> <variants.json abs> [views] [WxH]
# then: python3 tests/suites/lamps_look.py <outdir> <light>
out=$1; light=$2; variants=$3; views=${4:-sun_near,shade_near,sun_far,shade_far}; size=${5:-1920x1080}
mkdir -p "$out"
dbus-run-session -- mutter --headless --wayland --virtual-monitor "$size" --wayland-display lamps-$$ -- sh -c \
  "env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 400 godot --display-driver x11 --rendering-method gl_compatibility --fullscreen --path . --script tests/suites/lamps_look.gd -- out=$out variants=$variants light=$light views=$views" \
  > "$out/$light.log" 2>&1
grep -E "SCRIPT ERROR|RESULT|LAMP|STAGE" "$out/$light.log" | head -20
