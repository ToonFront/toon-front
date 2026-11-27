#!/usr/bin/env python3
"""Render the commander lines to audio: Google Cloud TTS, Chirp 3 HD voices (a placeholder until D8's real voices).

Idempotent. The clip list comes from the game itself (tools/voices/manifest.gd runs VoiceAudio.all_clips over the
bank), so this tool never re-implements the line engine: every clip is {speaker, voice, rate, text, hash, path}, the
hash is of (voice, rate, text), and a clip whose file exists is never rendered again. Re-run it after every merge that
changes the bank or data/commander/voices.tres; it renders only what is new and prunes what no line uses any more.

    python3 tools/voices/render.py plan              # what is missing, and its character cost (no network)
    python3 tools/voices/render.py render            # render the missing clips (refuses past the budget)
    python3 tools/voices/render.py prune             # delete clips no bank line uses any more
    python3 tools/voices/render.py provenance        # rewrite the clips' rows in assets/PROVENANCE.csv (render does it too)
    python3 tools/voices/render.py reprocess         # redo the ffmpeg step from the raw cache (no network)
    python3 tools/voices/render.py measure <file>... # loudness and end silence, as the check measures them
    python3 tools/voices/render.py candidates        # the voice audition in .runs/candidates/

The key: a Google Cloud API key with Text-to-Speech enabled, in the environment variable GCP_TTS_API_KEY and nowhere
else (never read from a file, never printed, logged or written). For example:
    GCP_TTS_API_KEY=<your key> python3 tools/voices/render.py render

Budget: every call appends "<utc time>\t<voice>\t<characters>\t<hash>\t<purpose>" to .runs/tts_chars.log, and a run
whose characters would take that log past --budget (100,000) is refused before the first call.

Provenance: assets/PROVENANCE.csv needs one row per asset file (tests/suites/provenance.gd), so render and prune
rewrite the block of rows under assets/audio/commander/: one per clip on disk, the voice set and the clip's text in its
notes. Every other row of the file is left byte for byte.

Post-processing (ffmpeg): trim leading and trailing silence (below -50 dBFS, KEEP_S kept), set the loudness to
TARGET_LUFS with a plain gain (true peak held under PEAK_DBFS by a limiter), mono OGG Vorbis (ENCODE: the size budget).
Loudness of a clip = BS.1770 integrated loudness (ffmpeg ebur128) of the clip looped to at least 4 s, so that a clip
shorter than one 400 ms gating block still has a value; tests/suites/commander_audio.gd measures it the same way.
"""
from __future__ import annotations

import argparse
import csv
import io
import base64
import datetime as dt
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNS = ROOT / ".runs"
AUDIO_DIR = ROOT / "assets" / "audio" / "commander"
CHAR_LOG = RUNS / "tts_chars.log"
RAW_DIR = RUNS / "tts_raw" # the service's own WAVs: reprocessing never costs characters
MANIFEST = RUNS / "voices_manifest.json"
API = "https://texttospeech.googleapis.com/v1/text:synthesize"

BUDGET = 100_000
## Sony ASWG-R001 and EBU R128 s2 put portable / web games at -18 LUFS (consoles -23); the game ships to the web
TARGET_LUFS = -18.0
PEAK_DBFS = -1.5
TRIM_DB = -50
KEEP_S = 0.04
LOOP_TO_S = 4.0
## The web budget (Main 23:18; tests/suites/commander_audio.gd part size: 7.0 MiB for every clip together). Each file
## carries ~3.4 kB of Vorbis headers (1.7 MiB over 515 clips), and q 0 is libvorbis's smallest VBR step (q -1 comes out
## larger). Measured over the 515 clips: 24 kHz q 0 7.67 MiB and 22.05 kHz q 0 7.74 MiB (over; -b:a 24k at 24 kHz is
## q 0 again); 16 kHz q 0 6.47 MiB (in, about 24 kbps of speech), q 0.5 6.80, q 1 7.21; 16 kHz -b:a 16k 5.18 MiB (the next
## step down, for when merged lines outgrow the budget). So the levelled 24 kHz signal is encoded at OUT_HZ (16 kHz keeps
## speech up to 8 kHz, a wideband voice) and q VORBIS_Q.
OUT_HZ = 16000
VORBIS_Q = "0"
ENCODE = ["-ac", "1", "-ar", str(OUT_HZ), "-c:a", "libvorbis", "-q:a", VORBIS_Q, "-map_metadata", "-1", "-fflags", "+bitexact"]
RATE_HZ = 24000 # Chirp 3 HD's native rate: trim and level at it; only the encode resamples (OUT_HZ)
PROVENANCE = ROOT / "assets" / "PROVENANCE.csv"
PROV_PREFIX = "assets/audio/commander/"


