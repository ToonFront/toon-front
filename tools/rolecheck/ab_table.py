#!/usr/bin/env python3
"""Lane rolecheck: the tables of measures 2-4 from the logs of tools/rolecheck/batch.sh.

    python3 tools/rolecheck/ab_table.py <log dir> [--map cove]

Reads each log's TOOLS, MATCH and SCORE lines. Baseline = the matches with off=none.
  1. per tool (both sides, baseline): uses a match-minute, effect share with its binomial standard error, effect
     share by phase (first 60 s / middle / last 90 s), median flat distance to the nearest flag at use
  2. the A/B (blue's tool off): per off arm, paired with the baseline on the same map and seed: blue's ticket
     margin, flag-time share, kill difference and win share; the mean paired change with its standard error. The
     verdict reads the ticket margin only: inside 2 SE is "no measured effect" (2 SE printed: the smallest effect
     the sample could show).
  3. the human's view: per spot source, the share of foes spotted for blue that blue's seat had seen in the 1.5 s
     before, and where the rest were (in the view behind cover, or out of the view)
"""
import json, math, os, re, sys
from collections import defaultdict

TOOLS = ["grapnel", "shoulder_barge", "boarding_party", "spyglass", "signal_bell", "flare",
         "stew_pot", "field_bandage", "pepper_pot", "sandbags", "keg_mine", "blazing_barrel"]


def load(d, want_map=None):
    out = []
    for name in sorted(os.listdir(d)):
        if not name.endswith(".log"):
            continue
        rec = {}
        with open(os.path.join(d, name), errors="replace") as f:
            for line in f:
                for key in ("TOOLS", "MATCH", "SCORE"):
                    if line.startswith(key + " {"):
                        rec[key] = json.loads(line[len(key) + 1:])
                if line.startswith("rc="):
                    rec["rc"] = line.strip()[3:]
        if "TOOLS" not in rec or "MATCH" not in rec:  # a match counts by its MATCH line, not by rc (2026-12-01)
            continue
        m = re.match(r"(.+)_(\d+)_(.+)\.log$", name)
        rec["map"], rec["seed"], rec["off"] = m.group(1), int(m.group(2)), m.group(3)
        if want_map and rec["map"] != want_map:
            continue
        out.append(rec)
    return out


def se_p(k, n):
    if n == 0:
        return float("nan")
    p = k / n
    return math.sqrt(max(p * (1 - p), 0.25 / n) / n)


def mean_se(xs):
    n = len(xs)
    if n < 2:
        return (xs[0] if xs else float("nan")), float("nan")
    m = sum(xs) / n
    sd = math.sqrt(sum((x - m) ** 2 for x in xs) / (n - 1))
    return m, sd / math.sqrt(n)


def outcomes(r):
    t = r["TOOLS"]
    s = r.get("SCORE", {})
    fs = t["flag_secs"]
    drained = s.get("drained", [0, 0])
    kills = s.get("kills", [0, 0])
    return {"margin": drained[0] - drained[1], "flag": fs[0] / max(1e-9, fs[0] + fs[1]),
            "kills": kills[0] - kills[1], "win": 1.0 if r["MATCH"].get("winner") == 1 else 0.0}  # sim_match: winner 1 = blue


