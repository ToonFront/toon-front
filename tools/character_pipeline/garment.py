"""Garment bodies driver: a toon body with a long garment (apron, long coat, skirt) as a plain body with real legs plus
the garment as its own thin skinned surface, on the faction's EXISTING skeleton (no new bones), gated.

Why: TRELLIS returns one closed surface; where a drawn hem touches the legs the hem is welded to the shins and no legs
exist under it (fused marine_cook: 277 of 1256 apron vertices have no leg surface behind them). No weight rule fixes
topology. So: the role redrawn WITHOUT the garment -> body (showpiece path), the garment cut from the old fused mesh as
a shell (garment_bl.py shell), fitted and weighted over the new body (garment_bl.py dress), joined into one mesh.

usage: PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -I garment.py <cmd> ...
  body-mesh <role>                 raw_seeds/<role>_body_s<seed>/raw.glb -> <role>/body/s<seed>/clean.glb (showpiece.mesh_one)
  body-pick <role>                 both seeds vs the concept (front IoU, colour) -> <role>/body/pick.json + pick.png
  body-cut <role> <seed> '<json>'  showpiece_rig.py cut on the static input (cut_r: fused elbows; leg_cut: a leg web)
  body-rig <role> [seed]           showpiece_rig.py rig onto the faction skeleton -> <role>/body/s<seed>/rig/<role>_body.glb
  body-gates <role> [seed]         the 7 gates on the plain body (showpiece_gates.py + showpiece.gate_rows)
  shell <role> [hints.json]        garment_bl shell: the garment's outer shell from the OLD fused body (showpiece bodies/)
  dress <role> <body.glb> <rule> <tag>   garment_bl dress -> <role>/<tag>/<role>.glb (rule: legs | hips | rigid_hips)
  ggates <glb> <out.json> <faction>      the garment gates (clearance A, B, missing; garment stretch; area) with verdict
  gates <role> <tag> [body_gates_dir]    the 7 gates on body + garment, plus the garment gates -> <role>/<tag>/verdict.json
  toe <glb> <out.json>                   the toe check (no toe weight more than TOE_ZERO behind the ball)
  sheet <glb> <out.png> [gates.json]     rest + walk/jump/drive/revive worst frames from behind, below and back-low
  silhouette [role=glb ...]              the 8 figures (2 boarders + 6 garment roles), showpiece's soft IoU, bar 0.90
Everything lives under build/garment/ (gitignored).
"""
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import showpiece as sp   # noqa: E402

GD = HERE / "build" / "garment"
ROLES = ["marine_cook", "marine_sapper", "marine_lookout", "smuggler_cook", "smuggler_sapper", "smuggler_lookout"]

# ---------------------------------------------------------------- the garment gates' bars (Design note 12:26 2026-11-24)
# Each bar sits beside the known-bad case it fails, so a reader can see the margin.
CLEAR_TOL = 0.010     # clearance A (garment inside a leg) and B (leg past the garment), metres, every sampled frame.
                      #   bad 1: the fused marine_cook (classifier branch): A 0.150 (drive), B 0.113 (jump).
MISSING_MAX = 0       # garment vertices in the leg zone with NO leg surface behind them.
                      #   bad 1: the fused marine_cook: 277 of 1256 at rest (22 %): the hem welded to the shins.
GSTRETCH_K = 1.25     # garment stretch <= the old body's lower-region BAR (old worst x showpiece.STRETCH_K) x 1.25:
                      #   marine 4.614 -> 5.77 -> 7.21, smuggler 3.539 -> 4.42 -> 5.53. bad 1: 13.3 (drive).
GAREA_MARGIN = 0.02   # garment area share stretched over 1.6x <= the old body's share + 0.02:
                      #   marine 0.0351 -> 0.0551, smuggler 0.039 -> 0.059. bad 1: 0.258 (jump).
TOE_ZERO = 0.12       # the toe check: no toe-chain weight further behind the ball; = showpiece_rig.TOE_ZERO (Design note 18:4x,
                      #   lever 3). bad: marine_cook s0 plain rig, ToeBase 0.13 at 15.6 cm (revive feet 2.117 / 2.112).
