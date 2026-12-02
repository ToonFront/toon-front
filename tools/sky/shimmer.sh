#!/usr/bin/env bash
# shimmer.sh <tree> [key=value ...]: runs tools/sky/shimmer.gd in a headless compositor (as tools/look/shoot.sh does)
# Lanes: through the slot gate, tools/sky/shimmer.sh . map=cove frames=600
cd "$1"; shift
dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display sky-$$ -- sh -c "env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 850 godot --display-driver x11 --rendering-method gl_compatibility --fixed-fps 60 --fullscreen --path . --script tools/sky/shimmer.gd -- $*" 2>&1 | grep -E "ERROR|SHIMMER|^PASS|^FAIL"
