"""Raw plan-B GLBs -> clean game meshes, each compared with the mesh it replaces. Local; no network, no Modal.

Every step runs in a systemd scope with MemoryMax=12G and no swap (rc 137 = the cap hit: that mesh fails, the machine
lives; 2026-11-23 one unbounded python reached 41 GB and the kernel killed the session). One mesh at a time, and a mesh
starts only when 16 GB of RAM is available. The likeness is measured after each step (raw, solid, final), so a shape the
generator changed (raw already differs from the old mesh) is told from damage done by a local step.

usage: tools/character_pipeline/.venv/bin/python -I rebake.py [name ...]      (default: every name in list.json)
Reads build/rebake/list.json (name, old_path, tris, height_m, texture, floor_m) and build/rebake/raw/<name>/raw.glb
(from `modal run modal_trellis.py::batch`). Per name, into build/<name>_nc_free/: solidify.py, clean_mesh.py with the
parameters the old mesh was built with, the colour gate (and the Lab recolour of a dark bake), raise_floor.py when
floor_m is set, then likeness.py against the shipped GLB at <old_path> (relative to the game root). Writes <name>.glb
there, the sheet to build/rebake/sheets/<name>.png, and the row to build/rebake/manifest.json (tris, likeness
numbers, PASS/FAIL, rig method).

Several draws: with no raw/<name>/raw.glb, every build/rebake/raw_seeds/<name>_s<seed>/raw.glb (a batch whose job
names are <name>_s<seed>) goes through the same steps in build/<name>_nc_free/seed<seed>/, and the better one by the
likeness gate becomes <name>.glb (`seeds` in the row holds both).
"""
from __future__ import annotations

import json
import math
import os
import shutil
import struct
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from likeness import LIMITS  # noqa: E402
from hero_vehicles import COLOUR_BAR  # noqa: E402  (mean-Lab dE00 of a flat-lit iso render vs the concept; 11)
GAME = HERE.parent.parent
BUILD = HERE / "build"
REB = BUILD / "rebake"
PY = HERE / ".venv" / "bin" / "python"
CAP = ["systemd-run", "--user", "--scope", "-q", "--expand-environment=no", "-p", "MemoryMax=12G", "-p", "MemorySwapMax=0", "--"]
MIN_FREE_GB = 16
MAX_GROWTH = {"bushes": 1.6}   # foliage is perforated at the voxel scale: a harder closing (genus 503 -> 107) is the only way to a decimatable hull
PICK_NOTES = {"sandbags": "no crates (draw)"}   # what the numbers do not say, for the design owner's pick
KEEP_THIN = {"sandbags"}   # a ground plate one voxel thick (solidify.py keep_thin): 4 plate holes, genus 4 -> 0, iou 0.929 -> 0.940
TRIS_SLACK = 1.25   # the clean mesh may hold up to this many times the target (the ammo store's 10576 for 3000 was a sponge)
YAW_TRY_BELOW = 0.90   # raw iou under this: the generator may have turned the model (the fish came back 90 degrees off, iou 0.26)
MIN_ALBEDO = 0.09      # clean_mesh.py's own bar: good props bake 0.13-0.35, dark ones 0.001-0.08 (the fish: 0.074)
MAX_MISSES = 0.05      # bake rays that find no raw surface within the measured reach (sandbags: 0.518 at the old reach, 0.032 now)


def glb_parts(b: bytes) -> tuple[dict, bytes]:
    n = struct.unpack_from("<I", b, 12)[0]
    m = struct.unpack_from("<I", b, 20 + n)[0]
    return json.loads(b[20:20 + n]), b[28 + n:28 + n + m]