LOOK_CLIPS = ("walk", "jump", "drive", "revive")   # run, jump, seated crouch, kneel: where a hem meets the knees


def role_dir(role: str) -> Path:
    return GD / role


def old_gates(faction: str) -> dict:
    return json.loads((sp.SP / "old" / f"{faction}_gates.json").read_text())


# The old body on the CURRENT clip library, garment-own (Design note 18:36; never the shared old/<faction>_gates.json).
# The shared file measured the old mesh on 12 clips; the library grew to 17 (grapnel, sandbag, sent_packing, spyglass,
# stew), so its equal-clip-set term failed every new body. Built by feature garment/old17.py: the old mesh (the private repo
# 7bfa7ac, the one the shared file measured: verts, height, hands, its 7 clips equal) on the current armature + 17
# actions, exported WITHOUT resampling (a resampled round trip moved the old per-clip maxima up to +12 %; without it
# the round trip is exact), then showpiece_gates.py. marine: the 12 shared clips equal the shared file; only torso
# rises (10.427 -> 12.257, grapnel), so the 12-clip bars stay the stricter ones and every row must pass BOTH.
OLD17 = GD / "old17"
# The same baseline on the 25-clip library (the private repo changed 20:00:41 2026-11-24: roll, mantle and 7 more; sent_packing
# dropped), built the same way (feature garment/.runs/bm5_old25.sh). Design note 20:33 2026-11-24: a body is judged against
# the baseline with the SAME clip set; a 25-clip body uses old25 ONLY. The 12-clip and old17 files measure other clip
# sets (roll and mantle did not exist there), so "pass both" is retired for a 25-clip row.
OLD25 = GD / "old25"


def same_clips_dir(faction: str, clips: list) -> Path | None:
    for d in (OLD17, OLD25):
        p = d / f"{faction}_gates.json"
        if p.exists() and json.loads(p.read_text())["clips"] == clips:
            return d
    return None


def old_gates_same_clips(faction: str, clips: list) -> dict | None:
    d = same_clips_dir(faction, clips)
    return json.loads((d / f"{faction}_gates.json").read_text()) if d else None


def stretch_terms(row: dict) -> list[str]:
    """The terms of a stretch row that fail it (a region, the area share, the clip set)."""
    t = [f"{k} {v['new']} > {v['bar']}" for k, v in row["regions"].items() if v["new"] > v["bar"]]
    t += [f"area {row['area_over_1_6']} > {row['area_bar']}"] if row["area_over_1_6"] > row["area_bar"] else []
    return t + ([] if row["clips_match"] else [f"clips_match False ({len(row['clips'])} clips vs the baseline's)"])


def bars(faction: str) -> dict:
    o = old_gates(faction)
    lower_bar = round(o["stretch_region_max"]["lower"] * sp.STRETCH_K, 3)
    return {"clearance_A": CLEAR_TOL, "clearance_B": CLEAR_TOL, "missing": MISSING_MAX,
            "garment_stretch": round(lower_bar * GSTRETCH_K, 2), "garment_stretch_rule": f"old lower {o['stretch_region_max']['lower']} x {sp.STRETCH_K} = {lower_bar} x {GSTRETCH_K}",
            "garment_area": round(o["stretch_area_max"] + GAREA_MARGIN, 4), "garment_area_rule": f"old {o['stretch_area_max']} + {GAREA_MARGIN}"}


# ---------------------------------------------------------------- the plain body (showpiece path, own folders)

def _body_paths() -> None:
    """showpiece.mesh_one reads SP/raw_seeds/<name>/raw.glb and CONCEPTS/<group>/<name>.png and writes work_dir(): point
    them at build/garment (raw_seeds/<role>_body_s<seed>, concepts/<role>_body.png, <role>/body/s<seed>)."""
    sp.SP_OLD = sp.SP
    sp.SP, sp.CONCEPTS = GD, GD
    sp.group_of = lambda n: "concepts"
    sp.work_dir = lambda n, s: GD / n.removesuffix("_body") / "body" / f"s{s}"


