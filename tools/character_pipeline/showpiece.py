"""Showpiece art driver: concept -> prep -> (Modal batch, two seeds) -> solid -> clean -> pick -> rig -> gates -> sheet -> manifest.

The 8 role bodies (<faction>_<role>) are bound to the faction's EXISTING armature and clips (read only, from the
integrator tree), not re-rigged: every clip, grip, muzzle and seat box is tuned to that skeleton.

usage: PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -I showpiece.py <cmd> [names]
  prep [names]          local matte (no RMBG-2.0, no network) -> build/showpiece/bodies/<name>/<name>_prep.png + jobs json
  mesh [names]          every raw_seeds/<name>_s<seed>/raw.glb: solidify + clean_mesh + colour gate (Lab recolour if dark)
  pick [names]          score the draws (front silhouette IoU vs the concept, colour dE00) and write pick.json + a sheet
  rig [names]           showpiece_rig.py (Blender): fit to the old rest pose, transfer + clean the weights, bind
  gates [names]         showpiece_gates.py (Blender): height, hit box, weights, edge stretch on every clip, hands,
                        seams, fit move (vs the static input)
  silhouette            the 8 figures in solid black at 28 px, front and side, soft IoU (the game's roles.gd method)
  sheet [names] | manifest | contact
Everything lives under build/showpiece/.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
SP = HERE / "build" / "showpiece"
CONCEPTS = SP / "concepts"
PY = HERE / ".venv" / "bin" / "python"
CAP = ["systemd-run", "--user", "--scope", "-q", "--expand-environment=no", "-p", "MemoryMax=12G", "-p", "MemorySwapMax=0", "--"]
MIN_FREE_GB = 16
INTEGRATE = Path(__file__).resolve().parents[2]   # read only: the faction armatures and clips
FACTIONS = ("marine", "smuggler")
ROLES = ("boarder", "cook", "sapper", "lookout")
BODIES = [f"{f}_{r}" for f in FACTIONS for r in ROLES]
SEEDS = (0, 1)
BODY_TRIS = 12000          # the shipped faction bodies hold 12000 tris each (marine.glb, smuggler.glb, measured 2026-11-23)
BODY_HEIGHT = 1.8
BODY_TEXTURE = 2048


def group_of(name: str) -> str:
    return "bodies" if name in BODIES else "siege" if name.startswith(("siege_", "marine_siege", "smuggler_siege")) else "other"


def old_glb(name: str) -> Path:
    return INTEGRATE / "assets" / "characters" / name.split("_")[0] / f"{name.split('_')[0]}.glb"


def wait_for_ram() -> None:
    while True:
        avail = int(next(l for l in Path("/proc/meminfo").read_text().splitlines() if l.startswith("MemAvailable")).split()[1]) / 1e6
        if avail >= MIN_FREE_GB:
            return
        print(f"waiting: {avail:.1f} GB available, need {MIN_FREE_GB}", flush=True)
        time.sleep(30)


def run(cmd: list, log: Path, env: dict | None = None) -> int:
    wait_for_ram()
    with log.open("w") as fh:
        return subprocess.run(CAP + [str(c) for c in cmd], stdout=fh, stderr=subprocess.STDOUT,
                              env=None if env is None else {**os.environ, **env}).returncode


def blender(script: str, log: Path, *args, env: dict | None = None) -> int:
    return run(["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", HERE / script, "--", *args], log, env)


# ---------------------------------------------------------------- prep

def prep(names: list[str]) -> Path:
    """Local matte of each concept (gen_mesh.local_matte: border colour, no RMBG-2.0, no network) and a batch job list
    with two seeds per name (job name <name>_s<seed>), for `modal run modal_trellis.py::batch`."""
    from gen_mesh import local_matte
    jobs = []
    for n in names:
        d = SP / group_of(n) / n
        d.mkdir(parents=True, exist_ok=True)
        src = CONCEPTS / group_of(n) / f"{n}.png"
        ok = local_matte(src, d / f"{n}_prep.png")
        print(f"{n:20s} matte {'ok' if ok else 'FAILED'}")
        if ok:
            jobs += [{"name": f"{n}_s{s}", "image": str(d / f"{n}_prep.png"), "seed": s, "faces": 300000, "texture": 2048} for s in SEEDS]
    out = SP / f"jobs_{group_of(names[0])}.json"
    out.write_text(json.dumps(jobs, indent=1))
    return out


# ---------------------------------------------------------------- mesh

MIN_ALBEDO = 0.09   # rebake.py's bar: good bakes 0.13-0.35, dark ones 0.001-0.08


def work_dir(name: str, seed: int) -> Path:
    return SP / group_of(name) / name / f"s{seed}"


def clean_line(log: list[str], key: str) -> str:
    return next((l[len(key):].strip() for l in log if l.startswith(key)), "")


def mesh_one(name: str, seed: int, tris: int = BODY_TRIS, height: float = BODY_HEIGHT, tex: int = BODY_TEXTURE) -> dict:
    """raw_seeds/<name>_s<seed>/raw.glb -> solid.glb -> clean.glb (rebake.one()'s steps: solidify at 3.5 x sqrt(tris)
    voxels and growth 1.12, clean_mesh with MIN_ALBEDO=0 and BAKE_REACH=auto), then the colour gate against the concept
    (hero_vehicles COLOUR_BAR, mean-Lab dE00 of a flat-lit iso render) and the Lab recolour of a dark bake."""
    import colour_gate
    from hero_vehicles import COLOUR_BAR
    from rebake import swap_albedo, tris as glb_tris
    raw = SP / "raw_seeds" / f"{name}_s{seed}" / "raw.glb"
    w = work_dir(name, seed)
    w.mkdir(parents=True, exist_ok=True)
    row = {"name": name, "seed": seed, "raw": str(raw.relative_to(HERE)), "dir": str(w.relative_to(HERE))}
    if not raw.exists():
        return row | {"status": "NO_RAW"}
    vox = min(400, max(128, int(3.5 * tris ** 0.5)))
    if rc := run([PY, "-I", HERE / "solidify.py", raw, w / "solid.glb", vox, 1.12, 0], w / "solidify.log"):
        return row | {"status": f"SOLIDIFY_FAILED rc={rc}: " + (w / "solidify.log").read_text().strip()[-200:]}
    row["solidify"] = next((l for l in (w / "solidify.log").read_text().splitlines() if l.startswith("SOLID")), "")
    if rc := blender("clean_mesh.py", w / "clean.log", raw, w / "solid.glb", w / "clean", tris, height, tex,
                     env={"MIN_ALBEDO": "0", "BAKE_REACH": "auto"}):
        return row | {"status": f"CLEAN_FAILED rc={rc}: " + (w / "clean.log").read_text().strip()[-200:]}
    log = (w / "clean.log").read_text().splitlines()
    albedo = float(clean_line(log, "CLEAN albedo mean=") or 0)
    row["clean"] = {k: clean_line(log, f"CLEAN {k}") for k in ("out:", "solid:", "uv:", "bake reach:", "raw black faces:", "wall gap")}
    row["albedo_mean"] = albedo
    stage = w / "colour_gate"   # colour_gate reads BV/concepts/<name>.png and BV/<name>/{clean.glb,clean_tex/}
    (stage / "concepts").mkdir(parents=True, exist_ok=True)
    shutil.copy(CONCEPTS / group_of(name) / f"{name}.png", stage / "concepts" / f"{name}.png")
    if not (stage / name).exists():
        (stage / name).symlink_to(w)
    colour_gate.BV = stage
    wait_for_ram()
    cg = {"bar": COLOUR_BAR, "before": colour_gate.measure(name, CAP, w / "clean.glb")}
    if albedo < MIN_ALBEDO or cg["before"]["dE00"] > COLOUR_BAR:
        if not (w / "clean_dark.glb").exists():
            shutil.copy(w / "clean.glb", w / "clean_dark.glb")
        cg["transfer"] = colour_gate.recolour(name)
        swap_albedo(w / "clean_dark.glb", w / "clean_tex" / "clean_albedo_recolour.png", w / "clean.glb")
        wait_for_ram()
        cg |= {"recoloured": True, "after": colour_gate.measure(name, CAP, w / "clean.glb")}
    else:
        cg["recoloured"] = False
    row["colour_gate"] = cg
    row["tris"] = glb_tris(w / "clean.glb")
    final_de = cg.get("after", cg["before"])["dE00"]
    row["colour_pass"] = final_de <= COLOUR_BAR
    row["status"] = "ok"
    (w / "mesh.json").write_text(json.dumps(row, indent=1))
    return row


def mesh(names: list[str]) -> None:
    for n in names:
        for s in SEEDS:
            t0 = time.time()
            r = mesh_one(n, s)
            cg = r.get("colour_gate", {})
            print(f"{n}_s{s}: {r['status'][:80]} tris={r.get('tris')} albedo={r.get('albedo_mean')} "
                  f"dE00 {cg.get('before', {}).get('dE00')} -> {cg.get('after', {}).get('dE00', '-')} "
                  f"{r.get('clean', {}).get('solid:', '')} ({time.time() - t0:.0f} s)", flush=True)


# ---------------------------------------------------------------- pick

def render(glb: Path, out: Path, px: int = 512, clip: str = "REST", frame: float | None = None) -> dict:
    out.parent.mkdir(parents=True, exist_ok=True)
    if rc := blender("showpiece_rig.py", out.with_suffix(".log"), "render", glb, out, px, clip, *([frame] if frame is not None else [])):
        raise RuntimeError(f"render failed rc={rc}: {glb}")
    return json.loads((out / "frame.json").read_text())


def concept_mask(png: Path) -> tuple:
    """(rgb float 0-255, foreground mask): not the border colour (enclosed gaps too: between the legs is background),
    opened 1 px, blobs under 2 % of the largest dropped (colour_gate.concept_fg's rule, without the erosion)."""
    import numpy as np
    from PIL import Image
    from scipy import ndimage
    import colour_gate
    rgb = np.asarray(Image.open(png).convert("RGB")).astype(np.float32)
    border = np.concatenate([rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]])
    fg = ndimage.binary_opening(np.linalg.norm(rgb - np.median(border, axis=0), axis=2) >= colour_gate.MATTE_TOL, iterations=1)
    blobs, n = ndimage.label(fg)
    if n:
        sizes = ndimage.sum(fg, blobs, range(1, n + 1))
        fg = np.isin(blobs, 1 + np.nonzero(sizes > 0.02 * sizes.max())[0])
    return rgb, fg


