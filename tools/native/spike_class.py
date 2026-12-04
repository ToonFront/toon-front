#!/usr/bin/env python3
"""Lane native: classify the frames above a row's p95 as CPU, GPU or STALL, and give the verdict of the spike study.

  spike_class.py FILE.json [FILE2.json ...]            per file and row: spike classes, spike times, period
  spike_class.py --verdict a_r1.json b_r1.json c_r1.json a_r2.json ...   the verdict rules over conditions a (base),
        b (scale 0.5), c (long row) and repeats r1..r3; the condition and repeat come from the file name <cond>_r<n>.json

The JSON is the out= file of tools/native/native_frame_time.gd trace=1: row["trace"] entries
[t_s, dt, gpu, cpu_render, script, physics, other] ms (see the Probe comment in the .gd).

RULES (fixed 2026-12-04 before the GPU window run; do not change after seeing data):
  spike frame  dt > the row's own p95 of dt (nearest rank, as the tool's percentile)
  class        GPU   if gpu_ms >= 0.8 dt;  CPU if script + physics + cpu_render >= 0.8 dt;  both -> the larger share;  else STALL
  CPU verdict    >= 60 % of spike frames CPU in >= 2 of 3 repeats of condition a, AND the mean CPU share at b has not fallen by
                 more than 10 percentage points against a
  GPU verdict    >= 60 % GPU in >= 2 of 3 repeats of a, AND the mean p95 at b <= 0.9 x the mean p95 at a (it drops by 10 % or more)
  STALL verdict  >= 60 % STALL in >= 2 of 3 repeats of a  (driver, present, compositor or OS: one repeat outside the nested mutter
                 only with design note)
  otherwise      MIXED
  WARMUP flag    >= 80 % of the spike frames of condition c (above the c row's p95) lie in its first 2 s in >= 2 of 3 repeats:
                 a shader or pipeline cache cost, not a steady one
  PERIOD         spike events (spike frames closer than 50 ms are one event) with >= 8 events and >= 50 % of consecutive gaps within
                 10 % of the median gap: a timer, a GC or a physics tick of that period
"""
import json, os, re, sys, statistics

SHARE = 0.60
DROP_CPU_PP = 0.10
DROP_P95 = 0.90
WARM_S = 2.0
WARM_SHARE = 0.80
FRAC = 0.8
MIN_EVENTS = 8


def pct(sorted_vals, q):
    if not sorted_vals:
        return 0.0
    i = min(len(sorted_vals) - 1, max(0, int(round(q * (len(sorted_vals) - 1)))))
    return sorted_vals[i]


def classify(entry):
    t, dt, gpu, cr, scr, phy, oth = entry
    g = gpu / dt if dt > 0 else 0
    c = (scr + phy + cr) / dt if dt > 0 else 0
    gg, cc = g >= FRAC, c >= FRAC
    if gg and cc:
        return "GPU" if g >= c else "CPU"
    if gg:
        return "GPU"
    if cc:
        return "CPU"
    return "STALL"


def events(times, gap=0.05):
    ev = []
    for t in sorted(times):
        if not ev or t - ev[-1][-1] > gap:
            ev.append([t])
        else:
            ev[-1].append(t)
    return [e[0] for e in ev]


def period(times):
    ev = events(times)
    if len(ev) < MIN_EVENTS:
        return None, len(ev)
    gaps = [b - a for a, b in zip(ev, ev[1:])]
    med = statistics.median(gaps)
    near = sum(1 for g in gaps if abs(g - med) <= 0.10 * med)
    return (med, near / len(gaps)) if near / len(gaps) >= 0.5 else None, len(ev)


