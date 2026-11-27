"""Synthesizes the kill confirm's sting (lane killmark; own work, no third-party audio): kill_ko.wav.

Three quick rising notes (a major arpeggio, 660 -> 830 -> 990 Hz, the last one rung out) over a short low thump, softly
saturated so it is dense enough to sit >= 3 dB above the head-shot ping. Rising, where both hit sounds hold one pitch:
the ear tells "that one counted" from "that one landed" without looking.
usage: python3 tools/make_kill_sounds.py assets/audio
"""
import math, struct, wave, sys

RATE = 44100

def write(path, samples):
    peak = max(abs(s) for s in samples) or 1.0
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s / peak * 0.8)) * 32767)) for s in samples))

def note(t, start, freq, decay):
    u = t - start
    if u < 0:
        return 0.0
    attack = min(1.0, u / 0.003)
    return attack * math.exp(-u * decay) * (math.sin(2 * math.pi * freq * u) + 0.3 * math.sin(2 * math.pi * 2 * freq * u))

def ko():
    # 450 ms: notes at 0, 60 and 120 ms; each one stops where the next starts (a clean rise), the last rings out
    n = int(RATE * 0.45)
    out = []
    for i in range(n):
        t = i / RATE
        if t < 0.06:
            s = note(t, 0.0, 660.0, 6.0)
        elif t < 0.12:
            s = note(t, 0.06, 830.6, 6.0)
        else:
            s = note(t, 0.12, 990.0, 5.5)
        thump = math.sin(2 * math.pi * 110 * t) * math.exp(-t * 40.0) * 0.5
        tail = min(1.0, (0.45 - t) / 0.03) # no click at the end
        out.append(math.tanh(1.8 * (s + thump)) * tail)
    return out

out_dir = sys.argv[1]
write(f"{out_dir}/kill_ko.wav", ko())
