#!/usr/bin/env python3
"""Fairness of the per-unit perks (lane perkpick), read from a gh_batch result folder of perks_sim matches.

usage: python3 tools/perks_fair.py OUT [--json out.json] [--boot 2000] [--record tests/perks_gate_result.json --fingerprint FP --commit SHA]

OUT holds <map>_<arm>_<seed>.log (made by the lanes' batch_gen.py: perks --maps cove,lighthouse --arms natural,off,blue,red).
Prints, per map and over both:
  1. blue win share with perks on (natural) and off, the difference and its z (unpaired: the two arms are different matches)
  2. the leading-team effect: the one-level lead of tools/perks_gate.py (paired by seed, d = (w_blue_ahead - w_red_ahead) / 2)
  3. per card, in the natural arm: holders, the units that could hold it (a unit of a crew that reached the card's level, of its
     role for a role card), the pick rate, and the holders' win share against the rest of that pool, with a cluster-bootstrap SE
     over matches (a crew wins together: units of one match are not independent). A card whose holders win more than +10 points
     beyond 2 SE is flagged.
"""
import json
import math
import pathlib
import random
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import perks_gate as gate  # noqa: E402

NAME = re.compile(r"^(?P<map>[a-z_]+)_(?P<arm>natural|off|blue|red)_(?P<seed>\d+)\.log$")
FLAG_PTS = 10.0
BOOT = 2000


def win(row, team):
    """1 / 0 / 0.5 for `team` (0 red, 1 blue) in a match row."""
    w = row["winner"]
    return 0.5 if w < 0 else (1.0 if w == team else 0.0)


def load(out):
    rows, errors, missing = [], [], []
    for log in sorted(out.glob("*.log")):
        m = NAME.match(log.name)
        if not m:
            continue
        text = log.read_text(errors="replace")
        found = [l for l in text.splitlines() if l.startswith("PERKMATCH ")]
        bad = [l for l in text.splitlines() if gate.ERR_RE.match(l) and not gate.NOISE_RE.search(l)]
        if bad:
            errors.append("%s: %s" % (log.name, bad[0][:160]))
        if not found:
            missing.append(log.name)
            continue
        row = json.loads(found[-1][len("PERKMATCH "):])
        row["map"] = m["map"]
        rows.append(row)
    return rows, errors, missing


def share(rows):
    """Blue win share (draws and timeouts count half) and its binomial SE."""
    n = len(rows)
    if not n:
        return float("nan"), float("nan"), 0
    ws = [win(r, 1) for r in rows]
    p = sum(ws) / n
    sd = math.sqrt(sum((w - p) ** 2 for w in ws) / max(1, n - 1))
    return p, sd / math.sqrt(n), n


def on_off(rows, maps):
    out = {}
    for label, sel in [(m, [m]) for m in maps] + [("both", maps)]:
        on = [r for r in rows if r["arm"] == "natural" and r["map"] in sel]
        off = [r for r in rows if r["arm"] == "off" and r["map"] in sel]
        pon, seon, non = share(on)
        poff, seoff, noff = share(off)
        diff = pon - poff
        se = math.hypot(seon, seoff)
        out[label] = {"on_blue_share": round(pon, 4), "on_se": round(seon, 4), "on_n": non, "off_blue_share": round(poff, 4),
                      "off_se": round(seoff, 4), "off_n": noff, "diff_pts": round(100 * diff, 2), "diff_se_pts": round(100 * se, 2),
                      "z": round(diff / se, 2) if se > 0 else None}
    return out


def lead_effect(rows, maps):
    out = {}
    for label, sel in [(m, [m]) for m in maps] + [("both", maps)]:
        by = {}
        for r in rows:
            if r["arm"] in ("blue", "red") and r["map"] in sel:
                by[(r["map"], r["arm"], r["seed"])] = r
        pairs = sorted({(k[0], k[2]) for k in by if (k[0], "blue", k[2]) in by and (k[0], "red", k[2]) in by})
        d = [(win(by[(m, "blue", s)], 1) - win(by[(m, "red", s)], 1)) / 2.0 for m, s in pairs]
        if len(d) < 2:
            out[label] = {"pairs": len(d)}
            continue
        mean, se, lo, hi = gate.mean_ci(d)
        leader = [win(by[(m, "blue", s)], 1) for m, s in pairs] + [1.0 - win(by[(m, "red", s)], 1) for m, s in pairs]
        out[label] = {"pairs": len(d), "effect_pts": round(100 * mean, 2), "se_pts": round(100 * se, 2),
                      "ci95_pts": [round(100 * lo, 2), round(100 * hi, 2)], "leader_win_share": round(sum(leader) / len(leader), 4)}
    return out


