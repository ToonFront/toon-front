#!/usr/bin/env python3
"""Cuts the test run into GitHub Actions jobs of about 10 minutes or less (.github/workflows/tests.yml).

    tests/ci/plan.py --set quick|full [--only a,b] [--no-assets] [--out-dir DIR] [--estimate]

--only a,b plans the suites tests/run_all.sh --only a,b runs (with --set quick: --quick --only a,b), the same
job cuts; the workflow input "only" (workflow_dispatch) passes it here.

The job lines come from tests/ci/joblist.sh (the same lines tests/run_all.sh runs), so a suite registered in
tests/suites.d is planned without a change here. Each job runs on its own runner (4 vCPU, no GPU), and the plan
writes two GitHub matrices:

  units.json   stage 1. kind "pack": `tests/run_all.sh --only a,b,c -j 2` over suites packed by their wall time;
               kind "direct": one suite run with arguments (tests/ci/unit.sh): a sim_match seed, a `part=` group of
               a long suite, a map of an upright fuzz, a shard of a seeded run. role "judge": the log is the verdict
               (tests/report.py); role "part": the log is input for a merge, its own PASS/FAIL lines judge a part
               of a pooled sample and mean nothing (the job checks only that every expected row came back).
  merges.json  stage 2: the pooled verdicts (quick_modes, cart_sim, escort_sim) over the part logs of stage 1.

Not in the matrix, each with its reason (printed by --estimate):
  TIMING  suites that measure real time; their numbers on a shared runner are not the numbers of a quiet machine.
          They run in one job that reports but never fails the workflow (continue-on-error).
  LOCAL   suites that cannot be cut into 10-minute jobs without changing what they judge. Run them on a desktop:
          `tests/run_all.sh --only <suite> -j 1`.
  ASSETS  with --no-assets (a fork's pull request: no ASSETS_TOKEN), the suites listed in tests/ci/needs_assets.txt:
          without the private asset files they fail or print only SKIP lines (every unit wears the robot fallback
          skin, which has no Mixamo skeleton: no two-handed hold, no clips, no role bodies).
No suite needs a GPU: every run is `--headless` (the dummy renderer; silhouettes are rasterized on the CPU in
tests/lib/silhouette_probe.gd). The tools that need a real renderer are not suites: tools/snapshot*.gd,
tools/install/look_roles.gd, tools/web/look_body_tex.gd, tools/map_kit/map_shots.gd.
"""
import argparse, json, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
WALLS = json.loads((HERE / "walls.json").read_text())["walls"]  # seconds, one suite run alone in a -j 2 run
DEFAULT_WALL = 120.0   # a suite with no measured wall
SETUP_S = 120.0        # a job's fixed cost: checkout, Godot from the cache, the private assets, the import
RUN_BUDGET_S = 480.0   # a job's test time, so that setup + run stays at or under 10 minutes
PACK_J = 2             # run_all.sh -j in a pack job (4 vCPU; a suite may spawn its own match processes)
JOB_TIMEOUT_MIN = 30   # the hard stop of a job (the plan aims at 10 minutes; a slow runner must not hang the run)
RUNNERS = 20           # concurrent jobs of a free plan on public repositories

TIMING = {"perf": "measures frame time", "net_session": "measures session timing on localhost",
          "net_lag": "measures latency over real sockets", "net_lag_ws": "measures latency over real sockets",
          "net_rtc": "measures latency over real sockets", "net_tls": "measures handshake time",
          "net_cost": "measures CPU and wall time of a server match", "balance": "a wall-clock watchdog",
          "net_cheat_m7": "rule 7 counts 38 bot rows on Debian glibc and 42 on Fedora: a platform float path"}
LOCAL = {"commander_b": "48 whole matches judged as one pool (about 40 min); a shard and merge subclass would move it",
         "wall_speed": "one paired run, fast and slowed, of a whole siege course (about 15 min); it cannot be cut",
         # measured 2026-11-26: 1,680-2,930 s of CPU a map (walls.json); cart.gd's fuzz takes no sequence range yet
         **{f"cart_upright_{i}": "the upright fuzz of one map: 28-49 min of CPU (1,000 drives); a sequence shard would cut it"
            for i in range(3)},
         "wagon_upright": "the wagon's upright fuzz: 28-49 min of CPU a map (1,000 drives); a sequence shard would cut it"}
DIRECT = {"commander"}  # `run_all.sh --only commander` also adds commander_b: run the plain suite directly

