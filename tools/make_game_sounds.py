"""Synthesizes the game's own small sounds (own work, no third-party audio), the same way make_hit_sounds.py
makes the two hit-marker sounds:

    python3 tools/make_game_sounds.py assets/audio

footstep, land, impact_world, impact_body, kill_confirm, ui_click, respawn, sea_loop.
Every file is 16-bit mono 44.1 kHz with its peak at 0.8 (0.5 for the sea loop), so nothing clips on its own.
"""
import math, random, struct, sys, wave

RATE = 44100

def write(path, samples, peak_target=0.8):
    peak = max(abs(s) for s in samples) or 1.0
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s / peak * peak_target)) * 32767)) for s in samples))

def lowpass(samples, cutoff_hz):
    # one-pole low-pass
    a = 1.0 - math.exp(-2.0 * math.pi * cutoff_hz / RATE)
    out, y = [], 0.0
    for s in samples:
        y += a * (s - y)
        out.append(y)
    return out

def noise(n, seed):
    rnd = random.Random(seed)
    return [rnd.random() * 2 - 1 for _ in range(n)]

def footstep():
    # 90 ms: a dull heel thump (90 Hz dropping) under a short gritty scuff
    n = int(RATE * 0.09)
    scuff = lowpass(noise(n, 11), 1800)
    out = []
    for i in range(n):
        t = i / RATE
        thump = math.sin(2 * math.pi * (95 - 250 * t) * t) * math.exp(-t * 55.0)
        out.append(thump * 0.9 + scuff[i] * math.exp(-t * 80.0) * 0.7)
    return out

def land():
    # 180 ms: a heavier double thump for a hard landing
    n = int(RATE * 0.18)
    scuff = lowpass(noise(n, 12), 1200)
    out = []
    for i in range(n):
        t = i / RATE
        thump = math.sin(2 * math.pi * (70 - 120 * t) * t) * math.exp(-t * 28.0)
        out.append(thump + scuff[i] * math.exp(-t * 35.0) * 0.6)
    return out

def impact_world():
    # 70 ms: a bullet on stone or wood: a bright crack and a tiny ring
    n = int(RATE * 0.07)
    crack = noise(n, 13)
    out = []
    for i in range(n):
        t = i / RATE
        ring = math.sin(2 * math.pi * 3100 * t) * math.exp(-t * 90.0) * 0.35
        out.append(crack[i] * math.exp(-t * 160.0) + ring)
    return out

def impact_body():
    # 80 ms: a soft, low thwack for a round landing on a unit
    n = int(RATE * 0.08)
    pad = lowpass(noise(n, 14), 900)
    out = []
    for i in range(n):
        t = i / RATE
        out.append(pad[i] * math.exp(-t * 60.0) * 1.4 + math.sin(2 * math.pi * 180 * t) * math.exp(-t * 70.0) * 0.6)
    return out

def kill_confirm():
    # 320 ms: two rising bell notes (a fifth apart): "that one counted"
    n = int(RATE * 0.32)
    out = []
    for i in range(n):
        t = i / RATE
        a = math.sin(2 * math.pi * 880 * t) * math.exp(-t * 16.0)
        t2 = t - 0.09
        b = math.sin(2 * math.pi * 1318.5 * t2) * math.exp(-t2 * 13.0) if t2 > 0 else 0.0
        out.append((a * 0.8 + b) * min(1.0, t / 0.002))
    return out

def ui_click():
    # 45 ms: a soft wooden tick for menu buttons
    n = int(RATE * 0.045)
    out = []
    for i in range(n):
        t = i / RATE
        out.append(math.sin(2 * math.pi * 1250 * t) * math.exp(-t * 180.0))
    return out

def respawn():
    # 400 ms: a rising airy sweep: back in the fight
    n = int(RATE * 0.4)
    air = lowpass(noise(n, 15), 2600)
    out = []
    phase = 0.0
    for i in range(n):
        t = i / RATE
        phase += 2 * math.pi * (300 + 1400 * (t / 0.4) ** 2) / RATE
        env = math.sin(math.pi * t / 0.4) ** 2
        out.append((math.sin(phase) * 0.55 + air[i] * 0.5) * env)
    return out

def sea_loop():
    # 8 s loop: low-passed noise under two slow swells whose periods divide the loop, cross-faded at the seam
    seconds, fade = 8.0, 0.5
    n = int(RATE * seconds)
    extra = int(RATE * fade)
    wash = lowpass(lowpass(noise(n + extra, 16), 900), 900)
    hiss = lowpass(noise(n + extra, 17), 4500)
    body = []
    for i in range(n + extra):
        t = i / RATE
        swell = 0.55 + 0.3 * math.sin(2 * math.pi * t / 4.0) + 0.15 * math.sin(2 * math.pi * t / 2.0 + 1.3)
        body.append(wash[i] * swell * 3.0 + hiss[i] * max(0.0, swell - 0.6) * 0.5)
    out = body[:n]
    for i in range(extra):
        k = i / extra
        out[i] = body[n + i] * (1.0 - k) + body[i] * k
    return out

out_dir = sys.argv[1]
write(f"{out_dir}/footstep.wav", footstep())
write(f"{out_dir}/land.wav", land())
write(f"{out_dir}/impact_world.wav", impact_world())
write(f"{out_dir}/impact_body.wav", impact_body())
write(f"{out_dir}/kill_confirm.wav", kill_confirm())
write(f"{out_dir}/ui_click.wav", ui_click())
write(f"{out_dir}/respawn.wav", respawn())
write(f"{out_dir}/sea_loop.wav", sea_loop(), 0.5)
print("ok")