# ---- budget ---------------------------------------------------------------------------------------------------------

def chars_used() -> int:
    if not CHAR_LOG.exists():
        return 0
    total = 0
    for row in CHAR_LOG.read_text().splitlines():
        parts = row.split("\t")
        if len(parts) >= 3 and parts[2].isdigit():
            total += int(parts[2])
    return total


def log_call(voice: str, chars: int, key_hash: str, purpose: str) -> None:
    RUNS.mkdir(exist_ok=True)
    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    with CHAR_LOG.open("a") as f:
        f.write(f"{stamp}\t{voice}\t{chars}\t{key_hash}\t{purpose}\n")


def check_budget(planned: int, budget: int) -> None:
    used = chars_used()
    if used + planned > budget:
        sys.exit(f"refused: {planned} characters planned, {used} used, budget {budget} (would end at {used + planned})")


# ---- the service ----------------------------------------------------------------------------------------------------

def synthesize(text: str, voice: str, rate: float) -> bytes:
    """One call, LINEAR16 (a WAV with its header): lossless into the ffmpeg step"""
    key = os.environ.get("GCP_TTS_API_KEY", "").strip()
    if not key:
        sys.exit("render.py: the environment variable GCP_TTS_API_KEY is not set. It needs a Google Cloud API key with "
                 "Text-to-Speech enabled: GCP_TTS_API_KEY=<key> python3 tools/voices/render.py render")
    body = {
        "input": {"text": text},
        "voice": {"languageCode": "-".join(voice.split("-")[:2]), "name": voice},
        "audioConfig": {"audioEncoding": "LINEAR16", "speakingRate": rate},
    }
    req = urllib.request.Request(API, data=json.dumps(body).encode(), method="POST",
                                 headers={"X-Goog-Api-Key": key, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            data = json.load(r)
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"TTS {e.code}: {e.read()[:300].decode(errors='replace')}") from None
    audio = data.get("audioContent")
    if not audio:
        raise RuntimeError("TTS: no audioContent")
    return base64.b64decode(audio)


# ---- ffmpeg ---------------------------------------------------------------------------------------------------------

def _ff(args: list[str]) -> str:
    r = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError("ffmpeg failed: " + r.stderr[-400:])
    return r.stderr


def duration(path: Path) -> float:
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
                       capture_output=True, text=True)
    return float(r.stdout.strip() or 0.0)


def loudness(path: Path) -> tuple[float, float]:
    """(integrated LUFS of the clip looped to LOOP_TO_S, true peak dBFS)"""
    loops = max(0, math.ceil(LOOP_TO_S / max(duration(path), 0.01)) - 1)
    err = _ff(["-stream_loop", str(loops), "-i", str(path), "-af", "ebur128=peak=true", "-f", "null", "-"])
    summary = err[err.rfind("Summary:"):]
    i = re.search(r"I:\s+(-?[\d.]+|-inf) LUFS", summary)
    p = re.search(r"Peak:\s+(-?[\d.]+|-inf) dBFS", summary)
    return (float(i.group(1)) if i else -math.inf, float(p.group(1)) if p else -math.inf)


def end_silence(path: Path) -> tuple[float, float]:
    """(leading, trailing) silence in seconds below TRIM_DB, as silencedetect sees it (0 when under 0.05 s)"""
    total = duration(path)
    err = _ff(["-i", str(path), "-af", f"silencedetect=noise={TRIM_DB}dB:d=0.05", "-f", "null", "-"])
    starts = [float(x) for x in re.findall(r"silence_start: (-?[\d.]+)", err)]
    ends = [float(x) for x in re.findall(r"silence_end: (-?[\d.]+)", err)]
    lead = ends[0] if starts and starts[0] <= 0.01 and ends else 0.0
    trail = 0.0
    if starts and (len(ends) < len(starts) or ends[-1] >= total - 0.01):
        trail = total - starts[-1]
    return lead, trail


