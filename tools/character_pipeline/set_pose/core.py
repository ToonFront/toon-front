"""Set Pose (lane wardrobe, queued test): rebuild one clip of a character GLB so that it passes through a saved key with
the feet planted, easing the neighbours. Pure numpy on the GLB's own sampler bytes: every other clip, mesh and image
stays byte for byte, and inside the clip only the rotation keys in the window change.
A key (JSON): {"clip", "frame" (the Blender frame: t = frame / fps), "fps", "bones": {name: [x, y, z, w]}}, each rotation
local to its parent, as the glTF sampler stores it. save: addon.py (Blender); rebuild: rebuild.py.
The clip's rotations in the window become slerp(1, D, w) * q: D the turn from the clip to the key, w 1 at the key's frame
and 0 from `window` frames away (smoothstep; a loop's window wraps over its seam). Then each leg is solved back (two
bones) so the ankle stays where the clip had it, moved only by what the key itself moved a keyed leg's ankle, and the
foot keeps its own heading."""
import json
import os
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from gltf_pose import Glb, qmat, slerp  # noqa: E402

PREFIX = "mixamorig:"
LEGS = [tuple(PREFIX + side + n for n in ("UpLeg", "Leg", "Foot")) for side in ("Left", "Right")]
ID = np.array([0.0, 0.0, 0.0, 1.0])


def qmul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return np.array([aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
                     aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz])


def qinv(q):
    return np.array([-q[0], -q[1], -q[2], q[3]])


def mquat(m):
    """the quaternion of a rotation matrix (Shepperd: the largest component first)"""
    d = [m[0, 0], m[1, 1], m[2, 2], m[0, 0] + m[1, 1] + m[2, 2]]
    i = int(np.argmax(d))
    if i == 3:
        q = np.array([m[2, 1] - m[1, 2], m[0, 2] - m[2, 0], m[1, 0] - m[0, 1], 1 + d[3]])
    else:
        j, k = (i + 1) % 3, (i + 2) % 3
        q = np.empty(4)
        q[i] = 1 + m[i, i] - m[j, j] - m[k, k]
        q[j], q[k], q[3] = m[j, i] + m[i, j], m[k, i] + m[i, k], m[k, j] - m[j, k]
    return q / np.linalg.norm(q)


def rot(m):
    return m[:3, :3] / np.linalg.norm(m[:3, :3], axis=0)


def angle_deg(a, b):
    return float(np.degrees(2 * np.arccos(min(1.0, abs(float(np.dot(a, b))) / (np.linalg.norm(a) * np.linalg.norm(b))))))


def arc(a, b):
    """the shortest turn (matrix) that takes direction a to direction b"""
    a, b = a / np.linalg.norm(a), b / np.linalg.norm(b)
    q = np.append(np.cross(a, b), 1.0 + float(np.dot(a, b)))
    n = np.linalg.norm(q)
    return qmat(q / n) if n > 1e-8 else np.eye(3)


class Clip:
    """One clip: its whole frames, each bone's local rotation at each, and the forward kinematics"""

    def __init__(self, glb, name, fps=30):
        self.g, self.name, self.fps = glb, name, fps
        if name not in glb.anims:
            raise SystemExit(f"FAIL: no clip {name} in the GLB (has {glb.clip_names()})")
        self.node = {n.get("name"): i for i, n in enumerate(glb.nodes)}
        times = [glb.accessor(s["input"])[:, 0] for s in glb.anims[name]["samplers"]]
        self.first = int(round(min(t[0] for t in times) * fps))
        self.last = int(round(max(t[-1] for t in times) * fps))
        self.frames = list(range(self.first, self.last + 1))
        self.over = {f: glb.sample(name, f / fps) for f in self.frames}
        self.loop = self.seam()[0] < 1.0

    def seam(self, over=None):
        """(largest turn of a bone between the first and the last frame, the bone)"""
        a, b = (over or self.over)[self.first], (over or self.over)[self.last]
        return max((angle_deg(a[i]["rotation"], b[i]["rotation"]), self.g.nodes[i]["name"]) for i in a if "rotation" in a[i])

    def worlds(self, over):
        memo = {}

        def w(i):
            if i not in memo:
                p = self.g.parent.get(i)
                memo[i] = (w(p) if p is not None else np.eye(4)) @ self.g.local(i, over)
            return memo[i]
        return lambda name: w(self.node[name])

    def weight(self, frame, key, window):
        d = abs(frame - key)
        if self.loop:   # the first and the last frame are one pose: the window wraps
            span = self.last - self.first
            d = min(d, span - d)
        u = max(0.0, 1.0 - d / float(window))
        return u * u * (3.0 - 2.0 * u)


