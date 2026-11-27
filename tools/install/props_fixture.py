"""Feature install (2026-11-24): the fixture of the rebaked props, and their install.

  fixture <install list> <P> <base commit> <out.json>
      For each `INSTALL <name> <glb>` line of the rebake check (trellis-bake/.runs/check_rebake_final.txt; DROP and the
      two faction bodies are skipped), writes what the install suite holds the shipped prop to: the sha256 of the new
      mesh's POSITION bytes (every primitive, in order), the base build's node names and node transforms (same names,
      same scale), the base's size (glTF Y up) and the likeness numbers of the rebake (P/build/rebake/manifest.json).
      A pick's own likeness (rebake_picks.json: palm, bushes, gull_fly) replaces the row's, since its GLB is not the row's.
      EXTRA: the standing gull is no manifest row; it takes the gull proof mesh (2026-11-24, feature install-4's word).
  install <out.json> <P> <game root>
      Copies each prop's new GLB over the shipped one at the same path.
  provenance <out.json> <P> <PROVENANCE.csv>
      Rewrites each prop's PROVENANCE row in place (only those lines; the rest stay byte-identical): plan B, no
      nvdiffrast, the concept, the Modal job and seed, the likeness numbers and the pick.

The base GLBs are read with `git show <base commit>:<path>`, so the fixture does not depend on the working tree.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from splice_glb import Glb  # noqa: E402

SIZE_FROM = {}
# A shipped prop that is no manifest row: (source GLB under P, the fields the manifest row would give)
EXTRA = {"gull": ("build/gull_nc_free/clean.glb", {
    "likeness": {"iou": 0.984, "dE00": 1.33, "ssim": 0.903}, "result": "PASS (the gull proof mesh vs the shipped gull)",
    "source_image": "build/gull (the gull proof mesh, build/gull_nc_free/modal_run2.log)", "seed": None})}


def mesh_hash(g):
    h = hashlib.sha256()
    for node in g.json["nodes"]:
        if "mesh" in node:
            for prim in g.json["meshes"][node["mesh"]]["primitives"]:
                h.update(g.accessor_bytes(prim["attributes"]["POSITION"]))
            break
    return h.hexdigest()


def size_of(g):
    lo, hi = [1e9] * 3, [-1e9] * 3
    for node in g.json["nodes"]:
        if "mesh" in node:
            s = node.get("scale", [1, 1, 1])
            for prim in g.json["meshes"][node["mesh"]]["primitives"]:
                a = g.json["accessors"][prim["attributes"]["POSITION"]]
                for k in range(3):
                    lo[k] = min(lo[k], a["min"][k] * s[k])
                    hi[k] = max(hi[k], a["max"][k] * s[k])
    return [round(hi[k] - lo[k], 4) for k in range(3)]


def trs(g):
    return [[n.get("name", ""), n.get("translation", [0, 0, 0]), n.get("rotation", [0, 0, 0, 1]), n.get("scale", [1, 1, 1])]
            for n in g.json["nodes"]]


def base_glb(commit, path, tmp):
    out = os.path.join(tmp, path.replace("/", "_"))
    with open(out, "wb") as f:
        f.write(subprocess.run(["git", "show", f"{commit}:{path}"], check=True, capture_output=True).stdout)
    return Glb(out)


def fixture(listing, p_root, commit, out_path):
    rows = {r["name"]: r for r in json.load(open(os.path.join(p_root, "build/rebake/manifest.json")))}
    picks = {r["name"]: r for r in json.load(open(os.path.join(p_root, "rebake_picks.json")))}
    props = {}
    entries = []
    with tempfile.TemporaryDirectory() as tmp:
        for line in open(listing):
            parts = line.split(None, 2)
            if len(parts) < 3 or parts[0] != "INSTALL":
                continue
            name, src = parts[1], parts[2].strip()
            if src == "DROP" or rows.get(name, {}).get("kind") == "character":
                continue
            r = rows[name]
            over = {"likeness": picks[name]["likeness"]} if picks.get(name, {}).get("likeness") else {}
            entries.append((name, r["old_path"], os.path.relpath(src, p_root), {k: r.get(k) for k in ("likeness", "result", "seed", "source_image")} | over))
        for name, (rel_src, info) in EXTRA.items():
            entries.append((name, f"assets/props/{name}/{name}.glb", rel_src, info))
        for target, path, rel_src, info in entries:
            new = Glb(os.path.join(p_root, rel_src))
            base = base_glb(commit, path, tmp)
            ref = base_glb(commit, SIZE_FROM[target], tmp) if target in SIZE_FROM else base
            props[target] = {
                "path": "res://" + path, "source": rel_src, "source_name": target,
                "position_sha256": mesh_hash(new), "base_position_sha256": mesh_hash(base),
                "nodes": trs(base), "size": size_of(ref), "size_from": SIZE_FROM.get(target, path),
                "new_size": size_of(new)} | info
    json.dump({"_doc": __doc__.split("\n\n")[0], "base": commit, "props": props}, open(out_path, "w"), indent=1)
    print(f"{len(props)} props -> {out_path}")


def install(fixture_path, p_root, game_root):
    props = json.load(open(fixture_path))["props"]
    for target, row in props.items():
        dst = os.path.join(game_root, row["path"].removeprefix("res://"))
        shutil.copyfile(os.path.join(p_root, row["source"]), dst)
        print(f"{target:14s} {row['source']} -> {row['path']}")


LICENCE_LOG = "build/rebake/modal_batch1.log: LICENCE find_spec nvdiffrast=None"
TOOL_TAIL = {
    "gull": "the gull proof mesh (build/gull_nc_free: TRELLIS.2 plan B, modal_trellis.py gen_v2 + v2_bake.py; build/gull_nc_free/modal_run2.log "
            "LICENCE find_spec nvdiffrast=None) -> solidify.py -> clean_mesh.py",
    "gull_fly": "our concept build/gull_fly/prop_gullfly_concept_prep.png -> the flying redraw (TRELLIS.2 plan B: modal_trellis.py batch -> gen_v2_batch + v2_bake.py, Modal job gull_fly_s1, seed 1) -> rebake.py (solidify.py, clean_mesh.py)"
                " -> tools/install/recolour_fly.py (colour_gate.recolour to the shipped flier's texels; uniform scale x0.99665 to its 0.799 m wingspan)"}


def provenance(fixture_path, p_root, csv_path):
    import csv
    import io
    props = json.load(open(fixture_path))["props"]
    picks = {r["name"]: r for r in json.load(open(os.path.join(p_root, "rebake_picks.json")))}
    lines = open(csv_path, newline="").read().split("\n")
    by_path = {row["path"].removeprefix("res://"): (name, row) for name, row in props.items()}
    done = 0
    for i, line in enumerate(lines):
        path = line.split(",", 1)[0]
        if path not in by_path:
            continue
        name, row = by_path[path]
        old = next(csv.reader([line]))
        like, pick = row["likeness"], picks.get(name)
        tool = (f"D14 rebake: our concept {row['source_image']} -> TRELLIS.2 plan B mesh (modal_trellis.py gen_v2_batch + "
                f"v2_bake.py, Modal job {name}, seed {row['seed']}) -> rebake.py (solidify.py, clean_mesh.py, colour gate)")
        tool = f"D14 rebake: {TOOL_TAIL[name]}" if name in TOOL_TAIL else tool
        tool += f"; installs {row['source']}"
        notes = (f"replaces the {old[6]} mesh (nvdiffrast {old[1]}); plan B, no nvdiffrast in the image ({LICENCE_LOG}); "
                 f"likeness vs the shipped mesh iou {like['iou']} dE00 {like['dE00']} ssim {like['ssim']} (bars iou 0.93, dE00 6.0, ssim 0.8; "
                 f"row {str(row['result']).split(' (')[0]})")
        if pick:
            notes += f"; pick: {pick['decided_by']}, {pick['state']}: {pick['reason']}"
            if pick["state"] == "pending" and "until the design owner picks" not in pick["reason"]:
                notes += " (default until the design owner picks)"
        new = [path, "no", "trellis2", old[3], tool, "generated by us; TRELLIS.2 (MIT) plan B, no nvdiffrast; concept per D15",
               "2026-11-24 feature install", notes]
        buf = io.StringIO()
        csv.writer(buf, lineterminator="").writerow(new)
        lines[i] = buf.getvalue()
        done += 1
    open(csv_path, "w", newline="").write("\n".join(lines))
    print(f"{done} of {len(props)} PROVENANCE rows rewritten")


if __name__ == "__main__":
    {"fixture": fixture, "install": install, "provenance": provenance}[sys.argv[1]](*sys.argv[2:])
