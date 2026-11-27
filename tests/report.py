#!/usr/bin/env python3
"""Reads the suite logs written by run_all.sh, prints one verdict, writes tests/reports/.

usage: report.py <logs dir> <reports dir>
Exit 0 only when: every suite exited 0, no FAIL line, no engine error outside the known noise,
and every suite printed its RESULT line (a suite that crashed half-way is a failure).
"""
import json
import re
import statistics
import sys
from collections import defaultdict
from pathlib import Path

logs_dir = Path(sys.argv[1])
reports_dir = Path(sys.argv[2])
reports_dir.mkdir(parents=True, exist_ok=True)

# Engine output that is not a project problem. Each entry was seen on the untouched baseline.
NOISE = [
    r'Parameter "m" is null',                       # dummy renderer teardown
    r"resources still in use at exit",
    r"ObjectDB instances leaked at exit",
    r"RID allocations of type",
    r"resource_loader\.cpp|file_access\.cpp|_parse_images|editor/import",
    r"^\s+at: ",
    r"Leaked instance",
    r"^Orphan StringName",
]
NOISE_RE = re.compile("|".join(NOISE))
ERR_RE = re.compile(r"^(SCRIPT ERROR|ERROR|WARNING|USER ERROR|USER WARNING):")

exit_codes = {}
exit_file = logs_dir / "_exit.txt"
if exit_file.exists():
    for line in exit_file.read_text().splitlines():
        code, name = line.split(" ", 1)
        exit_codes[name] = int(code)

suites = {}
known = []
skipped = []
warned = []
metrics = defaultdict(list)
match_json = []
problems = []
map_targets = {}

for log in sorted(logs_dir.glob("*.log")):
    if log.name.startswith("_"):
        continue
    name = log.stem
    text = log.read_text(errors="replace")
    s = {"pass": 0, "fail": 0, "fails": [], "errors": [], "result": None, "exit": exit_codes.get(name)}
    for line in text.splitlines():
        if line.startswith("PASS "):
            s["pass"] += 1
        elif line.startswith("FAIL "):
            s["fail"] += 1
            s["fails"].append(line[6:].strip())
        elif line.startswith("KNOWN "):
            known.append(f"[{name}] {line[6:].strip()}")
        elif line.startswith("SKIP "):
            skipped.append(f"[{name}] {line[6:].strip()}")
        elif line.startswith("WARN "):
            warned.append(f"[{name}] {line[6:].strip()}")
        elif line.startswith("RESULT "):
            s["result"] = line
        elif line.startswith("METRIC "):
            _, key, val = line.split(" ", 2)
            try:
                metrics[key].append(float(val))
            except ValueError:
                pass
        elif line.startswith("TARGET "):
            # a suite's own design target for a metric (sim_match prints its map's): TARGET <metric> <lo> <hi> <why>
            parts = line.split(" ", 4)
            if len(parts) >= 4:
                try:
                    map_targets[parts[1]] = (float(parts[2]), float(parts[3]), parts[4] if len(parts) > 4 else parts[1])
                except ValueError:
                    pass
        elif line.startswith("MATCH "):
            try:
                match_json.append(json.loads(line[6:]))
            except json.JSONDecodeError:
                pass
        elif ERR_RE.match(line) and not NOISE_RE.search(line):
            s["errors"].append(line.strip())
    if s["result"] is None and name != "acceptance":
        problems.append(f"{name}: no RESULT line (crashed or timed out)")
    if name == "acceptance" and "---- 0 failed ----" not in text:
        problems.append("acceptance: did not finish with '0 failed'")
    if s["exit"] not in (0, None) and name != "acceptance":
        problems.append(f"{name}: exit code {s['exit']}")
    suites[name] = s

lines = []
tot_pass = sum(s["pass"] for s in suites.values())
tot_fail = sum(s["fail"] for s in suites.values())
tot_err = sum(len(s["errors"]) for s in suites.values())

lines.append("TOON FRONT TEST REPORT")
lines.append("=" * 78)
lines.append(f"{'suite':<28}{'pass':>6}{'fail':>6}{'err':>6}  note")
for name, s in suites.items():
    note = ""
    if s["result"]:
        m = re.search(r"wall=([\d.]+)", s["result"])
        note = f"{m.group(1)} s" if m else ""
    lines.append(f"{name:<28}{s['pass']:>6}{s['fail']:>6}{len(s['errors']):>6}  {note}")
lines.append("-" * 78)
lines.append(f"{'TOTAL':<28}{tot_pass:>6}{tot_fail:>6}{tot_err:>6}   ({len(skipped)} skipped, {len(warned)} warnings)")

