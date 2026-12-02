#!/usr/bin/env bash
# shoot2.sh <tree> <outdir> <light> <role> <views> <variants.json>
cd $1; dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display lk-$$ -- sh -c "env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 300 godot --display-driver x11 --rendering-method gl_compatibility --fullscreen --path . --script tools/look_study.gd -- out=$2 variants=$6 light=$3 role=$4 views=$5" 2>&1 | grep -E "ERROR|RESULT"