def glb_pack(j: dict, bin_: bytes) -> bytes:
    js = json.dumps(j, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    bin_ += b"\0" * (-len(bin_) % 4)
    return (struct.pack("<III", 0x46546C67, 2, 28 + len(js) + len(bin_)) + struct.pack("<II", len(js), 0x4E4F534A) + js
            + struct.pack("<II", len(bin_), 0x004E4942) + bin_)


def yaw_glb(src: Path, dst: Path, deg: int) -> None:
    """Turn a GLB about the up axis (glTF +Y) by deg: one new root node, the binary chunk unchanged. solidify.py
    (trimesh) and clean_mesh.py (parent_clear + transform_apply) both bake the node transform into the mesh."""
    j, bin_ = glb_parts(src.read_bytes())
    a = math.radians(deg) / 2
    sc = j["scenes"][j.get("scene", 0)]
    j["nodes"].append({"name": f"yaw{deg}", "rotation": [0.0, math.sin(a), 0.0, math.cos(a)], "children": sc["nodes"]})
    sc["nodes"] = [len(j["nodes"]) - 1]
    dst.write_bytes(glb_pack(j, bin_))


def swap_albedo(glb: Path, png: Path, out: Path) -> None:
    """Put png (same size) in place of the GLB's base-colour image; the binary chunk is rebuilt view by view."""
    j, bin_ = glb_parts(glb.read_bytes())
    img = j["images"][j["textures"][j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]]
    new = bytearray()
    for i, v in enumerate(j["bufferViews"]):
        o = v.get("byteOffset", 0)
        data = png.read_bytes() if i == img["bufferView"] else bin_[o:o + v["byteLength"]]
        new += b"\0" * (-len(new) % 4)
        v["byteOffset"], v["byteLength"] = len(new), len(data)
        new += data
    img["mimeType"] = "image/png"
    j["buffers"][0]["byteLength"] = len(new)
    out.write_bytes(glb_pack(j, bytes(new)))


def tris(glb: Path) -> int:
    j, _ = glb_parts(glb.read_bytes())
    return sum(j["accessors"][p["indices"]]["count"] // 3 for m in j["meshes"] for p in m["primitives"])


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


def likeness(old: Path, new: Path, out: Path, fit: bool) -> tuple[int, dict]:
    rc = run([PY, "-I", HERE / "likeness.py", old, new, out], out.with_suffix(".log"), {"LIKENESS_FIT": "1"} if fit else None)
    f = out / "likeness.json"
    return rc, ({k: round(v, 4) for k, v in json.loads(f.read_text())["mean"].items()} if rc != 2 and f.exists() else {})


def blender(script: str, log: Path, *args, env: dict | None = None) -> int:
    return run(["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", HERE / script, "--", *args], log, env)


def fail(row: dict, status: str, rc: int = 0) -> dict:
    return row | {"status": status + (" (rc 137: the 12 GB cap was hit)" if rc in (137, -9) else ""), "result": "FAIL"}


def score(r: dict) -> tuple:
    """Order two draws of one mesh: a PASS first, then the most likeness limits met, then iou + ssim - dE00/100."""
    m = r.get("likeness") or {}
    met = sum((m[k] <= lim) if k == "dE00" else (m[k] >= lim) for k, lim in LIMITS.items() if k in m)
    return (r.get("result") == "PASS", r.get("status") == "ok", met, m.get("iou", 0) + m.get("ssim", 0) - m.get("dE00", 100) / 100)


def face_old(old: Path, work: Path, steps: dict) -> int:
    """The generator sometimes turns the model about the up axis (the fish: 90 degrees, raw iou 0.26). Under
    YAW_TRY_BELOW, measure the raw at 90/180/270 degrees too and keep the turn with the best iou + ssim as raw.glb."""
    if steps["raw"].get("iou", 0) >= YAW_TRY_BELOW:
        return 0
    best, deg_best = steps["raw"], 0
    for deg in (90, 180, 270):
        yaw_glb(work / "raw_yaw0.glb", work / f"raw_yaw{deg}.glb", deg)
        _, m = likeness(old, work / f"raw_yaw{deg}.glb", work / f"likeness_raw_yaw{deg}", fit=True)
        if m and m["iou"] + m["ssim"] > best.get("iou", 0) + best.get("ssim", 0):
            best, deg_best = m, deg
    if deg_best:
        shutil.copy(work / f"raw_yaw{deg_best}.glb", work / "raw.glb")
        steps["raw"] = best | {"yaw0": steps["raw"]}
    return deg_best


def finish(item: dict, work: Path, old: Path) -> tuple[int, dict, str | None]:
    """clean.glb -> <name>.glb (raise_floor.py when floor_m is set) and its likeness to the shipped mesh:
    (rc, numbers, error or None)."""
    final = work / f"{item['name']}.glb"
    if item.get("floor_m"):
        if rc := blender("raise_floor.py", work / "floor.log", work / "clean.glb", final, item["floor_m"]):
            return rc, {}, "FLOOR_FAILED"
    else:
        shutil.copy(work / "clean.glb", final)
    rc, m = likeness(old, final, work / "likeness", fit=False)
    return rc, m, None if rc != 2 and m else "LIKENESS_RENDER_FAILED"


def colour(name: str, item: dict, work: Path, albedo: float, old: Path) -> tuple[dict, int, dict, str | None]:
    """hero_vehicles.py's colour gate on clean.glb (mean-Lab dE00, flat-lit iso render vs the concept's foreground)
    and, for a dark bake (albedo under MIN_ALBEDO or the gate over COLOUR_BAR), its fix: colour_gate.recolour's Lab
    mean/std transfer from the concept to the texels, swapped into clean.glb (the dark one stays as clean_dark.glb).
    The shipped mesh is the colour the design owner approved, so a dark bake whose final already matches it (likeness dE00
    within LIMITS) is kept ("kept" in the row). Measured 2026-11-23: the smuggler ship and the sloop are darker than
    their concepts in the shipped game too; recoloured toward the concept they missed the shipped mesh by dE00 20.1
    and 17.9, kept they hit it at 3.5 and 2.0. Returns (colour_gate row, rc, final likeness, error or None)."""
    import colour_gate
    stage = work / "colour_gate"   # colour_gate reads BV/concepts/<name>.png and BV/<name>/{clean.glb,clean_tex/}
    (stage / "concepts").mkdir(parents=True, exist_ok=True)
    shutil.copy(HERE / item["source_image"], stage / "concepts" / f"{name}.png")
    if not (stage / name).exists():
        (stage / name).symlink_to(work)
    colour_gate.BV = stage
    wait_for_ram()
    out = {"bar": COLOUR_BAR, "albedo_mean": albedo, "before": colour_gate.measure(name, CAP, work / "clean.glb")}
    rc, m, err = finish(item, work, old)
    if err or (albedo >= MIN_ALBEDO and out["before"]["dE00"] <= COLOUR_BAR):
        return out | {"recoloured": False}, rc, m, err
    if m["dE00"] <= LIMITS["dE00"]:
        return out | {"recoloured": False, "kept": f"matches the shipped mesh (likeness dE00 {m['dE00']})"}, rc, m, err
    shutil.copy(work / "clean.glb", work / "clean_dark.glb")
    out["transfer"] = colour_gate.recolour(name)
    swap_albedo(work / "clean_dark.glb", work / "clean_tex" / "clean_albedo_recolour.png", work / "clean.glb")
    wait_for_ram()
    out |= {"recoloured": True, "after": colour_gate.measure(name, CAP, work / "clean.glb")}
    return (out, *finish(item, work, old))


def one(item: dict, raw: Path | None = None, work: Path | None = None, tag: str | None = None) -> dict:
    name = item["name"]
    work = work or BUILD / f"{name}_nc_free"
    work.mkdir(parents=True, exist_ok=True)
    row = {"name": name, "kind": item["kind"], "old_path": item["old_path"], "source_image": item["source_image"],
           "seed": item["seed"], "new_dir": str(work.relative_to(HERE)), "rig": item.get("rig")}
    raw = raw or REB / "raw" / name / "raw.glb"
    if not raw.exists():
        return fail(row, "NO_RAW")
    old = GAME / item["old_path"]
    # A character's shipped GLB renders in a clip's pose (raw iou about 0.32 against it), so the raw and solid steps and
    # the turn test compare with the A-pose mesh it was rigged from. Against the posed GLB the turn test turned the marine
    # and the smuggler 90 degrees (2026-11-23: A-pose iou 0.957 -> 0.51, 0.984 -> 0.53).
    ref = HERE / item["old_build"] / "clean.glb" if item["kind"] == "character" else old
    shutil.copy(raw, work / "raw.glb")
    shutil.copy(raw, work / "raw_yaw0.glb")
    steps = {}
    _, steps["raw"] = likeness(ref, work / "raw.glb", work / "likeness_raw", fit=True)   # the generator's own mesh
    if deg := face_old(ref, work, steps):
        row["yaw_deg"] = deg
    if rc := run([PY, "-I", HERE / "solidify.py", work / "raw.glb", work / "solid.glb", min(400, max(128, int(3.5 * item["tris"] ** 0.5))), MAX_GROWTH.get(name, 1.12), int(name in KEEP_THIN)], work / "solidify.log"):
        return fail(row | {"steps": steps}, "SOLIDIFY_FAILED: " + (work / "solidify.log").read_text().strip()[-200:], rc)
    solid_line = next((l for l in (work / "solidify.log").read_text().splitlines() if l.startswith("SOLID")), "")
    _, steps["solid"] = likeness(ref, work / "solid.glb", work / "likeness_solid", fit=True)   # shape only: no colour
    steps["solid"] = {"iou": steps["solid"].get("iou")}
    # MIN_ALBEDO=0: a dark bake is finished here and recoloured below, not stopped (no new draw for colour).
    # BAKE_REACH=auto: the rays reach as deep as the skin lies from the raw surface (sandbags: 52 % of the rays stopped
    # short at the default reach, and the misses the bake margin could not fill baked black).
    if rc := blender("clean_mesh.py", work / "clean.log", work / "raw.glb", work / "solid.glb", work / "clean",
                     item["tris"], item["height_m"], item["texture"], env={"MIN_ALBEDO": "0", "BAKE_REACH": "auto"}):
        return fail(row | {"steps": steps, "solidify": solid_line}, "CLEAN_FAILED: " + (work / "clean.log").read_text().strip()[-200:], rc)
    clean_log = (work / "clean.log").read_text().splitlines()
    albedo = float(next(l for l in clean_log if l.startswith("CLEAN albedo mean=")).split("=")[1])
    reach = next((l for l in clean_log if l.startswith("CLEAN bake reach:")), "")
    row["bake_reach"] = {"line": reach[len("CLEAN bake reach: "):],
                         "misses": float(reach.split("misses=")[2].split()[0]) if reach.count("misses=") == 2 else None}
    row["colour_gate"], rc, m, err = colour(name, item, work, albedo, old)
    if err:
        return fail(row, err, rc)
    final = work / f"{name}.glb"
    steps["final"] = m
    if item["kind"] == "character":
        # the shipped GLB is rigged and its mesh renders in a clip's pose; the A-pose mesh it was rigged from is the fair twin
        row["likeness_vs_shipped_posed"] = m
        rc, m = likeness(ref, final, work / "likeness_apose", fit=False)
        if rc == 2 or not m:
            return fail(row, "LIKENESS_RENDER_FAILED (A-pose twin)")
        steps["final"] = m   # raw, solid and final all against the A-pose twin
        rig = work / f"{name}_rigged.glb"
        if blender("transfer_weights.py", work / "transfer.log", old, final, rig):
            return fail(row | {"likeness": m}, "WEIGHT_TRANSFER_FAILED")
        chk = work / "transfer_check.json"
        blender("check_transfer.py", chk, old, rig)
        line = next((l for l in chk.read_text().splitlines() if l.startswith("TRANSFER_CHECK")), "TRANSFER_CHECK {}")
        row["transfer_check"] = json.loads(line.split(" ", 1)[1])
        row["rigged_glb"] = str(rig.relative_to(HERE))
        row["rig"] = "weight_transfer (Data Transfer, nearest surface, from the shipped rigged GLB)"
        if row["transfer_check"].get("result") != "PASS":
            return fail(row | {"likeness": m}, "TRANSFER_CHECK_FAILED")
    n_tris = tris(final)
    sheets = REB / "sheets"
    sheets.mkdir(exist_ok=True)
    sheet = sheets / f"{tag or name}.png"
    shutil.copy(work / ("likeness_apose" if item["kind"] == "character" else "likeness") / "sheet.png", sheet)
    tris_ok = n_tris <= TRIS_SLACK * item["tris"]
    cg = row["colour_gate"]
    colour_ok = cg.get("after", cg["before"])["dE00"] <= COLOUR_BAR or "kept" in cg
    reach_ok = (row["bake_reach"]["misses"] or 0) <= MAX_MISSES
    ok = rc == 0 and tris_ok and colour_ok and reach_ok
    # who is to blame: a metric the raw mesh already misses against the old mesh is the generator's (its seed is not on
    # record), one that only the final mesh misses is a local step's
    miss = {k: (m[k] > lim if k == "dE00" else m[k] < lim) for k, lim in LIMITS.items()}
    raw_miss = {k: (steps["raw"].get(k, 0) > lim if k == "dE00" else steps["raw"].get(k, 0) < lim) for k, lim in LIMITS.items()}
    fault = None if ok else ("tris over target" if not tris_ok else "colour gate over the bar after the recolour" if not colour_ok else
                             f"bake rays missed {row['bake_reach']['misses']}" if not reach_ok else
                             {k: ("generator" if raw_miss[k] else "local step") for k, v in miss.items() if v})
    return row | {"status": "ok", "new_glb": str(final.relative_to(HERE)), "tris": n_tris, "target_tris": item["tris"],
                  "old_tris": tris(old), "likeness": m, "steps": steps, "solidify": solid_line,
                  "result": "PASS" if ok else "FAIL", "fault": fault, "sheet": str(sheet.relative_to(HERE))}


def draws(item: dict) -> dict:
    """Every raw_seeds/<name>_s<seed>/raw.glb through one(), each in its own seed<k>/ folder; the better by score()
    is copied to build/<name>_nc_free/<name>.glb and sheets/<name>.png. One mesh at a time, as everywhere."""
    name = item["name"]
    base = BUILD / f"{name}_nc_free"
    got = []
    for raw in sorted((REB / "raw_seeds").glob(f"{name}_s*/raw.glb")):
        seed = int(raw.parent.name[len(name) + 2:])
        r = one(item, raw, base / f"seed{seed}", f"{name}_seed{seed}") | {"seed": seed, "seed_note": f"drawn by modal_trellis.py::batch ({raw.parent.name}.result.json); the shipped mesh's seed is not on record"}
        print(f"  draw seed {seed}: {r['result']} {r['status'][:60]} {r.get('likeness')}", flush=True)
        got.append(r)
    if not got:
        return fail({"name": name, "kind": item["kind"], "old_path": item["old_path"]}, "NO_RAW")
    best = max(got, key=score)
    seeds = [{k: r.get(k) for k in ("seed", "result", "status", "likeness", "tris", "yaw_deg", "sheet")} | {"colour_dE00": (r.get("colour_gate") or {}).get("after", (r.get("colour_gate") or {}).get("before", {})).get("dE00")} for r in got]
    if best["status"] != "ok":
        return best | {"seeds": seeds}
    final = base / f"{name}.glb"
    shutil.copy(HERE / best["new_glb"], final)
    shutil.copy(HERE / best["sheet"], REB / "sheets" / f"{name}.png")
    return best | {"new_glb": str(final.relative_to(HERE)), "sheet": f"build/rebake/sheets/{name}.png", "seeds": seeds}


def pick_sheet() -> Path:
    """build/rebake/contact/pick_sheet.png for the design owner: per mesh the old (top) and the new (bottom) from the front and the
    right, PASS/FAIL and iou / dE00 / ssim. Every manifest row, plus the gull proof (build/gull_nc_free)."""
    from PIL import Image, ImageDraw, ImageFont
    rows = json.loads((REB / "manifest.json").read_text())
    g = {k: round(v, 4) for k, v in json.loads((BUILD / "gull_nc_free" / "likeness" / "likeness.json").read_text())["mean"].items()}
    g_ok = all((g[k] <= lim) if k == "dE00" else (g[k] >= lim) for k, lim in LIMITS.items())
    rows.append({"name": "gull (proof)", "kind": "prop", "status": "ok", "result": "PASS" if g_ok else "FAIL", "likeness": g,
                 "new_dir": "build/gull_nc_free"})
    C, T, COLS = 190, 64, 6
    font, small = ImageFont.load_default(size=18), ImageFont.load_default(size=14)
    W, H = 2 * C + 10, 2 * C + T + 10
    img = Image.new("RGB", (COLS * W, -(-len(rows) // COLS) * H), (255, 255, 255))
    d = ImageDraw.Draw(img)
    for i, r in enumerate(rows):
        x, y = i % COLS * W, i // COLS * H
        new = HERE / r.get("new_dir", f"build/{r['name']}_nc_free")
        lk = next((p for p in (new / ("likeness_apose" if r["kind"] == "character" else "likeness"), new / "likeness_raw") if p.exists()), None)
        for row_i, kind in enumerate(("old", "new")):
            for col_i, view in enumerate(("front", "right")):
                p = lk / f"{view}_{kind}.png" if lk else None
                if p and p.exists() and not (kind == "new" and lk.name == "likeness_raw"):
                    t = Image.open(p).convert("RGBA")
                    bg = Image.new("RGBA", t.size, (225, 225, 225, 255))
                    bg.alpha_composite(t)
                    img.paste(bg.convert("RGB").resize((C - 2, C - 2)), (x + col_i * C, y + row_i * C))
        m = r.get("likeness") or {}
        ok = r.get("result") == "PASS"
        d.text((x + 2, y + 2 * C + 2), f"{r['name']}  {r.get('result')}", fill=(0, 130, 40) if ok else (200, 0, 0), font=font)
        d.text((x + 2, y + 2 * C + 24), f"iou {m.get('iou')}  dE00 {m.get('dE00')}  ssim {m.get('ssim')}" if m else r.get("status", "")[:48],
               fill=(0, 0, 0), font=small)
        cg = r.get("colour_gate") or {}
        notes = [f"tris {r['tris']}" if r.get("tris") else "", f"seed {r['seed']}" if r.get("seeds") else "",
                 f"yaw {r['yaw_deg']}" if r.get("yaw_deg") else "", "recoloured" if cg.get("recoloured") else "",
                 "kept" if "kept" in cg else "", PICK_NOTES.get(r["name"], "")]
        d.text((x + 2, y + 2 * C + 42), "  ".join(n for n in notes if n), fill=(90, 90, 90), font=small)
    d.text((4, 2), "top: old  bottom: new  (front, right)", fill=(120, 120, 120), font=small)
    out = REB / "contact" / "pick_sheet.png"
    out.parent.mkdir(exist_ok=True)
    img.save(out)
    return out


def main() -> int:
    if sys.argv[1:] == ["--pick-sheet"]:
        print(pick_sheet())
        return 0
    items = json.loads((REB / "list.json").read_text())
    want = sys.argv[1:] or [i["name"] for i in items]
    mf = REB / "manifest.json"
    rows = {r["name"]: r for r in (json.loads(mf.read_text()) if mf.exists() else [])}
    for item in items:
        if item["name"] not in want:
            continue
        r = one(item) if (REB / "raw" / item["name"] / "raw.glb").exists() else draws(item)
        rows[item["name"]] = r
        mf.write_text(json.dumps(list(rows.values()), indent=1))
        lk = r.get("likeness", {})
        st = {k: v.get("iou") for k, v in r.get("steps", {}).items()}
        print(f"{r['result']:4s} {r['name']:15s} {r['status'][:40]:40s} tris={r.get('tris')}/{r.get('target_tris')} "
              f"iou={lk.get('iou')} dE00={lk.get('dE00')} ssim={lk.get('ssim')} iou by step {st} fault={r.get('fault')}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