def process(raw: Path, out: Path) -> dict:
    """raw service WAV -> trimmed, loudness-set, mono OGG Vorbis. Returns its measured numbers."""
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=RUNS) as tmp:
        trimmed = Path(tmp) / "trim.wav"
        levelled = Path(tmp) / "level.wav"
        trim = (f"silenceremove=start_periods=1:start_threshold={TRIM_DB}dB:start_silence={KEEP_S}:detection=peak")
        both_ends = f"{trim},areverse,{trim},areverse"
        _ff(["-y", "-i", str(raw), "-af", both_ends, "-ac", "1", "-ar", str(RATE_HZ), str(trimmed)])
        gain = TARGET_LUFS - loudness(trimmed)[0]
        limit = 10 ** (PEAK_DBFS / 20.0)
        for _ in range(4):
            # trim again after the gain: a breath at -45 dBFS before a cut of the gain is silence after it (the first
            # render had 0.54 s of lead silence that way)
            _ff(["-y", "-i", str(trimmed), "-af", f"volume={gain:.2f}dB,alimiter=limit={limit:.4f}:level=false:attack=2:release=40,{both_ends}",
                 "-ac", "1", "-ar", str(RATE_HZ), str(levelled)])
            _ff(["-y", "-i", str(levelled), *ENCODE, str(out)])
            lufs, peak = loudness(out)
            if abs(lufs - TARGET_LUFS) <= 0.4:
                break
            gain += TARGET_LUFS - lufs
    lead, trail = end_silence(out)
    return {"lufs": lufs, "peak": peak, "lead": lead, "trail": trail, "seconds": duration(out)}


# ---- the clip list --------------------------------------------------------------------------------------------------

def key_hash(voice: str, rate: float, text: str) -> str:
    return hashlib.sha256(f"{voice}@{rate:.2f}|{text}".encode()).hexdigest()[:16]


def load_manifest(cached: bool) -> list[dict]:
    if not cached or not MANIFEST.exists():
        RUNS.mkdir(exist_ok=True)
        godot = os.environ.get("GODOT", "godot")
        r = subprocess.run([godot, "--headless", "--path", str(ROOT), "--script", "res://tools/voices/manifest.gd", "--",
                            f"out={MANIFEST}"], capture_output=True, text=True, timeout=600)
        if r.returncode != 0 or not MANIFEST.exists():
            sys.exit("manifest.gd failed (is the project imported?):\n" + (r.stdout + r.stderr)[-800:])
    clips = json.loads(MANIFEST.read_text())["clips"]
    for c in clips: # the game's hash and this tool's must agree, or the check and the files drift apart
        if key_hash(c["voice"], float(c["rate"]), c["text"]) != c["hash"]:
            sys.exit(f"hash mismatch for {c['speaker']}: {c['text']!r} (game {c['hash']})")
    return clips


def out_path(c: dict) -> Path:
    return AUDIO_DIR / c["speaker"] / f"{c['hash']}.ogg"


def raw_path(c: dict) -> Path:
    return RAW_DIR / c["speaker"] / f"{c['hash']}.wav"


def plan(clips: list[dict]) -> tuple[list[dict], list[dict], int]:
    """(missing clips, the ones of them the service must make, their characters)"""
    missing = [c for c in clips if not out_path(c).exists()]
    calls = [c for c in missing if not raw_path(c).exists()]
    return missing, calls, sum(len(c["text"]) for c in calls)


def orphans(clips: list[dict]) -> list[Path]:
    wanted = {out_path(c) for c in clips}
    return sorted(p for p in AUDIO_DIR.glob("*/*.ogg") if p not in wanted)


def cmd_plan(a) -> None:
    clips = load_manifest(a.cached)
    missing, calls, chars = plan(clips)
    whole = sum(len(c["text"]) for c in clips)
    print(f"{len(clips)} clips ({whole} characters in all), {len(missing)} missing, {len(calls)} need the service: "
          f"{chars} characters; used {chars_used()} of {a.budget}; {len(orphans(clips))} orphans")
    for c in calls[: a.show]:
        print(f"  {c['speaker']:10} {c['hash']} {c['text']}")


def cmd_render(a) -> None:
    clips = load_manifest(a.cached)
    missing, calls, chars = plan(clips)
    check_budget(chars, a.budget)
    worst = {"lufs": 0.0, "lead": 0.0, "trail": 0.0}
    for n, c in enumerate(missing, 1):
        raw = raw_path(c)
        if not raw.exists():
            audio = synthesize(c["text"], c["voice"], float(c["rate"]))
            log_call(c["voice"], len(c["text"]), c["hash"], "bank")
            raw.parent.mkdir(parents=True, exist_ok=True)
            raw.write_bytes(audio)
        m = process(raw, out_path(c))
        worst = {"lufs": max(worst["lufs"], abs(m["lufs"] - TARGET_LUFS)), "lead": max(worst["lead"], m["lead"]),
                 "trail": max(worst["trail"], m["trail"])}
        if n % 25 == 0 or n == len(missing):
            print(f"{n}/{len(missing)} done; worst so far: {worst['lufs']:.2f} LU off, lead {worst['lead']:.2f} s, "
                  f"trail {worst['trail']:.2f} s", flush=True)
    if a.prune:
        cmd_prune(a, clips) # writes the provenance rows too
    else:
        cmd_provenance(a, clips)
    print(f"characters used: {chars_used()} of {a.budget}")


