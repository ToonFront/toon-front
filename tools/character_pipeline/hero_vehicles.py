"""Hero vehicles driver (copy of the hero_weapons.py path): concept -> prep -> (Modal batch) -> solid -> clean -> fit -> sheet -> manifest.

usage: PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -I hero_vehicles.py prep [name ...]
       ... mesh <name>   solidify + clean_mesh        ... fit <name>   fit_vehicle.py (Blender)
       ... sheet [name]  ... manifest
Everything lives under build/vehicles/<name>/.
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
BV = HERE / "build" / "vehicles"
CONCEPTS = BV / "concepts"
PY = HERE / ".venv" / "bin" / "python"
CAP = ["systemd-run", "--user", "--scope", "-q", "--expand-environment=no", "-p", "MemoryMax=12G", "-p", "MemorySwapMax=0", "--"]
PARTS = ("cart", "wheel", "mule", "wagon", "longboat")
NAMES = [f"{f}_{p}" for p in PARTS for f in ("marine", "smuggler")]
TRIS = {"cart": 6000, "wheel": 1200, "mule": 7000, "wagon": 9000, "longboat": 6000}
MIN_FREE_GB = 16
# colour gate: mean-Lab dE00, flat-lit iso render vs concept foreground. The 8 good models measured 2.2-7.8 (worst smuggler_wagon 7.79);
# the two dark bakes measured 16.4 and 17.3. Bar = worst good + 3 margin = 10.8, rounded to 11.
COLOUR_BAR = 11.0
TRIS_BUDGET = {"cart": 6000, "wheel": 1200, "mule": 8000, "wagon": 9000, "longboat": 6000}   # the brief's budgets (TRIS above is the mesh target)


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


def open_wheel(src: Path, prep_png: Path) -> None:
    """figure_alpha keeps enclosed background (the gaps between spokes) as figure: black them out in the prep image so
    TRELLIS sees open spokes. The prep image is a crop, so match it by template: redo the matte on the full image."""
    import numpy as np
    from PIL import Image
    from scipy import ndimage
    from gen_mesh import figure_alpha, MATTE_TOLERANCE
    rgb, alpha = figure_alpha(src)
    border = np.concatenate([rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]])
    near = np.linalg.norm(rgb - np.median(border, axis=0), axis=2) < MATTE_TOLERANCE
    lab, n = ndimage.label(near)
    big = np.isin(lab, [i for i in range(1, n + 1) if (lab == i).sum() > 150])
    alpha = alpha * (1 - ndimage.gaussian_filter(big.astype(np.float32), 0.7))
    ys, xs = np.nonzero(alpha > 0.8)
    half = max(xs.max() - xs.min(), ys.max() - ys.min()) // 2
    x0, y0 = (xs.min() + xs.max()) // 2 - half, (ys.min() + ys.max()) // 2 - half
    canvas = np.zeros((2 * half, 2 * half, 3), np.float32)
    sx0, sy0, sx1, sy1 = max(x0, 0), max(y0, 0), min(x0 + 2 * half, rgb.shape[1]), min(y0 + 2 * half, rgb.shape[0])
    canvas[sy0 - y0:sy1 - y0, sx0 - x0:sx1 - x0] = rgb[sy0:sy1, sx0:sx1] * alpha[sy0:sy1, sx0:sx1, None]
    Image.fromarray(canvas.clip(0, 255).astype(np.uint8)).save(prep_png)


def prep(names: list[str]) -> None:
    from gen_mesh import local_matte   # local matte only: no RMBG-2.0, no network
    jobs = []
    for n in names:
        d = BV / n
        d.mkdir(exist_ok=True)
        ok = local_matte(CONCEPTS / f"{n}.png", d / f"{n}_prep.png")
        if ok and n.endswith("wheel"):
            open_wheel(CONCEPTS / f"{n}.png", d / f"{n}_prep.png")
        print(f"{n:20s} matte {'ok' if ok else 'FAILED'}")
        if ok:
            jobs.append({"name": n, "image": str((d / f"{n}_prep.png").relative_to(HERE)), "seed": 0, "faces": 300000, "texture": 2048})
    (BV / "jobs.json").write_text(json.dumps(jobs, indent=1))


LONGEST = {"cart": 2.3, "wheel": 0.99, "mule": 3.0, "wagon": 2.9, "longboat": 6.5}   # rough final longest extent, m (the fit sets the real size)


def mesh(name: str, voxels: int = 0) -> int:
    """raw.glb -> solid.glb -> clean.glb (1024 texture), at roughly the final size so the bake cage is in proportion."""
    import trimesh
    d = BV / name
    raw = BV / "raw" / name / "raw.glb"
    if not raw.exists():
        print(f"{name}: NO_RAW"); return 1
    part = name.split("_", 1)[1]
    tris = TRIS[part]
    ext = trimesh.load(raw, force="mesh", process=False).extents   # glTF axes: Y is up (Blender Z in clean_mesh)
    height = LONGEST[part] * ext[1] / ext.max()
    if rc := run([PY, "-I", HERE / "solidify.py", raw, d / "solid.glb", voxels or min(400, max(160, int(4.5 * tris ** 0.5)))], d / "solidify.log"):
        print(f"{name}: SOLIDIFY rc={rc}: " + (d / "solidify.log").read_text().strip()[-300:]); return rc
    if rc := run(["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", HERE / "clean_mesh.py", "--",
                  raw, d / "solid.glb", d / "clean", tris, round(height, 4), 1024], d / "clean.log"):
        print(f"{name}: CLEAN rc={rc}: " + (d / "clean.log").read_text().strip()[-300:]); return rc
    print(name, *[l for l in (d / "clean.log").read_text().splitlines() if l.startswith("CLEAN out") or "albedo mean" in l or "genus" in l])
    return 0


def sheet(name: str) -> Path:
    """concept | iso | side | top | front | the numbers, one PNG per model (1200 px wide)."""
    from PIL import Image, ImageDraw
    d = BV / name
    fit = json.loads((d / f"{name}_fit.json").read_text())
    W, H = 400, 290
    sh = Image.new("RGB", (3 * W, 2 * H), (40, 40, 44))
    def put(im, i, label):
        im = im.convert("RGB"); im.thumbnail((W, H - 16))
        sh.paste(im, ((i % 3) * W + (W - im.width) // 2, (i // 3) * H + 16))
        ImageDraw.Draw(sh).text(((i % 3) * W + 4, (i // 3) * H + 2), label, fill=(230, 230, 230))
    put(Image.open(CONCEPTS / f"{name}.png"), 0, "concept")
    for i, v in enumerate(("iso", "side", "top", "front"), start=1):
        put(Image.open(d / "views" / f"{v}.png"), i, v + ("  (+X side; markers: red Seat0, blue Seat1, green Seat2, yellow Seat3, pink muzzle)" if v == "side" else ""))
    dr = ImageDraw.Draw(sh)
    c = fit["checks"]
    lines = [f"{name}  {fit['result']}"] + [f"{g}: {c[g]}" for g in fit["gates"]] + [f"{k}: {v}" for k, v in c.items() if k not in fit["gates"] and not isinstance(v, (list, dict))][:9]
    for i, t in enumerate(lines[:16]):
        dr.text((2 * W + 8, H + 20 + i * 16), str(t)[:60], fill=(240, 240, 240))
    out = d / f"{name}_sheet.png"
    sh.save(out)
    return out


def view(glb: Path, out: Path, px: int = 420) -> None:
    """5 tiles (+X, front, top, back, iso) of any glb in one png."""
    from PIL import Image
    rc = run(["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", HERE / "view_glb.py", "--", glb, out, px], out.with_suffix(".log"))
    tiles = [Path(f"{out}.{i}.png") for i in range(5)]
    if rc:
        print("view failed", out.with_suffix(".log").read_text()[-300:]); return
    sh = Image.new("RGB", (px * 5, px))
    for i, t in enumerate(tiles):
        sh.paste(Image.open(t), (i * px, 0)); t.unlink()
    sh.save(out)


STAND_IN = {"cart": "assets/vehicles/cart_body_{c}.glb (blue=marine, red=smuggler)", "wheel": "assets/vehicles/cart_wheel.glb",
            "mule": "assets/vehicles/mule_body.glb + mule_leg.glb (x4)", "wagon": None, "longboat": None}
USE = {"wagon": "no game stand-in: feature escort builds a kit wagon to this size; Seat0 driver at the bow deck, Seat1/2 side by side amidships, Seat3 aft of the mast",
       "longboat": "feature siege: Waterline marker z=0 is the water plane (hull rim stands about 0.45 m above it); Seat0 stern thwart, Seat1-3 thwarts toward the bow; MuzzlePoint at the swivel gun bow"}


def manifest() -> Path:
    """merge the 10 <name>_fit.json into build/vehicles/manifest.json + hero_vehicles_contact.png"""
    import trimesh
    from PIL import Image
    out = {"job": "hero vehicles mesh and fit", "colour_gate": "dE00 of the mean Lab colour, flat-lit iso render foreground vs concept foreground; bar 11 (worst of 8 good = 7.79, +3 margin); smuggler_cart and smuggler_mule recoloured by Lab mean/std transfer (colour_gate.py)", "frame": "Blender axes (x right, y forward/+bow, z up), metres; the glb files are glTF y-up", "models": {}}
    sheets = []
    for n in NAMES:
        d = BV / n
        f = json.loads((d / f"{n}_fit.json").read_text())
        part = n.split("_", 1)[1]
        c = f["checks"]
        ext = [round(f["bbox_m"][a][1] - f["bbox_m"][a][0], 3) for a in "xyz"]
        tris = c["tris_body"] + sum(c["tris_legs"]) if part == "mule" else len(trimesh.load(d / f"{n}.glb", force="mesh").faces)
        e = {"tris": tris, "tris_budget": TRIS_BUDGET[part], "size_m": ext, "stand_in": (STAND_IN[part] or "none").replace("{c}", "blue" if n.startswith("marine") else "red"),
             "gates": {g: c[g] for g in f["gates"]}, "result": f["result"], "markers": f["markers_blender_xyz"],
             "notes": {k: v for k, v in f["notes"].items() if not k.startswith("profile_")}, "sheet": str((d / f"{n}_sheet.png").relative_to(BV))}
        cg = json.loads((BV / "colour_gate.json").read_text())
        before = cg["before"][n]["dE00"]
        after = cg.get("after", {}).get(n, cg["before"][n])["dE00"]   # models that were not recoloured keep their before value
        e["gates"]["colour"] = "PASS" if after <= COLOUR_BAR else "FAIL"
        e["colour"] = {"dE00_before": before, "dE00_after": after, "bar": COLOUR_BAR, "recoloured": n in cg.get("after", {})}
        e["files"] = sorted(p.name for p in d.glob(f"{n}*.glb"))
        if part in USE:
            e["use"] = USE[part]
        out["models"][n] = e
        sheets.append(d / f"{n}_sheet.png")
    (BV / "manifest.json").write_text(json.dumps(out, indent=1))
    W, H = 600, 290
    sh = Image.new("RGB", (2 * W, 5 * H), (40, 40, 44))
    for i, p in enumerate(sheets):    # row = part, column = faction
        part_i, fac_i = divmod(i, 2)
        im = Image.open(p).convert("RGB"); im.thumbnail((W, H))
        sh.paste(im, (fac_i * W, part_i * H))
    sh.save(BV / "hero_vehicles_contact.png")
    return BV / "manifest.json"




def gate(names: list[str], tag: str) -> dict:
    """Measure the colour gate (mean-Lab dE00 of a flat-lit iso render vs the concept) for names; store under tag in colour_gate.json."""
    import colour_gate
    f = BV / "colour_gate.json"
    data = json.loads(f.read_text()) if f.exists() else {}
    wait_for_ram()
    data.setdefault(tag, {}).update({n: colour_gate.measure(n, CAP) for n in names})
    f.write_text(json.dumps(data, indent=1))
    return data


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "gate":
        d = gate(sys.argv[3:] or NAMES, sys.argv[2])
        for n, v in d[sys.argv[2]].items():
            print(f"{n:20s} dE00 {v['dE00']:6.2f}  render {v['render_lab']}  concept {v['concept_lab']}")
    elif cmd == "recolour":
        import colour_gate
        for n in sys.argv[2:]:
            print(n, json.dumps(colour_gate.recolour(n)))
    elif cmd == "prep":
        prep(sys.argv[2:] or NAMES)
    elif cmd == "mesh":
        sys.exit(max(mesh(n, int(os.environ.get("VOXELS", "0"))) for n in (sys.argv[2:] or NAMES)))
    elif cmd == "view":
        view(Path(sys.argv[2]), Path(sys.argv[3]), int(sys.argv[4]) if len(sys.argv) > 4 else 420)
    elif cmd == "manifest":
        print(manifest())
    elif cmd == "sheet":
        for n in sys.argv[2:] or NAMES:
            print(sheet(n))
    elif cmd == "fit":
        for n in sys.argv[2:] or NAMES:
            d = BV / n
            rc = run(["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", HERE / "fit_vehicle.py", "--",
                      d / "clean.glb", d, n, BV / "fit_hints.json"], d / "fit.log")
            print(n, f"rc={rc}", *[l for l in (d / "fit.log").read_text().splitlines() if l.startswith("FIT")][-2:] if rc == 0 else (d / "fit.log").read_text()[-600:])
