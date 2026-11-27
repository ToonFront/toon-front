#!/usr/bin/env bash
# One command: prop concept image (three-quarter view, plain background) -> static textured GLB in
# assets/props/<name>/<name>.glb. Same mesh stages as build.sh, no rig. <height_m> is the prop's size along its
# up axis in the game. FLOOR_M=<metres> lifts the inside floor of a boat above the waterline (raise_floor.py).
# The collider belongs to the prop's wrapper scene in Godot, not to the GLB.
set -euo pipefail
usage="usage: build_prop.sh <concept image> <name> <height_m> [target_tris=3000] [texture=1024]"
image="${1:?$usage}"; name="${2:?$usage}"; height="${3:?$usage}"
PROP_HEIGHT="$height" TEX_SIZE="${5:-1024}" exec "$(dirname "${BASH_SOURCE[0]}")/build.sh" "$image" "$name" "${4:-3000}"