def rebuild(clip, key, window=6, plant=True):
    """{frame: {node: the new local rotation}} for the frames the key reaches"""
    f0 = int(key["frame"])
    if f0 not in clip.over:
        raise SystemExit(f"FAIL: frame {f0} is not in {clip.name} ({clip.first}..{clip.last})")
    keyed = {}
    for bone, q in key["bones"].items():
        if bone not in clip.node:
            raise SystemExit(f"FAIL: no bone {bone} in the GLB")
        q0 = clip.over[f0][clip.node[bone]]["rotation"]
        d = qmul(np.array(q, float) / np.linalg.norm(q), qinv(q0))
        keyed[clip.node[bone]] = d if d[3] >= 0 else -d
    legs = [l for l in LEGS if plant and all(b in clip.node for b in l)]
    at_key = {i: dict(v) for i, v in clip.over[f0].items()}
    for i, d in keyed.items():
        at_key[i]["rotation"] = qmul(d, at_key[i]["rotation"])
    posed, was = clip.worlds(at_key), clip.worlds(clip.over[f0])
    moved, turned = {}, {}
    for leg in legs:   # what the key itself moved a keyed leg's ankle (and turned its foot); a leg not keyed stays planted
        own = any(clip.node[b] in keyed for b in leg)
        moved[leg] = posed(leg[2])[:3, 3] - was(leg[2])[:3, 3] if own else np.zeros(3)
        turned[leg] = mquat(rot(posed(leg[2])) @ rot(was(leg[2])).T) if own else ID
    out = {}
    for f in clip.frames:
        w = clip.weight(f, f0, window)
        if w <= 0.0:
            continue
        over = {i: dict(v) for i, v in clip.over[f].items()}
        for i, d in keyed.items():
            over[i]["rotation"] = qmul(slerp(ID, d, w), over[i]["rotation"])
        ids = set(keyed)
        for leg in legs:
            before = clip.worlds(clip.over[f])
            aim = before(leg[2])[:3, 3] + w * moved[leg]
            face = qmat(slerp(ID, turned[leg], w)) @ rot(before(leg[2]))
            solve_leg(clip, over, leg, aim, face)
            ids.update(clip.node[b] for b in leg)
        out[f] = {}
        for i in ids:   # q and -q are one rotation: keep the clip's own sign, so no key flips against its neighbour
            q, was_q = over[i]["rotation"] / np.linalg.norm(over[i]["rotation"]), clip.over[f][i]["rotation"]
            out[f][i] = q if np.dot(q, was_q) >= 0 else -q
    return out


def turn(clip, over, bone, m):
    """turns a bone by the world rotation m about its own head"""
    i = clip.node[bone]
    w = clip.worlds(over)
    parent = rot(w(clip.g.nodes[clip.g.parent[i]]["name"]))
    over.setdefault(i, {})["rotation"] = mquat(parent.T @ m @ rot(w(bone)))