def analyse(row):
    tr = row["trace"]
    dts = sorted(e[1] for e in tr)
    p95 = pct(dts, 0.95)
    sp = [e for e in tr if e[1] > p95]
    cls = {"CPU": 0, "GPU": 0, "STALL": 0}
    for e in sp:
        cls[classify(e)] += 1
    n = max(1, len(sp))
    per, nev = period([e[0] for e in sp])
    return {
        "label": row["label"], "frames": len(tr), "p50": pct(dts, 0.5), "p95": p95, "spikes": len(sp),
        "share": {k: v / n for k, v in cls.items()}, "events": nev, "period": per,
        "early": sum(1 for e in sp if e[0] < WARM_S) / n, "dur": tr[-1][0] if tr else 0.0,
        "times": [e[0] for e in sp], "sclk": (row.get("sclk_before", ""), row.get("sclk_after", "")),
        "adapter": row.get("adapter", ""), "scale": row.get("render_scale"),
    }


def show(path):
    print("== %s" % path)
    for row in json.load(open(path)):
        if "trace" not in row:
            continue
        a = analyse(row)
        sh = a["share"]
        print("  %-20s n=%d p50 %.2f p95 %.2f  spikes %d  CPU %.0f%% GPU %.0f%% STALL %.0f%%  early(<2s) %.0f%%  scale %s" % (
            a["label"], a["frames"], a["p50"], a["p95"], a["spikes"], 100 * sh["CPU"], 100 * sh["GPU"], 100 * sh["STALL"], 100 * a["early"], a["scale"]))
        if a["period"]:
            print("    PERIOD %.3f s (%.0f %% of the %d event gaps)" % (a["period"][0], 100 * a["period"][1], a["events"]))
        else:
            print("    no period (%d events)" % a["events"])
        print("    spike times (s): %s%s  sclk %s -> %s" % (", ".join("%.2f" % t for t in a["times"][:24]), " ..." if len(a["times"]) > 24 else "", a["sclk"][0], a["sclk"][1]))


def verdict(paths):
    groups = {}   # (label, cond) -> [analysis]
    for p in paths:
        m = re.match(r"([a-c])_r(\d+)", os.path.basename(p))
        if not m:
            sys.exit("file name must start <cond>_r<n>: " + p)
        for row in json.load(open(p)):
            if "trace" in row:
                groups.setdefault((row["label"], m.group(1)), []).append(analyse(row))
    labels = sorted({k[0] for k in groups})
    for lab in labels:
        A, B, C = (groups.get((lab, c), []) for c in "abc")
        print("=== %s  (repeats: a %d, b %d, c %d)" % (lab, len(A), len(B), len(C)))
        for c, G in (("a", A), ("b", B), ("c", C)):
            for i, a in enumerate(G, 1):
                sh = a["share"]
                print("  %s r%d p50 %.2f p95 %.2f spikes %d  CPU %.0f%% GPU %.0f%% STALL %.0f%%  early %.0f%%  period %s  sclk %s -> %s" % (
                    c, i, a["p50"], a["p95"], a["spikes"], 100 * sh["CPU"], 100 * sh["GPU"], 100 * sh["STALL"], 100 * a["early"],
                    "%.3fs" % a["period"][0] if a["period"] else "none", a["sclk"][0], a["sclk"][1]))
        need = 2
        v = "MIXED"
        why = []
        for k, name in (("CPU", "CPU"), ("GPU", "GPU"), ("STALL", "STALL")):
            hits = sum(1 for a in A if a["share"][k] >= SHARE)
            if hits >= need:
                if k == "CPU":
                    if B:
                        ma = statistics.mean(a["share"]["CPU"] for a in A)
                        mb = statistics.mean(a["share"]["CPU"] for a in B)
                        ok = mb >= ma - DROP_CPU_PP
                        why.append("CPU share a %.0f%% -> b %.0f%% (%s)" % (100 * ma, 100 * mb, "holds" if ok else "FALLS"))
                    else:
                        ok = False
                        why.append("no b repeats: CPU not confirmed")
                    if ok:
                        v = "CPU"
                elif k == "GPU":
                    if B:
                        pa = statistics.mean(a["p95"] for a in A)
                        pb = statistics.mean(a["p95"] for a in B)
                        ok = pb <= DROP_P95 * pa
                        why.append("p95 a %.2f -> b %.2f (%s)" % (pa, pb, "drops" if ok else "does not drop"))
                    else:
                        ok = False
                    if ok:
                        v = "GPU"
                else:
                    v = "STALL (driver/OS/present)"
                if v != "MIXED":
                    break
        warm = sum(1 for a in C if a["early"] >= WARM_SHARE)
        flag = ""
        if C and warm >= need:
            flag = "; WARMUP (spikes in the first 2 s of the long row in %d of %d repeats)" % (warm, len(C))
        pers = [a["period"][0] for a in A + C if a["period"]]
        pflag = "; PERIOD %s s" % ", ".join("%.3f" % p for p in pers) if pers else "; no period"
        print("  VERDICT %s: %s%s%s%s" % (lab, v, flag, pflag, ("  [" + "; ".join(why) + "]") if why else ""))


