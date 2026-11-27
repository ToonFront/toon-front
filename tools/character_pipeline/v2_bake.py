"""TRELLIS.2 decoded mesh -> textured GLB with no NVIDIA research-only code. Runs inside modal_trellis.py's v2 container.

It replaces o_voxel.postprocess.to_glb. That function loads two pieces of NVIDIA code whose licences allow
"research or evaluation purposes only": nvdiffrast (the UV-space rasterise and interpolate of the colour bake) and
cuBVH in cumesh (instant-ngp's BVH: the dual-contouring remesh and the texel projection). README "Provenance".

Kept from TRELLIS.2 (MIT): CuMesh's own clean-up, simplify and UV unwrap, step for step as to_glb's remesh=False
branch, and the attribute sampling call of to_glb (flex_gemm grid_sample_3d, trilinear, the same grid).
New here: the texel rasteriser (torch, below). There is no projection back to the dense mesh: without a remesh the
simplified surface stays within about a voxel of the decoded one. A texel whose 8 neighbour voxels are all empty
is filled like a texel that no triangle covers (cv2 inpaint), as to_glb fills its UV gaps.

The GLB has to_glb's form: one PBR material, RGBA base colour and metallic-roughness textures, vertex normals,
glTF axes. clean_mesh.py reads it unchanged.

Module level is standard library only: check_licences.py imports this file on a machine without torch.
"""
from __future__ import annotations

FORBIDDEN_MODULES = ("nvdiffrast", "nvdiffrec_render")   # NVIDIA Source Code License: non-commercial use only
FORBIDDEN_FILES = {                                     # files inside MIT packages that must not be in the image
    "cumesh": ("_cubvh", "bvh.py", "remeshing.py"),     # instant-ngp's BVH (research only) and its two users
    "o_voxel": ("postprocess.py",),                     # imports nvdiffrast at module level
}
FORBIDDEN_LOADED = FORBIDDEN_MODULES + ("cumesh._cubvh", "cumesh.bvh", "cumesh.remeshing", "o_voxel.postprocess")
# to_glb's chart settings (postprocess.py defaults, the values the old v2 path used)
CHARTS = {"threshold_cone_half_angle_rad": 1.5707963267948966, "refine_iterations": 0, "global_iterations": 1,
          "smooth_strength": 1}


def forbidden_found(path: list[str] | None = None) -> list[str]:
    """The research-only code this interpreter could import. Finds files; imports and runs nothing.

    path=None searches sys.path as `import` does (importlib.util.find_spec of top-level names, which does not
    import). A list searches only those directories: check_licences.py points it at unpacked wheels.
    """
    import importlib.machinery
    import importlib.util
    import os

    def spec(name):
        return importlib.util.find_spec(name) if path is None else importlib.machinery.PathFinder.find_spec(name, path)

    found = [name for name in FORBIDDEN_MODULES if spec(name) is not None]
    for pkg, names in FORBIDDEN_FILES.items():
        s = spec(pkg)
        for d in (s.submodule_search_locations or []) if s else []:
            found += [f"{pkg}/{f}" for f in sorted(os.listdir(d))
                      if f in names or any(n.startswith("_") and f.startswith(n + ".") for n in names)]
    return found


def forbidden_loaded() -> list[str]:
    """The research-only modules this process has imported so far."""
    import sys
    return sorted(m for m in sys.modules if m in FORBIDDEN_LOADED or m.split(".")[0] in FORBIDDEN_MODULES)


def strip_image(path: list[str] | None = None) -> list[str]:
    """A build step of the v2 image (`python -I v2_bake.py --strip`, after the wheels): delete FORBIDDEN_FILES from
    the installed packages, the lines of each package __init__ that import them, and that __init__'s cached .pyc.
    Imports nothing from them. Fails when any module's code, as import would load it, still names a deleted one.

    The .pyc matters: pip compiled the old __init__, and Modal run 1 (2026-11-23) loaded that bytecode over the
    rewritten source ("cannot import name 'remeshing'", carets the width of the deleted line). README "Provenance"."""
    import importlib.machinery
    import importlib.util
    import re
    from pathlib import Path

    removed = []
    for pkg, names in FORBIDDEN_FILES.items():
        s = importlib.util.find_spec(pkg) if path is None else importlib.machinery.PathFinder.find_spec(pkg, path)
        root = Path(s.submodule_search_locations[0])
        init = root / "__init__.py"
        text = init.read_text()
        stems = [n.removesuffix(".py") for n in names]
        for stem in stems:
            line = re.compile(rf"^[ \t]*(from \. import {stem}|from \.{stem} import [\w, ]+|{stem},)[ \t]*\n", re.M)
            text = line.sub("", text)
            for f in [*root.glob(f"{stem}.py"), *root.glob(f"{stem}.*.so"), *root.glob(f"__pycache__/{stem}.*.pyc")]:
                f.unlink()
                removed.append(f"{pkg}/{f.relative_to(root)}")
        init.write_text(text)
        for f in root.glob("__pycache__/__init__.*.pyc"):   # compiled from the old text: import would still run it
            f.unlink()
            removed.append(f"{pkg}/{f.relative_to(root)}")
        users = loaded_users(root, pkg, stems)
        assert not users, f"{pkg}: {users} - a deleted module is still imported"
    expected = sum(1 for names in FORBIDDEN_FILES.values() for _ in names)
    assert sum(1 for r in removed if not r.endswith(".pyc")) == expected, f"removed {removed}, expected {expected} files"
    return removed


