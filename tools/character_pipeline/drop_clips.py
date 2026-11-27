"""Feature clips2 (2026-11-24): drops named animations from a faction GLB, every other byte kept.

  python3 drop_clips.py <in.glb> <out.glb> name,name,...

The nodes, mesh, skin, look and every other animation are copied byte for byte through tools/install/splice_glb.py
(the same Out writer the faction splice uses), so the kept clips hash the same (splice_glb.py hashes). Fails if a
named clip is not in <in.glb>. Used for sent_packing: SentPacking hides the body at the knock-out, so it was never seen.
"""
import copy
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "install"))
from splice_glb import Glb, Out  # noqa: E402


def drop(in_path, out_path, names):
    a = Glb(in_path)
    have = [anim["name"] for anim in a.json.get("animations", [])]
    missing = [n for n in names if n not in have]
    if missing:
        sys.exit(f"DROP {in_path} has no animation {missing} (it has {have})")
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
    for anim in a.json.get("animations", []):
        if anim["name"] not in names:
            out.animation(a, anim, lambda n: n)
    out.write(out_path)
    print(f"DROP {out_path}: {len(have) - len(names)} of {len(have)} clips kept byte for byte, dropped {names}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    drop(sys.argv[1], sys.argv[2], sys.argv[3].split(","))