def per_tool(base):
    minutes = sum(r["TOOLS"]["t_end"] for r in base) / 60.0
    rows = defaultdict(list)
    for r in base:
        cols = r["TOOLS"]["cols"]
        for u in r["TOOLS"]["uses"]:
            rows[u[0]].append(dict(zip(cols, u)))
    print(f"\n== per tool, baseline ({len(base)} matches, {minutes:.0f} match-minutes, both sides)")
    print(f"{'tool':16} {'uses/min':>8} {'uses':>6} {'effect':>14} {'early':>12} {'mid':>12} {'late':>12} {'flag_m':>6} {'n/use':>6}")
    for tool in TOOLS:
        us = rows.get(tool, [])
        n = len(us)
        k = sum(u["effect"] for u in us)
        ph = {}
        for p in ("early", "mid", "late"):
            pu = [u for u in us if u["phase"] == p]
            ph[p] = f"{len(pu)}:{(100 * sum(u['effect'] for u in pu) / len(pu)) if pu else 0:.0f}%"
        dists = sorted(u["dist_flag"] for u in us)
        med = dists[len(dists) // 2] if dists else float("nan")
        nper = sum(u["n"] for u in us) / n if n else 0
        if tool == "sandbags" and us and "rounds" in us[0]:
            nper = sum(u["rounds"] for u in us) / n  # rounds the wall took a use
        eff = f"{100 * k / n:.0f}+-{100 * se_p(k, n):.0f}%" if n else "-"
        print(f"{tool:16} {n / max(minutes, 1e-9):8.2f} {n:6d} {eff:>14} {ph['early']:>12} {ph['mid']:>12} {ph['late']:>12} {med:6.1f} {nper:6.2f}")
    spots = sum(r["TOOLS"]["spots"] for r in base)
    hit = sum(r["TOOLS"]["spot_hit"] for r in base)
    mate = sum(r["TOOLS"]["spot_hit_mate"] for r in base)
    print(f"spots (all sources): {spots}, hit by the side within 5 s {100 * hit / max(1, spots):.0f}%, by a mate (not the spotter) {100 * mate / max(1, spots):.0f}%")


def ab(recs):
    base = {(r["map"], r["seed"]): outcomes(r) for r in recs if r["off"] == "none"}
    arms = sorted({r["off"] for r in recs if r["off"] != "none"})
    print(f"\n== A/B: blue's one tool off, paired with the baseline on the same map+seed (change = off - base; +-1 SE)")
    bm = list(base.values())
    if bm:
        for key in ("margin", "flag", "kills", "win"):
            m, se = mean_se([b[key] for b in bm])
            print(f"   baseline blue {key}: {m:.3f} +-{se:.3f} (n={len(bm)})")
    # The verdict reads ONE outcome, blue's ticket margin (the mode's own score): four outcomes at 2 SE each would
    # flag about 15 % of tool-less arms by chance. With 12 arms, |z| > 2 still flags about 0.5 arm by chance; the
    # family-wise 5 % bar (Bonferroni, 12 arms) is |z| > 2.87, printed as "MEASURED*".
    print(f"{'off':16} {'n':>3} {'ticket margin':>16} {'z':>6} {'2SE (MDE)':>10} {'flag share':>16} {'kill diff':>14} {'win share':>14}  verdict")
    for arm in arms:
        pairs = [(outcomes(r), base[(r["map"], r["seed"])]) for r in recs if r["off"] == arm and (r["map"], r["seed"]) in base]
        if not pairs:
            continue
        cells = []
        for key, fmt in (("margin", "{:+.1f}+-{:.1f}"), ("flag", "{:+.3f}+-{:.3f}"), ("kills", "{:+.1f}+-{:.1f}"), ("win", "{:+.2f}+-{:.2f}")):
            m, se = mean_se([a[key] - b[key] for a, b in pairs])
            cells.append(fmt.format(m, se))
            if key == "margin":
                z = m / se if se and not math.isnan(se) else float("nan")
                mde = 2 * se
        verdict = "MEASURED*" if abs(z) > 2.87 else "MEASURED" if abs(z) > 2 else "no measured effect"
        print(f"{arm:16} {len(pairs):3d} {cells[0]:>16} {z:+6.2f} {mde:10.1f} {cells[1]:>16} {cells[2]:>14} {cells[3]:>14}  {verdict}")

def view(base):
    rows = []
    for r in base:
        cols = r["TOOLS"]["view_cols"]
        rows += [dict(zip(cols, v)) for v in r["TOOLS"]["view"]]
    print(f"\n== what blue's seat saw of each foe spotted for blue ({len(rows)} spots; seat alive only)")
    print(f"{'source':12} {'spots':>6} {'seen 1.5s':>10} {'new: in view, behind cover':>27} {'new: out of view':>17} {'by the seat':>12}")
    for src in ("spyglass", "signal_bell", "flare", "other"):
        rs = [v for v in rows if v["src"] == src and v["seat_alive"]]
        if not rs:
            continue
        n = len(rs)
        seen = sum(v["seen_1_5s"] for v in rs)
        cover = sum(1 for v in rs if not v["seen_1_5s"] and v["frustum"] and not v["los"])
        out = sum(1 for v in rs if not v["seen_1_5s"] and not v["frustum"])
        own = sum(v["seat_is_spotter"] for v in rs)
        print(f"{src:12} {n:6d} {100 * seen / n:9.0f}% {100 * cover / n:26.0f}% {100 * out / n:16.0f}% {100 * own / n:11.0f}%")


def vbells(base):
    agg = defaultdict(lambda: [0, 0, 0.0])
    for r in base:
        t = r["TOOLS"]
        if "vbells" not in t:
            continue
        for v in t["vbells"]:
            d = dict(zip(t["vbell_cols"], v))
            a = agg[(d["kind"], d["flag"])]
            a[0] += d["windows"]; a[1] += d["with_foe"]; a[2] += d["mean_first_s"] * d["with_foe"]
    if not agg:
        return
    print(f"\n== blue's virtual bell (6 m, 40 s, placed each 20 s): share of windows a red unit came within 6 m")
    print(f"{'kind':6} {'flag':10} {'windows':>8} {'with foe':>12} {'first after':>12}")
    for (kind, flag), (w, h, fs) in sorted(agg.items()):
        print(f"{kind:6} {flag:10} {w:8d} {100 * h / max(1, w):6.0f}+-{100 * se_p(h, w):.0f}% {fs / max(1, h):11.1f}s")


def main():
    d = sys.argv[1]
    want = sys.argv[sys.argv.index("--map") + 1] if "--map" in sys.argv else None
    recs = load(d, want)
    base = [r for r in recs if r["off"] == "none"]
    print(f"{len(recs)} matches read ({len(base)} baseline) from {d}" + (f", map {want}" if want else ""))
    rc1 = {}
    for r in recs:
        if r.get("rc", "0") != "0":
            rc1[r["off"]] = rc1.get(r["off"], 0) + 1
    print(f"counted with rc!=0 (exit-time 'resources still in use'; MATCH and TOOLS present): {sum(rc1.values())}"
          + (" by arm " + ", ".join(f"{k} {v}" for k, v in sorted(rc1.items(), key=lambda kv: -kv[1])) if rc1 else "")
          + f"; no rc line: {sum(1 for r in recs if 'rc' not in r)}")
    if base:
        per_tool(base)
        view(base)
        vbells(base)
    ab(recs)


if __name__ == "__main__":
    main()