def cmd_prune(a, clips: list[dict] | None = None) -> None:
    clips = clips if clips is not None else load_manifest(a.cached)
    gone = orphans(clips)
    for p in gone:
        p.unlink()
        imported = p.with_name(p.name + ".import")
        if imported.exists():
            imported.unlink()
    print(f"pruned {len(gone)} clips no bank line uses")
    cmd_provenance(a, clips)


def write_provenance(clips: list[dict]) -> int:
    """Rewrite the rows of the clips (PROV_PREFIX): one per clip file on disk; every other line stays as it is."""
    lines = PROVENANCE.read_text().splitlines()
    added = {}
    for row in csv.reader(l for l in lines[1:] if l.startswith(PROV_PREFIX)):
        added[row[0]] = row[6]
    keep = [l for l in lines if not l.startswith(PROV_PREFIX)]
    today = dt.date.today().isoformat() + " feature voices"
    buf = io.StringIO()
    w = csv.writer(buf, lineterminator="\n")
    rows = 0
    for c in sorted(clips, key=lambda c: (c["speaker"], c["hash"])):
        rel = f"{PROV_PREFIX}{c['speaker']}/{c['hash']}.ogg"
        if not out_path(c).exists():
            continue
        w.writerow([rel, "no", "other", "commander voice line", "tools/voices/render.py",
                    "Google Cloud TTS output under the Google Cloud terms", added.get(rel, today),
                    f"generated placeholder until the D8 real voices; voice {c['voice']} (data/commander/voices.tres); "
                    f"says: {c['text']}"])
        rows += 1
    PROVENANCE.write_text("\n".join(keep) + "\n" + buf.getvalue())
    return rows


def cmd_provenance(a, clips: list[dict] | None = None) -> None:
    clips = clips if clips is not None else load_manifest(a.cached)
    print(f"provenance: {write_provenance(clips)} clip rows in {PROVENANCE.relative_to(ROOT)}")


def cmd_reprocess(a) -> None:
    clips = load_manifest(a.cached)
    todo = [c for c in clips if raw_path(c).exists()]
    worst = {"lufs": 0.0, "lead": 0.0, "trail": 0.0}
    with ThreadPoolExecutor(max_workers=max(1, a.jobs)) as pool: # each clip is a few ffmpeg runs: threads suffice
        for m in pool.map(lambda c: process(raw_path(c), out_path(c)), todo):
            worst = {"lufs": max(worst["lufs"], abs(m["lufs"] - TARGET_LUFS)), "lead": max(worst["lead"], m["lead"]),
                     "trail": max(worst["trail"], m["trail"])}
    done = len(todo)
    print(f"reprocessed {done} of {len(clips)} clips from the raw cache; worst {worst['lufs']:.2f} LU off, "
          f"lead {worst['lead']:.2f} s, trail {worst['trail']:.2f} s")


def cmd_measure(a) -> None:
    for f in a.files:
        lufs, peak = loudness(Path(f))
        lead, trail = end_silence(Path(f))
        print(f"{f}: {lufs:.2f} LUFS, peak {peak:.2f} dBFS, lead {lead:.3f} s, trail {trail:.3f} s, {duration(Path(f)):.2f} s")


# ---- the audition ---------------------------------------------------------------------------------------------------

## speaker -> (candidates with the published voice description, the 3 lines). The descriptions are the ones Google
## gives these voice names (the Gemini TTS voice list; Chirp 3 HD uses the same 30 names).
CANDIDATES = {
    "puddifoot": (
        [("en-GB-Chirp3-HD-Algenib", "Gravelly"), ("en-GB-Chirp3-HD-Sadaltager", "Knowledgeable"),
         ("en-GB-Chirp3-HD-Orus", "Firm")],
        ["Commodore Puddifoot, from the flagship bath! By the book, Marines: take the flags!",
         "Lighthouse Hill is ours! Splendid! Somebody fetch my rubber duck!",
         "They hold 2 flags and our tickets are draining! Take one back!"]),
    "rook": (
        [("en-GB-Chirp3-HD-Sulafat", "Warm"), ("en-GB-Chirp3-HD-Gacrux", "Mature"),
         ("en-GB-Chirp3-HD-Despina", "Smooth")],
        ["Aunt Rook here, from the Leaky Kettle. Nothing to declare, dears: take the flags!",
         "Lighthouse Hill is ours, my dears! Nothing to declare!",
         "They've got 2 flags and we're leaking tickets, dears. Fetch one back!"]),
    "announcer": (
        [("en-GB-Chirp3-HD-Schedar", "Even"), ("en-GB-Chirp3-HD-Iapetus", "Clear"),
         ("en-GB-Chirp3-HD-Kore", "Firm")],
        ["Match start. Capture and hold the flags.",
         "Orders: attack. Objective flag B.",
         "The enemy holds 2 flags. We are losing tickets."]),
}


