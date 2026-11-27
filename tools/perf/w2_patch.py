#!/usr/bin/env python3
"""PROBE (integrate w2, 2026-11-26): wrap suspect per-frame functions of a SNAPSHOT tree with a usec tally.
usage: w2_patch.py <snapshot dir>   (never run it on a working tree: it rewrites game scripts in place)"""
import re, sys, pathlib
root = pathlib.Path(sys.argv[1])
assert ".runs" in root.resolve().parts, "only a snapshot under .runs/"
# file -> [(func name, params with types, call args)]
SUSPECTS = {
    "scripts/arms/aim_pitch.gd": [("_process", "delta: float", "delta"), ("_process_modification", "", "")],
    "scripts/weapon_hold.gd": [("_process", "delta: float", "delta"), ("_process_modification", "", "")],
    "scripts/charm/kill_gags.gd": [("_physics_process", "delta: float", "delta")],
    "scripts/commander_voice/deed_watch.gd": [("_physics_process", "_delta: float", "_delta")],
    "scripts/own_view.gd": [("_process", "delta: float", "delta")],
    "scripts/bot_brain.gd": [("_physics_process", "delta: float", "delta")],
}
for rel, funcs in SUSPECTS.items():
    p = root / rel
    if not p.exists():
        print("skip (absent)", rel); continue
    s = p.read_text()
    tag = pathlib.Path(rel).stem
    for name, params, args in funcs:
        pat = re.compile(r"^func %s\(([^)]*)\) -> void:" % re.escape(name), re.M)
        m = pat.search(s)
        if not m:
            print("skip (no func)", rel, name); continue
        s = s[:m.start()] + "func _w2o%s(%s) -> void:" % (name, m.group(1)) + s[m.end():]
        s += ("\n\nfunc %s(%s) -> void:\n\tvar _w2t := Time.get_ticks_usec()\n\t_w2o%s(%s)\n"
              "\tpreload(\"res://tools/perf/w2_tally.gd\").add(\"%s.%s\", Time.get_ticks_usec() - _w2t)\n") % (name, m.group(1), name, args, tag, name)
        print("wrapped", rel, name)
    p.write_text(s)
