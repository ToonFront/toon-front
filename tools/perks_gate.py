#!/usr/bin/env python3
"""Judge the perk sims (tools/perks_gate.sh) against GAME_DESIGN 6.

usage: tools/perks_gate.py <log dir> [--json out.json] [--record tests/perks_gate_result.json]
       tools/perks_gate.py --fingerprint <project root>

The causal perk gate. Every seed is played with blue held one level ahead and with red held one level ahead. Blue's
win w (1, 0, a draw 0.5) gives one paired difference a seed, d = (w_blue_ahead - w_red_ahead) / 2: the effect of a
one-level lead on the leading crew's win share, with each side once in the lead. It equals the mean of the two
one-sided "with and without" contrasts against a natural match on the same seed (the natural match cancels), at a
quarter of their variance. Gate: the 95 % interval of the mean of d lies above 0 and below +15 points.

The natural arm (both crews level by their XP) gives the other numbers: the share of match time with a one-level
gap (25 % or less), the level clock (the floor: level 2 by 180 s, level 3 by 360 s), and never a two-level gap.
"""
import hashlib
import json
import math
import pathlib
import re
import sys

# tests/report.py's rule: an engine error outside the known headless noise, or a FAIL line of the match's own checks
ERR_RE = re.compile(r"^(SCRIPT ERROR|ERROR|WARNING|USER ERROR|USER WARNING):|^FAIL ")
NOISE_RE = re.compile("|".join([r'Parameter "m" is null', r"resources still in use at exit", r"ObjectDB instances leaked at exit",
                                r"RID allocations of type", r"resource_loader\.cpp|file_access\.cpp|_parse_images|editor/import",
                                r"^\s+at: ", r"Leaked instance", r"^Orphan StringName"]))


def t_crit(df: int, z: float = 1.959964) -> float:
    """Two-sided 95 % Student t critical value (Cornish-Fisher expansion; exact enough for df >= 5)."""
    if df <= 0:
        return float("inf")
    return z + (z**3 + z) / (4 * df) + (5 * z**5 + 16 * z**3 + 3 * z) / (96 * df**2)


def mean_ci(xs):
    n = len(xs)
    if n < 2:
        return (sum(xs) / n if n else float("nan")), float("nan"), float("nan"), float("nan")
    m = sum(xs) / n
    sd = math.sqrt(sum((x - m) ** 2 for x in xs) / (n - 1))
    se = sd / math.sqrt(n)
    h = t_crit(n - 1) * se
    return m, se, m - h, m + h


def load(log_dir: pathlib.Path):
    rows, errors, missing = [], [], []
    for log in sorted(log_dir.glob("*_*.log")):
        if log.name.startswith("_"):
            continue
        text = log.read_text(errors="replace")
        found = [l for l in text.splitlines() if l.startswith("PERKMATCH ")]
        bad = [l for l in text.splitlines() if ERR_RE.match(l) and not NOISE_RE.search(l)]
        if bad:
            errors.append("%s: %s" % (log.name, bad[0][:160]))
        if not found:
            missing.append(log.name)
            continue
        rows.append(json.loads(found[-1][len("PERKMATCH "):]))
    return rows, errors, missing


def win(row) -> float:
    return {1: 1.0, 0: 0.0}.get(row["winner"], 0.5)


