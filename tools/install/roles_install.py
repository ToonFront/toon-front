"""Feature install2 (2026-11-24): the plain role bodies of the garment manifest, installed on the path feature install built.

  fixture <plain_manifest.json> <P> <game root> <out.json> [hold=<name>:<reason> ...]
      For each manifest row whose result is PASS: the row's GLB must be the gated file (md5 = the row's glb_md5) and
      its skeleton must equal the shipped faction GLB's (same joint names; translation within SKEL_M, rotation within
      SKEL_DEG: a body bound to another armature would not play the faction's clips). Writes what the install suite
      holds each role body to: its game path (assets/characters/<faction>/<faction>_<role>.glb), the sha256 of the
      rigged body's POSITION bytes, the skeleton numbers and the gate numbers for PROVENANCE. A row that fails either
      test is printed and left out (it is reported, not installed). A row named in hold= passed the manifest but failed
      this lane's install suite: it goes under "held" with the reason, so its role keeps the faction body until a new
      manifest row (a new md5) replaces it.
  install <out.json> <P> <game root>
      Writes each row's GLB at its game path without its clips (splice_glb.strip: the faction GLB plays them).
  provenance <out.json> <P> <PROVENANCE.csv>
      Adds or replaces one row per role body (only those lines; the rest stay byte-identical).

The mechanism is feature install's: CharacterSkin.role_bodies names the body per role and RoleLook puts it on.
"""
import csv
import hashlib
import io
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from splice_glb import Glb, position_hash, strip  # noqa: E402

SKEL_M = 1.0e-4
SKEL_DEG = 0.1
GATES = ("height", "hitbox", "weights", "stretch", "hands", "seams", "move")


def game_path(row):
    return f"assets/characters/{row['faction']}/{row['faction']}_{row['role']}.glb"


def joints(path):
    g = Glb(path).json
    out = {}
    for i in g["skins"][0]["joints"]:
        nd = g["nodes"][i]
        out[nd["name"]] = (nd.get("translation", [0, 0, 0]), nd.get("rotation", [0, 0, 0, 1]))
    return out


def skeleton_diff(a_path, b_path):
    a, b = joints(a_path), joints(b_path)
    if set(a) != set(b):
        return {"same_names": False, "only_faction": sorted(set(a) - set(b)), "only_body": sorted(set(b) - set(a))}
    dt = max(math.dist(a[k][0], b[k][0]) for k in a)
    dr = max(math.degrees(2 * math.acos(min(1.0, abs(sum(x * y for x, y in zip(a[k][1], b[k][1])))))) for k in a)
    return {"same_names": True, "joints": len(a), "max_m": round(dt, 7), "max_deg": round(dr, 4)}


def md5(path):
    return hashlib.md5(open(path, "rb").read()).hexdigest()


def fixture(manifest_path, p, root, out_path, *holds):
    m = json.load(open(manifest_path))
    hold = dict(h[len("hold="):].split(":", 1) for h in holds)
    rows, held = {}, {}
    for row in m["bodies"]:
        name = row["name"]
        if row.get("result") != "PASS":
            print(f"SKIP {name}: result {row.get('result')}")
            continue
        src = os.path.join(p, row["rigged_glb"])
        got = md5(src)
        if got != row["glb_md5"]:
            print(f"SKIP {name}: md5 {got} is not the gated {row['glb_md5']}")
            continue
        faction_glb = os.path.join(root, f"assets/characters/{row['faction']}/{row['faction']}.glb")
        sk = skeleton_diff(faction_glb, src)
        ok = sk["same_names"] and sk["max_m"] <= SKEL_M and sk["max_deg"] <= SKEL_DEG
        print(f"{'ROW' if ok else 'SKIP'} {name}: skeleton vs {os.path.basename(faction_glb)} {sk}")
        if not ok:
            continue
        if name in hold:
            held[name] = {"md5": got, "source": row["rigged_glb"], "reason": hold[name]}
            print(f"HELD {name}: {hold[name]}")
            continue
        gr = json.load(open(os.path.join(p, row["gate_result_json"])))
        rows.setdefault(row["faction"], {})[row["role"]] = {
            "glb": "res://" + game_path(row),
            "position": position_hash(src),
            "source": row["rigged_glb"],
            "md5": got,
            "seed": row["seed"],
            "skeleton": sk,
            "gates": {k: gr[k].get("pass") for k in GATES},
            "numbers": gr,
            "recolour": row["colour"]["method"] if row.get("recoloured_from") else None,
        }
    out = {"made_by": "feature install2 2026-11-24: tools/install/roles_install.py fixture, from P/build/garment/plain_manifest.json "
           f"({m.get('written', '')}); position = sha256 of the rigged body's POSITION bytes", "rows": rows, "held": held}
    with open(out_path, "w") as f:
        json.dump(out, f, indent=1)
        f.write("\n")
    print(f"FIXTURE {out_path}: {sum(len(r) for r in rows.values())} role bodies")