def cmd_candidates(a) -> None:
    out_dir = RUNS / "candidates"
    jobs = [(who, voice, desc, n, text) for who, (voices, lines) in CANDIDATES.items()
            for voice, desc in voices for n, text in enumerate(lines, 1)]
    todo = [j for j in jobs if not (out_dir / "raw" / f"{j[0]}_{j[1].split('-')[-1]}_{j[3]}.wav").exists()]
    check_budget(sum(len(j[4]) for j in todo), a.budget)
    rows = []
    for who, voice, desc, n, text in jobs:
        short = voice.split("-")[-1]
        raw = out_dir / "raw" / f"{who}_{short}_{n}.wav"
        if not raw.exists():
            audio = synthesize(text, voice, 1.0)
            log_call(voice, len(text), key_hash(voice, 1.0, text), "candidate")
            raw.parent.mkdir(parents=True, exist_ok=True)
            raw.write_bytes(audio)
        m = process(raw, out_dir / who / f"{short}_{n}.ogg")
        rows.append({"speaker": who, "voice": voice, "desc": desc, "line": n, "text": text, **m,
                     "pitch_hz": median_pitch(raw), "cps": len(text) / max(m["seconds"], 0.01)})
    (out_dir / "measures.json").write_text(json.dumps(rows, indent=1))
    for r in rows:
        print(f"{r['speaker']:9} {r['voice']:28} {r['line']} {r['seconds']:.2f} s {r['cps']:.1f} cps "
              f"{r['pitch_hz']:.0f} Hz {r['lufs']:.1f} LUFS lead {r['lead']:.2f} trail {r['trail']:.2f}")
    print(f"characters used: {chars_used()} of {a.budget}")


def median_pitch(wav: Path) -> float:
    """Median F0 of the voiced frames (autocorrelation, 60-400 Hz): a number to back a pick made by description"""
    try:
        import numpy as np
    except ImportError:
        return 0.0
    r = subprocess.run(["ffmpeg", "-v", "error", "-i", str(wav), "-ac", "1", "-ar", "16000", "-f", "s16le", "-"],
                       capture_output=True)
    x = np.frombuffer(r.stdout, dtype=np.int16).astype(np.float64) / 32768.0
    sr, frame = 16000, 640
    pitches = []
    for start in range(0, len(x) - frame, frame // 2):
        f = x[start:start + frame]
        f = f - f.mean()
        if np.sqrt(np.mean(f * f)) < 0.02:
            continue
        ac = np.correlate(f, f, "full")[frame - 1:]
        lo, hi = sr // 400, sr // 60
        lag = lo + int(np.argmax(ac[lo:hi]))
        if ac[lag] > 0.45 * ac[0]:
            pitches.append(sr / lag)
    return float(np.median(pitches)) if pitches else 0.0


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--budget", type=int, default=BUDGET)
    p.add_argument("--cached", action="store_true", help="reuse .runs/voices_manifest.json instead of re-running manifest.gd")
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("plan")
    s.add_argument("--show", type=int, default=20)
    s.set_defaults(fn=cmd_plan)
    s = sub.add_parser("render")
    s.add_argument("--prune", action="store_true", help="also delete clips no line uses any more")
    s.set_defaults(fn=cmd_render)
    sub.add_parser("prune").set_defaults(fn=cmd_prune)
    s = sub.add_parser("reprocess")
    s.add_argument("--jobs", type=int, default=4, help="clips processed at once (ffmpeg runs)")
    s.set_defaults(fn=cmd_reprocess)
    sub.add_parser("provenance").set_defaults(fn=cmd_provenance)
    s = sub.add_parser("measure")
    s.add_argument("files", nargs="+")
    s.set_defaults(fn=cmd_measure)
    sub.add_parser("candidates").set_defaults(fn=cmd_candidates)
    a = p.parse_args()
    if shutil.which("ffmpeg") is None:
        sys.exit("ffmpeg is not on PATH")
    a.fn(a)


if __name__ == "__main__":
    main()
