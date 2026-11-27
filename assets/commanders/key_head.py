"""Key the painted cream wall out of puddifoot_head.png (lane portrait, agent 3, 2026-11-26).

The head layer's cut (cut_layers.py) is a hull, so it carries the cream wall round the hat and beside the beard; that
wall hid the mood backdrop the puppet paints behind the head. A plain colour key (no flood fill), kept off the face and
beard (a protected ellipse) and off the chest, makes those pixels transparent. Idempotent: run it again after a re-cut.
  python3 assets/commanders/key_head.py [--preview out.png]
"""
import sys
import numpy as np
from PIL import Image

PATH = "assets/commanders/puddifoot_head.png"
HEAD_AT = (25, 4)  # the layer's place in CROP pixels (portrait_puppet.gd RIG head_at)
WALL = (230, 203, 155)
TOL = (30, 30, 40)
PROTECT = ((118, 126), (66, 50))  # the face and beard, CROP pixels: centre, radii
CHEST_Y = 150  # below this (CROP y) nothing is keyed


def main() -> None:
    im = Image.open(PATH).convert("RGBA")
    h = np.asarray(im).astype(int)
    ys, xs = np.mgrid[0:h.shape[0], 0:h.shape[1]]
    cx, cy = xs + HEAD_AT[0], ys + HEAD_AT[1]
    (px, py), (rx, ry) = PROTECT
    keep = (((cx - px) / rx) ** 2 + ((cy - py) / ry) ** 2 <= 1.0) | (cy >= CHEST_Y)
    key = (abs(h[..., 0] - WALL[0]) < TOL[0]) & (abs(h[..., 1] - WALL[1]) < TOL[1]) & (abs(h[..., 2] - WALL[2]) < TOL[2]) & ~keep
    out = h.copy()
    out[..., 3] = np.where(key, 0, h[..., 3])
    o = Image.fromarray(out.astype("uint8"), "RGBA")
    if "--preview" in sys.argv:
        bg = Image.new("RGBA", o.size, (255, 0, 255, 255))
        bg.alpha_composite(o)
        bg.convert("RGB").resize((o.width * 2, o.height * 2)).save(sys.argv[sys.argv.index("--preview") + 1])
        print("keyed", int(key.sum()))
        return
    # a 256-colour palette PNG with alpha, as cut_layers.py saves the layers (RGBA was 35 kB, this ~12 kB)
    o.quantize(256, method=Image.Quantize.FASTOCTREE).save(PATH, optimize=True)
    print("keyed", int(key.sum()), "->", PATH)


if __name__ == "__main__":
    main()
