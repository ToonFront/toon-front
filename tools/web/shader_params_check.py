#!/usr/bin/env python3
"""Every material's shader parameters survive the web export (lane breakable, 2026-12-03).

    python3 tools/web/shader_params_check.py <build_web dir> [<source tree>]

The fault it guards: the export runs headless, on Godot 4.3's dummy renderer, which parses a shader without the
project's [shader_globals]. A shader that uses a `global uniform` (toon_light.gdshaderinc's sky_cloud: toon, ground
and wildlife) fails that parse, its uniform list is empty, and the text-to-binary conversion then saves NO
shader_parameter/* of any material on it. The game still compiles the shader in the browser, but every albedo is the
default vec4(1.0): props draw white, lit and shaded (the design owner's screenshot of the Cove, 2026-12-03).

For every source .tscn / .tres that sets shader_parameter/<name>, this finds the file the packs hold for it (the
.remap's .godot/exported file, or the text file itself when it ships as text) and requires every <name> in it.
Exit 0 = all kept; 1 = a parameter is lost; 2 = usage or a source with no exported file.
"""
import glob
import os
import re
import struct
import sys


def read_pck(path):
    """{res path: bytes} of a Godot 4 pack (format 2)"""
    d = open(path, 'rb').read()
    if d[:4] != b'GDPC':
        raise ValueError(f'{path}: not a Godot pack')
    ver = struct.unpack_from('<I', d, 4)[0]
    o = 20
    base = 0
    if ver >= 2:
        _flags, base = struct.unpack_from('<IQ', d, o)
        o += 12
    o += 16 * 4
    n = struct.unpack_from('<I', d, o)[0]
    o += 4
    out = {}
    for _ in range(n):
        ln = struct.unpack_from('<I', d, o)[0]
        o += 4
        p = d[o:o + ln].rstrip(b'\0').decode()
        o += ln
        off, size = struct.unpack_from('<QQ', d, o)
        o += 32 + (4 if ver >= 2 else 0)
        out[p] = d[base + off:base + off + size]
    return out


def main():
    if len(sys.argv) < 2 or not os.path.isdir(sys.argv[1]):
        print(__doc__.splitlines()[2].strip())
        return 2
    build = sys.argv[1]
    tree = sys.argv[2] if len(sys.argv) > 2 else '.'
    files = {}
    packs = [os.path.join(build, 'index.pck')] + sorted(glob.glob(os.path.join(build, 'packs', '*.pck')))
    for p in packs:
        if '.phone.' in os.path.basename(p):
            continue  # the phone twins hold the same scenes; the desktop packs decide
        files.update(read_pck(p))
    sources = 0
    params = 0
    lost = []
    for src in sorted(glob.glob(os.path.join(tree, '**', '*.tscn'), recursive=True) + glob.glob(os.path.join(tree, '**', '*.tres'), recursive=True)):
        rel = os.path.relpath(src, tree)
        if rel.startswith(('.', 'build', 'tests' + os.sep)):
            continue
        names = set(re.findall(r'^shader_parameter/([A-Za-z0-9_]+)\s*=', open(src, encoding='utf-8', errors='replace').read(), re.M))
        if not names:
            continue
        res = 'res://' + rel.replace(os.sep, '/')
        if res + '.remap' in files:
            m = re.search(rb'^path="(res://[^"]+)"', files[res + '.remap'], re.M)
            data = files.get(m.group(1).decode()) if m else None
        else:
            data = files.get(res)
        if data is None:
            continue  # not exported (an editor-only or unused file)
        sources += 1
        params += len(names)
        for n in sorted(names):
            if ('shader_parameter/' + n).encode() not in data:
                lost.append((rel, n))
    by_file = {}
    for rel, n in lost:
        by_file.setdefault(rel, []).append(n)
    if lost:
        first = '; '.join(f'{f}: {",".join(v[:4])}' for f, v in list(by_file.items())[:3])
        print(f'FAIL the export lost {len(lost)} of {params} shader parameters in {len(by_file)} of {sources} files [{first}]')
        return 1
    if sources == 0:
        print('FAIL no exported file with shader parameters was found (wrong build or tree?)')
        return 2
    print(f'PASS the export kept all {params} shader parameters of {sources} files')
    return 0


if __name__ == '__main__':
    sys.exit(main())