def body_mesh(role: str) -> None:
    _body_paths()
    for s in sp.SEEDS:
        r = sp.mesh_one(f"{role}_body", s)
        cg = r.get("colour_gate", {})
        print(f"{role}_body s{s}: {r['status'][:120]} tris={r.get('tris')} albedo={r.get('albedo_mean')} dE00 "
              f"{cg.get('before', {}).get('dE00')} -> {cg.get('after', {}).get('dE00', '-')} {r.get('clean', {}).get('solid:', '')}", flush=True)


def body_pick(role: str) -> None:
    """Both draws against the body concept (front + back silhouette IoU and colour, showpiece.compare), pick.png to LOOK."""
    concept = GD / "concepts" / f"{role}_body.png"
    d = role_dir(role) / "body"
    rows, tiles = [], []
    for s in sp.SEEDS:
        w = d / f"s{s}"
        m = json.loads((w / "mesh.json").read_text()) if (w / "mesh.json").exists() else {"status": "NO_MESH"}
        if m.get("status") != "ok":
            rows.append({"seed": s, "status": m.get("status")}); continue
        sp.render(w / "clean.glb", w / "views")
        f, b = sp.compare(concept, w / "views" / "front.png"), sp.compare(concept, w / "views" / "back.png")
        rows.append({"seed": s, "status": "ok", "front": f, "back": b, "score": round(f["iou"] - f["dE00_px"] / 100, 4),
                     "tris": m["tris"], "colour_dE00": m["colour_gate"].get("after", m["colour_gate"]["before"])["dE00"]})
        tiles.append((f"s{s} score {rows[-1]['score']} iou {f['iou']} dE00px {f['dE00_px']}",
                      [concept] + [w / "views" / f"{v}.png" for v in ("front", "right", "back", "left")]))
    ok = [r for r in rows if r["status"] == "ok"]
    best = max(ok, key=lambda r: r["score"])["seed"] if ok else None
    (d / "pick.json").write_text(json.dumps({"draws": rows, "pick": best, "by": "score"}, indent=1))
    print(sp.contact(tiles, d / "pick.png", tile_h=300), "pick", best, [(r["seed"], r.get("score")) for r in rows], flush=True)


def body_cut(role: str, seed: int, hints: dict) -> dict:
    """showpiece_rig.py cut on the plain body's static input (fused elbows: cut_r; a leg web: leg_cut), with its guards;
    writes body/s<seed>/clean_cut.glb (body-rig then uses it) or refuses (no file). Hints and report beside it."""
    w = role_dir(role) / "body" / f"s{seed}"
    (w / "clean_cut.glb").unlink(missing_ok=True)
    (w / "cut_hints.json").write_text(json.dumps(hints, indent=1))
    rc = sp.blender("showpiece_rig.py", w / "cut.log", "cut", sp.old_glb(role), w / "clean.glb", w / "clean_cut.glb", w / "cut_hints.json", w / "cut.json")
    rep = json.loads((w / "cut.json").read_text()) if (w / "cut.json").exists() else {}
    print(f"{role}_body s{seed}: cut rc={rc} file={(w / 'clean_cut.glb').exists()} pass={rep.get('pass')} faces={rep.get('faces_cut')} "
          f"holes={[(h['kind'], h['verts']) for h in rep.get('holes', [])]} leg={rep.get('leg')} {rep.get('refused') or ''}", flush=True)
    return rep


def body_rig(role: str, seed: int) -> Path:
    d = role_dir(role) / "body" / f"s{seed}" / "rig"
    d.mkdir(parents=True, exist_ok=True)
    w = d.parent
    src = w / "clean_cut.glb" if (w / "clean_cut.glb").exists() else w / "clean.glb"
    h = d / "hints.json"
    if not h.exists():
        h.write_text(json.dumps({"rigid": [], "toe_rule": True}, indent=1))   # a plain body: no skirt rule (the garment carries
                                                                             # its own); the toe rule on (lever 3)
    rc = sp.blender("showpiece_rig.py", d / "rig.log", "rig", sp.old_glb(role), src, d / f"{role}_body.glb", h, d / "rig.json")
    rj = json.loads((d / "rig.json").read_text()) if (d / "rig.json").exists() else {}
    print(f"{role}_body s{seed}: rig rc={rc} src={src.name} leg_islands={rj.get('leg_islands')}", flush=True)
    return d / f"{role}_body.glb"


