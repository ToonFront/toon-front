#!/usr/bin/env bash
# Installs the webrtc-native GDExtension (official godotengine/webrtc-native, pinned) for native builds: the
# headless match server and the desktop client get WebRTC data channels. The web build never needs it (the browser
# has WebRTC; the extension's exclude_tags keep it out of the web export). Without it everything runs on WebSocket.
#
#   tools/fetch_webrtc.sh            download the pinned release, check its sha256, unpack the Linux x86_64 files
#
# What lands in addons/webrtc_native/ (all of it untracked, see .gitignore): webrtc_native.gdextension, the
# LICENSE.* files, lib/libwebrtc_native.linux.template_{debug,release}.x86_64.so. Another platform: add its
# library lines below. The .gdextension is untracked too: without its library Godot prints an error at every
# start, which the test runner counts as a failure.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

TAG="1.2.2-stable"
URL="https://github.com/godotengine/webrtc-native/releases/download/$TAG/godot-extension-webrtc_native.zip"
SHA256="98e9446921740d995bd9ca1be48798dc3c2ceed51e044a25ce18b3cff11f56e5"
FILES=(
  addons/webrtc_native/webrtc_native.gdextension
  addons/webrtc_native/LICENSE.webrtc-native
  addons/webrtc_native/LICENSE.libdatachannel
  addons/webrtc_native/LICENSE.libjuice
  addons/webrtc_native/LICENSE.libsrtp
  addons/webrtc_native/LICENSE.mbedtls
  addons/webrtc_native/LICENSE.plog
  addons/webrtc_native/LICENSE.usrsctp
  addons/webrtc_native/lib/libwebrtc_native.linux.template_debug.x86_64.so
  addons/webrtc_native/lib/libwebrtc_native.linux.template_release.x86_64.so
)

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
echo "fetching $URL"
curl -fL --proto '=https' --tlsv1.2 -o "$WORK/webrtc.zip" "$URL"
echo "$SHA256  $WORK/webrtc.zip" | sha256sum -c - || { echo "fetch_webrtc.sh: checksum mismatch, nothing installed" >&2; exit 1; }
mkdir -p "$WORK/unzipped"
unzip -q "$WORK/webrtc.zip" "${FILES[@]}" -d "$WORK/unzipped"
for f in "${FILES[@]}"; do
  mkdir -p "$(dirname "$f")"
  cp "$WORK/unzipped/$f" "$f"
done
echo "installed webrtc-native $TAG into addons/webrtc_native/ (run godot --headless --import --path . once)"
