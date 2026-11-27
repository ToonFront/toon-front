"""Colour gate + Lab recolour for the hero vehicles (library: hero_vehicles.py calls it; python -I, not Blender).

gate:     dE00 between the mean Lab colour of a flat-lit render's foreground and of the concept's foreground (same iso view).
recolour: Lab mean/std transfer from the concept foreground to the texture's used pixels (inside the UV islands).
"""
from __future__ import annotations

import json
import subprocess
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage
from skimage import color

HERE = Path(__file__).resolve().parent
BV = HERE / "build" / "vehicles"
MATTE_TOL = 26.0
STD_CAP = 5.0   # max growth of a channel's std in the transfer: stops a near-flat dark channel turning into noise


def concept_fg(name: str) -> np.ndarray:
    """Concept foreground pixels as an (N,3) float RGB 0-255 array: everything not the border colour (enclosed gaps too), eroded 2 px."""
    rgb = np.asarray(Image.open(BV / "concepts" / f"{name}.png").convert("RGB")).astype(np.float32)
    border = np.concatenate([rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]])
    near = np.linalg.norm(rgb - np.median(border, axis=0), axis=2) < MATTE_TOL
    fg = ndimage.binary_opening(~near, iterations=1)
    blobs, n = ndimage.label(fg)
    if n:
        sizes = ndimage.sum(fg, blobs, range(1, n + 1))
        fg = np.isin(blobs, 1 + np.nonzero(sizes > 0.02 * sizes.max())[0])
    fg = ndimage.binary_erosion(fg, iterations=2)
    return rgb[fg]


def render_fg(glb: Path, png: Path, cap: list) -> np.ndarray:
    rc = subprocess.run(cap + ["blender", "-b", "--factory-startup", "--python-exit-code", "1", "--python", str(HERE / "gate_render.py"), "--", str(glb), str(png), "512"],
                        stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT).returncode
    if rc:
        raise RuntimeError(f"gate render failed rc={rc} for {glb}")
    im = np.asarray(Image.open(png).convert("RGBA")).astype(np.float32)
    fg = ndimage.binary_erosion(im[..., 3] > 250, iterations=2)
    return im[..., :3][fg]


def lab(px: np.ndarray) -> np.ndarray:
    return color.rgb2lab(np.clip(px, 0, 255).reshape(-1, 1, 3) / 255.0).reshape(-1, 3)


def de00(a_px: np.ndarray, b_px: np.ndarray) -> tuple[float, list, list]:
    ma, mb = lab(a_px).mean(0), lab(b_px).mean(0)
    return float(color.deltaE_ciede2000(ma, mb)), ma.round(1).tolist(), mb.round(1).tolist()


def measure(name: str, cap: list, glb: Path | None = None) -> dict:
    glb = glb or BV / name / f"{name}.glb"
    png = BV / name / "gate_render.png"
    d, mr, mc = de00(render_fg(glb, png, cap), concept_fg(name))
    return {"dE00": round(d, 2), "render_lab": mr, "concept_lab": mc}


def uv_mask(clean_glb: Path, size: int) -> np.ndarray:
    """Boolean (size,size) mask of the texels inside the UV triangles (row 0 = top, glTF v flipped)."""
    import trimesh
    m = trimesh.load(clean_glb, force="mesh", process=False)
    uv = np.asarray(m.visual.uv, dtype=np.float64)
    img = Image.new("L", (size, size), 0)
    dr = ImageDraw.Draw(img)
    for f in m.faces:
        dr.polygon([(uv[i, 0] * size, (1 - uv[i, 1]) * size) for i in f], fill=255)
    return np.asarray(img) > 0


def recolour(name: str) -> dict:
    """Write clean_tex/clean_albedo_recolour.png: Lab mean/std transfer concept-foreground -> texture's used pixels."""
    d = BV / name
    tex = np.asarray(Image.open(d / "clean_tex" / "clean_albedo.png").convert("RGB")).astype(np.float32)
    used = uv_mask(d / "clean.glb", tex.shape[0])
    src = color.rgb2lab(tex / 255.0)
    tgt = lab(concept_fg(name))
    s = src[used]
    mu_s, sd_s, mu_t, sd_t = s.mean(0), s.std(0) + 1e-6, tgt.mean(0), tgt.std(0)
    k = np.minimum(sd_t / sd_s, STD_CAP)
    out = (src - mu_s) * k + mu_t
    out[..., 0] = np.clip(out[..., 0], 0, 100)
    rgb = (np.clip(color.lab2rgb(out), 0, 1) * 255 + 0.5).astype(np.uint8)
    Image.fromarray(rgb).save(d / "clean_tex" / "clean_albedo_recolour.png")
    return {"used_share": round(float(used.mean()), 3), "src_lab_mean": mu_s.round(1).tolist(), "src_lab_std": sd_s.round(1).tolist(),
            "tgt_lab_mean": mu_t.round(1).tolist(), "tgt_lab_std": sd_t.round(1).tolist(), "std_gain": k.round(2).tolist()}