def gates7(glb: Path, out_dir: Path, faction: str, src: Path | None) -> dict:
    """showpiece_gates.py + showpiece.gate_rows (bars of Design note 08:49). src = the static input for the move gate."""
    out_dir.mkdir(parents=True, exist_ok=True)
    args = [glb, out_dir / "gates.json", 12] + ([src, sp.old_glb(f"{faction}_body")] if src else [])
    if rc := sp.blender("showpiece_gates.py", out_dir / "gates.log", *args):
        raise RuntimeError(f"gates rc={rc}: " + (out_dir / "gates.log").read_text()[-400:])
    return rows7(out_dir, faction, glb.name)


def rows7(out_dir: Path, faction: str, name: str) -> dict:
    """The 7 rows of <out_dir>/gates.json against BOTH old baselines (Design note 18:36): every row must pass the shared
    12-clip file and the garment-own file on the same clips. The 12-clip stretch row's clip-set term cannot hold on a
    17-clip body; its regions and area (the stricter bars) still must. A 25-clip body is judged on old25 ONLY (main's
    word 20:33 2026-11-24, see OLD25); its 12-clip verdicts are kept for information. Writes gate_result.json."""
    new = json.loads((out_dir / "gates.json").read_text())
    g12 = sp.gate_rows(new, old_gates(faction))
    o17 = old_gates_same_clips(faction, new["clips"])
    only = same_clips_dir(faction, new["clips"]) == OLD25
    g = sp.gate_rows(new, o17) if o17 else g12
    t12, t17 = stretch_terms(g12["stretch"]), stretch_terms(g["stretch"]) if o17 else None
    for k in g:
        g[k]["pass_vs_12"] = g12[k]["pass"]
        g[k]["pass_vs_same_clips"] = g[k]["pass"] if o17 else None
        g[k]["pass"] = g[k]["pass"] and (only or g12[k]["pass"] or k == "stretch" and o17 is not None and all(x.startswith("clips_match") for x in t12))
    g["stretch"]["bars_12"] = {k: v["bar"] for k, v in g12["stretch"]["regions"].items()} | {"area": g12["stretch"]["area_bar"]}
    g["stretch"]["decided_by"] = {"12-clip baseline": t12 or ["all terms under the bars"],
                                  "same-clip baseline": (t17 or ["all terms under the bars"]) if o17 else "none for this clip set"}
    if only:
        g["stretch"]["decided_by"] = {"same-clip baseline (old25, the only one)": t17 or ["all terms under the bars"],
                                      "12-clip baseline (not used: other clip set)": t12 or ["all terms under the bars"]}
    (out_dir / "gate_result.json").write_text(json.dumps(g, indent=1))
    print(f"{name}: " + "  ".join(f"{k} {'PASS' if v['pass'] else 'FAIL'}" for k, v in g.items()), flush=True)
    print(f"   stretch decided by: {g['stretch']['decided_by']}", flush=True)
    print("   height", g["height"]["new"], "trunk p99", g["hitbox"]["trunk_p99"], "head", g["hitbox"]["head_max"], "/", g["hitbox"]["head_bar"],
          "stretch", {k: f"{v['new']}/{v['bar']}" for k, v in g["stretch"]["regions"].items()}, "area", g["stretch"]["area_over_1_6"], "/",
          g["stretch"]["area_bar"], "hands", g["hands"]["centroid_off"], "seam", g["seams"]["max_open_m"], "move",
          {k: f"{v}/{(g['move']['bar'] or {}).get(k)}" for k, v in (g["move"]["region_max"] or {}).items()}, g["move"].get("error") or "", flush=True)
    return g


