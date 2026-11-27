"""Synthesizes the two hit-marker sounds (own work, no third-party audio): a light tick and an exaggerated ping."""
import math, random, struct, wave, sys

RATE = 44100

def write(path, samples):
    peak = max(abs(s) for s in samples) or 1.0
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s / peak * 0.8)) * 32767)) for s in samples))

def tick():
    # 70 ms: a 2.4 kHz body with a 4 ms noise transient on the front, fast exponential decay
    rnd = random.Random(7)
    n = int(RATE * 0.07)
    out = []
    for i in range(n):
        t = i / RATE
        env = math.exp(-t * 70.0)
        body = math.sin(2 * math.pi * 2400 * t) * env
        click = (rnd.random() * 2 - 1) * math.exp(-t * 900.0) * 0.6
        out.append(body + click)
    return out

def ping():
    # 450 ms: bell-like. Three partials (fundamental, 2.0x, 3.01x), the highest dies first, a short pitch drop on the attack
    n = int(RATE * 0.45)
    out = []
    for i in range(n):
        t = i / RATE
        f = 1480.0 * (1.0 + 0.04 * math.exp(-t * 60.0))
        s = (math.sin(2 * math.pi * f * t) * math.exp(-t * 9.0)
             + 0.45 * math.sin(2 * math.pi * f * 2.0 * t) * math.exp(-t * 14.0)
             + 0.25 * math.sin(2 * math.pi * f * 3.01 * t) * math.exp(-t * 26.0))
        attack = min(1.0, t / 0.002)
        out.append(s * attack)
    return out

out_dir = sys.argv[1]
write(f"{out_dir}/hit_tick.wav", tick())
write(f"{out_dir}/hit_ping.wav", ping())
print("ok")
