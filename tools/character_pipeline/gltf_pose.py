"""A small glTF (GLB) pose reader: the model-space position of every node in a clip at a time, the way the glTF spec
(and Godot's importer) plays it: linear keys, slerp for rotations, no rest pose of its own (feature clips, 2026-11-23).
usage as a module: G = Glb(path); G.clip_names(); G.length(clip); G.positions(clip, t) -> {node name: (3,) array}
G.positions() with no clip is the bind pose (each node's own translation, rotation, scale)."""
import json
import struct

import numpy as np

CT = {5126: ("f", 4), 5121: ("B", 1), 5123: ("H", 2), 5125: ("I", 4), 5120: ("b", 1), 5122: ("h", 2)}
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def qmat(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def slerp(a, b, u):
    d = float(np.dot(a, b))
    if d < 0:
        b, d = -b, -d
    if d > 0.9995:
        r = a + (b - a) * u
        return r / np.linalg.norm(r)
    th = np.arccos(d)
    return (np.sin((1 - u) * th) * a + np.sin(u * th) * b) / np.sin(th)


class Glb:
    def __init__(self, path):
        data = open(path, "rb").read()
        magic, ver, total = struct.unpack_from("<III", data, 0)
        off = 12
        self.json, self.bin = None, b""
        while off < total:
            ln, kind = struct.unpack_from("<II", data, off)
            chunk = data[off + 8: off + 8 + ln]
            if kind == 0x4E4F534A:
                self.json = json.loads(chunk)
            else:
                self.bin = chunk
            off += 8 + ln
        j = self.json
        self.nodes = j["nodes"]
        self.parent = {}
        for i, n in enumerate(self.nodes):
            for c in n.get("children", []):
                self.parent[c] = i
        self.anims = {a["name"]: a for a in j.get("animations", [])}
        self._cache = {}

    def accessor(self, i):
        if i in self._cache:
            return self._cache[i]
        a = self.json["accessors"][i]
        bv = self.json["bufferViews"][a["bufferView"]]
        fmt, size = CT[a["componentType"]]
        n = NC[a["type"]]
        start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        stride = bv.get("byteStride", size * n)
        out = np.empty((a["count"], n))
        for k in range(a["count"]):
            out[k] = struct.unpack_from("<" + fmt * n, self.bin, start + k * stride)
        if a.get("normalized"):
            out = out / {"B": 255.0, "H": 65535.0, "b": 127.0, "h": 32767.0}[fmt]
        self._cache[i] = out
        return out

    def clip_names(self):
        return list(self.anims)

    def length(self, clip):
        a = self.anims[clip]
        return max(self.accessor(s["input"])[-1, 0] for s in a["samplers"])

    def sample(self, clip, t):
        """{node: {path: value}} at time t"""
        a = self.anims[clip]
        out = {}
        for ch in a["channels"]:
            s = a["samplers"][ch["sampler"]]
            ts = self.accessor(s["input"])[:, 0]
            vs = self.accessor(s["output"])
            interp = s.get("interpolation", "LINEAR")
            if interp == "CUBICSPLINE":
                vs = vs[1::3]
            path = ch["target"]["path"]
            if t <= ts[0]:
                v = vs[0]
            elif t >= ts[-1]:
                v = vs[-1]
            else:
                k = int(np.searchsorted(ts, t) - 1)
                u = (t - ts[k]) / (ts[k + 1] - ts[k])
                if interp == "STEP":
                    v = vs[k]
                elif path == "rotation":
                    v = slerp(vs[k], vs[k + 1], u)
                else:
                    v = vs[k] + (vs[k + 1] - vs[k]) * u
            out.setdefault(ch["target"]["node"], {})[path] = np.array(v, float)
        return out

    def local(self, i, over=None):
        n = self.nodes[i]
        if "matrix" in n:
            return np.array(n["matrix"]).reshape(4, 4).T
        o = (over or {}).get(i, {})
        t = o.get("translation", np.array(n.get("translation", [0, 0, 0]), float))
        r = o.get("rotation", np.array(n.get("rotation", [0, 0, 0, 1]), float))
        s = o.get("scale", np.array(n.get("scale", [1, 1, 1]), float))
        m = np.eye(4)
        m[:3, :3] = qmat(r) * s
        m[:3, 3] = t
        return m

    def worlds(self, clip=None, t=0.0):
        over = self.sample(clip, t) if clip else {}
        memo = {}

        def w(i):
            if i not in memo:
                p = self.parent.get(i)
                memo[i] = (w(p) if p is not None else np.eye(4)) @ self.local(i, over)
            return memo[i]
        return {self.nodes[i].get("name", str(i)): w(i) for i in range(len(self.nodes))}

    def positions(self, clip=None, t=0.0):
        return {k: m[:3, 3] for k, m in self.worlds(clip, t).items()}