def card_pool(rows):
    """One record a unit of the natural arm: (match index, card ids held, role at the end, won, tiers its crew reached)."""
    recs = []
    for mi, r in enumerate(rows):
        for team, role, _choices, cards in r.get("units", []):
            reached = {2: r["level_times"][team][1] >= 0, 3: r["level_times"][team][2] >= 0}
            recs.append((mi, cards, role, win(r, team), reached))
    return recs


def card_table(rows, card_defs, rng):
    """card_defs: {id: (tier, role or "")}. Holder win share against the other units that could hold the card."""
    recs = card_pool(rows)
    out = {}
    for cid, (tier, role) in card_defs.items():
        pool = [rec for rec in recs if rec[4][tier] and (not role or rec[2] == role)]
        held = [rec for rec in pool if cid in rec[1]]
        rest = [rec for rec in pool if cid not in rec[1]]
        row = {"tier": tier, "role": role, "eligible": len(pool), "holders": len(held),
               "pick_rate": round(len(held) / len(pool), 3) if pool else None}
        if held and rest:
            def diff(sample):
                h = [x[3] for x in sample if cid in x[1]]
                o = [x[3] for x in sample if cid not in x[1]]
                return (sum(h) / len(h) - sum(o) / len(o)) if h and o else None
            d0 = diff(pool)
            by_match = {}
            for rec in pool:
                by_match.setdefault(rec[0], []).append(rec)
            keys = list(by_match)
            boots = []
            for _ in range(BOOT):
                sample = [rec for k in (rng.choice(keys) for _ in keys) for rec in by_match[k]]
                v = diff(sample)
                if v is not None:
                    boots.append(v)
            m = sum(boots) / len(boots)
            se = math.sqrt(sum((b - m) ** 2 for b in boots) / max(1, len(boots) - 1))
            row.update({"holder_win": round(sum(x[3] for x in held) / len(held), 3), "rest_win": round(sum(x[3] for x in rest) / len(rest), 3),
                        "diff_pts": round(100 * d0, 1), "se_pts": round(100 * se, 1),
                        "flag": bool(100 * d0 > FLAG_PTS and d0 > 2 * se)})
        out[cid] = row
    return out