def loaded_users(root, pkg: str, stems: list[str]) -> list[str]:
    """Modules under root whose code names one of stems: the code compiled from the source, and every cached .pyc
    this interpreter would load in its place (read as if trusted, whatever the pyc's invalidation mode). Compiles and
    unmarshals; runs nothing."""
    import marshal
    import sys

    hits = []
    for f in sorted(root.rglob("*.py")):
        codes = [compile(f.read_bytes(), str(f), "exec", dont_inherit=True)]
        codes += [marshal.loads(p.read_bytes()[16:])
                  for p in f.parent.glob(f"__pycache__/{f.stem}.{sys.implementation.cache_tag}*.pyc")]
        names = set()
        while codes:
            c = codes.pop()
            names.update(c.co_names)
            codes += [k for k in c.co_consts if hasattr(k, "co_names")]
        if bad := sorted(names & set(stems)):
            hits.append(f"{pkg}/{f.relative_to(root)} names {', '.join(bad)}")
    return hits


# ---------------------------------------------------------------- texel rasteriser (any torch device)

def _bary(tri, x, y):
    """Barycentric weights [n,3] of the points (x, y) in the 2D triangles tri [n,3,2] (float64)."""
    import torch
    a, b, c = tri[:, 0], tri[:, 1], tri[:, 2]
    det = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    det = det.where(det.abs() > 1e-18, det.new_full((), float("nan")))   # NaN weights: a degenerate one covers nothing
    w0 = ((b[:, 0] - x) * (c[:, 1] - y) - (b[:, 1] - y) * (c[:, 0] - x)) / det
    w1 = ((c[:, 0] - x) * (a[:, 1] - y) - (c[:, 1] - y) * (a[:, 0] - x)) / det
    return torch.stack([w0, w1, 1 - w0 - w1], 1)


