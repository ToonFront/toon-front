#!/usr/bin/env python3
# The GPU memory of a web pack's textures (feature webbudget, 2026-11-24). No suite measures the web build's texture memory
# (tests/suites/perf.gd reads MEMORY_STATIC on the headless desktop), so this reads each .ctex in a .pck and adds what
# the texture takes once uploaded: width x height x bytes per texel of its format, every stored mip level.
# A lossy (WebP) or lossless (PNG) texture is decoded to its Image format (RGB8 / RGBA8) and uploaded as it is: the
# web export's VRAM compression does not touch it. RGB8 is counted at 4 bytes (WebGL drivers pad it to RGBA8).
# A VRAM-compressed texture is counted at its block size; on a GPU without that format Godot decodes it to RGBA8.
#
#   python3 tools/web/tex_memory.py <pack.pck> [--top N] [--match SUBSTR ...]
import struct
import sys

# Image::Format (Godot 4.3) -> bytes per texel; block formats as a fraction.
BPP = {0: 1, 1: 2, 2: 1, 3: 2, 4: 4, 5: 4, 6: 2, 7: 2, 8: 4, 9: 8, 10: 12, 11: 16, 12: 2, 13: 4, 14: 6, 15: 8, 16: 4,
       17: 0.5, 18: 1, 19: 1, 20: 0.5, 21: 1, 22: 1, 23: 1, 24: 1, 25: 0.5, 26: 0.5, 27: 0.5, 28: 1, 29: 1, 30: 0.5,
       31: 1, 32: 0.5, 33: 1, 34: 1, 35: 1, 36: 1, 37: 0.25, 38: 0.25}
NAMES = {0: 'L8', 1: 'LA8', 2: 'R8', 3: 'RG8', 4: 'RGB8', 5: 'RGBA8', 17: 'DXT1', 19: 'DXT5', 21: 'RGTC_RG',
         22: 'BPTC_RGBA', 30: 'ETC2_RGB8', 31: 'ETC2_RGBA8', 35: 'ASTC_4x4', 37: 'ASTC_8x8'}
DATA = {0: 'image', 1: 'png', 2: 'webp', 3: 'basis'}


def entries(pck):
    b = open(pck, 'rb').read()
    if b[:4] != b'GDPC':
        sys.exit(f'tex_memory: {pck} is not a Godot pack')
    base = struct.unpack_from('<Q', b, 24)[0]
    count = struct.unpack_from('<I', b, 96)[0]
    at = 100
    for _ in range(count):
        n = struct.unpack_from('<I', b, at)[0]
        at += 4
        path = b[at:at + n].rstrip(b'\0').decode()
        at += n
        off, size = struct.unpack_from('<QQ', b, at)
        at += 16 + 16 + 4
        yield path, b[base + off: base + off + size]


def texture(d):
    if d[:4] != b'GST2':
        return None
    data_format = struct.unpack_from('<I', d, 36)[0]
    w, h = struct.unpack_from('<HH', d, 40)
    mips, fmt = struct.unpack_from('<II', d, 44)
    bpp = BPP.get(fmt, 4)
    total, lw, lh = 0, w, h
    for _ in range(mips + 1):
        total += max(lw, 4 if bpp < 1 else 1) * max(lh, 4 if bpp < 1 else 1) * bpp
        lw, lh = max(1, lw // 2), max(1, lh // 2)
    return {'w': w, 'h': h, 'mips': mips, 'fmt': NAMES.get(fmt, str(fmt)), 'data': DATA.get(data_format, '?'),
            'gpu': total, 'decoded_rgba8': total if bpp >= 1 else total * 4 / bpp}


def main():
    args = sys.argv[1:]
    top = int(args[args.index('--top') + 1]) if '--top' in args else 8
    match = [args[i + 1] for i, a in enumerate(args) if a == '--match']
    rows = []
    for path, d in entries(args[0]):
        if path.endswith('.ctex'):
            t = texture(d)
            if t:
                t['path'] = path.rsplit('/', 1)[-1].split('-')[0]
                rows.append(t)
    gpu = sum(r['gpu'] for r in rows)
    dec = sum(r['decoded_rgba8'] for r in rows)
    kinds = {}
    for r in rows:
        k = f"{r['fmt']}/{r['data']}"
        kinds[k] = kinds.get(k, 0) + 1
    print(f"METRIC tex_memory.textures {len(rows)}")
    print(f"METRIC tex_memory.gpu_mb {gpu / 1e6:.1f}")
    print(f"METRIC tex_memory.gpu_mb_if_decoded {dec / 1e6:.1f}")
    print(f"INFO  {len(rows)} textures, {gpu / 1e6:.1f} MB on the GPU ({dec / 1e6:.1f} MB if every VRAM-compressed one is "
          f"decoded to RGBA8); formats: {', '.join(f'{k} {v}' for k, v in sorted(kinds.items()))}")
    for kind in ('normal', 'albedo'):
        mb = sum(r['gpu'] for r in rows if f'_{kind}' in r['path']) / 1e6
        print(f"INFO  {kind} maps: {mb:.1f} MB on the GPU")
    for m in match:
        sel = [r for r in rows if m in r['path']]
        print(f"INFO  '{m}': {sum(r['gpu'] for r in sel) / 1e6:.2f} MB on the GPU in {len(sel)} textures")
    for r in sorted(rows, key=lambda r: -r['gpu'])[:top]:
        print(f"TEX   {r['gpu'] / 1e6:6.2f} MB  {r['w']}x{r['h']} {r['fmt']} mips {r['mips']} {r['data']}  {r['path']}")


if __name__ == '__main__':
    main()
