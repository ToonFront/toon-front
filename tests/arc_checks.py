#!/usr/bin/env python3
"""The match-arc sim checks A1-A10 (GAME_DESIGN.md section 8) over the MATCH lines of tests/suites/sim_match.gd.

The bands live in one place, tests/arc_bands.json. A band is a design ESTIMATE: a MISS is listed and fails the run only
with TARGETS_STRICT=1, like the DESIGN TARGETS. Every share comes with its 95 % sampling noise (n matches), so a miss
inside the noise reads as one (learnings/2026-11-22-a-seeded-sim-check-near-its-bar-is-a-coin-toss.md).

  tests/report.py calls arc_lines() on every run that played sim_match.
  python3 tests/arc_checks.py <tests/reports/metrics.json | a logs dir> [--record]
      prints the checks; --record writes what was measured into arc_bands.json's "recorded", per setup
"""
import datetime
import json
import math
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

BANDS_FILE = Path(__file__).with_name("arc_bands.json")


def load_bands():
    return json.loads(BANDS_FILE.read_text())


def from_tickets_log(m):
    """A1-A5 of a MATCH line without an arc summary (a build before scripts/arc/), from its 15 s tickets_log and final
    tickets: the lead's timing is only known to 15 s"""
    if m.get("winner", -1) < 0 or not m.get("tickets_log"):
        return {}
    w = m["winner"]  # 1 = blue (sim_match's own coding)
    rows = [[0.0, *m["tickets_log"][0][1:]]] + m["tickets_log"] + [[m["duration"], *m["tickets"]]]
    start = max(rows[0][1], rows[0][2]) + 5  # the log's first row is 15 s in; five spawns were paid at 0
    lead = lambda r: (r[1] - r[2]) * (1 if w == 1 else -1)
    margin = abs(m["tickets"][0] - m["tickets"][1])
    lead_at, leading = 0.0, False
    for r in rows:
        if lead(r) > 0 and not leading:
            lead_at = r[0]
        leading = lead(r) > 0
    half = [r for r in rows if r[0] <= m["duration"] / 2][-1]
    v = {"close_finish": margin <= 0.15 * start, "blowout": margin >= 0.5 * start,
         "decided_late": m["duration"] - lead_at <= 90.0,
         "comeback": max([-lead(r) for r in rows if r[0] >= 120.0] or [0]) >= 0.1 * start}
    if lead(half) != 0:
        v["halftime_leader_won"] = lead(half) > 0
    return v


def match_values(m):
    """One match's numbers for the checks, from its MATCH line ({} when it carries nothing to read)."""
    a = m.get("arc") or {}
    if not a:
        return from_tickets_log(m)
    v = {"time_cap": bool(a.get("time_cap")), "overtime": len(a.get("overtimes") or []) > 0,
         "reprieve_win": bool(a.get("reprieve_win")), "potm_kind": a.get("potm_kind", "none")}
    for key in ("close_finish", "decided_late", "blowout", "comeback", "halftime_leader_won"):
        if key in a:
            v[key] = bool(a[key])
    if a.get("final_peak_ratio", 0) > 0:
        v["final_peak_ratio"] = float(a["final_peak_ratio"])
    if a.get("final_stand_s", -1) >= 0 and m.get("duration", 0) > 0:
        v["final_stand_s"] = float(a["final_stand_s"])
        v["final_stand_share"] = float(a["final_stand_s"]) / float(m["duration"])
    return v


