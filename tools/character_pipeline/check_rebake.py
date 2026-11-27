"""Gate on build/rebake/manifest.json (or the path given): every row must be a clean re-bake or a recorded pick.
Exit 1 on any FAIL.

usage: python -I check_rebake.py [manifest.json] [--picks picks.json] [--install]
A row passes when its status is ok, its triangles are at most 1.25 x the target (a sponge hull cannot be decimated:
the ammo store came back with 10576 for 3000), and its likeness to the mesh it replaces is inside likeness.py LIMITS
(iou, dE00, ssim). Written 2026-11-23 after the first batch: it fails on that batch's crab (dE00 29.3) and ammo store
(10576 triangles, iou 0.67). A row with a colour gate (rebake.py runs hero_vehicles.py's) must also be at or under
its bar after any recolour, unless the bake was kept because it already matches the shipped mesh ("kept"; the
likeness limits still apply). And its bake rays must have found the raw surface: at most 5 % misses within the
measured reach (clean_mesh.py BAKE_REACH=auto). A row without that measurement was baked at the old fixed reach, which
missed 52 % of the sandbags' rays and baked black patches between the bags.

The gate is a report: a re-bake is a new draw, and the decision per mesh is made from the pick sheet. A decision is a
row in rebake_picks.json: {name, glb (the file to install, or null = drop the mesh at install), decided_by ("main" or
"the design owner"), state ("pending" = a default installed until the design owner picks, or "final"), reason, likeness (optional: the
numbers of a glb other than the row's own)}. A picked row prints PICK with every number and every limit it misses; a
pick never hides them. A pick FAILs when a field is missing, its glb does not exist, or its glb is the shipped mesh
itself (D14: no mesh ships the old nvdiffrast bake). A pick for a name that is not in the manifest FAILs.
--install prints the install list: name, then the absolute path of the GLB to install (a character's rigged GLB),
DROP, or NOT READY (a FAIL row).
"""
import hashlib
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
GAME = HERE.parent.parent
sys.path.insert(0, str(HERE))
from likeness import LIMITS  # noqa: E402  (plain module level: no Blender import until render())
MAX_MISSES = 0.05   # = rebake.MAX_MISSES (not imported: rebake.py pulls in hero_vehicles)
PICK_FIELDS = {"decided_by": ("main", "the design owner"), "state": ("pending", "final")}


def misses(r: dict) -> list[str]:
    """Every limit the row misses, as text; [] = a clean re-bake."""
    if r.get("status") != "ok":
        return [f"status {r.get('status')}"]
    why = []
    if r["tris"] > 1.25 * r.get("target_tris", r["old_tris"]):
        why.append(f"tris {r['tris']} > 1.25 x {r.get('target_tris', r['old_tris'])}")
    cg = r.get("colour_gate")
    if cg and "kept" not in cg and cg.get("after", cg["before"])["dE00"] > cg["bar"]:
        why.append(f"colour gate dE00 {cg.get('after', cg['before'])['dE00']} vs {cg['bar']}")
    miss = (r.get("bake_reach") or {}).get("misses")
    if miss is None or miss > MAX_MISSES:
        why.append(f"bake rays missed {miss} (limit {MAX_MISSES})" if miss is not None else "bake reach not measured (old fixed reach)")
    m = r["likeness"]
    for k, lim in LIMITS.items():
        if (m[k] < lim) if k != "dE00" else (m[k] > lim):
            why.append(f"{k} {m[k]} vs {lim}")
    return why


def pick_errors(p: dict, r: dict) -> list[str]:
    err = [f"pick {k} {p.get(k)!r} not in {v}" for k, v in PICK_FIELDS.items() if p.get(k) not in v]
    if not p.get("reason"):
        err.append("pick has no reason")
    if "glb" not in p:
        err.append("pick has no glb (null = drop)")
    elif p["glb"] is not None:
        glb, old = HERE / p["glb"], GAME / r["old_path"]
        if not glb.is_file():
            err.append(f"pick glb {p['glb']} does not exist")
        elif old.is_file() and hashlib.sha256(glb.read_bytes()).digest() == hashlib.sha256(old.read_bytes()).digest():
            err.append(f"pick glb {p['glb']} is the shipped mesh {r['old_path']} (D14)")
    return err


def nums(m: dict) -> str:
    return " ".join(f"{k} {m.get(k)}" for k in LIMITS) if m else "-"


def main() -> int:
    args = sys.argv[1:]
    install = "--install" in args
    picks_path = Path(args[args.index("--picks") + 1]) if "--picks" in args else HERE / "rebake_picks.json"
    pos = [a for i, a in enumerate(args) if not a.startswith("--") and (i == 0 or args[i - 1] != "--picks")]
    path = Path(pos[0]) if pos else HERE / "build" / "rebake" / "manifest.json"
    rows = json.loads(path.read_text())
    picks = {p["name"]: p for p in json.loads(picks_path.read_text())} if picks_path.exists() else {}
    bad, out = 0, []
    for name in sorted(set(picks) - {r["name"] for r in rows}):
        print(f"FAIL {name:15s} pick for a name that is not in {path.name}")
        bad += 1
    for r in rows:
        why, p = misses(r), picks.get(r["name"])
        if p is None:
            print(f"{'FAIL' if why else 'PASS'} {r['name']:15s} {nums(r.get('likeness'))}  {'; '.join(why)}")
            bad += bool(why)
            glb = None if why else r.get("rigged_glb") or r.get("new_glb")
        else:
            err = pick_errors(p, r)
            print(f"{'FAIL' if err else 'PICK'} {r['name']:15s} {nums(r.get('likeness'))}  {'; '.join(why) or 'row passes'}"
                  f"\n     pick: {p.get('decided_by')}, {p.get('state')} -> {p.get('glb') or 'DROP'}"
                  f"{'  (' + nums(p['likeness']) + ')' if p.get('likeness') else ''}: {p.get('reason')}"
                  f"{'  ERROR ' + '; '.join(err) if err else ''}")
            bad += bool(err)
            glb = None if err else p.get("glb") or "DROP"
        out.append((r["name"], "NOT READY" if glb is None else glb if glb == "DROP" else str(HERE / glb)))
    print(f"check_rebake: {len(rows)} rows, {len(picks)} picks ({sum(p.get('state') == 'pending' for p in picks.values())} pending),"
          f" {bad} FAIL")
    if install:
        print("\n".join(f"INSTALL {n:15s} {g}" for n, g in out))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
