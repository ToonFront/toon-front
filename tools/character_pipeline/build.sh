#!/usr/bin/env bash
# One command: A-pose concept image -> rigged, animated GLB in assets/characters/<name>/<name>.glb.
# Stages: TRELLIS.2 (image -> mesh) -> watertight skin -> decimate + xatlas + bake -> rig + clips.
# Mesh GPU: MESH_BACKEND=modal (default, Modal credits, about 0.1-0.3 USD a mesh) or hf (free demo, small quota).
# Prop mode: PROP_HEIGHT=<metres> (set by build_prop.sh) stops after the clean mesh and writes assets/props/.
# Rig: Mixamo when build/<name>/mixamo/character.fbx is there (rifle clips, two-handed stance), else the local
# rig with three plain clips. Run once, rig build/<name>/clean_mixamo.obj on mixamo.com, run again.
# Cached: build/<name>/raw.glb (needs the network and free GPU quota) and build/<name>/clean.glb (the Mixamo
# rig belongs to exactly this mesh). Delete a file to make it again.
set -euo pipefail

usage="usage: build.sh <a-pose image> <name> [target_tris=20000]"
image="${1:?$usage}"
name="${2:?$usage}"
tris="${3:-20000}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$here/build/$name"
prop_height="${PROP_HEIGHT:-}"
kind="characters"; [ -n "$prop_height" ] && kind="props"
out="$here/../../assets/$kind/$name"

for tool in blender uv; do
  command -v "$tool" >/dev/null || { echo "build.sh: '$tool' is not on PATH" >&2; exit 1; }
done
bpy_ver="$(blender -b --factory-startup --python-expr 'import sys; print("BPY%d.%d" % sys.version_info[:2])' 2>/dev/null | grep -o 'BPY[0-9.]*' | cut -c4-)"
if [ "$bpy_ver" != "3.13" ]; then
  echo "build.sh: Blender's Python is '$bpy_ver'; clean_mesh.py loads xatlas from this folder's 3.13 venv" >&2
  exit 1
fi

py="$here/.venv/bin/python"
[ -x "$py" ] || uv venv -q --python 3.13 "$here/.venv"
uv pip sync -q --require-hashes --python "$py" "$here/requirements.lock"
mkdir -p "$work" "$out"
: > "$here/build/.gdignore"   # Godot must not import the intermediates

run_blender() {  # <log name> <script> <args...>; a Python error inside Blender fails the build
  local log="$work/$1.log"; shift
  local script="$1"; shift
  if ! blender -b --factory-startup --python-exit-code 1 --python "$here/$script" -- "$@" >"$log" 2>&1; then
    tail -n 25 "$log" >&2
    echo "build.sh: $script failed, full log: $log" >&2
    exit 1
  fi
  grep -E '^(CLEAN|RIG|MERGE) ' "$log" || true
}

if [ ! -f "$work/raw.glb" ]; then
  [ -f "$image" ] || { echo "build.sh: image not found: $image" >&2; exit 1; }
  [ "${MESH_BACKEND:-modal}" != modal ] || "$here/modal_cap.sh" || { echo "build: the monthly model cap stops this mesh (modal_cap.sh)" >&2; exit 1; }
  "$py" -I "$here/gen_mesh.py" "$image" "$work" 1024 300000 2048 "${SEED:-0}" "${MESH_BACKEND:-modal}"
  stem="$(basename "${image%.*}")"
  mv "$work/$stem.glb" "$work/raw.glb"
fi
if [ ! -f "$work/clean.glb" ]; then
  "$py" -I "$here/solidify.py" "$work/raw.glb" "$work/solid.glb" 400
  run_blender clean clean_mesh.py "$work/raw.glb" "$work/solid.glb" "$work/clean" "$tris" "${prop_height:-1.8}" "${TEX_SIZE:-2048}"
fi
if [ -n "$prop_height" ]; then
  if [ -n "${FLOOR_M:-}" ]; then   # an open hull: lift its inside floor above the waterline
    run_blender floor raise_floor.py "$work/clean.glb" "$out/$name.glb" "$FLOOR_M"
  else
    cp "$work/clean.glb" "$out/$name.glb"
  fi
  echo "built $out/$name.glb"
  exit 0
fi
if [ -f "$work/mixamo/character.fbx" ]; then
  run_blender merge merge_mixamo.py "$work/clean.glb" "$work/mixamo/character.fbx" "$work/mixamo/clips" "$out/$name.glb" "$work/pose"
else
  # said first: the local rig's joint finder can fail on a baggy silhouette, and the Mixamo file is ready by now
  echo "no Mixamo rig yet. For it and the rifle clips: upload $work/clean_mixamo.obj on mixamo.com,"
  echo "save the rigged character as $work/mixamo/character.fbx and the clips in $work/mixamo/clips/, then run again."
  echo "trying the local rig meanwhile (three plain clips, arms too short for two hands)"
  run_blender rig rig_local.py "$work/clean.glb" "$out/$name.glb" "$work/pose"
fi

[ -s "$out/$name.glb" ] || { echo "build.sh: no output written" >&2; exit 1; }
echo "built $out/$name.glb"
echo "pose check renders: $work/pose_*.png  (look at them before using the model)"