def body_gates(role: str, seed: int) -> dict:
    w = role_dir(role) / "body" / f"s{seed}"
    src = w / "clean_cut.glb" if (w / "clean_cut.glb").exists() else w / "clean.glb"
    g = gates7(w / "rig" / f"{role}_body.glb", w / "rig", role.split("_")[0], src)
    toe_check(w / "rig" / f"{role}_body.glb", w / "rig" / "toe.json")
    clip_top(w / "rig" / f"{role}_body.glb", w / "rig" / "clip_top.json", role.split("_")[0])
    return g


def toe_check(glb: Path, out: Path) -> dict:
    """garment_bl toe: no toe-chain weight more than TOE_ZERO behind the ball (the toe rule ran; fail-first: the s0 plain rig)."""
    if rc := sp.blender("garment_bl.py", out.with_suffix(".log"), "toe", glb, out, TOE_ZERO):
        raise RuntimeError(f"toe rc={rc}: " + out.with_suffix(".log").read_text()[-400:])
    r = json.loads(out.read_text())
    print(f"{glb.name}: toe check {'PASS' if r['pass'] else 'FAIL'} " + "  ".join(f"{sd} behind {r[sd]['behind']} (sole {r[sd]['behind_sole']}) worst {r[sd]['worst']}" for sd in ("Left", "Right")), flush=True)
    return r


CLIP_TOP_M = 0.05   # tests/suites/install.gd (feature install2): marine_cook 3fe883fd tops 1.21 m in sandbag, the faction 1.11 m


def clip_top(glb: Path, out: Path, faction: str) -> dict:
    """clip_top.py on the body and on the faction body the game wears now (showpiece.old_glb, the one install.gd compares
    with; its clip top is cached by md5): in the middle frame of every clip the top of the body's HEAD CHAIN (Head + Neck
    weight > 0.5; accessories count) stays within CLIP_TOP_M of the faction body's (design note 20:01 2026-11-24; torso
    and arm volume are allowed). Precondition (the clips ran on both): they move each whole-body top down > 0.5 m."""
    fglb = sp.old_glb(f"{faction}_body")
    base = OLD17 / f"{faction}_clip_top_head_{hashlib.md5(fglb.read_bytes()).hexdigest()[:8]}.json"
    for g, o, c in ((fglb, base, []), (glb, out, [fglb])):   # the body is posed with the faction's own clips
        if g == glb or not o.exists():
            if rc := sp.blender("clip_top.py", o.with_suffix(".log"), g, o, *c):
                raise RuntimeError(f"clip_top rc={rc}: " + o.with_suffix(".log").read_text()[-400:])
    new, old = json.loads(out.read_text()), json.loads(base.read_text())
    both = sorted(set(new["clips"]) & set(old["clips"]))
    d = {c: round(new["clips"][c]["top_head"] - old["clips"][c]["top_head"], 4) for c in both}
    worst = max(both, key=lambda c: abs(d[c]))
    drop = round(min(x["rest_top"] - min(x["clips"][c]["top"] for c in both) for x in (old, new)), 4)
    r = {"pass": abs(d[worst]) <= CLIP_TOP_M and drop > 0.5 and set(new["clips"]) == set(old["clips"]) and new["head_verts"] > 0,
         "bar": CLIP_TOP_M, "measure": "head chain (Head + Neck weight > 0.5) top", "worst": worst, "new_top": new["clips"][worst]["top_head"],
         "old_top": old["clips"][worst]["top_head"], "at": new["clips"][worst]["head_at"], "diff": d, "clips": len(both), "old_drop": drop,
         "same_clips": set(new["clips"]) == set(old["clips"]),
         "whole_body_diff": {c: round(new["clips"][c]["top"] - old["clips"][c]["top"], 4) for c in both}}
    out.with_name("clip_top_gate.json").write_text(json.dumps(r, indent=1))
    print(f"{glb.name}: clip top (head chain) {'PASS' if r['pass'] else 'FAIL'} worst {worst} {r['new_top']} vs {r['old_top']} (diff {d[worst]}, "
          f"bar {CLIP_TOP_M}); {len(both)} faction clips, they move both tops down by up to {drop} m or more", flush=True)
    return r