def measure(band, rows):
    """(value, n, noise) of one band over rows of match_values; value None when no match reports it."""
    key, stat = band["key"], band["stat"]
    vals = [r[key] for r in rows if key in r]
    if stat == "top_share":
        kinds = [k for k in vals if k != "none"]
        if not kinds:
            return None, 0, 0.0
        top = Counter(kinds).most_common(1)[0][1] / len(kinds)
        return top, len(kinds), 1.96 * math.sqrt(top * (1 - top) / len(kinds))
    if not vals:
        return None, 0, 0.0
    n = len(vals)
    if stat == "share":
        p = sum(1 for x in vals if x) / n
        return p, n, 1.96 * math.sqrt(p * (1 - p) / n)
    if stat == "median":
        return statistics.median(vals), n, 0.0
    return statistics.fmean(vals), n, (1.96 * statistics.stdev(vals) / math.sqrt(n)) if n > 1 else 0.0


def setups(matches):
    """setup name -> [match_values], one setup a map and scenario; 'all maps/<scenario>' when several maps played"""
    out = defaultdict(list)
    for m in matches:
        v = match_values(m)
        if v:
            out[f"{m.get('map', '?')}/{m.get('scenario', '?')}"].append(v)
    by_scenario = defaultdict(list)
    for name, rows in out.items():
        by_scenario[name.split("/", 1)[1]].append(rows)
    for scenario, groups in by_scenario.items():
        if len(groups) > 1:
            out[f"all maps/{scenario}"] = [r for g in groups for r in g]
    return dict(sorted(out.items()))


def arc_lines(matches):
    """(report lines, number of misses) for tests/report.py"""
    groups = setups(matches)
    if not groups:
        return [], 0
    bands = load_bands()["bands"]
    lines = ["", "MATCH ARC A1-A10 (bands: tests/arc_bands.json; n = matches; +/- = 95 % sampling noise)"]
    misses = 0
    for name, rows in groups.items():
        lines.append(f"  {name} (n = {len(rows)})")
        for band_id, band in bands.items():
            value, n, noise = measure(band, rows)
            lo, hi = band["lo"], band["hi"]
            want = f"{lo:g}..{hi:g}" if hi is not None else f">= {lo:g}"
            if value is None:
                lines.append(f"    ----  {band_id:<4} {band['what']}: no match reports it, want {want}")
                continue
            ok = (lo is None or value >= lo) and (hi is None or value <= hi)
            near = not ok and noise > 0 and (lo is None or value + noise >= lo) and (hi is None or value - noise <= hi)
            misses += 0 if ok else 1
            tag = "HIT " if ok else "MISS"
            lines.append(f"    {tag}  {band_id:<4} {band['what']}: {value:.2f}" + (f" +/- {noise:.2f}" if noise else "")
                         + f" over {n}, want {want}" + ("  (inside the noise)" if near else ""))
        kinds = Counter(r["potm_kind"] for r in rows if "potm_kind" in r)
        if kinds:
            lines.append("          Play of the Match kinds: " + ", ".join(f"{k} {c}" for k, c in kinds.most_common()))
        else:
            lines.append("          (a build without scripts/arc/: A1-A5 from the 15 s tickets_log, A6-A10 not built)")
    return lines, misses


def read_matches(source):
    path = Path(source)
    if path.is_dir():
        out = []
        for log in sorted(path.glob("*.log")):
            for line in log.read_text(errors="replace").splitlines():
                if line.startswith("MATCH "):
                    try:
                        out.append(json.loads(line[6:]))
                    except json.JSONDecodeError:
                        pass
        return out
    return json.loads(path.read_text()).get("matches", [])


def record(matches):
    data = load_bands()
    for name, rows in setups(matches).items():
        entry = {"n": len(rows), "date": datetime.date.today().isoformat()}
        for band_id, band in data["bands"].items():
            value, _, _ = measure(band, rows)
            entry[band_id] = None if value is None else round(value, 3)
        data["recorded"][name] = entry
    BANDS_FILE.write_text(json.dumps(data, indent=2) + "\n")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    found = read_matches(sys.argv[1])
    out, _ = arc_lines(found)
    print("\n".join(out) if out else "no MATCH line with an arc summary in " + sys.argv[1])
    if "--record" in sys.argv[2:]:
        record(found)
        print(f"recorded into {BANDS_FILE}")
