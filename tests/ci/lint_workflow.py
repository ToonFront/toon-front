#!/usr/bin/env python3
"""A light check of .github/workflows/tests.yml and its plan, for a machine without actionlint.

    python3 tests/ci/lint_workflow.py

1. The workflow and the setup action parse as YAML and have the keys GitHub needs (on, jobs, runs-on, steps).
2. Every `matrix.<key>` the workflow reads is a key of every plan entry it can meet (quick and full, with and
   without the private assets).
3. Every file the workflow and the plan name exists: the CI scripts, tools/fetch_assets.sh, the suite lists in
   tests/suites.d, and the script of each job; each suite named in a pack job has its tests/suites/<name>.gd; each
   line of tests/ci/needs_assets.txt is a suite or the log name of one run (a seed) the joblist makes.
4. Each job of the plan stays inside the run budget, and the plans have at most 256 jobs (GitHub's matrix limit).
5. Every action from another repo is pinned by a full 40-hex commit sha with the tag as a trailing comment
   (`uses: owner/repo@<sha> # vX.Y.Z`): a moved tag cannot change what CI runs.
6. Every job that runs tests/ci/unit.sh passes its matrix index (TF_JOB_INDEX), and unit.sh turns it into TF_SLOT
   1-12: the port block of tests/lib/ports.gd that _slot.sh gives a local run.
Exit 0 = clean; each problem is printed.
"""
import json, re, sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests" / "ci"))
import plan as P  # noqa: E402

bad = []
wf_path = ROOT / ".github/workflows/tests.yml"
act_path = ROOT / ".github/actions/setup/action.yml"
wf = yaml.safe_load(wf_path.read_text())
act = yaml.safe_load(act_path.read_text())
on = wf.get(True, wf.get("on"))  # YAML 1.1 reads the key `on` as True
if not on or "jobs" not in wf:
    bad.append("tests.yml: no `on` or no `jobs`")
for name, job in wf.get("jobs", {}).items():
    if "runs-on" not in job or not job.get("steps"):
        bad.append(f"tests.yml: job {name} has no runs-on or no steps")
    for need in [job["needs"]] if isinstance(job.get("needs"), str) else job.get("needs", []):
        if need not in wf["jobs"]:
            bad.append(f"tests.yml: job {name} needs an unknown job {need}")
    # a job that runs suites gives them a port block (TF_SLOT 1-12, tests/lib/ports.gd) from its matrix index: unset,
    # a -j 2 pack's job 1 lands on the absolute ports of other suites (rooms_pool 9400 vs rooms_screen, 2026-12-02)
    if "tests/ci/unit.sh" in yaml.safe_dump(job.get("steps", [])) and \
            (job.get("env") or {}).get("TF_JOB_INDEX") != "${{ strategy.job-index }}":
        bad.append(f"tests.yml: job {name} runs tests/ci/unit.sh without env TF_JOB_INDEX: ${{{{ strategy.job-index }}}}")
unit_sh = (ROOT / "tests/ci/unit.sh").read_text()
if not re.search(r"export TF_SLOT=.*TF_JOB_INDEX.*% 12 \+ 1", unit_sh):
    bad.append("tests/ci/unit.sh: does not export TF_SLOT (1-12) from TF_JOB_INDEX")
if act.get("runs", {}).get("using") != "composite" or not act["runs"].get("steps"):
    bad.append("action.yml: not a composite action with steps")

for src in (wf_path, act_path):
    for n, ln in enumerate(src.read_text().splitlines(), 1):
        m = re.search(r"uses:\s*([^\s#]+)", ln)
        if m and not m.group(1).startswith("./") and not re.fullmatch(r"[\w.-]+/[\w./-]+@[0-9a-f]{40}\s+#\s*v\S+",
                                                                      ln.split("uses:", 1)[1].strip()):
            bad.append(f"{src.name}:{n}: action not pinned by sha + tag comment: {m.group(1)}")

text = wf_path.read_text()
for path in sorted(set(re.findall(r"(?:tests|tools)/[\w./-]+\.(?:sh|py)", text + act_path.read_text()))):
    if not (ROOT / path).is_file():
        bad.append(f"workflow names a missing file: {path}")
for lst in sorted((ROOT / "tests/suites.d").glob("*.list")):
    for ln in lst.read_text().splitlines():
        s = ln.split("#")[0].split("|")[0].strip()
        if s and not (ROOT / f"tests/suites/{s}.gd").is_file():
            bad.append(f"{lst.relative_to(ROOT)}: suite {s} has no tests/suites/{s}.gd")
# a needs_assets line is a suite or the log name of one run of a suite (sim_match_bots_2: one seed); a name that is
# neither (a typo, a removed suite or seed) would silently skip nothing
run_logs = {ln.split(" ", 1)[1].split("|")[2] for full in (False, True) for ln in P.joblines(full)}
for ln in (ROOT / "tests/ci/needs_assets.txt").read_text().splitlines():
    s = ln.split("#")[0].strip()
    if s and not (ROOT / f"tests/suites/{s}.gd").is_file() and s not in run_logs:
        bad.append(f"tests/ci/needs_assets.txt: {s} is neither a suite (tests/suites/{s}.gd) nor the log name of a run")

total = {}
for full in (False, True):
    lines = P.joblines(full)
    for no_assets in (False, True):
        p = P.plan(lines, no_assets)
        tag = f"{'full' if full else 'quick'}{' no-assets' if no_assets else ''}"
        groups = {"units": p["units"], "timing": p["timing"], "merges": p["merges"]}
        for g, entries in groups.items():
            if len(entries) > 256:
                bad.append(f"{tag}: {g} has {len(entries)} jobs, over 256")
            used = set(re.findall(r"matrix\.(\w+)", yaml.safe_dump(wf["jobs"][g])))
            for e in entries:
                need = used - ({"only"} if e["kind"] == "direct" else {"script", "tmo", "role", "expect", "count", "args", "group"})
                for k in sorted(need - e.keys()):
                    bad.append(f"{tag}: {g} entry {e['id']} has no key {k}")
                if e["kind"] == "direct" and not (ROOT / e["script"]).is_file():
                    bad.append(f"{tag}: {e['id']} runs a missing script {e['script']}")
                if e["kind"] == "pack":
                    for s in e["only"].split(","):
                        if s != "acceptance" and not (ROOT / f"tests/suites/{s}.gd").is_file():
                            bad.append(f"{tag}: {e['id']} names a suite with no file: {s}")
                if e["est"] > P.RUN_BUDGET_S + 1:
                    bad.append(f"{tag}: {e['id']} is estimated at {e['est']} s, over {P.RUN_BUDGET_S:.0f} s")
        total[tag] = sum(len(v) for v in groups.values())

for b in bad:
    print("LINT", b)
print(f"lint_workflow: {'FAIL' if bad else 'PASS'} ({len(bad)} problems; jobs per plan {total})")
sys.exit(1 if bad else 0)
