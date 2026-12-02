#!/usr/bin/env python3
"""Retone a character's albedo so it carries its own right lightness (the look, N2: albedo_gamma 1.0).

  tools/look/retone.py [body ...] [--write] [--rev 7e5acd6] [--work .runs/retone] [--ao] [--fit | --g 1.0]

Each body starts from its GLB at git revision --rev, so a second run never lifts twice.
1. tone: Lab L -> 100*(L/100)^g, hue kept, chroma * (L1/L0)^0.35 when lifting. g is G below (main's rulings,
   2026-11-30, from the adopted pictures). --fit solves it instead: the skin median on the concept's L (Marine 73,
   Smuggler 69) with the AO in, and navy within 4 of L26 where both hold; it over-lifts the two bases. Medians are surface-weighted (tests/suites/look_textures.gd measures the same way).
2. AO: bake_ao.py (kept in --work; --ao bakes again), k = clip(.25 + .75*ao)^1.3, warm dark. k >= .55 on skin, on the
   face and on small UV islands, >= .85 on the helmet emblem (the anchor's hole baked to a black blob).
3. the GLB's embedded image is replaced (--write), same format, within +3 % of its bytes. That image is the true source:
   Godot extracts <body>_clean_albedo.* from it on import (git-ignored)."""
import argparse
import io
import json
import struct
import subprocess
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
BODIES = {b: f"assets/characters/{b.split('_')[0]}/{b}.glb" for b in (
    "marine", "marine_boarder", "marine_lookout", "marine_sapper", "smuggler", "smuggler_boarder", "smuggler_lookout")}
G = {"marine": .64, "marine_boarder": 1.0, "marine_lookout": 1.05, "marine_sapper": 1.0, "smuggler": .76,
     "smuggler_boarder": 1.0, "smuggler_lookout": .9}
