#!/usr/bin/env bash
# Fast pre-flight: imports the project headless and prints every script or scene error the engine reports.
# Exit 0 = clean. Run it before a windowed run or the suite:  tools/check.sh
export TF_NO_PUBLIC_SERVER=1 # never the live server: line 8 runs the main scene, whose door pings FrontConfig.public_server() (lane websoak, 2026-11-27)
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
LOG="$(mktemp)"
"$GODOT" --headless --import --path "$ROOT" > "$LOG" 2>&1
"$GODOT" --headless --path "$ROOT" --quit-after 30 >> "$LOG" 2>&1
grep -E "^(SCRIPT ERROR|ERROR|WARNING|USER ERROR)|Parse Error|Compile Error|at: " "$LOG" \
  | grep -v -E "Parameter \"m\" is null|mesh_storage.h|resource_loader|file_access|RID allocations|leaked at exit|still in use|PagedAllocator|ObjectDB|at: (cleanup|clear|~PagedAllocator|_load|load \(core)" > "$LOG.err"
cat "$LOG.err"
[ ! -s "$LOG.err" ]
