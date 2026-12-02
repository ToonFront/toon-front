#!/usr/bin/env bash
# Fast pre-flight: imports the project headless and prints every script or scene error the engine reports.
# Exit 0 = clean. Run it before a windowed run or the suite:  tools/check.sh
export TF_NO_PUBLIC_SERVER=1 # never the live server: line 8 runs the main scene, whose door pings FrontConfig.public_server() (lane websoak, 2026-11-27)
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
LOG="$(mktemp)"
"$GODOT" --headless --import --path "$ROOT" > "$LOG" 2>&1
"$GODOT" --headless --path "$ROOT" --quit-after 30 >> "$LOG" 2>&1
# Godot 4.3 --import parses class scripts (and the shaders they preload) BEFORE it loads [shader_globals], so every
# `global uniform` reads as missing there (repro: one class preloading a material, 2026-12-02). Drop that error
# only for a name project.godot declares; an undeclared global still fails.
declared=$(awk '/^\[shader_globals\]/{f=1;next} /^\[/{f=0} f&&/^[a-z_0-9]+=\{/{sub(/=.*/,"");print}' "$ROOT/project.godot" | tr '\n' ' ')
awk -v d=" $declared " 'function decl(l, n){n=l; sub(/.*Global uniform .\x27?/,"",n); sub(/\x27? does not exist.*/,"",n); return index(d," "n" ")>0}
  /^SHADER ERROR: Global uniform .* does not exist/ {if (decl($0)) {skip=3; next}} skip>0 && /^ +at: |^ERROR: Shader compilation failed|^ +at: shader_set_code/ {skip--; next} {skip=0; print}' "$LOG" > "$LOG.g" && mv "$LOG.g" "$LOG"
grep -E "^(SCRIPT ERROR|ERROR|WARNING|USER ERROR)|Parse Error|Compile Error|at: " "$LOG" \
  | grep -v -E "Parameter \"m\" is null|mesh_storage.h|resource_loader|file_access|RID allocations|leaked at exit|still in use|PagedAllocator|ObjectDB|at: (cleanup|clear|~PagedAllocator|_load|load \(core)" > "$LOG.err"
cat "$LOG.err"
[ ! -s "$LOG.err" ]
