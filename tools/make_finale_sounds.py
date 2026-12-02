"""Synthesizes the results outro of lane finale (own work, no third-party audio, no voice: D8):

    python3 tools/make_finale_sounds.py assets/audio

writes  finale_outro.ogg  under the losers' excuse: four falling brass-like notes, the last one wobbling
                          ("wah wah wah wahh"), well under the victory and defeat stings (PEAK)
        finale_sting_victory.ogg, finale_sting_defeat.ogg  the reveal's stings, mastered loud: victory.wav and
                          defeat.wav (own work, tools/make_port_sounds.py) through a soft clip (tanh, DRIVE), peak
                          STING_PEAK, so the reveal is the loudest moment of the end with the master under 0 dBFS
                          (main's ruling 7)
Ogg Vorbis (-q:a 3, bitexact): the sounds are in the web build's first load, and as WAV they were 0.25 MB of it. A
script cannot read an Ogg's samples, so this prints each one's loudness for SoundCues.MEASURED_LOUDNESS_DB (the
window SoundCues uses, on the decoded file) and fails when the table has drifted.
"""
import math
import os
import re
import struct
import subprocess
import sys
import tempfile
import wave

RATE = 22050
PEAK = 0.22
DRIVE = 3.0
STING_PEAK = 10 ** (-1.0 / 20)
NOTES = [(196.0, 0.28), (185.0, 0.28), (174.6, 0.28), (164.8, 0.9)]


def outro():
    out = []
    phase = 0.0
    for k, (f, dur) in enumerate(NOTES):
        count = int(RATE * dur)
        last = k == len(NOTES) - 1
        for j in range(count):
            t = j / RATE
            wobble = math.sin(2 * math.pi * 5.5 * t) * 0.035 * min(1.0, t / 0.2) if last else 0.0
            phase += 2 * math.pi * f * (1.0 + wobble) / RATE
            v = math.sin(phase) + 0.55 * math.sin(2 * phase) + 0.3 * math.sin(3 * phase) + 0.15 * math.sin(4 * phase)
            env = min(1.0, t / 0.02) * min(1.0, (count - j) / (RATE * 0.06))
            if last:
                env *= 1.0 - 0.5 * t / dur
            out.append(int(max(-1.0, min(1.0, v / 2.0 * env * PEAK)) * 32767))
    return out


def sting(path):
    with wave.open(path) as w:
        rate, n = w.getframerate(), w.getnframes()
        data = struct.unpack("<%dh" % n, w.readframes(n))
    soft = [math.tanh(DRIVE * x / 32768) for x in data]
    top = max(abs(v) for v in soft) or 1.0
    return rate, [int(v / top * STING_PEAK * 32767) for v in soft]


def write(path, rate, samples):
    """Encodes 16-bit mono samples as Ogg Vorbis; returns the decoded file's loudness (see make_gag_sounds.py)."""
    with tempfile.TemporaryDirectory() as d:
        wav = os.path.join(d, "a.wav")
        with wave.open(wav, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(rate)
            w.writeframes(b"".join(struct.pack("<h", s) for s in samples))
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-c:a", "libvorbis", "-q:a", "3", "-ac", "1",
                        "-fflags", "+bitexact", "-flags:a", "+bitexact", path], check=True)
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", path, "-f", "s16le", "-ac", "1", "-ar", str(rate), "-"],
                         check=True, capture_output=True).stdout
    data = struct.unpack("<%dh" % (len(raw) // 2), raw)
    peak = max(abs(v) for v in data) / 32768
    assert peak < 0.99, f"{path} clips: peak {peak:.3f}"
    window = int(rate * 0.05)
    best = max(sum((v / 32768) ** 2 for v in data[k:k + window]) / len(data[k:k + window])
               for k in range(0, len(data), window // 4))
    return 10 * math.log10(best), peak


def main(folder):
    table = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts/access/sound_cues.gd")).read()
    jobs = {f"finale_sting_{k}": sting(f"{folder}/{k}.wav") for k in ("victory", "defeat")}
    jobs["finale_outro"] = (RATE, outro())
    stale = []
    for name, (rate, samples) in jobs.items():
        level, peak = write(f"{folder}/{name}.ogg", rate, samples)
        print(f"{name}.ogg {os.path.getsize(f'{folder}/{name}.ogg')} B loudness {level:.1f} dBFS peak {peak:.3f}")
        m = re.search(r'%s\.ogg": (-?[0-9.]+)' % name, table)
        if m is None or abs(float(m.group(1)) - level) > 0.1:
            stale.append(name)
    if stale:
        sys.exit("SoundCues.MEASURED_LOUDNESS_DB is missing or off for: " + ", ".join(stale))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "assets/audio")