def install(fx_path, p, root):
    fx = json.load(open(fx_path))
    for faction, roles in fx["rows"].items():
        for role, row in roles.items():
            dst = os.path.join(root, row["glb"][len("res://"):])
            strip(os.path.join(p, row["source"]), dst)
            assert position_hash(dst) == row["position"], dst


def note(row):
    n = row["numbers"]
    h, hb, w, s, ha, se = n["height"], n["hitbox"], n["weights"], n["stretch"], n["hands"], n["seams"]
    sk = row["skeleton"]
    return (f"plan B, no nvdiffrast in the image (build/garment/batch_{row['_name']}_body.log: LICENCE find_spec nvdiffrast=None); "
            f"every gate PASS on the same-17-clip baseline (build/garment/plain_manifest.json, {row['source'].rsplit('/', 1)[0]}/gate_result.json; "
            f"on the 12-clip baseline the stretch row fails only by its clip-set term, 17 clips against 12): "
            f"height {h['new']} m against faction {h['old']} m ({h['bar']}); hitbox trunk p99 {hb['trunk_p99']} m (bar {hb['trunk_bar']}), "
            f"head max {hb['head_max']} m (bar {hb['head_bar']}); weights unweighted {w['unweighted']}, max {w['max_influences']} influences; "
            f"stretch area over 1.6 {s['area_over_1_6']} (bar {s['area_bar']}); hands centroid L {ha['centroid_off']['Left']} "
            f"R {ha['centroid_off']['Right']} m (bar {ha['bar']}); seams open {se['max_open_m']} m; move PASS; skeleton = the faction GLB's "
            f"({sk['joints']} joints, {sk['max_m']} m, {sk['max_deg']} deg); RoleLook swaps it in for the {row['_role']} (CharacterSkin.role_bodies)")


def provenance(fx_path, p, csv_path):
    fx = json.load(open(fx_path))
    lines = open(csv_path, newline="").read().splitlines(keepends=True)
    for name in fx.get("held", {}):
        faction, role = name.split("_", 1)
        gone = f"assets/characters/{faction}/{name}.glb,"
        if any(ln.startswith(gone) for ln in lines):
            lines = [ln for ln in lines if not ln.startswith(gone)]
            print(f"PROVENANCE {gone[:-1]}: removed (held)")
    for faction, roles in fx["rows"].items():
        for role, row in roles.items():
            name = f"{faction}_{role}"
            row["_name"], row["_role"] = name, role
            seed = row["seed"]
            path = row["glb"][len("res://"):]
            fields = [path, "no", "trellis2", f"character body (the {role} role, skinned on the faction armature, no clips)",
                      f"our Gemini concept build/garment/concepts/{name}_body.png (the showpiece concept redrawn without the garment) -> "
                      f"TRELLIS.2 plan B mesh (modal_trellis.py gen_v2_batch + v2_bake.py, Modal jobs {name}_body_s0 and {name}_body_s1, "
                      f"pick s{seed}) -> garment.py (cut, rig on the faction armature, 7 gates) -> "
                      + (f"{row['recolour']} -> " if row.get("recolour") else "") + "tools/install/roles_install.py "
                      f"(splice_glb.strip: animations stripped)",
                      "generated by us; concept under Google Workspace terms (D15); the armature is the Mixamo rig of the faction body "
                      "(Adobe terms: merged GLB only)", "2026-11-24 feature install2", note(row)]
            buf = io.StringIO()
            csv.writer(buf, lineterminator="\n").writerow(fields)
            new = buf.getvalue()
            at = [i for i, ln in enumerate(lines) if ln.startswith(path + ",")]
            if at:
                lines[at[0]] = new
            else:
                last = max(i for i, ln in enumerate(lines) if ln.startswith(f"assets/characters/{faction}/"))
                lines.insert(last + 1, new)
            print(f"PROVENANCE {path}: {'replaced' if at else 'added'}")
    open(csv_path, "w", newline="").write("".join(lines))


if __name__ == "__main__":
    cmd, rest = sys.argv[1], sys.argv[2:]
    if cmd == "fixture":
        fixture(*rest)
    elif cmd == "install":
        install(*rest[:3])
    elif cmd == "provenance":
        provenance(*rest[:3])
    else:
        sys.exit(__doc__)