# Long suites cut into parts that are each judged on their own (the suite's own `part=`, `roles=` or a map index).
PARTS = {
    "roles": [f"part={p}" for p in ("bots", "silhouette,data,tools,screen,orders", "net,body,range")],
    "commander_voice": ["part=bank,fuzz,audience,wire,audio", "part=offline,memory,announcer,switch,online"],
    "commander_audio": ["part=words,clips,slots,timing,radio", "part=match,loudness,size,fallback,switch"],
    "ownview_marine": [f"roles={r}" for r in ("boarder", "lookout", "cook", "sapper")],
    "ownview_smuggler": [f"roles={r}" for r in ("boarder", "lookout", "cook", "sapper")],
    "wagon_upright": [f"map={i}" for i in range(3)],
}
PART_SCRIPT = {"wagon_upright": "tests/ci/wagon_upright_map.gd"}
QUICK_K = 8    # quick_modes: its seeded matches over K shards (tests/ci/quick_shard.gd)
CART_K = 8     # cart_sim: 24 child matches over K shards, 2 at once (tests/ci/cart_shard.gd)
ESCORT_N, ESCORT_PER = 20, 2  # escort_sim: 20 seeded matches, ESCORT_PER a job, judged together


def joblines(full: bool, only: str = "") -> list[str]:
    out = subprocess.run([str(HERE / "joblist.sh")] + ([] if full else ["--quick"]) + (["--only", only] if only else []),
                         capture_output=True, text=True, check=True).stdout
    return [l for l in out.splitlines() if l.strip()]


def wall(name: str) -> float:
    return float(WALLS.get(name, DEFAULT_WALL))


def direct(uid, script, args, tmo, est, role="judge", group="", expect="", count=0, log=""):
    return {"id": uid, "kind": "direct", "script": script, "args": args, "tmo": int(tmo), "est": round(est),
            "role": role, "group": group, "expect": expect, "count": count, "log": log or uid}


def plan(lines: list[str], no_assets: bool) -> dict:
    needs_assets = {ln.split("#")[0].strip() for ln in (HERE / "needs_assets.txt").read_text().splitlines()} - {""} \
        if no_assets else set()
    # the private files by name (data/private_assets.txt: "<sha256>  <path>"), so a skipped job says what it lacks
    private = [ln.split()[-1] for ln in (HERE.parent.parent / "data" / "private_assets.txt").read_text().splitlines()
               if ln.strip() and not ln.startswith("#")] if no_assets else []
    assets_why = "ASSETS: needs the private asset files (tests/ci/needs_assets.txt): " + ", ".join(private)
    jobs, serial = [], []
    for ln in lines:
        kind, rest = ln.split(" ", 1)
        name, args, log, tmo = rest.split("|")
        name = "acceptance" if name == "ACCEPT" else name
        (serial if kind == "S" else jobs).append((name, args.strip(), log, int(tmo)))
    units, merges, pack, skipped = [], [], [], {}
    timing = []
    for name, args, log, tmo in jobs + serial:
        if log in LOCAL:
            skipped[log] = "LOCAL: " + LOCAL[log]
        elif name in TIMING or log in TIMING:
            timing.append((name, log))
        elif name in needs_assets or log in needs_assets:  # a suite, or one run of it (a seed: sim_match_bots_2)
            skipped[log] = assets_why
        elif name == "quick_modes":
            q = "tests/ci/quick_shard.gd"
            units.append(direct("quick_modes.pre", q, "part=all nosims=1", 900, 60))
            for i in range(QUICK_K):
                units.append(direct(f"quick_modes.shard{i}", q, f"part=sims shard={i}/{QUICK_K}", 1800,
                                    wall(name) / QUICK_K, "part", "quick_modes", r"^SHARD [0-9]+/[0-9]+ played", 1))
            merges.append(direct("quick_modes.merge", q, "part=sims rows={rows}", 900, 30, group="quick_modes"))
        elif name == "cart_sim":
            c = "tests/ci/cart_shard.gd"
            for i in range(CART_K):
                units.append(direct(f"cart_sim.shard{i}", c, f"shard={i}/{CART_K} jobs=2", 1800,
                                    wall(name) / CART_K, "part", "cart_sim", r"^SHARD [0-9]+/[0-9]+ played", 1))
            merges.append(direct("cart_sim.merge", c, "rows={rows} jobs=24", 900, 40, group="cart_sim"))
        elif name == "escort_sim":
            s = "tests/suites/escort_sim.gd"
            for k in range(1, ESCORT_N + 1, ESCORT_PER):
                units.append(direct(f"escort_sim.part{k}", s, f"from={k} sims={ESCORT_PER}", 1800,
                                    wall(name) / ESCORT_N * ESCORT_PER, "part", "escort_sim", r"^MATCH \{", ESCORT_PER))
            merges.append(direct("escort_sim.judge", s, "judge={rows_list}", 300, 5, group="escort_sim"))
        elif name in PARTS:
            script = PART_SCRIPT.get(name, f"tests/suites/{name}.gd")
            for i, a in enumerate(PARTS[name]):
                units.append(direct(f"{name}.part{i}", script, a, max(tmo, 1800), wall(name) / len(PARTS[name])))
        elif args or name in DIRECT:
            script = "tests/acceptance.gd" if name == "acceptance" else f"tests/suites/{name}.gd"
            units.append(direct(log, script, args, tmo, wall(log)))
        else:
            pack.append(name)
    for b in pack_bins(sorted(set(pack), key=lambda s: (-wall(s), s))):  # name breaks a tie: the same bins in every process
        units.append({"id": "pack." + (b[0] if len(b) == 1 else f"{b[0]}+{len(b) - 1}"), "kind": "pack",
                      "only": ",".join(b), "est": round(pack_est(b))})
    tbins: list[list[tuple]] = []  # serial in run_all.sh (-j 1): a bin's walls add up
    for n, l in sorted(timing, key=lambda t: -wall(t[1])):
        b = next((b for b in tbins if sum(wall(x) for _, x in b) + wall(l) <= RUN_BUDGET_S), None)
        (b.append((n, l)) if b is not None else tbins.append([(n, l)]))
    timing_jobs = [{"id": f"timing{i}", "kind": "pack", "only": ",".join(sorted({n for n, _ in b})),
                    "est": round(sum(wall(x) for _, x in b))} for i, b in enumerate(tbins)]
    for t in [u for u in units if u.get("est", 0) > RUN_BUDGET_S]:
        print(f"plan: {t['id']} is estimated at {t['est']} s, over the {RUN_BUDGET_S:.0f} s budget", file=sys.stderr)
    return {"units": units, "merges": merges, "timing": timing_jobs, "skipped": skipped}