# ---------------------------------------------------------------- the garment

def fused_glb(role: str) -> Path:
    return sp.SP / "bodies" / role / f"{role}.glb"


def shell(role: str, hints: Path | None = None) -> Path:
    d = role_dir(role) / "shell"
    d.mkdir(parents=True, exist_ok=True)
    hints = hints or role_dir(role) / "shell_hints.json"
    rc = sp.blender("garment_bl.py", d / "shell.log", "shell", fused_glb(role), hints, d / "shell.glb", d / "shell.json")
    line = next((l for l in (d / "shell.log").read_text().splitlines() if l.startswith("SHELL")), (d / "shell.log").read_text()[-400:])
    print(f"{role}: shell rc={rc} {line[:700]}", flush=True)
    return d / "shell.glb"


def dress(role: str, body: Path, rule: str, tag: str, hints: dict | None = None) -> Path:
    d = role_dir(role) / tag
    d.mkdir(parents=True, exist_ok=True)
    (d / "dress_hints.json").write_text(json.dumps({"garment_rule": rule, **(hints or {})}, indent=1))
    rc = sp.blender("garment_bl.py", d / "dress.log", "dress", body, role_dir(role) / "shell" / "shell.glb", d / "dress_hints.json",
                    d / f"{role}.glb", d / "dress.json")
    rep = json.loads((d / "dress.json").read_text()) if (d / "dress.json").exists() else {}
    print(f"{role} {tag}: dress rc={rc} push {rep.get('push')} weights {({k: v for k, v in rep.get('weights', {}).items() if k != 'top_bones'})}"
          + ("" if rc == 0 else (d / "dress.log").read_text()[-600:]), flush=True)
    return d / f"{role}.glb"


def ggates(glb: Path, out: Path, faction: str, hints: Path | None = None) -> dict:
    """The garment gates. Prints which branch found the garment (material = a dressed body; classifier = a fused one)
    and, on a FAIL, which measure at which clip and frame decided it."""
    out.parent.mkdir(parents=True, exist_ok=True)
    args = [glb, out, 12] + ([hints] if hints else [])
    if rc := sp.blender("garment_bl.py", out.with_suffix(".log"), "gates", *args):
        raise RuntimeError(f"ggates rc={rc}: " + out.with_suffix(".log").read_text()[-600:])
    r = json.loads(out.read_text())
    b = bars(faction)
    worst = lambda key: max(r["clips"], key=lambda c: r["clips"][c][key])   # noqa: E731
    rows = {"clearance_A": (r["clearance_A_max"], b["clearance_A"], "A_max", "A_at"),
            "clearance_B": (r["clearance_B_max"], b["clearance_B"], "B_max", "B_at"),
            "missing": (r["missing_max"], b["missing"], "missing_max", "missing_at"),
            "garment_stretch": (r["garment_stretch_max"], b["garment_stretch"], "stretch_max", "stretch_at"),
            "garment_area": (r["garment_area_over_1_6"], b["garment_area"], "area_over_1_6", None)}
    v = {"file": str(glb), "branch": r["garment"]["branch"], "garment_tris": r["garment"].get("garment_tris"),
         "zone_verts": r["zone_verts"], "covered_leg_verts": r["covered_leg_verts"], "bars": b}
    for k, (val, bar, key, at) in rows.items():
        c = worst(key)
        v[k] = {"pass": val <= bar, "value": val, "bar": bar, "worst_clip": c, "at": r["clips"][c].get(at) if at else None}
    pre = r.get("precondition", {"pass": False, "still_clips": "no precondition in the report"})
    v["precondition"] = pre | {"min_body_moved": min((c.get("body_moved_max", 0.0) for n, c in r["clips"].items() if n != "REST"), default=0.0)}
    v["pass"] = pre["pass"] and all(v[k]["pass"] for k in rows)
    v["decided_by"] = ([] if pre["pass"] else [f"precondition: clips that do not move the body {pre.get('still_clips')}"]) + \
        [f"{k} {v[k]['value']} > {v[k]['bar']} ({v[k]['worst_clip']} {v[k]['at']})" for k in rows if not v[k]["pass"]] or ["all under the bars"]
    out.with_name(out.stem + "_verdict.json").write_text(json.dumps(v, indent=1))
    print(f"GARMENT GATES {'PASS' if v['pass'] else 'FAIL'} branch: {v['branch']}  garment tris {v['garment_tris']} zone {v['zone_verts']} covered legs {v['covered_leg_verts']}", flush=True)
    print(f"   precondition     {'PASS' if pre['pass'] else 'FAIL'} {pre.get('clips')} clips, least body move {v['precondition']['min_body_moved']} m, still {pre.get('still_clips')}", flush=True)
    for k in rows:
        print(f"   {k:16s} {'PASS' if v[k]['pass'] else 'FAIL'} {v[k]['value']} / {v[k]['bar']}  worst {v[k]['worst_clip']} {v[k]['at']}", flush=True)
    print("   decided by:", "; ".join(v["decided_by"]), flush=True)
    return v