def rasterize_uv(uv, faces, size: int, chunk: int = 65536):
    """Which triangle covers each texel centre, and where in it.

    uv [V,2] in [0,1]; faces [F,3]. Texel (row r, column c) is the point ((c + 0.5) / size, (r + 0.5) / size),
    as nvdiffrast's UV-space render had it. Returns face [size,size] long (-1 = none) and bary [size,size,3]
    float32. A texel on an edge two triangles share goes to the higher face index (deterministic).
    """
    import torch
    dev = uv.device
    tri = (uv.double() * size - 0.5)[faces.long()]                       # texel centres at integer coordinates
    lo = tri.min(1).values.ceil().clamp(0, size).long()
    hi = tri.max(1).values.floor().clamp(-1, size - 1).long()
    w = (hi - lo + 1).clamp_min(0)
    count = w[:, 0] * w[:, 1]
    face = torch.full((size * size,), -1, dtype=torch.long, device=dev)
    for s in range(0, faces.shape[0], chunk):
        c = count[s:s + chunk]
        n = int(c.sum())
        if n == 0:
            continue
        fid = torch.repeat_interleave(torch.arange(s, s + len(c), device=dev), c)
        k = torch.arange(n, device=dev) - torch.repeat_interleave(c.cumsum(0) - c, c)
        x = lo[fid, 0] + k % w[fid, 0]
        y = lo[fid, 1] + k // w[fid, 0]
        inside = (_bary(tri[fid], x.double(), y.double()) >= -1e-9).all(1)
        face.scatter_reduce_(0, (y * size + x)[inside], fid[inside], reduce="amax")
    idx = (face >= 0).nonzero().squeeze(1)
    b = _bary(tri[face[idx]], (idx % size).double(), (idx // size).double()).clamp(0, 1)
    bary = torch.zeros(size * size, 3, device=dev)
    bary[idx] = (b / b.sum(1, keepdim=True)).float()
    return face.view(size, size), bary.view(size, size, 3)


def interpolate(values, faces, face, bary):
    """values [V,C] at every covered texel: [N,C] in row-major texel order of face >= 0."""
    m = face >= 0
    return (values[faces.long()[face[m]]] * bary[m].unsqueeze(-1)).sum(1)


# ---------------------------------------------------------------- material and GLB (numpy, as to_glb lines 278-323)

def pbr_mesh(vertices, faces, uvs, normals, attrs, mask, layout: dict):
    """Arrays in TRELLIS space (z up, uv rows as rasterised) -> trimesh.Trimesh with to_glb's PBR material.

    attrs [T,T,C] float in [0,1]; mask [T,T] bool = texels that hold a sample; the rest are inpainted.
    """
    import cv2
    import numpy as np
    import trimesh
    import trimesh.visual
    from PIL import Image

    def channel(name):
        return np.clip(attrs[..., layout[name]] * 255, 0, 255).astype(np.uint8)

    hole = (~mask).astype(np.uint8)
    base_color = cv2.inpaint(channel("base_color"), hole, 3, cv2.INPAINT_TELEA)
    metallic, roughness, alpha = (cv2.inpaint(channel(n), hole, 1, cv2.INPAINT_TELEA)[..., None]
                                  for n in ("metallic", "roughness", "alpha"))
    material = trimesh.visual.material.PBRMaterial(
        baseColorTexture=Image.fromarray(np.concatenate([base_color, alpha], axis=-1)),
        baseColorFactor=np.array([255, 255, 255, 255], dtype=np.uint8),
        metallicRoughnessTexture=Image.fromarray(np.concatenate([np.zeros_like(metallic), roughness, metallic], -1)),
        metallicFactor=1.0, roughnessFactor=1.0, alphaMode="OPAQUE", doubleSided=False)
    v, n, uv = vertices.copy(), normals.copy(), uvs.copy()
    v[:, 1], v[:, 2] = vertices[:, 2], -vertices[:, 1]                 # z up -> glTF y up
    n[:, 1], n[:, 2] = normals[:, 2], -normals[:, 1]
    uv[:, 1] = 1 - uvs[:, 1]                                           # trimesh flips it back on export
    return trimesh.Trimesh(vertices=v, faces=faces, vertex_normals=n, process=False,
                           visual=trimesh.visual.TextureVisuals(uv=uv, material=material))


# ---------------------------------------------------------------- the step (CUDA: CuMesh + flex_gemm)

def _tidy(cm):
    cm.remove_duplicate_faces()
    cm.repair_non_manifold_edges()
    cm.remove_small_connected_components(1e-5)
    cm.fill_holes(max_hole_perimeter=3e-2)


def bake(vertices, faces, attrs, coords, res: int, layout: dict, faces_target: int, texture: int):
    """Decoded TRELLIS.2 mesh + texture voxels -> (trimesh.Trimesh, stats). Same inputs as the old to_glb call:
    vertices/faces of the decoded mesh, attrs [L,C] and coords [L,3] of the voxels, grid res, aabb [-0.5, 0.5]."""
    import numpy as np
    import torch
    import cumesh
    from flex_gemm.ops.grid_sample import grid_sample_3d

    cm = cumesh.CuMesh()
    cm.init(vertices.cuda(), faces.cuda())
    cm.fill_holes(max_hole_perimeter=3e-2)                # to_glb line 110
    cm.simplify(faces_target * 3)                         # to_glb lines 136-162: the remesh=False branch
    _tidy(cm)
    cm.simplify(faces_target)
    _tidy(cm)
    cm.unify_face_orientations()
    v, f, uv, vmap = (t.cuda() for t in cm.uv_unwrap(compute_charts_kwargs=dict(CHARTS), return_vmaps=True))
    cm.compute_vertex_normals()
    normals = cm.read_vertex_normals()[vmap]

    face, bary = rasterize_uv(uv.float(), f, texture)
    covered = face >= 0
    pos = interpolate(v.float(), f, face, bary)
    voxel = 1.0 / res
    feats = torch.cat([attrs, torch.ones_like(attrs[:, :1])], 1)    # last channel: 1 where any voxel is near
    sample = grid_sample_3d(                                         # to_glb lines 259-266, plus that channel
        feats, torch.cat([torch.zeros_like(coords[:, :1]), coords], dim=-1),
        shape=torch.Size([1, feats.shape[1], res, res, res]),
        grid=((pos + 0.5) / voxel).reshape(1, -1, 3), mode="trilinear")[0]
    near = sample[:, -1] > 0.5
    img = torch.zeros(texture, texture, attrs.shape[1], device="cuda")
    img[covered] = sample[:, :-1].float()
    mask = covered.clone()
    mask[covered] = near
    mesh = pbr_mesh(v.cpu().numpy(), f.cpu().numpy(), uv.cpu().numpy(), normals.cpu().numpy(),
                    img.cpu().numpy(), mask.cpu().numpy(), layout)
    stats = {"faces": int(f.shape[0]), "verts": int(v.shape[0]), "texels_covered": round(float(covered.float().mean()), 4),
             "texels_no_voxel": int((~near).sum()), "texels_no_voxel_share": round(float((~near).float().mean()), 5)}
    return mesh, stats


if __name__ == "__main__":
    import sys
    if sys.argv[1:] != ["--strip"]:
        sys.exit("usage: python -I v2_bake.py --strip   (a build step of modal_trellis.py's v2 image)")
    print("v2_bake strip removed:", *strip_image())
    left = forbidden_found()
    print("v2_bake forbidden left:", left or "none")
    sys.exit(1 if left else 0)
