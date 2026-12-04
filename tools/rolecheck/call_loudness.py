#!/usr/bin/env python3
"""Lane moments: each call's peak and loudness against the kill sound. Main's ruling M-15 (2026-12-02, it moves
the BRIEF's "the kill sound stays the clearest event"): a call is >= MARGIN dB over a kill sound at the same distance. Reads the files with ffmpeg (volumedetect: peak and mean level in dBFS; the top 0.4 s window, at every sample, is
the loudest stretch, the measure next to a 0.4 s kill sound) and adds the level each is played at, read from the
code (MomentBanner.CALL_DB, KillMarker.SOUND_DB). Run from the lane root:
    python3 tools/rolecheck/call_loudness.py
Exit 1 when a call file is missing (the base), when a call as played is less than MARGIN dB over the kill sound in
its peak or its loudest 0.4 s, or when a call as played clips (peak above CLIP dBFS).
    python3 tools/rolecheck/call_loudness.py DIR   reads the call files from DIR (a saved older set)"""
import math, re, subprocess, sys, os

WINDOW = 0.4
MARGIN = 2.0
CLIP = -0.5
QS = ["boarding_party", "pepper_pot", "blazing_barrel", "flare"]

def const(path, name):
    m = re.search(r"const %s\s*(?::\s*float)?\s*:?=\s*(-?[0-9.]+)" % name, open(path).read()) if os.path.exists(path) else None
    return float(m.group(1)) if m else None

def detect(path, extra=""):
    out = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", path, "-af", extra + "volumedetect", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    peak = re.search(r"max_volume: (-?[0-9.]+) dB", out); mean = re.search(r"mean_volume: (-?[0-9.]+) dB", out)
    dur = re.search(r"Duration: (\d+):(\d+):([0-9.]+)", out)
    secs = int(dur.group(1)) * 3600 + int(dur.group(2)) * 60 + float(dur.group(3)) if dur else 0.0
    return float(peak.group(1)), float(mean.group(1)), secs

def loudest(path, secs):
    """The highest mean level (RMS, dBFS) of any WINDOW of the file, every sample a start (decoded with ffmpeg)"""
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", path, "-f", "s16le", "-ac", "1", "-"], capture_output=True).stdout
    x = [v / 32768.0 for v in memoryview(raw).cast("h")]
    rate = len(x) / secs
    w = int(WINDOW * rate)
    acc, best = 0.0, 0.0
    sq = [v * v for v in x]
    for i, v in enumerate(sq):
        acc += v
        if i >= w:
            acc -= sq[i - w]
        if i >= w - 1:
            best = max(best, acc / w)
    return 10 * math.log10(best) if best > 0 else -99.0

def row(name, path, db):
    peak, mean, secs = detect(path)
    top = loudest(path, secs) if secs > WINDOW else mean
    print("  %-34s %5.2f s  file peak %6.1f  mean %6.1f  loudest %.1f s %6.1f dBFS | played at %+.0f dB: peak %6.1f  loudest %6.1f"
          % (name, secs, peak, mean, WINDOW, top, db, peak + db, top + db))
    return peak + db, top + db

def main():
    call_db = const("scripts/roles/kit/moment_banner.gd", "CALL_DB")
    kill_db = const("scripts/kill_marker.gd", "SOUND_DB")
    folder = sys.argv[1] if len(sys.argv) > 1 else "assets/audio/kits"
    files = [os.path.join(folder, "call_%s_%s.ogg" % (q, side)) for q in QS for side in ("own", "foe")]
    missing = [f for f in files if not os.path.exists(f)]
    if missing or call_db is None:
        print("FAIL sound: %d of %d call files missing (first: %s), CALL_DB %s" % (len(missing), len(files), missing[0] if missing else "-", call_db))
        return 1
    print("### call sounds against the kill sound (CALL_DB %+.0f, kill SOUND_DB %+.0f)" % (call_db, kill_db))
    kp, kl = row("kill_ko.wav (the kill sound)", "assets/audio/kill_ko.wav", kill_db)
    low_p, low_l, top_p, who_p, who_l = 99.0, 99.0, -99.0, "", ""
    for f in files:
        p, l = row(os.path.basename(f), f, call_db)
        if p < low_p: low_p, who_p = p, os.path.basename(f)
        if l < low_l: low_l, who_l = l, os.path.basename(f)
        top_p = max(top_p, p)
    if os.path.exists("assets/audio/kits/q_ready.ogg"):
        row("q_ready.ogg (own Q full, UI)", "assets/audio/kits/q_ready.ogg", const("scripts/roles/kit/moment_banner.gd", "READY_DB") or call_db)
    ok = low_p - kp >= MARGIN and low_l - kl >= MARGIN and top_p <= CLIP
    print("%s sound (M-15, >= %.1f dB over the kill sound): as played, the lowest call peak is %.1f dB (%s), %+.1f dB against the kill sound's %.1f; "
          "the quietest call's loudest %.1f s is %.1f dB (%s), %+.1f dB against the kill sound's %.1f; the highest call peak %.1f (clip bar %.1f)"
          % ("PASS" if ok else "FAIL", MARGIN, low_p, who_p, low_p - kp, kp, WINDOW, low_l, who_l, low_l - kl, kl, top_p, CLIP))
    return 0 if ok else 1

sys.exit(main())