def gates(role: str, tag: str, body_rig_dir: Path | None = None) -> dict:
    """Body + garment: the 7 gates on the dressed GLB (move: the plain body's own move gate, since the dressed file has
    the garment's extra triangles and the dress step moves only the garment, its push in dress.json), then the garment
    gates. Writes <role>/<tag>/verdict.json."""
    d = role_dir(role) / tag
    fac = role.split("_")[0]
    g7 = gates7(d / f"{role}.glb", d / "g7", fac, None)
    if body_rig_dir and (body_rig_dir / "gate_result.json").exists():
        g7["move"] = json.loads((body_rig_dir / "gate_result.json").read_text())["move"] | {"from": str(body_rig_dir), "dress_push": json.loads((d / "dress.json").read_text())["push"]}
    gg = ggates(d / f"{role}.glb", d / "gg.json", fac)
    out = {"role": role, "tag": tag, "gates7": {k: v["pass"] for k, v in g7.items()}, "garment": {k: gg[k]["pass"] for k in ("clearance_A", "clearance_B", "missing", "garment_stretch", "garment_area")}}
    out["pass"] = all(out["gates7"].values()) and all(out["garment"].values())
    (d / "verdict.json").write_text(json.dumps(out | {"g7": g7, "gg": gg}, indent=1, default=str))
    print(f"{role} {tag}: {'PASS' if out['pass'] else 'FAIL'} 7 gates {out['gates7']} garment {out['garment']}", flush=True)
    return out


# ---------------------------------------------------------------- LOOK

def render_bl(glb: Path, out: Path, clip: str, frame, views: list[str], px: int = 400) -> Path:
    out.mkdir(parents=True, exist_ok=True)
    if rc := sp.blender("garment_bl.py", out / "render.log", "render", glb, out, px, clip, "-" if frame is None else frame, *views):
        raise RuntimeError(f"render rc={rc}: " + (out / "render.log").read_text()[-400:])
    return out


def sheet(glb: Path, png: Path, gg: Path | None = None) -> Path:
    """Rest (front, right, back, below) then each LOOK clip at its worst clearance frame (gg.json) or mid-clip: back,
    back_low, below, right. One image, 800 px wide, to LOOK at the garment from behind and below."""
    r = json.loads(gg.read_text()) if gg and gg.exists() else {}
    wf = r.get("worst_frame", {})
    base = png.with_suffix("")
    rows = [("rest: front, right, back, below", [render_bl(glb, base / "rest", "REST", None, ["front", "right", "back", "below"]) / f"{v}.png"
                                                 for v in ("front", "right", "back", "below")])]
    for c in LOOK_CLIPS:
        f = wf.get(c)
        o = render_bl(glb, base / c, c, f, ["back", "back_low", "below", "right"])
        rows.append((f"{c} f{f if f is not None else 'mid'}: back, back_low, below, right", [o / f"{v}.png" for v in ("back", "back_low", "below", "right")]))
    return sp.contact(rows, png, tile_h=260)


