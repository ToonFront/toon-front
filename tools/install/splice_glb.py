"""Feature install (2026-11-24): builds the shipped character GLBs by a glTF splice, so no clip that ships is re-made.

  faction <shipped.glb> <body.glb> <out.glb> [<clips.glb> name,name,...]
      The shipped faction GLB's nodes (the skeleton every marker, seat and grip hangs on) and its animations, copied
      byte for byte, wear the mesh, skin, material and images of <body.glb> (a body rigged on the same skeleton: its
      joints are found by name). With <clips.glb>: the named animations of that GLB (a merge_clips.py output on the
      same skeleton) are appended, their channels moved onto the shipped nodes by name.
  strip <in.glb> <out.glb>
      <in.glb> without its animations (a role body: it plays the faction's clips on the faction's skeleton).
  hashes <glb> ...
      Prints, per animation, the sha256 of its sampler bytes and channel targets (the install suite computes the same
      sum in GDScript: tests/suites/install.gd, glb_clip_hashes), and the sha256 of the body mesh's POSITION bytes.

Every accessor's bytes are copied unchanged; buffer views are packed again, 4-byte aligned. No numpy, no Blender.
"""
import copy
import hashlib
import json
import struct
import sys

GLB_MAGIC, JSON_CHUNK, BIN_CHUNK = 0x46546C67, 0x4E4F534A, 0x004E4942
COMPONENT_BYTES = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
TYPE_COUNT = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16}


class Glb:
    def __init__(self, path):
        data = open(path, "rb").read()
        magic, _, length = struct.unpack_from("<III", data, 0)
        assert magic == GLB_MAGIC and length == len(data), path
        n, kind = struct.unpack_from("<II", data, 12)
        assert kind == JSON_CHUNK
        self.json = json.loads(data[20:20 + n])
        off = 20 + n
        m, kind = struct.unpack_from("<II", data, off)
        assert kind == BIN_CHUNK
        self.bin = data[off + 8:off + 8 + m]
        self.path = path
        for acc in self.json.get("accessors", []):
            assert "sparse" not in acc, f"{path}: sparse accessors are not handled"

    def node_named(self, name):
        hits = [i for i, nd in enumerate(self.json["nodes"]) if nd.get("name") == name]
        if len(hits) != 1:
            sys.exit(f"SPLICE {self.path}: {len(hits)} nodes named {name!r}")
        return hits[0]

    def accessor_bytes(self, i):
        acc = self.json["accessors"][i]
        view = self.json["bufferViews"][acc["bufferView"]]
        assert view.get("byteStride") in (None, COMPONENT_BYTES[acc["componentType"]] * TYPE_COUNT[acc["type"]])
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        return self.bin[start:start + acc["count"] * COMPONENT_BYTES[acc["componentType"]] * TYPE_COUNT[acc["type"]]]

    def body_node(self):
        hits = [i for i, nd in enumerate(self.json["nodes"]) if "mesh" in nd and "skin" in nd]
        assert len(hits) == 1, f"{self.path}: {len(hits)} skinned mesh nodes"
        return hits[0]


class Out:
    def __init__(self, base_json):
        self.json = base_json
        self.json["accessors"], self.json["bufferViews"] = [], []
        self.bin = bytearray()
        self._views = {}

    def view(self, src, i):
        key = (id(src), i)
        if key not in self._views:
            v = copy.deepcopy(src.json["bufferViews"][i])
            start = v.get("byteOffset", 0)
            raw = src.bin[start:start + v["byteLength"]]
            while len(self.bin) % 4:
                self.bin.append(0)
            v["buffer"], v["byteOffset"] = 0, len(self.bin)
            self.bin += raw
            self.json["bufferViews"].append(v)
            self._views[key] = len(self.json["bufferViews"]) - 1
        return self._views[key]

    def accessor(self, src, i):
        acc = copy.deepcopy(src.json["accessors"][i])
        acc["bufferView"] = self.view(src, acc["bufferView"])
        self.json["accessors"].append(acc)
        return len(self.json["accessors"]) - 1

    def animation(self, src, anim, node_map):
        out = {"name": anim["name"], "samplers": [], "channels": []}
        if "extras" in anim:
            out["extras"] = copy.deepcopy(anim["extras"])
        for s in anim["samplers"]:
            s2 = copy.deepcopy(s)
            s2["input"], s2["output"] = self.accessor(src, s["input"]), self.accessor(src, s["output"])
            out["samplers"].append(s2)
        for c in anim["channels"]:
            c2 = copy.deepcopy(c)
            c2["target"]["node"] = node_map(c["target"]["node"])
            out["channels"].append(c2)
        self.json.setdefault("animations", []).append(out)

    def look(self, src):
        """Copies src's images, samplers, textures and materials; returns the material index map"""
        j = self.json
        j["images"], j["samplers"], j["textures"], j["materials"] = [], [], [], []
        for img in src.json.get("images", []):
            img2 = copy.deepcopy(img)
            img2["bufferView"] = self.view(src, img["bufferView"])
            j["images"].append(img2)
        j["samplers"] = copy.deepcopy(src.json.get("samplers", []))
        j["textures"] = copy.deepcopy(src.json.get("textures", []))
        j["materials"] = copy.deepcopy(src.json.get("materials", []))
        for key in ("images", "samplers", "textures", "materials"):
            if not j[key]:
                del j[key]

    def mesh(self, src, mesh_index):
        m = copy.deepcopy(src.json["meshes"][mesh_index])
        for prim in m["primitives"]:
            prim["attributes"] = {k: self.accessor(src, v) for k, v in prim["attributes"].items()}
            if "indices" in prim:
                prim["indices"] = self.accessor(src, prim["indices"])
            assert "targets" not in prim
        self.json["meshes"] = [m]
        return 0

    def write(self, path):
        while len(self.bin) % 4:
            self.bin.append(0)
        self.json["buffers"] = [{"byteLength": len(self.bin)}]
        text = json.dumps(self.json, separators=(",", ":")).encode()
        text += b" " * (-len(text) % 4)
        total = 12 + 8 + len(text) + 8 + len(self.bin)
        with open(path, "wb") as f:
            f.write(struct.pack("<III", GLB_MAGIC, 2, total))
            f.write(struct.pack("<II", len(text), JSON_CHUNK) + text)
            f.write(struct.pack("<II", len(self.bin), BIN_CHUNK) + bytes(self.bin))


