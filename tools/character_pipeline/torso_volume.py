"""The TORSO VOLUME of a rigged body at rest (body-mesh-4, design note 20:04 2026-11-24). Pure numpy, no bpy.

One definition, used twice: the motion gate measures how far the arm chain drags these verts in the faction clips, and
the rig hint "torso_bound" (showpiece_rig.py step 4f) gives them no arm-chain weight. A vertex is torso when:
1. SEPARATED rows (the arm hangs free of the flank in the back-view (x, z) silhouette): it lies in the silhouette run
   that holds x = 0, below the armpit (the highest row under the shoulder where that run no longer reaches the arm
   bone line) minus CREASE rows (the crease itself: arm and torso share it in every rig), and not higher than the
   faction's armpit minus CREASE (the same skeleton height for every body of a faction);
2. MERGED rows (a fat arm lies against the flank in silhouette: from the body's own armpit up to the faction's armpit
   minus CREASE): it is inside the lateral edge of the last separated row and outside the arm tube, whose radius per
   2 cm band is the p90 distance to the arm bones of that band's verts lateral of the arm axis (the arm's free side),
   times TUBE_K.
"""
import numpy as np

CELL = 0.01          # silhouette grid (m); a row is one cell
CREASE = 2           # rows below the armpit that are the crease
TUBE_K = 1.1


def seg_d(p: np.ndarray, a: np.ndarray, b: np.ndarray) -> np.ndarray:
    t = np.clip(((p - a) @ (b - a)) / ((b - a) @ (b - a)), 0, 1)
    return np.linalg.norm(p - (a + t[:, None] * (b - a)), axis=1)


def silhouette(V: np.ndarray, tris: np.ndarray) -> tuple:
    """Back-view (x, z) occupancy on a CELL grid from densely sampled triangles; returns (occ[z, x], column of x = 0)."""
    nx, nz = 300, 260
    occ = np.zeros((nz, nx), bool)
    T = V[tris]
    L = np.max(np.linalg.norm(T[:, [1, 2, 0]] - T, axis=2), axis=1)
    n_sub = np.clip(np.ceil(L / (CELL / 2)).astype(int), 1, 60)
    for n in np.unique(n_sub):
        i, j = np.meshgrid(np.arange(n + 1), np.arange(n + 1))
        m = i + j <= n
        b = np.stack([i[m], j[m], n - i[m] - j[m]], 1) / n
        P = np.einsum("kc,tcd->tkd", b, T[n_sub == n]).reshape(-1, 3)
        xi = np.clip(np.round(P[:, 0] / CELL).astype(int) + nx // 2, 0, nx - 1)
        zi = np.clip(np.round(P[:, 2] / CELL).astype(int), 0, nz - 1)
        occ[zi, xi] = True
    return occ, nx // 2


def run_at(row: np.ndarray, c0: int):
    """The occupied run of a silhouette row that holds cell c0: (left cell, right cell) or None."""
    if not row[c0]:
        return None
    lo = c0
    while lo > 0 and row[lo - 1]:
        lo -= 1
    hi = c0
    while hi < len(row) - 1 and row[hi + 1]:
        hi += 1
    return lo, hi


def torso_region(V: np.ndarray, tris: np.ndarray, segs: dict, top: dict | None = None) -> tuple:
    """V: rest verts (world, z up, body facing -y). tris: (n, 3) vertex indices. segs: {"Left"|"Right": [(head, tail)
    of Arm, ForeArm, Hand]}. top: the faction's armpit z per side (None for the faction body itself).
    Returns (mask over V, info per side; info[side]["armpit_z"] is this body's own armpit)."""
    occ, c0 = silhouette(V, tris)
    region = np.zeros(len(V), bool)
    info = {}
    zs = np.round(V[:, 2] / CELL).astype(int)
    for s, sg_segs in segs.items():
        sg = float(np.sign(sg_segs[0][0][0]))
        z_sh = float(sg_segs[0][0][2])
        z_lo = min(min(p[2], q[2]) for p, q in sg_segs)

        def arm_x(z):
            xs = [p[0] + (q[0] - p[0]) * (z - p[2]) / (q[2] - p[2]) for p, q in sg_segs
                  if min(p[2], q[2]) <= z <= max(p[2], q[2]) and abs(q[2] - p[2]) > 1e-6]
            return min(xs, key=abs) if xs else None

        # scan down from the shoulder: the armpit is the first row whose central run no longer reaches the arm line
        armpit, edge, merged_below, crotch = None, {}, [], 0
        for zi in range(int(np.floor(z_sh / CELL)), 0, -1):
            r = run_at(occ[zi], c0)
            if r is None:
                if armpit is not None:
                    crotch = zi + 1
                    break
                continue
            e = (r[1] - c0) * CELL if sg > 0 else (c0 - r[0]) * CELL
            ax = arm_x(zi * CELL)
            reach = ax is not None and e >= abs(ax)
            if armpit is None:
                if reach:
                    continue
                armpit = zi
            if reach and zi * CELL >= z_lo:
                merged_below.append(zi)                    # a hand or forearm touching the hip in silhouette: not torso
            edge[zi] = e
        side = (np.sign(V[:, 0]) == sg) | (np.abs(V[:, 0]) < CELL)
        t_top = top.get(s) if top else None
        cap = min(armpit, int(round(t_top / CELL)) if t_top is not None else armpit) - CREASE
        ok = np.array([z in edge and z not in merged_below and abs(x) <= edge[z] + CELL and z <= cap for x, z in zip(V[:, 0], zs)])
        z_top = (t_top if t_top is not None else armpit * CELL) - CREASE * CELL
        d3 = np.min([seg_d(V, p, q) for p, q in sg_segs], axis=0)
        mz = side & (V[:, 2] > armpit * CELL) & (V[:, 2] < z_top) & (np.abs(V[:, 0]) <= edge[armpit] + CELL)
        n_merged, ra_s = 0, []
        for z0 in np.arange(armpit * CELL, z_top, 0.02):
            band = side & (np.abs(V[:, 2] - z0 - 0.01) <= 0.01)
            ax = arm_x(z0 + 0.01)
            lat = band & (np.abs(V[:, 0]) >= abs(ax)) if ax is not None else band & False
            if lat.sum() < 5:
                continue
            ra = float(np.percentile(d3[lat], 90))
            ra_s.append(round(ra, 3))
            sel = mz & (np.abs(V[:, 2] - z0 - 0.01) <= 0.01) & (d3 > TUBE_K * ra)
            ok |= sel
            n_merged += int(sel.sum())
        region |= side & ok
        info[s] = {"sign": int(sg), "armpit_z": round(armpit * CELL, 3), "top_z": round(z_top, 3), "merged_torso_verts": n_merged,
                   "tube_r_bands": ra_s, "shoulder_z": round(z_sh, 3), "crotch_z": round(crotch * CELL, 3),
                   "hand_hip_rows": len(merged_below), "edge_at_armpit": round(edge[armpit], 3),
                   "arm_x_at_armpit": round(float(arm_x(armpit * CELL) or 0), 3)}
    return region, info


def faction_top(info: dict) -> dict:
    """The faction body's armpit z per side, for torso_region(top=...) of every later body: rebuilt from the row index
    (row x CELL), so the value is the same float the region code computed (info rounds it to 3 decimals)."""
    return {s: int(round(v["armpit_z"] / CELL)) * CELL for s, v in info.items()}