for name, s in suites.items():
    for f in s["fails"]:
        lines.append(f"FAIL [{name}] {f}")
    seen = set()
    for e in s["errors"]:
        if e not in seen:
            seen.add(e)
            lines.append(f"ENGINE [{name}] {e}")
for p in problems:
    lines.append(f"PROBLEM {p}")
if known:
    lines.append("")
    lines.append("KNOWN ISSUES (open defects the suite tracks; they do not fail the run)")
    for k in known:
        lines.append("  " + k)

if skipped:
    lines.append("")
    lines.append("SKIPPED (checks that cannot apply to what is installed; each says why, with the measured numbers)")
    for k in skipped:
        lines.append("  " + k)
if warned:
    lines.append("")
    lines.append("WARNINGS (checks that failed where they are report-only; they do not fail the run)")
    for k in warned:
        lines.append("  " + k)

# Aggregated metrics: the same metric from several seeds shows mean / min / max
if metrics:
    lines.append("")
    lines.append("METRICS (n = number of runs that reported it)")
    lines.append(f"{'metric':<52}{'n':>3}{'mean':>12}{'min':>12}{'max':>12}")
    for key in sorted(metrics):
        v = metrics[key]
        lines.append(f"{key:<52}{len(v):>3}{statistics.fmean(v):>12.3f}{min(v):>12.3f}{max(v):>12.3f}")

# Design targets, measured as means over every run that reported the metric. A miss is shown, and fails the
# verdict only with TARGETS_STRICT=1 (they are tuning goals from the post-MVP roadmap, not correctness).
TARGETS = [
    ("sim_match.duration_s", 420.0, 540.0, "match length 7-9 min (roadmap 1.2)"),
    ("sim_match.engage_distance_median_m", 12.0, 25.0, "bot combat distance 12-25 m (roadmap 1.2)"),
    ("balance.smg_ttk_median_bot_15m", 1.8, 2.4, "time-to-kill at medium range 1.8-2.4 s (roadmap 1.2)"),
    ("sim_match.winner_blue", 0.35, 0.65, "fair 5 v 5: blue wins 35-65 % of matches"),
    ("sim_match.headshot_share", 0.05, 0.20, "bot headshot share 5-20 % of hits"),
    ("sim_match.stuck_events", 0.0, 0.0, "no bot stands stuck on its way to a flag"),
    ("balance.duel_blue_win_share", 0.40, 0.60, "mirrored 1 v 1 duel is fair"),
]
# a target a suite printed for this run (the map's own: tests/suites/sim_match.gd from its MapDef) wins
TARGETS = [(k, *map_targets[k]) if k in map_targets else (k, lo, hi, why) for k, lo, hi, why in TARGETS]
TARGETS += [(k, lo, hi, why) for k, (lo, hi, why) in map_targets.items() if k not in {t[0] for t in TARGETS}]
target_miss = 0
target_lines = []
for key, lo, hi, why in TARGETS:
    if key in metrics:
        mean_v = statistics.fmean(metrics[key])
        ok = lo <= mean_v <= hi
        target_miss += 0 if ok else 1
        target_lines.append(f"  {'HIT ' if ok else 'MISS'}  {why}: mean {mean_v:.2f} over {len(metrics[key])} run(s), want {lo:g}..{hi:g}")
if target_lines:
    lines.append("")
    lines.append("DESIGN TARGETS")
    lines.extend(target_lines)
# the match arc's A1-A10 over the sims' MATCH lines (bands in tests/arc_bands.json): report-only like the targets
sys.dont_write_bytecode = True # no tests/__pycache__ in the tree
from arc_checks import arc_lines
arc_out, arc_miss = arc_lines(match_json)
lines.extend(arc_out)
target_miss += arc_miss

import os
verdict_ok = tot_fail == 0 and tot_err == 0 and not problems
if os.environ.get("TARGETS_STRICT") == "1" and target_miss:
    verdict_ok = False
lines.append("")
lines.append("VERDICT: " + ("GREEN" if verdict_ok else "RED"))
out = "\n".join(lines)
print(out)
(reports_dir / "last_run.txt").write_text(out + "\n")
(reports_dir / "metrics.json").write_text(json.dumps(
    {"metrics": {k: {"n": len(v), "mean": statistics.fmean(v), "min": min(v), "max": max(v)} for k, v in metrics.items()},
     "matches": match_json}, indent=1) + "\n")
sys.exit(0 if verdict_ok else 1)