TARGET = {"marine": 73.0, "smuggler": 69.0}
SKIN_TOL, NAVY, NAVY_TOL = 2.0, 26.0, 4.0
# the base Marine's skin is yellower than the other bodies' (its arms end at hue 79); the Smuggler's sash starts at 62
HUE_MAX = {"marine": 77.0, "smuggler": 62.0, "smuggler_boarder": 62.0, "smuggler_lookout": 62.0}
SMALL_ISLAND = 600  # texels at 2048
EMBLEM = np.array([[-.05, 1.675, 0.0], [.05, 1.765, 1.0]])  # m, the helmet front (the Marines)
FACE = np.array([[-.11, 1.50, 0.0], [.11, 1.66, 1.0]])
ARM = {"marine": (.36, .47), "smuggler": (.36, 1.0)}  # |x| of the forearms in the A-pose; the Smugglers' hands are bare
CT = {5121: np.uint8, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
PTS = np.array([(i / 6 + 1 / 18, k / 6 + 1 / 18) for i in range(6) for k in range(6 - i)])


def lab(rgb):
    a = rgb.astype(np.float32) / 255
    a = np.where(a <= .04045, a / 12.92, ((a + .055) / 1.055) ** 2.4)
    x = a @ np.array([[.4124, .2126, .0193], [.3576, .7152, .1192], [.1805, .0722, .9505]], np.float32)
    x = x / np.array([.95047, 1, 1.08883], np.float32)
    f = np.where(x > .008856, np.cbrt(x), 7.787 * x + 16 / 116)
    return np.stack([116 * f[..., 1] - 16, 500 * (f[..., 0] - f[..., 1]), 200 * (f[..., 1] - f[..., 2])], -1)


def rgb(l):
    fy = (l[..., 0] + 16) / 116
    f = np.stack([fy + l[..., 1] / 500, fy, fy - l[..., 2] / 200], -1)
    x = np.where(f > .206893, f ** 3, (f - 16 / 116) / 7.787) * np.array([.95047, 1, 1.08883], np.float32)
    a = np.clip(x @ np.array([[3.2406, -.9689, .0557], [-1.5372, 1.8758, -.2040], [-.4986, .0415, 1.0570]], np.float32), 0, 1)
    return 255 * np.where(a <= .0031308, 12.92 * a, 1.055 * a ** (1 / 2.4) - .055)


def tone(l, g):
    L0 = np.maximum(l[..., :1], .01)
    L1 = 100 * (np.clip(L0, 0, 100) / 100) ** g
    return np.concatenate([L1, l[..., 1:] * np.maximum(L1 / L0, 1) ** .35], -1)


def shade(a, k):
    """multiply by the AO, the dark a little warm"""
    return a * (k[..., None] * (1 - (1 - k[..., None]) * np.array([0, .04, .05], np.float32)))


class Glb:
    def __init__(self, data):
        n = struct.unpack("<I", data[12:16])[0]
        self.j, self.bin = json.loads(data[20:20 + n]), data[28 + n:]
        j = self.j
        self.prim = max((q for m in j["meshes"] for q in m["primitives"]), key=lambda q: j["accessors"][q["indices"]]["count"])
        tex = j["materials"][self.prim["material"]]["pbrMetallicRoughness"]["baseColorTexture"]["index"]
        self.img = j["images"][j["textures"][tex]["source"]]

    def view(self, i):
        v = self.j["bufferViews"][i]
        return self.bin[v.get("byteOffset", 0):][:v["byteLength"]]

    def acc(self, i):
        a = self.j["accessors"][i]
        c = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[a["type"]]
        return np.frombuffer(self.view(a["bufferView"]), CT[a["componentType"]], a["count"] * c, a.get("byteOffset", 0)).reshape(-1, c)

    def mesh(self):
        a = self.prim["attributes"]
        return self.acc(a["POSITION"]), self.acc(a["TEXCOORD_0"]), self.acc(self.prim["indices"]).reshape(-1, 3).astype(int)

    def image(self):
        return self.view(self.img["bufferView"])

    def with_image(self, data):
        j = json.loads(json.dumps(self.j))
        new = bytearray()
        for i, v in enumerate(j["bufferViews"]):
            b = data if i == self.img["bufferView"] else self.view(i)
            new += b"\0" * (-len(new) % 4)
            v["byteOffset"], v["byteLength"] = len(new), len(b)
            new += b
        new += b"\0" * (-len(new) % 4)
        j["buffers"][0]["byteLength"] = len(new)
        t = json.dumps(j, separators=(",", ":")).encode()
        t += b" " * (-len(t) % 4)
        return (struct.pack("<4sII", b"glTF", 2, 28 + len(t) + len(new)) + struct.pack("<I4s", len(t), b"JSON") + t
                + struct.pack("<I4s", len(new), b"BIN\0") + bytes(new))


class Body:
    def __init__(self, glb, size, body):
        self.pos, self.uv, self.tri = glb.mesh()
        self.size = size
        p, t = self.pos, self.tri
        ar = np.linalg.norm(np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]), axis=1) / 2
        q = [self.uv[t[:, i]] for i in range(3)]
        q = q[0][:, None] + (q[1] - q[0])[:, None] * PTS[None, :, :1] + (q[2] - q[0])[:, None] * PTS[None, :, 1:]
        xy = np.clip((q % 1 * size).astype(int), 0, size - 1).reshape(-1, 2)
        c = p[t].mean(1)  # skin is measured on the face and the forearms only: lifted gloves and boots have its hue
        arm = ARM[body.split("_")[0]]
        z = ((c >= FACE[0]) & (c <= FACE[1])).all(1) | ((np.abs(c[:, 0]) > arm[0]) & (np.abs(c[:, 0]) < arm[1]))
        self.zone = np.repeat(z, len(PTS))
        self.at, self.w = xy[:, 1] * size + xy[:, 0], np.repeat(ar / len(PTS), len(PTS))

    def mask(self, tris):
        """texels of these triangles"""
        m = np.zeros((self.size, self.size), bool)
        for a, b, c in self.uv[self.tri[tris]] * self.size - .5:
            x0, y0 = np.floor(np.minimum(np.minimum(a, b), c)).astype(int)
            x1, y1 = np.ceil(np.maximum(np.maximum(a, b), c)).astype(int) + 1
            x0, y0 = max(x0, 0), max(y0, 0)
            gx, gy = np.meshgrid(np.arange(x0, min(x1, self.size)), np.arange(y0, min(y1, self.size)))
            d = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
            if abs(d) < 1e-9 or not gx.size:
                continue
            u = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / d
            v = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / d
            m[gy, gx] |= (u > -.02) & (v > -.02) & (u + v < 1.02)
        return m

    def box(self, b):
        c = self.pos[self.tri].mean(1)
        return np.where(((c >= b[0]) & (c <= b[1])).all(1))[0]

    def islands(self):
        """(triangle -> island id), by shared vertices (the exporter splits them at UV seams)"""
        key = np.unique(np.concatenate([self.pos, self.uv], 1), axis=0, return_inverse=True)[1].reshape(-1)
        par = np.arange(key.max() + 1)

        def find(i):
            while par[i] != i:
                par[i] = par[par[i]]
                i = par[i]
            return i
        t = key[self.tri]
        for a, b, c in t:
            r = find(a)
            par[find(b)] = r
            par[find(c)] = r
        return np.array([find(a) for a in t[:, 0]])


