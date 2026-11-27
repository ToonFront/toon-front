"""Does a rebuilt prop look like the one it replaces? Four flat-lit renders of each, compared as numbers.

usage: tools/character_pipeline/.venv/bin/python -I likeness.py <old.glb> <new.glb> <out_dir>
LIKENESS_FIT=1 scales and places <new.glb> to the old one first: for an intermediate (raw.glb, solid.glb) that is not yet at game size.
Blender (on PATH) renders both GLBs in one process: Workbench, FLAT light, texture colour, Standard view transform,
orthographic, 512 px, the views front / right / back / left at 20 degrees elevation, one framing taken from the OLD
mesh for both. Then, per view and as the mean of the four:
  iou   silhouette overlap (alpha > 0.5)
  dE00  mean CIE deltaE 2000 over the pixels both cover (eroded by 2 px, so no edge blend counts)
  ssim  structural similarity of the luminance (both composited on mid grey), averaged over the union silhouette
PASS when iou >= 0.93, dE00 <= 6.0 and ssim >= 0.80 (set 2026-11-22 before the first rebuilt prop was measured:
dE00 2.3 is about one just-noticeable step; 6 allows a re-bake's own noise, not a changed colour). Exit 1 on FAIL.
Writes <out_dir>/<view>_old.png, <view>_new.png and sheet.png (old row above new row).
"""
import json
import os
import subprocess
import sys
from pathlib import Path

VIEWS = (("front", 0), ("right", 90), ("back", 180), ("left", 270))
LIMITS = {"iou": 0.93, "dE00": 6.0, "ssim": 0.80}


def fit(scene, meshes, lo_old, hi_old) -> None:   # runs inside Blender
    """Scale the scene uniformly to the old mesh's height, stand it on the old mesh's floor, centre it in x and y."""
    import bpy
    from mathutils import Matrix, Vector
    pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
    lo = Vector([min(p[i] for p in pts) for i in range(3)])
    hi = Vector([max(p[i] for p in pts) for i in range(3)])
    s = (hi_old.z - lo_old.z) / (hi.z - lo.z)
    shift = Vector(((lo_old.x + hi_old.x) / 2 - (lo.x + hi.x) / 2 * s, (lo_old.y + hi_old.y) / 2 - (lo.y + hi.y) / 2 * s,
                    lo_old.z - lo.z * s))
    m = Matrix.Translation(shift) @ Matrix.Diagonal((s, s, s, 1))
    for o in scene.objects:
        if o.parent is None:
            o.matrix_world = m @ o.matrix_world
    bpy.context.view_layer.update()


def render(old: Path, new: Path, out: Path) -> None:   # runs inside Blender
    import math
    import bpy
    from mathutils import Vector

    scene = bpy.context.scene
    frame = None
    for tag, glb in (("old", old), ("new", new)):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        bpy.ops.import_scene.gltf(filepath=str(glb))
        meshes = [o for o in scene.objects if o.type == "MESH"]
        if frame is not None and os.environ.get("LIKENESS_FIT") == "1":
            fit(scene, meshes, frame[2], frame[3])   # an intermediate mesh (raw, solid): same size and place as the old
        if frame is None:
            pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
            lo = Vector([min(p[i] for p in pts) for i in range(3)])
            hi = Vector([max(p[i] for p in pts) for i in range(3)])
            frame = ((lo + hi) / 2, max(hi - lo), lo, hi)
        center, extent = frame[0], frame[1]
        scene.render.engine = "BLENDER_WORKBENCH"
        scene.display.shading.light = "FLAT"
        scene.display.shading.color_type = "TEXTURE"
        scene.view_settings.view_transform = "Standard"
        scene.render.film_transparent = True
        scene.render.resolution_x = scene.render.resolution_y = 512
        scene.render.image_settings.file_format = "PNG"
        scene.render.image_settings.color_mode = "RGBA"
        cam_data = bpy.data.cameras.new("cam")
        cam_data.type = "ORTHO"
        cam_data.ortho_scale = extent * 1.15
        cam = bpy.data.objects.new("cam", cam_data)
        scene.collection.objects.link(cam)
        scene.camera = cam
        el = math.radians(20)
        for name, deg in VIEWS:
            a = math.radians(deg)
            d = Vector((math.sin(a) * math.cos(el), -math.cos(a) * math.cos(el), math.sin(el)))
            cam.location = center + d * extent * 3
            cam.rotation_euler = (math.radians(90) - el, 0, a)
            scene.render.filepath = str(out / f"{name}_{tag}.png")
            bpy.ops.render.render(write_still=True)


