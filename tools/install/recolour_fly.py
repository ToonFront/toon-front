"""Feature install (2026-11-24, design note for feature install-4): the flying gull redraw, recoloured and sized.

  recolour_fly.py <P> <new seed dir> <shipped flier glb> <work dir> <out glb>

gull_fly takes the FLYING redraw (seed 1), because a standing gull in flight reads wrong. Its bake is white with a dark
beak, so its colour moves to the shipped flier's palette with the pipeline's own transfer (colour_gate.recolour: the
Lab mean/std of the texels inside the UV islands moved to the target's, std gain capped at STD_CAP). The target is
the shipped flier's own texels inside ITS UV islands (not a concept image: the shipped mesh is the colour the design owner
approved). Then a uniform scale puts the wingspan (glTF X) at the shipped flier's. Prints one line per step.
Run with the pipeline's venv python (numpy, scikit-image, trimesh, PIL).
"""
import io
import json
import shutil
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image

P, SEED, OLD, WORK, OUT = (Path(a).resolve() for a in sys.argv[1:6])
sys.path.insert(0, str(P))
import colour_gate  # noqa: E402
from rebake import glb_pack, glb_parts, swap_albedo  # noqa: E402

NAME = "gull_fly"


def albedo_of(glb: Path) -> np.ndarray:
    j, b = glb_parts(glb.read_bytes())
    img = j["images"][j["textures"][j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]]
    v = j["bufferViews"][img["bufferView"]]
    o = v.get("byteOffset", 0)
    return np.asarray(Image.open(io.BytesIO(b[o:o + v["byteLength"]])).convert("RGB")).astype(np.float32)


def width_x(glb: Path) -> float:
    j, _ = glb_parts(glb.read_bytes())
    a = [j["accessors"][p["attributes"]["POSITION"]] for m in j["meshes"] for p in m["primitives"]]
    return max(x["max"][0] for x in a) - min(x["min"][0] for x in a)


def scale_glb(src: Path, dst: Path, k: float) -> None:
    """Uniform scale of every POSITION (and its min/max) in place in the binary chunk; nodes untouched (same TRS)."""
    j, b = glb_parts(src.read_bytes())
    b = bytearray(b)
    for m in j["meshes"]:
        for p in m["primitives"]:
            a = j["accessors"][p["attributes"]["POSITION"]]
            v = j["bufferViews"][a["bufferView"]]
            o, n = v.get("byteOffset", 0) + a.get("byteOffset", 0), a["count"]
            stride = v.get("byteStride", 12)
            for i in range(n):
                xyz = struct.unpack_from("<3f", b, o + i * stride)
                struct.pack_into("<3f", b, o + i * stride, *(c * k for c in xyz))
            a["min"], a["max"] = [c * k for c in a["min"]], [c * k for c in a["max"]]
    dst.write_bytes(glb_pack(j, bytes(b)))


stage = WORK / "stage"
d = stage / NAME
(d / "clean_tex").mkdir(parents=True, exist_ok=True)
shutil.copyfile(SEED / "clean.glb", d / "clean.glb")
shutil.copyfile(SEED / "clean_tex" / "clean_albedo.png", d / "clean_tex" / "clean_albedo.png")

old_tex = albedo_of(OLD)
target = old_tex[colour_gate.uv_mask(OLD, old_tex.shape[0])]
colour_gate.BV = stage
colour_gate.concept_fg = lambda name: target   # the shipped flier's used texels stand in for the concept foreground
transfer = colour_gate.recolour(NAME)
print("RECOLOUR", json.dumps(transfer))

coloured = WORK / "recoloured.glb"
swap_albedo(d / "clean.glb", d / "clean_tex" / "clean_albedo_recolour.png", coloured)
w_old, w_new = width_x(OLD), width_x(coloured)
k = w_old / w_new
OUT.parent.mkdir(parents=True, exist_ok=True)
scale_glb(coloured, OUT, k)
print(f"SCALE wingspan old {w_old:.4f} m, drawn {w_new:.4f} m, x{k:.5f} -> {width_x(OUT):.4f} m")
print(f"OUT {OUT}")