def wmed(v, w):
    o = np.argsort(v)
    c = np.cumsum(w[o])
    return float(v[o][np.searchsorted(c, c[-1] / 2)])


def is_skin(l, body):
    h, c = np.degrees(np.arctan2(l[..., 2], l[..., 1])), np.hypot(l[..., 1], l[..., 2])
    return (l[..., 0] > 48) & (c > 14) & (h > 20) & (h < HUE_MAX.get(body, 72.0)) & (l[..., 1] > 3)


def medians(l, w, body, zone):
    s, n = zone & is_skin(l, body), (l[..., 2] < -6) & (l[..., 0] < 45)
    if not s.any():
        return 0.0, None, 0.0
    return wmed(l[s][:, 0], w[s]), (wmed(l[n][:, 0], w[n]) if body.startswith("marine") else None), w[s].sum() / w.sum()


def occlusion(b, body, ao_png, src_lab):
    size = b.size
    ao = np.asarray(Image.open(ao_png).convert("L"), np.float32) / 255
    used = b.mask(np.arange(len(b.tri)))
    near = Image.fromarray(used.astype(np.uint8) * 255)
    small = np.asarray(near.resize(ao.shape[::-1], Image.BOX)) > 0
    num, den = ao * small, small.astype(np.float32)  # the bake's grain goes (a blur that stays inside the islands)
    for ax in (0, 1):
        num = sum(w * np.roll(num, s, ax) for s, w in ((-2, 1), (-1, 4), (0, 6), (1, 4), (2, 1)))
        den = sum(w * np.roll(den, s, ax) for s, w in ((-2, 1), (-1, 4), (0, 6), (1, 4), (2, 1)))
    ao = np.where(small, num / np.maximum(den, 1e-6), ao)
    ao = np.asarray(Image.fromarray(ao.astype(np.float32)).resize((size, size), Image.BILINEAR))
    k = np.clip(.25 + .75 * ao, 0, 1) ** 1.3
    floor = np.zeros((size, size), np.float32)
    floor[is_skin(src_lab, body)] = .55
    floor[b.mask(b.box(FACE))] = .55
    isl = b.islands()
    ids, inv = np.unique(isl, return_inverse=True)
    q = b.uv[b.tri]
    area = np.abs((q[:, 1, 0] - q[:, 0, 0]) * (q[:, 2, 1] - q[:, 0, 1]) - (q[:, 1, 1] - q[:, 0, 1]) * (q[:, 2, 0] - q[:, 0, 0])) / 2 * 2048 ** 2
    tiny = np.bincount(inv.reshape(-1), area) < SMALL_ISLAND
    floor[b.mask(np.where(tiny[inv.reshape(-1)])[0])] = .55
    if body.startswith("marine"):
        floor[b.mask(b.box(EMBLEM))] = .85
    floor = np.asarray(Image.fromarray(floor).filter(ImageFilter.MaxFilter(5)))
    far = np.asarray(near.filter(ImageFilter.MaxFilter(25))) == 0
    return np.where(far, 1.0, np.maximum(k, floor)).astype(np.float32), ids.size, int(tiny.sum())


