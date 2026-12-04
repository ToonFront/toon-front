#!/usr/bin/env bash
# Lane native, goal 4: the fixed look scene (one Marine, one Smuggler, one prop; noon and dusk) drawn in gl_compatibility
# (the renderer the adopted look was tuned in) and in forward_plus, and the numbers of tools/look/measure.py for both:
# skin dE76 against the concept, chroma, hue, the lit/shade split, clipped share. Same frozen frame, same views; the
# two renderers differ by the renderer and nothing else. A nested mutter at 1920x1080: nothing shows on the real screen.
#   tools/native/look_fplus.sh <outroot> [lights=noon,dusk] [views=sun_near,shade_near,sun_far,shade_far]
# Needs the .window of main (the GPU is the desktop's). TF_CHAR_BUILD names the concept folder (marine/, smuggler/, fish_cart/).
set -u
OUT=$(readlink -f "${1:?outroot}"); LIGHTS=${2:-noon,dusk}; VIEWS=${3:-sun_near,shade_near,sun_far,shade_far}
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mkdir -p "$OUT"; echo '{"base": {}}' > "$OUT/variants.json"
for method in gl_compatibility forward_plus; do
  for light in ${LIGHTS//,/ }; do
    d="$OUT/$method"; mkdir -p "$d"
    (cd "$ROOT" && dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display "nfl-$$-$method-$light" -- \
      sh -c "env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 400 godot --display-driver x11 --rendering-method $method --fullscreen --path . --script tools/look_study.gd -- out=$d variants=$OUT/variants.json light=$light role=cook views=$VIEWS cost=1" 2>&1 \
      | grep -E "ERROR|RESULT|COST|STAGE" | sed "s|^|$method $light: |")
  done
done
for method in gl_compatibility forward_plus; do
  for light in ${LIGHTS//,/ }; do
    echo "=== measure $method $light"; python3 "$ROOT/tools/look/measure.py" "$OUT/$method" "$light"
  done
done
