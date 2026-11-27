#!/usr/bin/env python3
"""What a smaller web texture limit loses, per texture (feature webbudget).

    python3 tools/web/texture_loss.py <assets.tsv from pack_assets.mjs> [--only glob] > out.tsv

For every texture a GLB embeds (the importer extracts it to <glb stem>_<image name>.<ext>), at the web stage's
current limit (tools/web_build.sh LIMITS; no line = the source size):
  ship  = the error the web build already accepts: the texture at its limit against its lossy WebP (quality 80, the
          importer's compress/lossy_quality 0.8);
  cut   = the error of half the limit, as the GPU shows it up close: halved, WebP 80, magnified back (bilinear) to the
          current size, against the texture at its current limit;
  kb    = the WebP bytes now and at half (mipmaps add a third to both);
  tpm   = texels per metre on the mesh at half the limit (area-weighted 10th percentile and median over the triangles,
          the GLB's node transforms applied). The GPU picks mip level log2(texels per pixel): while a view keeps the
          halved texture at 1 texel per pixel or more (tpm at half >= the screen's pixels per metre at the closest
          view), the full one is sampled at mip 1 or lower, which IS the halved one: the cut draws the same pixels.
Normal maps: the angle between the normals, in degrees (mean and 95th percentile). Colour: the absolute difference of
the 0..255 channels (mean, and the 95th percentile of each pixel's largest channel difference).
A cut whose error is within the error the build already ships adds no loss of its own kind: the gate of the lane's cuts.
"""
import fnmatch, io, json, struct, sys
import numpy as np
from PIL import Image

LIMITS = [  # tools/web_build.sh LIMITS, before this lane's cuts
    ('assets/props/*_clean_normal.*', 512), ('assets/characters/*_clean_normal.*', 1024),
    ('assets/characters/*_clean_albedo.*', 1024), ('assets/weapons/hero/*_clean_normal.*', 512),
    ('assets/weapons/hero/*_clean_albedo.*', 512), ('assets/vehicles/hero/*_clean_normal.*', 512),
    ('assets/vehicles/hero/*_clean_albedo.*', 512)]


def limit_of(path):
    # find -path semantics: '*' crosses '/', as fnmatch's does
    return next((n for pat, n in LIMITS if fnmatch.fnmatch(path, pat)), 0)


def images(glb):
    b = open(glb, 'rb').read()
    n = struct.unpack('<I', b[12:16])[0]
    j = json.loads(b[20:20 + n])
    binary = b[20 + n + 8:]
    for im in j.get('images', []):
        if 'bufferView' not in im:
            continue
        v = j['bufferViews'][im['bufferView']]
        data = binary[v.get('byteOffset', 0):v.get('byteOffset', 0) + v['byteLength']]
        ext = 'jpg' if im.get('mimeType') == 'image/jpeg' else 'png'
        yield im.get('name', 'image'), ext, Image.open(io.BytesIO(data)).convert('RGB')


def _accessor(j, binary, i):
    a = j['accessors'][i]
    v = j['bufferViews'][a['bufferView']]
    comps = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[a['type']]
    dt = {5126: np.float32, 5123: np.uint16, 5125: np.uint32, 5121: np.uint8}[a['componentType']]
    start = v.get('byteOffset', 0) + a.get('byteOffset', 0)
    stride = v.get('byteStride', 0) or comps * np.dtype(dt).itemsize
    raw = np.frombuffer(binary, np.uint8, count=stride * (a['count'] - 1) + comps * np.dtype(dt).itemsize, offset=start)
    out = np.lib.stride_tricks.as_strided(raw.view(np.uint8), (a['count'], comps * np.dtype(dt).itemsize), (stride, 1))
    out = np.ascontiguousarray(out).view(dt).reshape(a['count'], comps).astype(np.float64)
    if a.get('normalized') and dt != np.float32:
        out /= np.iinfo(dt).max
    return out