# ---------------------------------------------------------------- silhouette over the 8

def silhouette(over: dict[str, Path]) -> dict:
    """The 8 role figures: the 2 boarders from showpiece (their gates.npz) and the 6 garment roles from their dressed
    GLB's g7/gates.npz (over: role -> that npz; a role not given yet uses its old fused showpiece body, marked)."""
    import itertools
    import numpy as np
    from PIL import Image
    names = sp.BODIES
    ppm, grid = sp.SIL_PX / sp.BODY_HEIGHT, (40, 32)
    figs, src = {}, {}
    for n in names:
        p = over.get(n, sp.SP / "bodies" / n / "gates.npz")
        z = np.load(p)
        figs[n], src[n] = (z["idle"], z["tris"]), ("garment" if n in over else "showpiece") + f": {p}"
    res = {"bar": sp.SIL_BAR, "px": sp.SIL_PX, "set": src}
    strips = []
    for view, axis in (("front", 0), ("side", 1)):
        m = {n: sp.raster(V, T, axis, ppm, grid) for n, (V, T) in figs.items()}
        pairs = {f"{a} / {b}": round(float(np.minimum(m[a], m[b]).sum() / np.maximum(m[a], m[b]).sum()), 3) for a, b in itertools.combinations(names, 2)}
        w = max(pairs, key=pairs.get)
        res[view] = {"max_iou": pairs[w], "max_pair": w, "alike": [p for p, v in pairs.items() if v >= sp.SIL_BAR], "pairs": pairs}
        strips.append(np.concatenate([1 - m[n] for n in names], 1))
    res["pass"] = all(not res[v]["alike"] for v in ("front", "side"))
    (GD / "silhouette.json").write_text(json.dumps(res, indent=1))
    Image.fromarray((np.concatenate(strips, 0) * 255).astype(np.uint8)).resize((len(names) * grid[0] * 8, 2 * grid[1] * 8), Image.NEAREST).save(GD / "silhouette.png")
    print("silhouette", {v: (res[v]["max_iou"], res[v]["max_pair"], len(res[v]["alike"])) for v in ("front", "side")}, "PASS" if res["pass"] else "FAIL", flush=True)
    return res


if __name__ == "__main__":
    cmd, a = sys.argv[1], sys.argv[2:]
    if cmd == "body-mesh":
        body_mesh(a[0])
    elif cmd == "body-pick":
        body_pick(a[0])
    elif cmd == "body-cut":
        body_cut(a[0], int(a[1]), json.loads(a[2]))
    elif cmd == "body-rig":
        body_rig(a[0], int(a[1]) if len(a) > 1 else json.loads((role_dir(a[0]) / "body" / "pick.json").read_text())["pick"])
    elif cmd == "body-gates":
        body_gates(a[0], int(a[1]) if len(a) > 1 else json.loads((role_dir(a[0]) / "body" / "pick.json").read_text())["pick"])
    elif cmd == "shell":
        shell(a[0], Path(a[1]) if len(a) > 1 else None)
    elif cmd == "dress":
        dress(a[0], Path(a[1]), a[2], a[3], json.loads(a[4]) if len(a) > 4 else None)
    elif cmd == "ggates":
        ggates(Path(a[0]), Path(a[1]), a[2], Path(a[3]) if len(a) > 3 else None)
    elif cmd == "gates":
        gates(a[0], a[1], Path(a[2]) if len(a) > 2 else None)
    elif cmd == "toe":
        toe_check(Path(a[0]), Path(a[1]))
    elif cmd == "sheet":
        print(sheet(Path(a[0]), Path(a[1]), Path(a[2]) if len(a) > 2 else None))
    elif cmd == "silhouette":
        silhouette({k: Path(v) for k, v in (x.split("=", 1) for x in a)})
    else:
        raise SystemExit(__doc__)