def pack_est(b: list[str]) -> float:
    return max(max(wall(s) for s in b), sum(wall(s) for s in b) / PACK_J) + 15.0  # + the scratch copy


def pack_bins(names: list[str]) -> list[list[str]]:
    bins: list[list[str]] = []
    for s in names:  # first fit, longest first
        for b in bins:
            if pack_est(b + [s]) <= RUN_BUDGET_S:
                b.append(s)
                break
        else:
            bins.append([s])
    return bins


def makespan(times: list[float], runners: int) -> float:
    free = [0.0] * runners
    for t in sorted(times, reverse=True):  # longest first onto the runner that frees first
        i = free.index(min(free))
        free[i] += t
    return max(free) if times else 0.0


def estimate(p: dict) -> str:
    s1 = [SETUP_S + u["est"] for u in p["units"] + p["timing"]]  # the timing jobs take runners too
    s2 = [SETUP_S + m["est"] for m in p["merges"]]
    plan_s = 45.0
    wall_s = plan_s + makespan(s1, RUNNERS) + (max(s2) if s2 else 0.0)
    out = [f"stage 1: {len(s1)} jobs, longest {max(s1) / 60:.1f} min, runner time {sum(s1) / 60:.0f} min",
           f"stage 2: {len(s2)} merge jobs, longest {(max(s2) if s2 else 0) / 60:.1f} min",
           f"expected wall at {RUNNERS} concurrent runners: {wall_s / 60:.0f} min (plan {plan_s:.0f} s + stage 1 + stage 2)"]
    for t in p["timing"]:
        out.append(f"{t['id']} (report only, in stage 1): {t['only']}, {(SETUP_S + t['est']) / 60:.1f} min")
    out += [f"not run: {k}: {v}" for k, v in sorted(p["skipped"].items())]
    return "\n".join(out)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--set", choices=["quick", "full"], default="quick")
    ap.add_argument("--only", default="", help="suites, comma separated: run_all.sh --only's meaning")
    ap.add_argument("--no-assets", action="store_true", help="a run without the private asset files")
    ap.add_argument("--out-dir", help="write units.json, merges.json and timing.json here")
    ap.add_argument("--estimate", action="store_true", help="print the jobs and the expected wall time")
    a = ap.parse_args()
    p = plan(joblines(a.set == "full", a.only.strip()), a.no_assets)
    if a.out_dir:
        d = Path(a.out_dir)
        d.mkdir(parents=True, exist_ok=True)
        (d / "units.json").write_text(json.dumps(p["units"]))
        (d / "merges.json").write_text(json.dumps(p["merges"]))
        (d / "timing.json").write_text(json.dumps(p["timing"]))
    if a.estimate:
        for u in p["units"] + p["merges"]:
            what = u.get("only") or f"{u['script']} -- {u['args']}"
            print(f"{u['id']:26} {u['kind']:6} {u.get('role', 'judge'):5} {u['est']:5} s  {what}")
        print(estimate(p))
    elif not a.out_dir:
        print(json.dumps(p, indent=1))


if __name__ == "__main__":
    main()
