"""Hero weapons driver: concept image -> prep -> (Modal batch) -> solid -> clean -> fit (Blender) -> sheet + manifest.

usage: PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -I hero_weapons.py prep [name ...]
       ... mesh <name>      solidify + clean_mesh for one gun (memory-capped, waits for 16 GB free)
       ... fit  <name>      fit_weapon.py for one gun
       ... sheet [name ...] the 4-view sheet per gun;  ... manifest   build/weapons/manifest.json from the fits + sheet notes
Everything lives under build/weapons/<name>/. Reads only; never writes outside build/weapons.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
BW = HERE / "build" / "weapons"
CONCEPTS = BW / "concepts"
PY = HERE / ".venv" / "bin" / "python"
CAP = ["systemd-run", "--user", "--scope", "-q", "--expand-environment=no", "-p", "MemoryMax=12G", "-p", "MemorySwapMax=0", "--"]
NAMES = [f"{f}_{w}" for w in ("blunderbuss", "long_rifle", "pepperbox", "keg_mortar", "pistol") for f in ("marine", "smuggler")]
MIN_FREE_GB = 16


def wait_for_ram() -> None:
    while True:
        avail = int(next(l for l in Path("/proc/meminfo").read_text().splitlines() if l.startswith("MemAvailable")).split()[1]) / 1e6
        if avail >= MIN_FREE_GB:
            return
        print(f"waiting: {avail:.1f} GB available, need {MIN_FREE_GB}", flush=True)
        time.sleep(30)


def run(cmd: list, log: Path) -> int:
    wait_for_ram()
    with log.open("w") as fh:
        return subprocess.run(CAP + [str(c) for c in cmd], stdout=fh, stderr=subprocess.STDOUT).returncode


def prep(names: list[str]) -> None:
    from gen_mesh import local_matte   # local matte only: no RMBG-2.0, no network
    jobs = []
    for n in names:
        d = BW / n
        d.mkdir(exist_ok=True)
        ok = local_matte(CONCEPTS / f"{n}.png", d / f"{n}_prep.png")
        print(f"{n:22s} matte {'ok' if ok else 'FAILED'}")
        if ok:
            jobs.append({"name": n, "image": str((d / f"{n}_prep.png").relative_to(HERE)), "seed": 0, "faces": 250000, "texture": 2048})
    (BW / "jobs.json").write_text(json.dumps(jobs, indent=1))


def sheet(name: str) -> Path:
    """concept | iso | side over top | front | the numbers, one PNG per gun (1200 px wide)."""
    from PIL import Image, ImageDraw
    d = BW / name
    fit = json.loads((d / f"{name}_fit.json").read_text())
    W, H = 400, 290
    sh = Image.new("RGB", (3 * W, 2 * H), (40, 40, 44))
    def put(im, i, label):
        im = im.convert("RGB"); im.thumbnail((W, H - 16))
        sh.paste(im, ((i % 3) * W + (W - im.width) // 2, (i // 3) * H + 16))
        ImageDraw.Draw(sh).text(((i % 3) * W + 4, (i // 3) * H + 2), label, fill=(230, 230, 230))
    put(Image.open(CONCEPTS / f"{name}.png"), 0, "concept")
    for i, v in enumerate(("iso", "side", "top", "front"), start=1 + 0):
        put(Image.open(d / "views" / f"{v}.png"), [1, 2, 3, 4][i - 1], v + "  (red right palm, blue left palm, green muzzle)" if v == "side" else v)
    c = fit["checks"]
    txt = [f"{name}  kit gun {fit['kit_gun']}  {fit['result']}", f"tris {c['tris']}  length {c['length_m']} m ({c['length_vs_kit_pct']:+} % vs kit {fit['kit_length_m']})",
           f"muzzle on mouth {c['muzzle_on_mouth_cm']} cm   {c['muzzle']}", f"grips in hull R {c['right_in_hull_cm']} L {c.get('left_in_hull_cm', '-')} cm   {c['grips_in_hull']}",
           f"grip spacing {c.get('grip_spacing_m', '-')} m   {c.get('spacing', 'n/a')}", f"barrel off axis {c['barrel_off_axis_deg']} deg   {c['barrel_straight']}",
           f"export {c['export']}  glb {c['glb_mb']} MB", f"R {fit['markers_blender_xyz']['RightGrip']}", f"L {fit['markers_blender_xyz'].get('LeftGrip')}", f"M {fit['markers_blender_xyz']['MuzzlePoint']}"]
    dr = ImageDraw.Draw(sh)
    for i, t in enumerate(txt):
        dr.text((2 * W + 8, H + 20 + i * 16), t, fill=(240, 240, 240))
    out = d / f"{name}_sheet.png"
    sh.save(out)
    return out


def kit_len(name: str) -> float:
    from fit_weapon_kit import kit_reference   # pure stdlib: lengths and markers read from the kit GLBs
    return kit_reference(name)["length"]


def bridged(raw: Path, dst: Path) -> bool:
    """TRELLIS can leave a part (the marine mortar's stock) floating a few cm from the body; solidify keeps one body and
    drops it. Join the two sides of the widest near-empty stretch along the long axis with a stout rod (skin and bake
    source). Near-empty = a bin holding <= 2 % of the median bin: the
    gap is oblique to the axis, so a slice across it still catches a few stray vertices (marine mortar: bins never 0).
    Each rod end is the centroid of the 3 % slab on its own side of the gap. False when there is no such gap."""
    import numpy as np
    import trimesh
    m = trimesh.load(raw, force="mesh", process=False)
    v = np.asarray(m.vertices)
    c = v.mean(0)
    ax = np.linalg.svd(v - c, full_matrices=False)[2][0]
    t = (v - c) @ ax
    bins = np.arange(t.min(), t.max(), 0.004 * np.ptp(t))
    h = np.histogram(t, bins)[0]
    occ = h > 0.02 * np.median(h[h > 0])
    best, run, start = (0, 0), 0, 0
    for i, o in enumerate(occ):
        if o:
            run = 0
        else:
            if run == 0:
                start = i
            run += 1
            if run > best[0]:
                best = (run, start)
    if best[0] < 2:
        return False
    t0, t1 = bins[best[1]], bins[best[1] + best[0]]
    slab = 0.03 * np.ptp(t)
    p0 = v[(t < t0) & (t > t0 - slab)].mean(0)
    p1 = v[(t > t1) & (t < t1 + slab)].mean(0)
    rod = trimesh.creation.cylinder(radius=0.03 * np.ptp(t), segment=[p0, p1], sections=12)
    # the rod takes the texel of the raw vertex nearest its middle, so the joined mesh keeps the raw texture: it is the
    # bake source too (clean_mesh drops a floating part as debris, and the stock then bakes black)
    uv0 = m.visual.uv[np.argmin(np.linalg.norm(v - (p0 + p1) / 2, axis=1))]
    rod.visual = trimesh.visual.TextureVisuals(uv=np.tile(uv0, (len(rod.vertices), 1)), material=m.visual.material)
    joined = trimesh.util.concatenate([m, rod])
    if getattr(joined.visual, "kind", None) != "texture":
        raise SystemExit("bridged(): the joined mesh lost the raw texture")
    joined.export(dst)
    print(f"bridged a gap of {t1 - t0:.3f} at t={t0:+.3f} with a rod {np.linalg.norm(p1 - p0):.3f} long (raw units)")
    return True


BRIDGE = {"marine_keg_mortar"}


def mesh(name: str, voxels: int = 0) -> int:
    """raw.glb -> solid.glb -> clean.glb (1024 texture), at roughly the final size so the bake cage is in proportion.
    A bridged gun (BRIDGE) uses raw_bridged.glb for both the skin and the bake."""
    import trimesh
    d = BW / name
    raw = BW / "raw" / name / "raw.glb"
    if not raw.exists():
        print(f"{name}: NO_RAW"); return 1
    tris = 2300 if name.endswith("pistol") else 3600
    ext = trimesh.load(raw, force="mesh", process=False).extents   # glTF axes: Y is up (Blender Z in clean_mesh)
    height = kit_len(name) * ext[1] / ext.max()
    skin_src = d / "raw_bridged.glb" if name in BRIDGE and bridged(raw, d / "raw_bridged.glb") else raw
    if rc := run([PY, "-I", HERE / "solidify.py", skin_src, d / "solid.glb", voxels or min(400, max(128, int(3.5 * tris ** 0.5)))], d / "solidify.log"):
        print(f"{name}: SOLIDIFY rc={rc}: " + (d / "solidify.log").read_text().strip()[-300:]); return rc
    if rc := run(["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", HERE / "clean_mesh.py", "--",
                  skin_src, d / "solid.glb", d / "clean", tris, round(height, 4), 1024], d / "clean.log"):
        print(f"{name}: CLEAN rc={rc}: " + (d / "clean.log").read_text().strip()[-300:]); return rc
    print(name, *[l for l in (d / "clean.log").read_text().splitlines() if l.startswith("CLEAN out") or "albedo mean" in l or "genus" in l])
    return 0


GATES = ["muzzle", "grips_in_hull", "spacing", "length", "barrel_straight", "tris_ok", "export"]


def manifest() -> Path:
    """build/weapons/manifest.json: every gun's fit (<name>_fit.json) plus the eye note from its sheet
    (build/weapons/sheet_notes.json, written by whoever looked at the sheets)."""
    notes_f = BW / "sheet_notes.json"
    notes = json.loads(notes_f.read_text()) if notes_f.exists() else {}
    guns = []
    for n in NAMES:
        f = json.loads((BW / n / f"{n}_fit.json").read_text())
        c = f["checks"]
        guns.append({"name": n, "glb": f"{n}/{n}.glb", "sheet": f"{n}/{n}_sheet.png", "result": f["result"],
                     "gates": {g: c.get(g, "n/a") for g in GATES}, "tris": c["tris"], "length_m": c["length_m"],
                     "kit_gun": f["kit_gun"], "kit_length_m": f["kit_length_m"], "glb_mb": c["glb_mb"],
                     "markers_blender_xyz": f["markers_blender_xyz"], "kit_markers_blender_xyz": f["kit_markers_blender_xyz"],
                     "left_vs_kit_left_cm": f.get("left_vs_kit_left_cm"),
                     "numbers": {k: v for k, v in c.items() if k not in GATES}, "notes": notes.get(n, "sheet not looked at")})
    out = BW / "manifest.json"
    out.write_text(json.dumps({"convention": "tools/world_kit/weapons.py: +Y forward (Blender), +Z up, origin near the grip "
                               "top; Hold/RightGrip, Hold/LeftGrip, MuzzlePoint", "grip_span_m": 0.25, "guns": guns}, indent=1))
    for g in guns:
        print(f"{g['name']:21s} {g['result']} tris {g['tris']} left_vs_kit_left_cm {g['left_vs_kit_left_cm']}")
    return out


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "prep":
        prep(sys.argv[2:] or NAMES)
    elif cmd == "mesh":
        sys.exit(max(mesh(n, int(os.environ.get("VOXELS", "0"))) for n in (sys.argv[2:] or NAMES)))
    elif cmd == "fit":
        for n in sys.argv[2:] or NAMES:
            d = BW / n
            rc = run(["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", HERE / "fit_weapon.py", "--",
                      d / "clean.glb", d, n, BW / "fit_hints.json"], d / "fit.log")
            print(n, f"rc={rc}", *[l for l in (d / "fit.log").read_text().splitlines() if l.startswith("FIT")][-2:] if rc == 0 else (d / "fit.log").read_text()[-600:])
    elif cmd == "sheet":
        for n in sys.argv[2:] or NAMES:
            print(sheet(n))
    elif cmd == "manifest":
        print(manifest())