def faction(shipped_path, body_path, out_path, clips_path=None, clip_names=()):
    a, b = Glb(shipped_path), Glb(body_path)
    base = copy.deepcopy(a.json)
    for key in ("meshes", "skins", "animations", "images", "samplers", "textures", "materials"):
        base.pop(key, None)
    out = Out(base)
    out.look(b)
    out.mesh(b, b.json["nodes"][b.body_node()]["mesh"])
    skin = copy.deepcopy(b.json["skins"][b.json["nodes"][b.body_node()]["skin"]])
    skin["joints"] = [a.node_named(b.json["nodes"][jn]["name"]) for jn in skin["joints"]]
    if "skeleton" in skin:
        skin["skeleton"] = a.node_named(b.json["nodes"][skin["skeleton"]]["name"])
    skin["inverseBindMatrices"] = out.accessor(b, skin["inverseBindMatrices"])
    out.json["skins"] = [skin]
    body = a.body_node()
    out.json["nodes"][body]["mesh"], out.json["nodes"][body]["skin"] = 0, 0
    for anim in a.json.get("animations", []):
        out.animation(a, anim, lambda n: n)
    added = []
    if clips_path:
        c = Glb(clips_path)
        by_name = {anim["name"]: anim for anim in c.json.get("animations", [])}
        for name in clip_names:
            if name in {anim["name"] for anim in a.json.get("animations", [])}:
                sys.exit(f"SPLICE {name} already ships in {shipped_path}")
            if name not in by_name:
                sys.exit(f"SPLICE {clips_path} has no animation {name!r} (it has {sorted(by_name)})")
            out.animation(c, by_name[name], lambda n: a.node_named(c.json["nodes"][n]["name"]))
            added.append(name)
    out.write(out_path)
    print(f"SPLICE faction {out_path}: nodes of {shipped_path} ({len(a.json['nodes'])}), "
          f"{len(a.json.get('animations', []))} clips byte for byte, body of {body_path} "
          f"({len(skin['joints'])} joints), added {added or 'none'}")


def strip(in_path, out_path):
    a = Glb(in_path)
    base = copy.deepcopy(a.json)
    for key in ("meshes", "skins", "animations", "images", "samplers", "textures", "materials"):
        base.pop(key, None)
    out = Out(base)
    out.look(a)
    out.mesh(a, a.json["nodes"][a.body_node()]["mesh"])
    skin = copy.deepcopy(a.json["skins"][a.json["nodes"][a.body_node()]["skin"]])
    skin["inverseBindMatrices"] = out.accessor(a, skin["inverseBindMatrices"])
    out.json["skins"] = [skin]
    body = a.body_node()
    out.json["nodes"][body]["mesh"], out.json["nodes"][body]["skin"] = 0, 0
    out.write(out_path)
    print(f"SPLICE strip {out_path}: {len(a.json.get('animations', []))} clips dropped, mesh and skin kept")


def clip_hashes(path):
    """name -> sha256 over, per channel in order: target node name, path, interpolation, input bytes, output bytes"""
    g = Glb(path)
    out = {}
    for anim in g.json.get("animations", []):
        h = hashlib.sha256()
        for ch in anim["channels"]:
            s = anim["samplers"][ch["sampler"]]
            h.update(g.json["nodes"][ch["target"]["node"]]["name"].encode())
            h.update(ch["target"]["path"].encode())
            h.update(s.get("interpolation", "LINEAR").encode())
            h.update(g.accessor_bytes(s["input"]))
            h.update(g.accessor_bytes(s["output"]))
        out[anim["name"]] = h.hexdigest()
    return out


def position_hash(path):
    g = Glb(path)
    prim = g.json["meshes"][g.json["nodes"][g.body_node()]["mesh"]]["primitives"][0]
    return hashlib.sha256(g.accessor_bytes(prim["attributes"]["POSITION"])).hexdigest()


if __name__ == "__main__":
    cmd, rest = sys.argv[1], sys.argv[2:]
    if cmd == "faction":
        faction(rest[0], rest[1], rest[2], rest[3] if len(rest) > 3 else None, rest[4].split(",") if len(rest) > 4 else ())
    elif cmd == "strip":
        strip(rest[0], rest[1])
    elif cmd == "hashes":
        print(json.dumps({p: {"position": position_hash(p), "clips": clip_hashes(p)} for p in rest}, indent=1))
    else:
        sys.exit(__doc__)