def selftest():
    """Synthetic rows through the verdict rules (the GPU path has no headless plant). Exit code = failed cases."""
    import tempfile, random
    random.seed(1)

    def row(kind, p95_scale=1.0, n=600, label="x/y"):
        tr = []
        for i in range(n):
            t = i * 0.01
            dt, gpu, cr, scr, phy = 6.0, 2.0, 1.0, 2.0, 0.0
            if i % 12 == 0:   # 8 % of the frames, jittered: the row's p95 sits inside the spikes, the top 5 % are above it
                dt = (25.0 + (i % 7)) * p95_scale
                if kind == "GPU":
                    gpu = dt * 0.9
                elif kind == "CPU":
                    scr = dt * 0.9
                else:
                    gpu, scr, cr = 2.0, 2.0, 1.0
            tr.append([t, dt, gpu, cr, scr, phy, max(0.0, dt - scr - phy)])
        return {"label": label, "trace": tr, "sclk_before": "", "sclk_after": ""}

    cases = [
        ("GPU, p95 drops at b", [("a", row("GPU")) for _ in range(3)] + [("b", row("GPU", 0.5))], "GPU"),
        ("GPU class, p95 does NOT drop at b", [("a", row("GPU")) for _ in range(3)] + [("b", row("GPU", 1.0))], "MIXED"),
        ("CPU holds at b", [("a", row("CPU")) for _ in range(3)] + [("b", row("CPU", 0.9))], "CPU"),
        ("CPU share falls at b (b spikes are GPU)", [("a", row("CPU")) for _ in range(3)] + [("b", row("GPU", 0.9))], "MIXED"),
        ("STALL", [("a", row("STALL")) for _ in range(3)] + [("b", row("STALL"))], "STALL"),
        ("only 1 of 3 repeats CPU", [("a", row("CPU")), ("a", row("STALL")), ("a", row("GPU")), ("b", row("CPU"))], "MIXED"),
    ]
    bad = 0
    for name, items, want in cases:
        d = tempfile.mkdtemp()
        paths = []
        for i, (c, r) in enumerate(items):
            f = os.path.join(d, "%s_r%d.json" % (c, i + 1))
            json.dump([r], open(f, "w"))
            paths.append(f)
        import io, contextlib
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            verdict(paths)
        got = re.search(r"VERDICT \S+: (\w+)", buf.getvalue()).group(1)
        ok = got == want
        bad += 0 if ok else 1
        print("%s selftest %-42s want %-6s got %s" % ("PASS" if ok else "FAIL", name, want, got))
    print("RESULT spike_class selftest fail=%d" % bad)
    sys.exit(bad)


if __name__ == "__main__":
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        sys.exit(2)
    if args[0] == "--selftest":
        selftest()
    if args[0] == "--verdict":
        verdict(args[1:])
    else:
        for p in args:
            show(p)
