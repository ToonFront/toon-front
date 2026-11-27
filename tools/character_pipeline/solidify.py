"""TRELLIS.2 GLB (layered, perforated shells) -> one watertight outer skin, same coordinate frame.

Voxelise the surface, close pinholes (dilate), fill everything the outside cannot reach, undo the dilation,
keep the largest body, marching-cubes the result. The closing grows from 1 to 4 voxels until no tunnel is left;
a tunnel that is part of the shape gets a small plug. Blender's voxel remesh skins both sides of every shell
and joins them at each gap: measured genus ~1100 on this soldier. This gives the outer hull only.

usage: solidify.py <in.glb> <out.glb> [voxels_along_longest_axis=400]
"""
import sys
from pathlib import Path

import numpy as np
import trimesh
from scipy import ndimage
from skimage import measure

src = Path(sys.argv[1]).resolve()
dst = Path(sys.argv[2]).resolve()
n = int(sys.argv[3]) if len(sys.argv) > 3 else 400

mesh = trimesh.load(src, force="mesh", process=False)
if mesh.extents.min() < 0.02 * mesh.extents.max():   # measured: the parrot came back 0.72 x 1.00 x 0.002
    sys.exit(f"solidify.py: the mesh is a flat card ({mesh.extents.round(3)}); the generator read the image as a "
             "picture. Delete raw.glb and build again with another SEED.")
pitch = float(mesh.extents.max()) / n
grid = mesh.voxelized(pitch)
base = np.pad(grid.matrix, 8)


def occupancy(close: int):
    """The largest body after closing gaps up to 2 x close voxels wide; (voxels, bodies)."""
    occ = ndimage.binary_dilation(base, iterations=close)
    occ = ndimage.binary_fill_holes(occ)
    occ = ndimage.binary_erosion(occ, iterations=close)
    labels, count = ndimage.label(occ)
    if count > 1:
        sizes = ndimage.sum(occ, labels, range(1, count + 1))
        occ = labels == (1 + int(np.argmax(sizes)))
    return occ, count


def skin(occ):
    """Marching-cubes skin of the voxels; (mesh, genus)."""
    field = ndimage.gaussian_filter(occ.astype(np.float32), sigma=0.8)
    verts, faces, _, _ = measure.marching_cubes(field, level=0.5)
    verts = trimesh.transform_points(verts - 8, grid.transform)
    solid = trimesh.Trimesh(verts, faces[:, ::-1], process=True)
    parts = solid.split(only_watertight=False)   # a bubble sealed inside the body is a second surface: drop it
    if len(parts) > 1:
        solid = max(parts, key=lambda m: len(m.faces))
    if solid.volume < 0:
        solid.invert()
    return solid, 1 - solid.euler_number / 2


def plug_tunnels(occ):
    """Fill each tunnel that is part of the shape (a cloth knot, a loop of rope) with the smallest plug that closes
    it. A plug is a piece of the 10-voxel closing that the body does not have and that removes one handle; the
    change of the Euler number is local, so each piece is tested in its own box. Returns (voxels, plugs added)."""
    wide, _ = occupancy(10)
    labels, count = ndimage.label(wide & ~occ)
    limit = occ.sum() * 0.002   # a plug is small: this never welds the legs or an arm to the body
    added = 0
    for i, box in enumerate(ndimage.find_objects(labels), 1):
        piece = labels[box] == i
        if not 4 <= piece.sum() <= limit:
            continue
        pad = tuple(slice(max(0, s.start - 2), s.stop + 2) for s in box)
        before = occ[pad]
        after = before | (labels[pad] == i)
        if measure.euler_number(after, connectivity=1) - measure.euler_number(before, connectivity=1) == 1:
            occ = occ.copy() if added == 0 else occ
            occ[pad] = after
            added += 1
    return occ, added


# A shell with pinholes wider than one voxel leaves the body hollow, with tunnels into the cavity (measured: the
# marine had genus 4 at close 1 and genus 0 at close 2, 9 % more filled voxels). Mixamo rejected the hollow one
# and rigged the filled one. So close a little harder until the skin has no tunnel, and keep the best if none
# gets there.
best = None
for close in (1, 2, 3, 4):
    occ, count = occupancy(close)
    solid, genus = skin(occ)
    if best is None or genus < best[1]:
        best = (solid, genus, count, close, occ)
    if genus <= 0:
        break
solid, genus, count, close, occ = best
plugs = 0
if genus > 0:   # what is left is a real loop in the shape (measured: the smuggler's bandana knot, 573 voxels).
    # Plugging it keeps every character at genus 0; it is not proven that a rigger needs it.
    plugged, plugs = plug_tunnels(occ)
    if plugs:
        candidate, candidate_genus = skin(plugged)
        if candidate_genus < genus:
            solid, genus = candidate, candidate_genus
        else:
            plugs = 0
dst.parent.mkdir(parents=True, exist_ok=True)
solid.export(dst)
print(f"SOLID grid={base.shape} pitch={pitch:.4f} verts={len(solid.vertices)} tris={len(solid.faces)} "
      f"watertight={solid.is_watertight} genus={genus:.0f} close={close} plugs={plugs} bodies_before_filter={count} -> {dst}")