def solve(l, k, w, body, zone):
    """g, from the surface samples"""
    def at(g):
        return medians(lab(np.round(np.clip(shade(rgb(tone(l, g)), k), 0, 255))), w, body, zone)
    want = TARGET[body.split("_")[0]]
    grid = np.arange(.45, 2.4, .01)
    res = [at(g) for g in grid]
    err = [abs(r[0] - want) for r in res]
    i = int(np.argmin(err))
    if res[i][1] is not None and abs(res[i][1] - NAVY) > NAVY_TOL - .5:
        ok = [j for j in range(len(grid)) if err[j] <= SKIN_TOL - .5 and abs(res[j][1] - NAVY) <= NAVY_TOL - .5]
        if ok:
            i = min(ok, key=lambda j: err[j])
    return float(grid[i])


def encode(a, mime, limit):
    im = Image.fromarray(a)
    if mime == "image/png":
        out = io.BytesIO()
        im.save(out, "PNG", optimize=True)
        step = 1
        while len(out.getvalue()) > limit:  # a PNG has no quality: fewer levels a channel until it fits
            step += 1
            out = io.BytesIO()
            Image.fromarray((np.round(a / step) * step).clip(0, 255).astype(np.uint8)).save(out, "PNG", optimize=True)
        return out.getvalue(), f"png, {step} a level"
    for q in range(95, 40, -1):
        out = io.BytesIO()
        im.save(out, "JPEG", quality=q, optimize=True, subsampling=2)
        if len(out.getvalue()) <= limit:
            return out.getvalue(), f"jpeg q{q}"
    raise SystemExit("no quality fits")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("bodies", nargs="*", default=list(BODIES))
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--ao", action="store_true")
    ap.add_argument("--g", type=float, help="this g in place of G")
    ap.add_argument("--fit", action="store_true", help="solve g on the skin")
    ap.add_argument("--rev", default="7e5acd6")
    ap.add_argument("--work", default=str(ROOT / ".runs/retone"))
    o = ap.parse_args()
    work = Path(o.work)
    work.mkdir(parents=True, exist_ok=True)
    for body in o.bodies or list(BODIES):
        data = subprocess.run(["git", "show", f"{o.rev}:{BODIES[body]}"], cwd=ROOT, check=True, capture_output=True).stdout
        src, ao = work / f"{body}_src.glb", work / f"{body}_ao.png"
        src.write_bytes(data)
        if o.ao or not ao.exists():
            subprocess.run(["nice", "-n", "15", "blender", "-b", "-t", "4", "--python", str(ROOT / "tools/look/bake_ao.py"), "--",
                            str(src), str(ao)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        g = Glb(data)
        raw = g.image()
        a = np.asarray(Image.open(io.BytesIO(raw)).convert("RGB"))
        b = Body(g, a.shape[0], body)
        l = lab(a)
        k, isl, tiny = occlusion(b, body, ao, l)
        old = medians(l.reshape(-1, 3)[b.at], b.w, body, b.zone)
        gamma = o.g or (solve(l.reshape(-1, 3)[b.at], k.reshape(-1)[b.at], b.w, body, b.zone) if o.fit else G[body])
        out = np.round(np.clip(shade(rgb(tone(l, gamma)), k), 0, 255)).astype(np.uint8)
        Image.fromarray(out).save(work / f"{body}_albedo.png")
        enc, how = encode(out, g.img["mimeType"], int(len(raw) * 1.03))
        new = medians(lab(np.asarray(Image.open(io.BytesIO(enc)).convert("RGB"))).reshape(-1, 3)[b.at], b.w, body, b.zone)
        glb = g.with_image(enc)
        (work / f"{body}.glb").write_bytes(glb)
        if o.write:
            (ROOT / BODIES[body]).write_bytes(glb)
        f = lambda m: f"skin L{m[0]:.1f} ({m[2] * 100:.1f} %)" + ("" if m[1] is None else f" navy L{m[1]:.1f}")
        print(f"{body:17s} g {gamma:.2f}  {f(old)} -> {f(new)}  image {len(raw)} -> {len(enc)} ({100 * len(enc) / len(raw) - 100:+.1f} %, {how})"
              f"  glb {len(data)} -> {len(glb)} ({100 * len(glb) / len(data) - 100:+.1f} %)  k {k.min():.2f}, {tiny}/{isl} small islands", flush=True)


if __name__ == "__main__":
    sys.exit(main())