def compare(out: Path) -> dict:
    import numpy as np
    from PIL import Image
    from scipy import ndimage
    from skimage.color import deltaE_ciede2000, rgb2lab
    from skimage.metrics import structural_similarity

    per_view = {}
    rows = [[], []]
    for name, _ in VIEWS:
        a, b = (np.asarray(Image.open(out / f"{name}_{t}.png").convert("RGBA"), dtype=np.float64) / 255
                for t in ("old", "new"))
        ma, mb = a[..., 3] > 0.5, b[..., 3] > 0.5
        both = ndimage.binary_erosion(ma & mb, iterations=2)
        union = ndimage.binary_dilation(ma | mb, iterations=2)
        de = deltaE_ciede2000(rgb2lab(a[..., :3]), rgb2lab(b[..., :3]))[both]
        grey = [(x[..., :3] * x[..., 3:] + 0.5 * (1 - x[..., 3:])) @ [0.2126, 0.7152, 0.0722] for x in (a, b)]
        _, smap = structural_similarity(grey[0], grey[1], data_range=1.0, full=True, gaussian_weights=True,
                                        sigma=1.5, use_sample_covariance=False)
        per_view[name] = {"iou": float((ma & mb).sum() / max(1, (ma | mb).sum())), "dE00": float(de.mean()),
                          "dE00_p95": float(np.percentile(de, 95)), "ssim": float(smap[union].mean())}
        for row, x in zip(rows, (a, b)):
            row.append((np.clip(x[..., :3] * x[..., 3:] + 0.5 * (1 - x[..., 3:]), 0, 1) * 255).astype(np.uint8))
    Image.fromarray(np.vstack([np.hstack(r) for r in rows])).save(out / "sheet.png")
    mean = {k: float(np.mean([v[k] for v in per_view.values()])) for k in ("iou", "dE00", "dE00_p95", "ssim")}
    return {"views": per_view, "mean": mean}


def main() -> int:
    if "--render" in sys.argv:
        old, new, out = (Path(p) for p in sys.argv[sys.argv.index("--render") + 1:][:3])
        render(old, new, out)
        return 0
    old, new, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    log = out / "render.log"
    with log.open("w") as fh:
        rc = subprocess.run(["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", __file__,
                             "--", "--render", str(old), str(new), str(out)], stdout=fh, stderr=subprocess.STDOUT).returncode
    if rc:
        print(f"likeness.py: Blender failed, see {log}", file=sys.stderr)
        return 2
    r = compare(out)
    (out / "likeness.json").write_text(json.dumps(r, indent=1))
    for name, v in r["views"].items():
        print(f"LIKENESS {name:5s} iou={v['iou']:.3f} dE00={v['dE00']:.2f} (p95 {v['dE00_p95']:.2f}) ssim={v['ssim']:.3f}")
    m = r["mean"]
    ok = m["iou"] >= LIMITS["iou"] and m["dE00"] <= LIMITS["dE00"] and m["ssim"] >= LIMITS["ssim"]
    print(f"{'PASS' if ok else 'FAIL'} likeness {old.name} -> {new.name}: iou={m['iou']:.3f} (>= {LIMITS['iou']}) "
          f"dE00={m['dE00']:.2f} (<= {LIMITS['dE00']}) ssim={m['ssim']:.3f} (>= {LIMITS['ssim']}); sheet {out / 'sheet.png'}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