def _matrix(node):
    if 'matrix' in node:
        return np.array(node['matrix'], np.float64).reshape(4, 4).T
    t = np.eye(4)
    x, y, z, w = node.get('rotation', [0, 0, 0, 1])
    r = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                  [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                  [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
    t[:3, :3] = r * np.array(node.get('scale', [1, 1, 1]))
    t[:3, 3] = node.get('translation', [0, 0, 0])
    return t


def density(glb, texels):
    """Texels per metre (area-weighted 10th percentile, median) of a square texture of this many texels on the GLB"""
    b = open(glb, 'rb').read()
    n = struct.unpack('<I', b[12:16])[0]
    j = json.loads(b[20:20 + n])
    binary = b[20 + n + 8:]
    parent = {c: i for i, nd in enumerate(j['nodes']) for c in nd.get('children', [])}
    dens, weights = [], []
    for i, nd in enumerate(j['nodes']):
        if 'mesh' not in nd:
            continue
        m, k = np.eye(4), i
        while k is not None:
            m = _matrix(j['nodes'][k]) @ m
            k = parent.get(k)
        for pr in j['meshes'][nd['mesh']]['primitives']:
            if 'TEXCOORD_0' not in pr['attributes'] or 'indices' not in pr:
                continue
            pos = _accessor(j, binary, pr['attributes']['POSITION'])
            pos = (np.c_[pos, np.ones(len(pos))] @ m.T)[:, :3]
            uv = _accessor(j, binary, pr['attributes']['TEXCOORD_0']) * texels
            idx = _accessor(j, binary, pr['indices']).astype(np.int64).reshape(-1, 3)
            p0, p1, p2 = pos[idx[:, 0]], pos[idx[:, 1]], pos[idx[:, 2]]
            u0, u1, u2 = uv[idx[:, 0]], uv[idx[:, 1]], uv[idx[:, 2]]
            wa = np.linalg.norm(np.cross(p1 - p0, p2 - p0), axis=1) / 2
            ua = np.abs((u1 - u0)[:, 0] * (u2 - u0)[:, 1] - (u1 - u0)[:, 1] * (u2 - u0)[:, 0]) / 2
            ok = wa > 1e-9
            dens.append(np.sqrt(ua[ok] / wa[ok]))
            weights.append(wa[ok])
    if not dens:
        return 0.0, 0.0
    d, w = np.concatenate(dens), np.concatenate(weights)
    o = np.argsort(d)
    c = np.cumsum(w[o]) / w.sum()
    return float(d[o][np.searchsorted(c, 0.10)]), float(d[o][np.searchsorted(c, 0.50)])


def fit(img, limit):
    w, h = img.size
    if limit and max(w, h) > limit:
        s = limit / max(w, h)
        return img.resize((max(1, round(w * s)), max(1, round(h * s))), Image.BICUBIC)
    return img


def webp(img):
    out = io.BytesIO()
    img.save(out, 'WEBP', quality=80)
    return Image.open(io.BytesIO(out.getvalue())).convert('RGB'), out.tell()


def err(a, b, normal):
    x = np.asarray(a, np.float32) / 255.0
    y = np.asarray(b, np.float32) / 255.0
    if normal:
        u = x * 2 - 1
        v = y * 2 - 1
        u /= np.linalg.norm(u, axis=2, keepdims=True) + 1e-6
        v /= np.linalg.norm(v, axis=2, keepdims=True) + 1e-6
        d = np.degrees(np.arccos(np.clip((u * v).sum(axis=2), -1, 1)))
        return float(d.mean()), float(np.percentile(d, 95))
    d = np.abs(x - y) * 255
    return float(d.mean()), float(np.percentile(d.max(axis=2), 95))


def main():
    args = sys.argv[1:]
    only = args[args.index('--only') + 1] if '--only' in args else '*'
    rows = [l.rstrip('\n').split('\t') for l in open(args[0])][1:]
    print('asset\tkind\tsize\tlimit\tkb_now\tkb_half\tship_mean\tship_p95\tcut_mean\tcut_p95\ttpm_half_p10\ttpm_half_med')
    for served, raw, cls, files, asset in rows:
        if cls != 'mesh' or not asset.endswith('.glb'):
            continue
        glb = asset.replace('res://', '')
        for name, ext, img in images(glb):
            tex = f'{glb[:-4]}_{name}.{ext}'
            if not fnmatch.fnmatch(tex, only):
                continue
            normal = 'normal' in name
            lim = limit_of(tex)
            cur = fit(img, lim)
            shipped, kb_now = webp(cur)
            half = fit(cur, max(cur.size) // 2)
            half_shipped, kb_half = webp(half)
            up = half_shipped.resize(cur.size, Image.BILINEAR)
            s = err(cur, shipped, normal)
            c = err(cur, up, normal)
            tp10, tmed = density(glb, max(half.size))
            print(f'{tex}\t{"normal" if normal else "color"}\t{cur.size[0]}x{cur.size[1]}\t{lim}\t{kb_now / 1e3:.1f}\t'
                  f'{kb_half / 1e3:.1f}\t{s[0]:.2f}\t{s[1]:.2f}\t{c[0]:.2f}\t{c[1]:.2f}\t{tp10:.0f}\t{tmed:.0f}', flush=True)


if __name__ == '__main__':
    main()