def judge(rows, errors, missing):
    by = {}
    for r in rows:
        by.setdefault(r["arm"], {})[r["seed"]] = r
    out = {"matches": len(rows), "arms": {a: len(v) for a, v in by.items()}, "errors": errors, "missing": missing}
    checks = []

    blue, red = by.get("blue", {}), by.get("red", {})
    seeds = sorted(set(blue) & set(red))
    if seeds:
        d = [(win(blue[s]) - win(red[s])) / 2.0 for s in seeds]
        m, se, lo, hi = mean_ci(d)
        margin = [((blue[s]["tickets"][0] - blue[s]["tickets"][1]) - (red[s]["tickets"][0] - red[s]["tickets"][1])) / 2.0 for s in seeds]
        mm, mse, mlo, mhi = mean_ci(margin)
        lead_wins = [win(blue[s]) for s in seeds] + [1.0 - win(red[s]) for s in seeds]
        out["gate"] = {"pairs": len(seeds), "seeds": [seeds[0], seeds[-1]], "effect_pts": round(100 * m, 2),
                       "se_pts": round(100 * se, 2), "ci95_pts": [round(100 * lo, 2), round(100 * hi, 2)],
                       "leader_win_share": round(sum(lead_wins) / len(lead_wins), 4),
                       "blue_win_blue_ahead": round(sum(win(blue[s]) for s in seeds) / len(seeds), 4),
                       "blue_win_red_ahead": round(sum(win(red[s]) for s in seeds) / len(seeds), 4),
                       "ticket_margin_effect": [round(mm, 2), round(mlo, 2), round(mhi, 2)]}
        checks.append(("causal perk gate: a one-level lead moves the leading crew's win share by more than 0 and "
                       "less than +15 points (95 %% interval over %d paired seeds)" % len(seeds),
                       lo > 0.0 and hi < 0.15,
                       "%+.1f points, 95 %% CI %+.1f..%+.1f (SE %.1f)" % (100 * m, 100 * lo, 100 * hi, 100 * se)))

    without = [r for r in rows if r["arm"] != "off" and not r.get("levels_on")]
    checks.append(("team levels ran in every match that should have them", not without,
                   "%d of %d matches had no TeamLevels" % (len(without), len(rows))))
    nat = [r for r in by.get("natural", {}).values() if r.get("levels_on")]
    if nat:
        shares = [r["gap_seconds"][1] / max(1.0, r["duration"]) for r in nat]
        m, se, lo, hi = mean_ci(shares)
        l2 = [r["level_times"][t][1] for r in nat for t in (0, 1)]
        l3 = [r["level_times"][t][2] for r in nat for t in (0, 1)]
        reached2 = [x for x in l2 if x >= 0]
        reached3 = [x for x in l3 if x >= 0]
        long_matches = [r for r in nat if r["duration"] >= 360.0]
        out["natural"] = {"matches": len(nat), "gap1_share_mean": round(m, 4), "gap1_share_ci95": [round(lo, 4), round(hi, 4)],
                          "gap1_share_max": round(max(shares), 4),
                          "level2_s_mean": round(sum(reached2) / max(1, len(reached2)), 1),
                          "level2_s_max": max(reached2) if reached2 else None,
                          "level3_s_mean": round(sum(reached3) / max(1, len(reached3)), 1),
                          "level3_s_max": max(reached3) if reached3 else None,
                          "blue_win_share": round(sum(win(r) for r in nat) / len(nat), 4),
                          "duration_s_mean": round(sum(r["duration"] for r in nat) / len(nat), 1)}
        checks.append(("a one-level gap lasts 25 %% of match time or less (mean over %d natural matches)" % len(nat),
                       m <= 0.25, "%.1f %% (95 %% CI %.1f..%.1f %%, worst match %.1f %%)" % (100 * m, 100 * lo, 100 * hi, 100 * max(shares))))
        floor_ok = all(0 <= x <= 180.0 + 0.05 for x in l2) and all(0 <= r["level_times"][t][2] <= 360.0 + 0.05 for r in long_matches for t in (0, 1))
        checks.append(("the floor: every crew reaches level 2 by 3:00 and, in a match that lasts 6:00, level 3 by 6:00",
                       floor_ok, "level 2 at %.0f s mean, %.0f s latest; level 3 at %.0f s mean, %.0f s latest" % (
                           out["natural"]["level2_s_mean"], max(reached2 or [-1]), out["natural"]["level3_s_mean"], max(reached3 or [-1]))))
    if rows:
        two = sum(r.get("gap_seconds", [0, 0, 0])[2] for r in rows)
        checks.append(("never two levels apart, in any arm (%d matches)" % len(rows), two == 0.0, "%.2f s with a two-level gap" % two))
        ended = sum(1 for r in rows if r["winner"] >= 0)
        checks.append(("every match ends by tickets", ended == len(rows), "%d of %d" % (ended, len(rows))))
    checks.append(("no script or engine error in any match log", not errors and not missing,
                   "errors in %s; no result in %s" % (errors[:5], missing[:5])))
    out["checks"] = [{"label": l, "pass": bool(ok), "detail": d} for l, ok, d in checks]
    return out


def fingerprint(root: pathlib.Path) -> str:
    """What the gate measured: the perk files and team_levels.gd's constants (tests/suites/perks.gd computes the same)."""
    perks = root / "data" / "perks"
    parts = [f + "\n" + (perks / f).read_text().strip() for f in sorted(p.name for p in perks.glob("*.tres"))]
    consts = [l for l in (root / "scripts" / "perks" / "team_levels.gd").read_text().split("\n") if l.startswith("const ")]
    parts.append("\n".join(consts))
    return hashlib.sha256("\n---\n".join(parts).encode()).hexdigest()


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    if sys.argv[1] == "--fingerprint":
        print(fingerprint(pathlib.Path(sys.argv[2])))
        return 0
    log_dir = pathlib.Path(sys.argv[1])
    rows, errors, missing = load(log_dir)
    out = judge(rows, errors, missing)
    fp = log_dir / "_fingerprint.txt"
    out["fingerprint"] = fp.read_text().strip() if fp.exists() else ""
    out["commit"] = (log_dir / "_commit.txt").read_text().split("\n")[0] if (log_dir / "_commit.txt").exists() else ""
    for c in out["checks"]:
        print(("PASS  " if c["pass"] else "FAIL  ") + c["label"] + "   [" + c["detail"] + "]")
    for key in ("gate", "natural"):
        if key in out:
            print("INFO  %s %s" % (key, json.dumps(out[key])))
    print("INFO  matches %d by arm %s" % (out["matches"], json.dumps(out["arms"])))
    target = pathlib.Path(sys.argv[sys.argv.index("--json") + 1]) if "--json" in sys.argv else log_dir / "summary.json"
    target.write_text(json.dumps(out, indent=1) + "\n")
    if "--record" in sys.argv:
        # the result the perks suite reads (tests/perks_gate_result.json): only the gate's summary, not the logs
        keep = {k: out[k] for k in ("fingerprint", "commit", "matches", "arms", "gate", "natural", "checks") if k in out}
        pathlib.Path(sys.argv[sys.argv.index("--record") + 1]).write_text(json.dumps(keep, indent=1) + "\n")
    return 0 if all(c["pass"] for c in out["checks"]) else 1


if __name__ == "__main__":
    sys.exit(main())