def card_defs_from_repo(root):
    defs = {}
    table = (root / "data" / "perks" / "perk_table.tres").read_text()
    for f in sorted((root / "data" / "perks").glob("*.tres")):
        if "data/perks/" + f.name not in table:
            continue # a retired card (Iron Dressing) is not in the table
        text = f.read_text()
        cid = re.search(r'^id = &"([^"]+)"', text, re.M)
        if not cid or f.name == "perk_table.tres":
            continue
        tier = re.search(r"^tier = (\d)", text, re.M)
        role = re.search(r'^role = &"([^"]*)"', text, re.M)
        defs[cid[1]] = (int(tier[1]) if tier else 2, role[1] if role else "")
    return defs


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    global BOOT
    out_dir = pathlib.Path(sys.argv[1])
    if "--boot" in sys.argv:
        BOOT = int(sys.argv[sys.argv.index("--boot") + 1])
    rows, errors, missing = load(out_dir)
    maps = sorted({r["map"] for r in rows})
    result = {"matches": len(rows), "errors": errors[:10], "missing": missing[:10],
              "arms": {a: {m: sum(1 for r in rows if r["arm"] == a and r["map"] == m) for m in maps} for a in ("natural", "off", "blue", "red")}}
    result["on_off"] = on_off(rows, maps)
    result["lead"] = lead_effect(rows, maps)
    root = pathlib.Path(__file__).resolve().parent.parent
    defs = card_defs_from_repo(root)
    rng = random.Random(20261203)
    nat = [r for r in rows if r["arm"] == "natural" and r.get("units")]
    result["cards"] = {"both": card_table(nat, defs, rng)}
    for m in maps:
        result["cards"][m] = card_table([r for r in nat if r["map"] == m], defs, rng)
    nat_rows = [r for r in rows if r["arm"] == "natural" and r.get("level_times")]
    if nat_rows:
        shares = [r["gap_seconds"][1] / max(1.0, r["duration"]) for r in nat_rows]
        result["natural"] = {"matches": len(nat_rows), "gap1_share_mean": round(sum(shares) / len(shares), 4),
                             "duration_s_mean": round(sum(r["duration"] for r in nat_rows) / len(nat_rows), 1)}
    ended = sum(1 for r in rows if r["winner"] >= 0)
    result["ended"] = [ended, len(rows)]

    print("matches %d (ended by tickets %d), errors %d, missing %d" % (len(rows), ended, len(errors), len(missing)))
    print("arms (per map): %s" % json.dumps(result["arms"]))
    print("\nBLUE SHARE, perks on (natural) vs off")
    for label, v in result["on_off"].items():
        print("  %-10s on %.1f %% (n %d, SE %.1f)   off %.1f %% (n %d, SE %.1f)   on-off %+.1f pts (SE %.1f, z %s)" % (
            label, 100 * v["on_blue_share"], v["on_n"], 100 * v["on_se"], 100 * v["off_blue_share"], v["off_n"], 100 * v["off_se"],
            v["diff_pts"], v["diff_se_pts"], v["z"]))
    print("\nLEADING-TEAM EFFECT (one level ahead, paired by seed; the old gate +5.3 pts, CI 1.7..8.8, 342 pairs)")
    for label, v in result["lead"].items():
        if v.get("effect_pts") is None:
            print("  %-10s pairs %d" % (label, v["pairs"]))
        else:
            print("  %-10s %+.1f pts (SE %.1f, 95 %% CI %+.1f..%+.1f, %d pairs), leader wins %.1f %%" % (
                label, v["effect_pts"], v["se_pts"], v["ci95_pts"][0], v["ci95_pts"][1], v["pairs"], 100 * v["leader_win_share"]))
    for label in ["both"] + maps:
        print("\nCARDS, natural arm, %s: pick rate and holders' win share against the rest of the pool (flag: > +%d pts beyond 2 SE)" % (label, FLAG_PTS))
        for cid, v in result["cards"][label].items():
            if "diff_pts" in v:
                print("  %-16s tier %d %-8s eligible %4d holders %4d pick %5.1f %%   holders win %.1f %% vs rest %.1f %%   %+5.1f pts (SE %.1f)%s" % (
                    cid, v["tier"], v["role"] or "general", v["eligible"], v["holders"], 100 * (v["pick_rate"] or 0), 100 * v["holder_win"],
                    100 * v["rest_win"], v["diff_pts"], v["se_pts"], "   FLAG" if v["flag"] else ""))
            else:
                print("  %-16s tier %d %-8s eligible %4d holders %4d pick %s" % (cid, v["tier"], v["role"] or "general", v["eligible"], v["holders"],
                                                                                   "%.1f %%" % (100 * v["pick_rate"]) if v["pick_rate"] is not None else "n/a"))
    target = pathlib.Path(sys.argv[sys.argv.index("--json") + 1]) if "--json" in sys.argv else out_dir / "fair_summary.json"
    target.write_text(json.dumps(result, indent=1) + "\n")
    if "--record" in sys.argv:
        # the result tests/suites/perks.gd reads (tests/perks_gate_result.json): the lead effect over both maps in perks_gate.py's shape
        both = result["lead"].get("both", {})
        keep = {"fingerprint": sys.argv[sys.argv.index("--fingerprint") + 1] if "--fingerprint" in sys.argv else "",
                "commit": sys.argv[sys.argv.index("--commit") + 1] if "--commit" in sys.argv else "",
                "matches": len(rows), "arms": result["arms"],
                "gate": {"pairs": both.get("pairs", 0), "effect_pts": both.get("effect_pts", 0.0), "se_pts": both.get("se_pts", 0.0),
                         "ci95_pts": both.get("ci95_pts", [0, 0]), "leader_win_share": both.get("leader_win_share", 0.0)},
                "checks": [{"label": "fairness batch, per-unit perks (tools/perks_fair.py): no engine error, every match ended", "pass": not errors and not missing and ended == len(rows),
                            "detail": "%d matches, %d errors" % (len(rows), len(errors))}]}
        pathlib.Path(sys.argv[sys.argv.index("--record") + 1]).write_text(json.dumps(keep, indent=1) + "\n")
    return 0 if not errors and not missing else 1


if __name__ == "__main__":
    sys.exit(main())