def solve_leg(clip, over, leg, aim, face):
    up, low, foot = leg
    w = clip.worlds(over)
    a, b, c = (w(n)[:3, 3] for n in leg)
    if np.linalg.norm(c - aim) > 1e-7:
        l1, l2 = np.linalg.norm(b - a), np.linalg.norm(c - b)
        d = min(max(np.linalg.norm(aim - a), abs(l1 - l2) + 1e-4), l1 + l2 - 1e-5)
        axis = np.cross(b - a, c - b)   # the knee keeps its own plane
        if np.linalg.norm(axis) < 1e-9:
            axis = w(up)[:3, 0]
        axis = axis / np.linalg.norm(axis)
        bend = np.pi - np.arccos(np.clip((l1 * l1 + l2 * l2 - d * d) / (2 * l1 * l2), -1, 1))
        have = np.arctan2(np.dot(np.cross(b - a, c - b), axis), np.dot(b - a, c - b))
        half = (bend - have) / 2.0
        turn(clip, over, low, qmat(np.append(axis * np.sin(half), np.cos(half))))
        w = clip.worlds(over)
        turn(clip, over, up, arc(w(foot)[:3, 3] - a, aim - a))
    w = clip.worlds(over)
    turn(clip, over, foot, face @ rot(w(foot)).T)


def write(clip, changed, src, dst):
    """The GLB with the window's rotation keys replaced: the old buffer whole, the new samples appended after it. A
    channel with fewer keys than frames gets whole-frame keys inside the window only."""
    g = clip.g
    j = json.loads(json.dumps(g.json))
    blob = bytearray(g.bin[:j["buffers"][0]["byteLength"]])
    anim = next(a for a in j["animations"] if a["name"] == clip.name)

    def accessor(values, kind):
        while len(blob) % 4:
            blob.append(0)
        data = np.asarray(values, "<f4")
        j["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": data.nbytes})
        acc = {"bufferView": len(j["bufferViews"]) - 1, "componentType": 5126, "count": len(data), "type": kind}
        if kind == "SCALAR":
            acc.update(min=[float(data.min())], max=[float(data.max())])
        blob.extend(data.tobytes())
        j["accessors"].append(acc)
        return len(j["accessors"]) - 1

    nodes = {i for per in changed.values() for i in per}
    edge = sorted({f + s for f in changed for s in (-1, 1)} - set(changed))   # the last untouched frames: the ease ends there
    for ch in anim["channels"]:
        if ch["target"].get("path") != "rotation" or ch["target"]["node"] not in nodes:
            continue
        i = ch["target"]["node"]
        s = g.anims[clip.name]["samplers"][ch["sampler"]]
        ts = g.accessor(s["input"])[:, 0].astype("<f4")
        vs = g.accessor(s["output"])
        if s.get("interpolation", "LINEAR") == "CUBICSPLINE":
            raise SystemExit("FAIL: a CUBICSPLINE channel (the pipeline writes none)")
        keys = {int(round(float(t) * clip.fps)): (t, v) for t, v in zip(ts, vs)}
        for f in edge:
            if f in clip.over and f not in keys:
                keys[f] = (np.float32(f / clip.fps), clip.over[f][i]["rotation"])
        for f in clip.frames:
            if f not in changed and f not in keys and s.get("interpolation") == "STEP":
                keys[f] = (np.float32(f / clip.fps), clip.over[f][i]["rotation"])   # a held pose stays held
            if f in changed:
                keys[f] = (keys[f][0] if f in keys else np.float32(f / clip.fps), changed[f].get(i, clip.over[f][i]["rotation"]))
        order = sorted(keys)
        new = {"input": accessor([keys[f][0] for f in order], "SCALAR"), "output": accessor([keys[f][1] for f in order], "VEC4"),
               "interpolation": "LINEAR"}
        anim["samplers"].append(new)
        ch["sampler"] = len(anim["samplers"]) - 1
    while len(blob) % 4:
        blob.append(0)
    j["buffers"][0]["byteLength"] = len(blob)
    text = json.dumps(j, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    out = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(text) + 8 + len(blob))
    out += struct.pack("<II", len(text), 0x4E4F534A) + text + struct.pack("<II", len(blob), 0x004E4942) + bytes(blob)
    tmp = Path(str(dst) + ".part")
    tmp.write_bytes(out)
    os.replace(tmp, dst)