def fit_to(rgb, mask, H: int = 400) -> tuple:
    """Crop to the mask's bbox and scale uniformly to H px tall, centred in an H x H canvas."""
    import numpy as np
    from PIL import Image
    ys, xs = np.nonzero(mask)
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    s = H / (y1 - y0)
    w = max(1, int(round((x1 - x0) * s)))
    im = Image.fromarray(np.dstack([rgb[y0:y1, x0:x1].clip(0, 255).astype(np.uint8), (mask[y0:y1, x0:x1] * 255).astype(np.uint8)]), "RGBA")
    im = im.resize((w, H), Image.LANCZOS)
    can = Image.new("RGBA", (max(H, w), H), (0, 0, 0, 0))
    can.paste(im, ((can.width - w) // 2, 0))
    if can.width > H:
        can = can.crop(((can.width - H) // 2, 0, (can.width - H) // 2 + H, H))
    a = np.asarray(can).astype(np.float32)
    return a[..., :3], a[..., 3] > 127


def compare(concept_png: Path, render_png: Path) -> dict:
    """Silhouette IoU (bbox-fitted, uniform scale by height) and colour: mean-Lab dE00 and per-pixel dE00 over the
    overlap eroded 2 px, of one render against the concept."""
    import numpy as np
    from PIL import Image
    from scipy import ndimage
    from skimage import color
    crgb, cm = fit_to(*concept_mask(concept_png))
    r = np.asarray(Image.open(render_png).convert("RGBA")).astype(np.float32)
    rrgb, rm = fit_to(r[..., :3], r[..., 3] > 127)
    iou = float((cm & rm).sum() / (cm | rm).sum())
    both = ndimage.binary_erosion(cm & rm, iterations=2)
    lc = color.rgb2lab(crgb / 255.0)
    lr = color.rgb2lab(rrgb / 255.0)
    px = float(color.deltaE_ciede2000(lc[both], lr[both]).mean())
    mean = float(color.deltaE_ciede2000(lc[cm].mean(0), lr[rm].mean(0)))
    return {"iou": round(iou, 4), "dE00_px": round(px, 2), "dE00_mean": round(mean, 2)}


def pick(names: list[str]) -> None:
    """Both draws of each body against its concept (the shape changes on purpose: not against the old mesh). Front
    render vs the concept: silhouette IoU and colour; the back render too (a draw turned 180 degrees matches better
    from the back). The better by iou - dE00_px / 100 is the pick; pick.png shows the concept and both draws in four
    views, to LOOK at before the rig."""
    from PIL import Image, ImageDraw, ImageFont
    font = ImageFont.load_default(size=16)
    for n in names:
        concept = CONCEPTS / group_of(n) / f"{n}.png"
        rows = []
        for s in SEEDS:
            w = work_dir(n, s)
            mj = w / "mesh.json"
            m = json.loads(mj.read_text()) if mj.exists() else {"status": "NO_MESH"}
            if m.get("status") != "ok":
                rows.append({"seed": s, "status": m.get("status")})
                continue
            render(w / "clean.glb", w / "views")
            front, back = compare(concept, w / "views" / "front.png"), compare(concept, w / "views" / "back.png")
            rows.append({"seed": s, "status": "ok", "front": front, "back": back, "turned": back["dE00_px"] < front["dE00_px"] - 2,
                         "score": round(front["iou"] - front["dE00_px"] / 100, 4), "colour_gate": m["colour_gate"],
                         "tris": m["tris"], "albedo_mean": m["albedo_mean"], "solid": m["clean"]["solid:"]})
        ok = [r for r in rows if r["status"] == "ok"]
        best = max(ok, key=lambda r: r["score"]) if ok else None
        pj = SP / group_of(n) / n / "pick.json"
        prev = json.loads(pj.read_text()) if pj.exists() else {}
        out = {"name": n, "draws": rows, "pick": best["seed"] if best else None, "by": "score"}
        if "override" in prev:   # a pick made by LOOKING beats the score: kept across reruns, with its reason
            out |= {"pick": prev["override"]["seed"], "by": "look", "override": prev["override"]}
        pj.write_text(json.dumps(out, indent=1))
        T, C = 400, 300
        sheet = Image.new("RGB", (C * 5, (T + 40) * len(SEEDS)), (40, 40, 44))
        d = ImageDraw.Draw(sheet)
        for i, r in enumerate(rows):
            y = i * (T + 40)
            cim = Image.open(concept).convert("RGB")
            cim.thumbnail((C, T))
            sheet.paste(cim, ((C - cim.width) // 2, y + 40))
            for j, v in enumerate(("front", "right", "back", "left")):
                p = work_dir(n, r["seed"]) / "views" / f"{v}.png"
                if p.exists():
                    im = Image.open(p).convert("RGBA")
                    bg = Image.new("RGBA", im.size, (190, 190, 195, 255))
                    bg.alpha_composite(im)
                    bg = bg.convert("RGB")
                    bg.thumbnail((C, T))
                    sheet.paste(bg, ((j + 1) * C + (C - bg.width) // 2, y + 40))
            txt = (f"{n} seed {r['seed']}  {'PICK' if best and r['seed'] == out['pick'] else ''}  " +
                   (f"iou {r['front']['iou']}  dE00px {r['front']['dE00_px']}  back dE00px {r['back']['dE00_px']}  "
                    f"gate dE00 {r['colour_gate'].get('after', r['colour_gate']['before'])['dE00']}  recol {r['colour_gate']['recoloured']}"
                    if r["status"] == "ok" else r["status"]))
            d.text((6, y + 10), txt, fill=(240, 240, 240), font=font)
        sheet.save(SP / group_of(n) / n / "pick.png")
        print(n, "pick", out["pick"], out["by"], [(r["seed"], r.get("score"), r.get("front"), r.get("turned")) for r in rows], flush=True)


def contact(rows: list, out: Path, width: int = 800, tile_h: int = 200, heads: list | None = None) -> Path:
    """One image to LOOK at: rows of (label, [png or None, ...]), each tile on a light grey ground, `width` px wide."""
    from PIL import Image, ImageDraw, ImageFont
    font = ImageFont.load_default(size=13)
    ncol = max(len(r[1]) for r in rows)
    tw, lh = width // ncol, 18
    top = lh if heads else 0
    sheet = Image.new("RGB", (width, top + len(rows) * (tile_h + lh)), (40, 40, 44))
    d = ImageDraw.Draw(sheet)
    for j, h in enumerate(heads or []):
        d.text((j * tw + 4, 2), h, fill=(200, 200, 200), font=font)
    for i, (label, pngs) in enumerate(rows):
        y = top + i * (tile_h + lh)
        d.text((4, y + 2), label, fill=(240, 240, 240), font=font)
        for j, p in enumerate(pngs):
            if p is None or not Path(p).exists():
                continue
            im = Image.open(p).convert("RGBA")
            bg = Image.new("RGBA", im.size, (190, 190, 195, 255))
            bg.alpha_composite(im)
            bg = bg.convert("RGB")
            bg.thumbnail((tw - 4, tile_h - 4))
            sheet.paste(bg, (j * tw + (tw - bg.width) // 2, y + lh + (tile_h - bg.height) // 2))
    sheet.save(out)
    return out


def pick_contact(names: list[str]) -> Path:
    """All picks on one page: the concept, then each seed's front and side, the pick marked in the label."""
    rows = []
    for n in names:
        pk = json.loads((SP / group_of(n) / n / "pick.json").read_text())
        sc = {r["seed"]: r.get("score") for r in pk["draws"]}
        rows.append((f"{n}  PICK s{pk['pick']} ({pk['by']})  scores s0 {sc.get(0)} s1 {sc.get(1)}",
                     [CONCEPTS / group_of(n) / f"{n}.png"] + [work_dir(n, s) / "views" / f"{v}.png" for s in SEEDS for v in ("front", "right")]))
    return contact(rows, SP / f"{group_of(names[0])}_picks.png", heads=["concept", "s0 front", "s0 side", "s1 front", "s1 side"])


# ---------------------------------------------------------------- rig, gates, silhouette

HINTS = SP / "rig_hints.json"   # per body: skirt (bool), skirt_half_width, skirt_side, rigid [{bone, box, note}]
# Gate bars (Design note 2026-11-24 08:49): height within 2 cm of the old body; trunk p99 <= 5 cm outside the hit box
# and the head max <= the old head max + 2 cm; every vertex weighted, sums 1, <= 4 influences; per region stretch <= the
# old region worst x 1.25 and the area share over 1.6x <= the old share + 0.02; bones identical, hand centroid within
# 3 cm of the old.
HEIGHT_TOL, TRUNK_P99, HEAD_MARGIN, STRETCH_K, AREA_MARGIN, HAND_TOL, BONE_TOL = 0.02, 0.05, 0.02, 1.25, 0.02, 0.03, 1e-4
SEAM_TOL = 0.001   # the copies of a vertex split at a UV seam stay within 1 mm in every sampled frame (else the seam opens)
# Fit move (Design note 09:13): per region, the most the rig's fit moved a rest vertex from the static input must not
# exceed 2 x the region's widest gap between the input and the OLD rig + 3 cm (showpiece_gates.py: the reasoning). A
# fit moves a part onto the old body's matching part, never farther. Control: smuggler_boarder rigged with the thumbs
# cut out of the arm chain moved a thumb 0.258 m (arms).
SIL_PX, SIL_SS, SIL_BAR = 28.0, 4, 0.90   # tests/suites/roles.gd: 28 px figure, 4x4 samples a pixel, alike at soft IoU 0.90


def rig_dir(name: str) -> Path:
    return SP / group_of(name) / name


def src_of(name: str, seed: int) -> Path:
    """The static input of the rig and the gates: the fused-arm cut (clean_cut.glb, `cut` command) when there is one."""
    w = work_dir(name, seed)
    return w / "clean_cut.glb" if (w / "clean_cut.glb").exists() else w / "clean.glb"


def cut(name: str, seed: int) -> dict:
    """Design note 09:49 (a): cut the bridge faces between forearm and flank of <name>'s seed, cap both sides, write
    <seed dir>/clean_cut.glb (rig + gates then use it). The report (and a refusal) in <seed dir>/cut.json."""
    w = work_dir(name, seed)
    prev = w / "clean_cut.prev.glb"
    if (w / "clean_cut.glb").exists():
        (w / "clean_cut.glb").replace(prev)   # a refused cut keeps the last good one (the arm cut) in place
    hints = json.loads(HINTS.read_text()) if HINTS.exists() else {}
    (w / "cut_hints.json").write_text(json.dumps(hints.get(name, {}), indent=1))
    rc = blender("showpiece_rig.py", w / "cut.log", "cut", old_glb(name), w / "clean.glb", w / "clean_cut.glb", w / "cut_hints.json", w / "cut.json")
    rep = json.loads((w / "cut.json").read_text()) if (w / "cut.json").exists() else {}
    if not (w / "clean_cut.glb").exists() and prev.exists():
        prev.replace(w / "clean_cut.glb")
        print(f"{name} s{seed}: cut refused or failed: the previous clean_cut.glb is back", flush=True)
    print(f"{name} s{seed}: leg {rep.get('leg')}", flush=True)
    print(f"{name} s{seed}: cut rc={rc} pass={rep.get('pass')} faces={rep.get('faces_cut')} holes={[(h['kind'], h['verts']) for h in rep.get('holes', [])]} "
          f"open {rep.get('open_edges_before')}->{rep.get('open_edges_after')} islands {rep.get('island_Left')} {rep.get('island_Right')} {rep.get('refused') or ''}", flush=True)
    return rep


def rig(names: list[str]) -> None:
    hints = json.loads(HINTS.read_text()) if HINTS.exists() else {}
    for n in names:
        d = rig_dir(n)
        pk = json.loads((d / "pick.json").read_text())
        src = src_of(n, pk["pick"])
        h = d / "hints.json"
        h.write_text(json.dumps(hints.get(n, {}), indent=1))
        rc = blender("showpiece_rig.py", d / "rig.log", "rig", old_glb(n), src, d / f"{n}.glb", h, d / "rig.json")
        line = next((l for l in (d / "rig.log").read_text().splitlines() if l.startswith("RIG ")), "")
        print(f"{n}: rig rc={rc} seed {pk['pick']} {line[:600]}", flush=True)


def gate_rows(new: dict, old: dict) -> dict:
    g = {}
    dh = abs(new["height"]["height"] - old["height"]["height"])
    g["height"] = {"pass": dh <= HEIGHT_TOL, "new": new["height"]["height"], "old": old["height"]["height"], "bar": f"|diff| <= {HEIGHT_TOL}"}
    hb, ohb = new["hitbox"], old["hitbox"]
    g["hitbox"] = {"pass": hb["trunk_p99_out"] <= TRUNK_P99 and hb["head_max_out"] <= ohb["head_max_out"] + HEAD_MARGIN,
                   "trunk_p99": hb["trunk_p99_out"], "trunk_bar": TRUNK_P99, "old_trunk_p99": ohb["trunk_p99_out"],
                   "head_max": hb["head_max_out"], "head_bar": round(ohb["head_max_out"] + HEAD_MARGIN, 4),
                   "old_head_max": ohb["head_max_out"], "trunk_worst": [hb["trunk_worst_bone"], hb["trunk_worst_vertex"]]}
    w = new["weights"]
    g["weights"] = {"pass": w["unweighted"] == 0 and w["max_sum_err"] < 1e-3 and w["max_influences"] <= 4, **w}
    reg = {k: {"new": new["stretch_region_max"][k], "bar": round(old["stretch_region_max"][k] * STRETCH_K, 3), "old": old["stretch_region_max"][k]}
           for k in old["stretch_region_max"]}
    area_bar = round(old["stretch_area_max"] + AREA_MARGIN, 4)
    worst_clip = {k: max(new["stretch"], key=lambda c: new["stretch"][c]["region_max"].get(k, 0)) for k in reg}
    g["stretch"] = {"pass": all(v["new"] <= v["bar"] for v in reg.values()) and new["stretch_area_max"] <= area_bar and old["clips"] == new["clips"],
                    "regions": reg, "worst_clip": worst_clip, "area_over_1_6": new["stretch_area_max"], "area_bar": area_bar,
                    "old_area": old["stretch_area_max"], "clips": new["clips"], "clips_match": old["clips"] == new["clips"]}
    import numpy as np
    # the body's bones must all be there and unmoved; extra bones may only be a garment's own (Cloth_*, garment-mesh-7)
    extra = set(new["bones"]) - set(old["bones"])
    same = set(old["bones"]) <= set(new["bones"]) and all(x.startswith("Cloth_") for x in extra)
    bd = max(float(np.abs(np.array(new["bones"][b]) - np.array(old["bones"][b])).max()) for b in old["bones"]) if same else 9.0
    hd = {s: round(float(np.linalg.norm(np.array(new["hands"][s]["centroid"]) - np.array(old["hands"][s]["centroid"]))), 4) for s in ("Left", "Right")}
    g["hands"] = {"pass": bd <= BONE_TOL and max(hd.values()) <= HAND_TOL, "bones_max_diff": round(bd, 6), "centroid_off": hd, "bar": HAND_TOL,
                  "glove_p90": {s: new["hands"][s]["p90_from_wrist"] for s in ("Left", "Right")},
                  "old_glove_p90": {s: old["hands"][s]["p90_from_wrist"] for s in ("Left", "Right")}} | ({"garment_bones_not_compared": sorted(extra)} if extra else {})
    sm = new.get("seams", {})
    g["seams"] = {"pass": "max_open_m" in sm and sm["max_open_m"] <= SEAM_TOL, "max_open_m": sm.get("max_open_m"), "bar": SEAM_TOL,
                  "split_verts": sm.get("split_verts"), "old_max_open_m": old.get("seams", {}).get("max_open_m")}
    mv = new.get("move", {})
    g["move"] = {"pass": bool(mv.get("bar")) and all(mv["region_max"][k] <= b for k, b in mv["bar"].items()),
                 "region_max": mv.get("region_max"), "bar": mv.get("bar"), "bar_rule": mv.get("bar_rule"), "worst": mv.get("worst"),
                 "error": mv.get("error")}
    return g


def gates(names: list[str]) -> None:
    for n in names:
        d = rig_dir(n)
        fac = n.split("_")[0]
        src = src_of(n, json.loads((d / "pick.json").read_text())["pick"])
        rc = blender("showpiece_gates.py", d / "gates.log", d / f"{n}.glb", d / "gates.json", 12, src, old_glb(n))
        if rc:
            print(f"{n}: gates rc={rc} " + (d / "gates.log").read_text()[-300:])
            continue
        new, old = json.loads((d / "gates.json").read_text()), json.loads((SP / "old" / f"{fac}_gates.json").read_text())
        g = gate_rows(new, old)
        (d / "gate_result.json").write_text(json.dumps(g, indent=1))
        print(f"{n}: " + "  ".join(f"{k} {'PASS' if v['pass'] else 'FAIL'}" for k, v in g.items()), flush=True)
        print("   height", g["height"]["new"], "hitbox trunk p99", g["hitbox"]["trunk_p99"], "head", g["hitbox"]["head_max"], "/", g["hitbox"]["head_bar"],
              "stretch", {k: f"{v['new']}/{v['bar']}" for k, v in g["stretch"]["regions"].items()}, "area", g["stretch"]["area_over_1_6"], "/", g["stretch"]["area_bar"],
              "hands", g["hands"]["centroid_off"], "glove", g["hands"]["glove_p90"], "seam open", g["seams"]["max_open_m"], "move", {k: f"{v}/{(g['move']['bar'] or {}).get(k)}" for k, v in (g["move"]["region_max"] or {}).items()}, flush=True)


def alt(name: str, seed: int) -> dict:
    """Rig + gate the OTHER seed of a body into <body>/alt_s<seed>/ (the picked GLB is untouched): Design note 09:49 (b)."""
    d = rig_dir(name) / f"alt_s{seed}"
    d.mkdir(exist_ok=True)
    src = src_of(name, seed)
    hints = json.loads(HINTS.read_text()) if HINTS.exists() else {}
    (d / "hints.json").write_text(json.dumps(hints.get(name, {}), indent=1))
    rc = blender("showpiece_rig.py", d / "rig.log", "rig", old_glb(name), src, d / f"{name}.glb", d / "hints.json", d / "rig.json")
    print(f"{name} s{seed}: rig rc={rc}", flush=True)
    rc = rc or blender("showpiece_gates.py", d / "gates.log", d / f"{name}.glb", d / "gates.json", 12, src, old_glb(name))
    if rc:
        print((d / "gates.log").read_text()[-400:]); return {}
    g = gate_rows(json.loads((d / "gates.json").read_text()), json.loads((SP / "old" / f"{name.split('_')[0]}_gates.json").read_text()))
    (d / "gate_result.json").write_text(json.dumps(g, indent=1))
    print(f"{name} s{seed}: " + "  ".join(f"{k} {'PASS' if v['pass'] else 'FAIL'}" for k, v in g.items()), flush=True)
    print("   hitbox trunk p99", g["hitbox"]["trunk_p99"], "stretch", {k: f"{v['new']}/{v['bar']}" for k, v in g["stretch"]["regions"].items()},
          "area", g["stretch"]["area_over_1_6"], "/", g["stretch"]["area_bar"], "move", g["move"]["region_max"], flush=True)
    return g


SHEET_POSES = (("walk", "front"), ("walk", "right"), ("cheer", "front"), ("death", "right"), ("strafe_r", "front"))


def sheet(names: list[str]) -> None:
    """One sheet per rigged body: the concept and the rest pose in 4 views; then 5 posed views, each clip at the frame
    of its worst edge stretch (gates.json), to LOOK at where the skin is pulled most."""
    for n in names:
        d = rig_dir(n)
        g = json.loads((d / "gates.json").read_text())
        glb = d / f"{n}.glb"
        render(glb, d / "sheet" / "rest")
        for c in dict(SHEET_POSES):
            render(glb, d / "sheet" / c, 512, c, g["stretch"][c]["worst"]["frame"])
        rows = [(f"{n}  rest (concept, front, right, back, left)", [CONCEPTS / group_of(n) / f"{n}.png"] +
                 [d / "sheet" / "rest" / f"{v}.png" for v in ("front", "right", "back", "left")]),
                ("worst-stretch frames: " + ", ".join(f"{c} {v} f{g['stretch'][c]['worst']['frame']} x{g['stretch'][c]['max']}" for c, v in SHEET_POSES),
                 [d / "sheet" / c / f"{v}.png" for c, v in SHEET_POSES])]
        print(contact(rows, d / f"{n}_sheet.png", tile_h=300), flush=True)


def faction_contact(names: list[str]) -> list[Path]:
    """One image per faction to LOOK at (800 px): per body the concept, rest front and right, then walk front, cheer
    front and death right at each clip's worst-stretch frame (the sheet renders; run `sheet` first)."""
    outs = []
    for fac in FACTIONS:
        rows = []
        for n in [n for n in names if n.startswith(fac + "_")]:
            d = rig_dir(n)
            rows.append((n, [CONCEPTS / group_of(n) / f"{n}.png", d / "sheet" / "rest" / "front.png", d / "sheet" / "rest" / "right.png",
                             d / "sheet" / "walk" / "front.png", d / "sheet" / "cheer" / "front.png", d / "sheet" / "death" / "right.png"]))
        # mesh-8 (main 10:36): the old shared body beside the new ones, at the old gates' worst-stretch frames
        old, og = old_glb(f"{fac}_boarder"), json.loads((SP / "old" / f"{fac}_gates.json").read_text())
        od = SP / "old" / f"{fac}_sheet"
        if not (od / "rest" / "front.png").exists():
            render(old, od / "rest")
        for c in ("walk", "cheer", "death"):
            if not (od / c / "front.png").exists():
                render(old, od / c, 512, c, og["stretch"][c]["worst"]["frame"])
        kept = [n for n in BODIES if n.startswith(fac + "_") and n not in names]
        rows.append((f"OLD {fac} body (shared), kept by: {', '.join(k.split('_')[1] for k in kept) or 'none'}",
                     [None, od / "rest" / "front.png", od / "rest" / "right.png", od / "walk" / "front.png", od / "cheer" / "front.png", od / "death" / "right.png"]))
        if rows:
            outs.append(contact(rows, SP / f"bodies_{fac}_contact.png", tile_h=220,
                                heads=["concept", "rest front", "rest right", "walk (worst)", "cheer (worst)", "death (worst)"]))
            print(outs[-1], flush=True)
    return outs


def rest_contact(names: list[str]) -> Path:
    """One image to LOOK at (800 px): per body the concept and the rigged rest pose front, right, back."""
    rows = []
    for n in names:
        d = rig_dir(n)
        render(d / f"{n}.glb", d / "rest")
        rows.append((n, [CONCEPTS / group_of(n) / f"{n}.png"] + [d / "rest" / f"{v}.png" for v in ("front", "right", "back")]))
    out = contact(rows, SP / f"rest_{'_'.join(sorted({n.split('_')[0] for n in names}))}.png", tile_h=180,
                  heads=["concept", "rest front", "rest right", "rest back"])
    print(out, flush=True)
    return out


def manifest(names: list[str], ship: list[str] | None = None) -> Path:
    """build/showpiece/manifest.json: per model the file, tris, size, markers, every gate (PASS/FAIL, numbers, bars),
    the rig rules used (skirt, rigid boxes, hit-box fit), the Modal draws; the silhouette gate for the 8 bodies."""
    import numpy as np
    mf = json.loads((SP / "manifest.json").read_text()) if (SP / "manifest.json").exists() else {"models": {}}
    jobs = {j["name"] for j in json.loads((SP / "jobs_bodies.json").read_text())} if (SP / "jobs_bodies.json").exists() else set()
    for n in names:
        d = rig_dir(n)
        g, gr = json.loads((d / "gates.json").read_text()), json.loads((d / "gate_result.json").read_text())
        rj, pk = json.loads((d / "rig.json").read_text()), json.loads((d / "pick.json").read_text())
        lo, hi = np.array(g["height"]["bbox"][0]), np.array(g["height"]["bbox"][1])
        mf["models"][n] = {
            "name": n, "group": group_of(n), "glb": str((d / f"{n}.glb").relative_to(SP)), "sheet": str((d / f"{n}_sheet.png").relative_to(SP)),
            "tris": g["tris"], "verts": g["verts"], "size_m": {"x": round(float(hi[0] - lo[0]), 3), "y": round(float(hi[1] - lo[1]), 3), "z": round(float(hi[2] - lo[2]), 3)},
            "markers": f"none of its own: bound to the {n.split('_')[0]} armature (bones identical to the shipped body, so grips, muzzles and seat boxes hold)",
            "seed_pick": pk["pick"], "modal_draws": sorted(j for j in jobs if j.startswith(n + "_s")),
            "gates": {k: ("PASS" if v["pass"] else "FAIL") for k, v in gr.items()}, "gate_numbers": gr,
            # mesh-8 (main 10:36): only a body that passes every gate ships; the rest keep the old faction body
            "ships": None if ship is None else n in ship,
            "fails": [k for k, v in gr.items() if not v["pass"]],
            "rig": {"chains": rj.get("chains"), "fit": rj.get("fit"), "hitbox_fit": rj.get("hitbox_fit"), "skirt": rj.get("skirt"),
                    "rigid": rj.get("rigid"), "smooth": rj.get("smooth"), "arm_fit": {s_: rj[f"arm_{s_}"] for s_ in ("Left", "Right")}},
        }
    mf["rules"] = {
        "skirt": "hint skirt: vertices below the hip line, farther than the old leg-tube radius (p90) from every thigh/shin bone, above the "
                 "shin band top (z 0.43) and not on an arm/hand/shoulder/boot chain, blend to Hips + LeftUpLeg + RightUpLeg by x across the "
                 "skirt (Hips alone at the centre, up to skirt_side 0.85 of a thigh at the sides), faded in over 3 cm past the tube and 8 cm "
                 "below the hip line; never a shin bone",
        "chains": "a chain is a root bone and all its descendants in the old armature (thumbs included)",
        "hitbox_fit": "non-limb parts outside the shared head sphere + torso box: out < 2 cm unchanged; trunk bends toward 4.5 cm, head "
                      "toward the old head max + 1.5 cm (fairness: a shot at a visible belly hits; every role keeps the same hit box)",
        "rigid": "rig_hints.json rigid boxes: weight 1 on one torso or hip bone, no new bones",
        "move": "per region, the fit's largest vertex move from the static input <= 2 x the region's widest gap to the old rig + 3 cm"}
    if (SP / "silhouette.json").exists():
        mf["silhouette"] = json.loads((SP / "silhouette.json").read_text())
    if (SP / "silhouette_ship.json").exists():
        mf["silhouette_shipped_set"] = json.loads((SP / "silhouette_ship.json").read_text())
    if ship is not None:
        mf["ship"] = {"new_body": sorted(ship), "keeps_old_body": {n: mf["models"][n]["fails"] for n in names if n not in ship}}
    (SP / "manifest.json").write_text(json.dumps(mf, indent=1, default=float))
    print(SP / "manifest.json", flush=True)
    return SP / "manifest.json"


def grid(names: list[str], z0: float = 0.4, z1: float = 1.6, half: float = 0.5) -> None:
    """The fitted rest pose, front (x right) and right side (y right: the back is on the right), cropped to z0..z1 and
    |x|, |y| <= half, with a 10 cm grid (labels every 20 cm): to read the rigid boxes of rig_hints.json off the picture."""
    from PIL import Image, ImageDraw, ImageFont
    font = ImageFont.load_default(size=11)
    for n in names:
        d = rig_dir(n)
        fr = render(d / f"{n}.glb", d / "sheet" / "rest_hi", 1024)
        c, L, px = fr["ctr"], fr["ortho_scale"], fr["px"]
        W = 400
        k = W / (2 * half)
        out = Image.new("RGB", (2 * W, int((z1 - z0) * k) + 20), (40, 40, 44))
        for i, (v, ax) in enumerate((("front", 0), ("right", 1))):
            im = Image.open(d / "sheet" / "rest_hi" / f"{v}.png").convert("RGBA")
            bg = Image.new("RGBA", im.size, (190, 190, 195, 255))
            bg.alpha_composite(im)
            s_ = px / L   # px per metre in the render
            box = (int((-half - c[ax]) * s_ + px / 2), int(px / 2 - (z1 - c[2]) * s_), int((half - c[ax]) * s_ + px / 2), int(px / 2 - (z0 - c[2]) * s_))
            crop = bg.crop(box).resize((W, int((z1 - z0) * k)))
            dr = ImageDraw.Draw(crop)
            for t in [round(-half + 0.1 * j, 2) for j in range(int(2 * half / 0.1) + 1)]:
                u = (t + half) * k
                dr.line([(u, 0), (u, crop.height)], fill=(255, 60, 60) if abs(t) < 1e-6 else (90, 90, 160), width=1)
                if round(t * 10) % 2 == 0:
                    dr.text((u + 2, 2), f"{'xy'[ax]}{t:+.1f}", fill=(20, 20, 120), font=font)
            for t in [round(z0 + 0.1 * j, 2) for j in range(int((z1 - z0) / 0.1) + 1)]:
                vv = (z1 - t) * k
                dr.line([(0, vv), (W, vv)], fill=(90, 90, 160), width=1)
                if round(t * 10) % 2 == 0:
                    dr.text((2, vv + 1), f"z{t:.1f}", fill=(20, 20, 120), font=font)
            out.paste(crop, (i * W, 20))
        ImageDraw.Draw(out).text((4, 3), f"{n} fitted rest: front (x) | right side (y, back to the right); 10 cm grid", fill=(240, 240, 240), font=font)
        out.save(d / "grid.png")
        print(d / "grid.png", flush=True)


def raster(V, T, axis: int, px_per_m: float, grid: tuple) -> "np.ndarray":
    """roles.gd's silhouette: orthographic, the unit's origin on the middle column, the ground on the bottom row,
    SIL_SS x SIL_SS samples a pixel, a pixel's value = its covered share. axis 0: front (x across), 1: side (y across)."""
    import numpy as np
    from PIL import Image, ImageDraw
    w, h = grid[0] * SIL_SS, grid[1] * SIL_SS
    s = px_per_m * SIL_SS
    pts = np.stack([w / 2 + V[:, axis] * s, h - V[:, 2] * s], 1)
    im = Image.new("L", (w, h), 0)
    dr = ImageDraw.Draw(im)
    for t in T:
        dr.polygon([tuple(pts[i]) for i in t], fill=1)
    a = np.asarray(im, dtype=np.float32)
    return a.reshape(grid[1], SIL_SS, grid[0], SIL_SS).mean((1, 3))


def silhouette(names: list[str] | None = None, ship: list[str] | None = None) -> dict:
    """The 8 bodies alone in their idle pose (gates npz, the first idle frame), solid black at 28 px, front and side,
    soft IoU pair by pair; bar 0.90 (roles.gd ALIKE_IOU). The old shared body is the control: two roles on one faction
    body are the same figure (IoU 1.00), so it fails by design."""
    import itertools
    import numpy as np
    from PIL import Image
    names = names or BODIES
    ppm = SIL_PX / BODY_HEIGHT
    grid = (40, 32)
    figs = {}
    for n in names:   # ship given (mesh-8): the shipped set, a role whose new body fails keeps the old faction body
        z = np.load(rig_dir(n) / "gates.npz" if ship is None or n in ship else SP / "old" / f"{n.split('_')[0]}_gates.npz")
        figs[n] = z["idle"], z["tris"]
    res = {"bar": SIL_BAR, "px": SIL_PX, "method": "roles.gd soft IoU of 4x4-sampled coverage, bodies alone (no gun, no prop), idle frame 1"}
    strips = []
    for view, axis in (("front", 0), ("side", 1)):
        masks = {n: raster(V, T, axis, ppm, grid) for n, (V, T) in figs.items()}
        pairs = {f"{a} / {b}": round(float(np.minimum(masks[a], masks[b]).sum() / np.maximum(masks[a], masks[b]).sum()), 3)
                 for a, b in itertools.combinations(names, 2)}
        worst = max(pairs, key=pairs.get)
        res[view] = {"max_iou": pairs[worst], "max_pair": worst, "alike": [p for p, v in pairs.items() if v >= SIL_BAR],
                     "area_px": {n: round(float(m.sum()), 1) for n, m in masks.items()}, "pairs": pairs}
        strips.append(np.concatenate([1 - masks[n] for n in names], 1))
    old = {}
    for fac in FACTIONS:
        z = np.load(SP / "old" / f"{fac}_gates.npz")
        old[fac] = {v: raster(z["idle"], z["tris"], ax, ppm, grid) for v, ax in (("front", 0), ("side", 1))}
    res["old_control"] = {v: {"marine_vs_marine_other_role": 1.0,
                              "marine_vs_smuggler": round(float(np.minimum(old["marine"][v], old["smuggler"][v]).sum() / np.maximum(old["marine"][v], old["smuggler"][v]).sum()), 3)}
                          for v in ("front", "side")}
    res["pass"] = all(not res[v]["alike"] for v in ("front", "side"))
    tag = "" if ship is None else "_ship"
    if ship is not None:
        res["set"] = {n: ("new" if n in ship else "old") for n in names}
    (SP / f"silhouette{tag}.json").write_text(json.dumps(res, indent=1))
    img = Image.fromarray((np.concatenate(strips, 0) * 255).astype(np.uint8)).resize((len(names) * grid[0] * 8, 2 * grid[1] * 8), Image.NEAREST)
    img.save(SP / f"silhouette{tag}.png")
    print("silhouette", {v: (res[v]["max_iou"], res[v]["max_pair"], len(res[v]["alike"])) for v in ("front", "side")}, "old control", res["old_control"], "PASS" if res["pass"] else "FAIL")
    return res


if __name__ == "__main__":
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "prep":
        print(prep(args or BODIES))
    elif cmd == "mesh":
        mesh(args or BODIES)
    elif cmd == "pick":
        pick(args or BODIES)
    elif cmd == "pick_contact":
        print(pick_contact(args or BODIES))
    elif cmd == "rig":
        rig(args or BODIES)
    elif cmd == "gates":
        gates(args or BODIES)
    elif cmd == "grid":
        grid(args or BODIES)
    elif cmd == "sheet":
        sheet(args or BODIES)
    elif cmd == "faction_contact":
        faction_contact(args or BODIES)
    elif cmd == "manifest":
        manifest(args or BODIES)
    elif cmd == "manifest_ship":   # manifest_ship <the shipping bodies>: all 8 recorded, ships true/false, the gates each kept-old body fails
        manifest(BODIES, args)
    elif cmd == "rest_contact":
        rest_contact(args or BODIES)
    elif cmd == "cut":
        cut(args[0], int(args[1]))
    elif cmd == "alt":
        alt(args[0], int(args[1]))
    elif cmd == "silhouette":
        silhouette(args or None)
    elif cmd == "silhouette_ship":   # silhouette_ship <the shipping bodies>: the 8 roles, the rest on the old faction body
        silhouette(None, args)
    else:
        sys.exit(f"unknown command {cmd}")
