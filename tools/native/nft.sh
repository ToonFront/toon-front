#!/usr/bin/env bash
# Lane native: native_frame_time.gd in a nested mutter at 1920x1080 on the machine's GPU (forward_plus). Needs the .window of main.
#   tools/native/nft.sh out=/abs/nft.json maps=cove views=spawn,mid,over seconds=6 course=20 [scale=0.75] [plant=cpu|gpu] [budget=16.7]
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; cd "$ROOT" || exit 2
METHOD=${NFT_METHOD:-forward_plus}
exec dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display "nft-$$" -- \
  sh -c "env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout ${NFT_TIMEOUT:-900} godot --display-driver x11 --rendering-method $METHOD --fullscreen --path . --script tools/native/native_frame_time.gd -- $*"
