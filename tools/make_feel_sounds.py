"""Synthesizes the footsteps per surface and the district ambience loops (own work, no third-party audio):

    python3 tools/make_feel_sounds.py assets/audio

writes  steps/step_<surface>_<n>.wav   sand, grass, wood, stone; 4 variants each; 16-bit mono 22.05 kHz, peak 0.8
        ambience/amb_<district>.ogg    harbour, village, hill; 11 s seamless loops, Vorbis mono 22.05 kHz, peak 0.6

The loops are built on a circle: every filter is a spectral mask on the whole loop (an FFT filter is circular) and
every event that runs past the end wraps round to the start, so the seam is not a seam. Needs numpy and ffmpeg.
"""
import os, subprocess, sys, tempfile, wave
import numpy as np

RATE = 22050
LOOP_S = 11.0


def write_wav(path, x, peak=0.8):
    x = np.asarray(x, dtype=np.float64)
    x = x / (np.max(np.abs(x)) or 1.0) * peak
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())


def write_ogg(path, x, peak=0.6):
    with tempfile.TemporaryDirectory() as tmp:
        raw = os.path.join(tmp, "loop.wav")
        write_wav(raw, x, peak)
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", raw, "-c:a", "libvorbis", "-q:a", "3", path], check=True)


def band(x, lo, hi, soft=0.25):
    """Circular band-pass by a spectral mask with soft (log-frequency) edges. lo=0: low-pass; hi=None: high-pass."""
    spec = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1.0 / RATE)
    lf = np.log2(np.maximum(f, 1.0))
    mask = np.ones_like(f)
    if lo > 0:
        mask *= 1.0 / (1.0 + np.exp(-(lf - np.log2(lo)) / soft))
    if hi:
        mask *= 1.0 / (1.0 + np.exp((lf - np.log2(hi)) / soft))
    return np.fft.irfft(spec * mask, len(x))


def env(n, attack_s, decay_s):
    t = np.arange(n) / RATE
    a = np.clip(t / max(attack_s, 1e-4), 0, 1)
    return a * np.exp(-np.maximum(t - attack_s, 0) / decay_s)


def mode(n, freq, decay_s, phase=0.0):
    t = np.arange(n) / RATE
    return np.sin(2 * np.pi * freq * t + phase) * np.exp(-t / decay_s)


def place(buf, ev, at, wrap=True):
    """Adds event `ev` into `buf` at sample `at`; on a loop the tail wraps to the start."""
    idx = (at + np.arange(len(ev)))
    if wrap:
        np.add.at(buf, idx % len(buf), ev)
    else:
        keep = idx < len(buf)
        buf[idx[keep]] += ev[keep]


# ---------------------------------------------------------------- footsteps

def step_sand(rng):
    n = int(RATE * 0.22)
    out = np.zeros(n)
    # a granular crunch: many tiny grains of bright noise, dense at the heel and thinning out
    for _ in range(int(rng.integers(70, 110))):
        g = int(RATE * rng.uniform(0.002, 0.006))
        grain = rng.standard_normal(g) * np.hanning(g)
        at = int(abs(rng.normal(0.0, 0.045)) * RATE) + int(RATE * 0.004)
        if at + g < n:
            out[at:at + g] += grain * rng.uniform(0.3, 1.0) * np.exp(-at / (RATE * 0.07))
    out = band(out, 1400, 7500)
    out += band(rng.standard_normal(n), 60, 260) * env(n, 0.008, 0.035) * 0.9  # the soft give underfoot
    return out * env(n, 0.006, 0.09)


def step_grass(rng):
    n = int(RATE * 0.2)
    t = np.arange(n) / RATE
    f0 = rng.uniform(85, 115)
    thud = np.sin(2 * np.pi * (f0 - 120 * t) * t) * np.exp(-t / 0.035)
    flutter = 0.6 + 0.4 * np.abs(band(rng.standard_normal(n), 40, 160))
    swish = band(rng.standard_normal(n), 900, 4200) * env(n, 0.018, 0.06) * flutter
    return thud * 0.9 + swish * 0.9


def step_wood(rng):
    n = int(RATE * 0.24)
    f0 = rng.uniform(135, 185)
    out = np.zeros(n)
    # heel then toe: two knocks on a hollow plank, the toe softer
    for at_s, gain in ((0.0, 1.0), (rng.uniform(0.05, 0.07), rng.uniform(0.45, 0.6))):
        m = n - int(RATE * at_s)
        knock = (mode(m, f0, 0.08) * 0.9 + mode(m, f0 * 2.31, 0.05, 1.0) * 0.55 + mode(m, f0 * 3.93, 0.03, 2.0) * 0.3
                 + mode(m, f0 * 5.6, 0.018, 0.5) * 0.15)
        click = band(rng.standard_normal(m), 1500, 6000) * env(m, 0.0005, 0.003) * 0.3
        place(out, (knock + click) * gain, int(RATE * at_s), wrap=False)
    return out * env(n, 0.001, 0.12)


def step_stone(rng):
    n = int(RATE * 0.2)
    out = np.zeros(n)
    for at_s, gain in ((0.0, 1.0), (rng.uniform(0.04, 0.06), rng.uniform(0.35, 0.5))):
        m = n - int(RATE * at_s)
        tap = band(rng.standard_normal(m), 1800, 9000) * env(m, 0.0004, 0.006)
        ring = mode(m, rng.uniform(1700, 2100), 0.014) * 0.35 + mode(m, rng.uniform(2900, 3400), 0.01, 1.3) * 0.25
        thump = mode(m, rng.uniform(65, 85), 0.028) * 0.5
        place(out, (tap + ring + thump) * gain, int(RATE * at_s), wrap=False)
    grit = band(rng.standard_normal(n), 3000, 8000) * env(n, 0.004, 0.035) * 0.25  # a little gravel scrape
    return out + grit


# ---------------------------------------------------------------- ambience loops

def periodic(n, cycles_and_gains, rng):
    """A slow swell whose every period divides the loop: 1 + sum(g * sin(2 pi k t / T + phase))."""
    t = np.arange(n) / n
    out = np.ones(n)
    for k, g in cycles_and_gains:
        out += g * np.sin(2 * np.pi * k * t + rng.uniform(0, 2 * np.pi))
    return np.maximum(out, 0.0)


def gull(rng):
    # "kee-ow": a harmonic call that rises, peaks and falls, with a hoarse flutter
    d = rng.uniform(0.22, 0.34)
    m = int(RATE * d)
    t = np.arange(m) / RATE
    x = t / d
    lo, hi = rng.uniform(850, 1050), rng.uniform(1500, 1850)
    f = lo + (hi - lo) * np.sin(np.pi * np.minimum(x * 1.3, 1.0)) - 250 * np.maximum(x - 0.75, 0) * 4
    f = f * (1 + 0.03 * np.sin(2 * np.pi * 28 * t))
    ph = 2 * np.pi * np.cumsum(f) / RATE
    tone = np.sin(ph) + 0.5 * np.sin(2 * ph + 0.4) + 0.25 * np.sin(3 * ph + 1.1) + 0.12 * np.sin(4 * ph)
    shape = np.sin(np.pi * x) ** 0.6
    return tone * shape


def creak(rng):
    # a mooring rope: stick-slip pulses whose rate climbs and falls, through the wood's resonances
    d = rng.uniform(0.5, 0.8)
    m = int(RATE * d)
    t = np.arange(m) / RATE
    rate = 45 + 55 * np.sin(np.pi * t / d)
    ph = np.cumsum(rate) / RATE
    pulses = (np.diff(np.floor(ph), prepend=0) > 0).astype(float) * (0.6 + 0.4 * rng.random(m))
    body = band(pulses, 450, 900, 0.15) * 1.0 + band(pulses, 1100, 1700, 0.15) * 0.6
    return body * np.sin(np.pi * t / d) ** 0.5


def syllable(rng, voice_hz):
    # a distant voice: a glottal buzz through two formants, a syllable long
    d = rng.uniform(0.08, 0.2)
    m = int(RATE * d)
    t = np.arange(m) / RATE
    f = voice_hz * (1 + 0.08 * np.sin(np.pi * t / d + rng.uniform(-1, 1)))
    ph = np.cumsum(f) / RATE
    buzz = (ph % 1.0) - 0.5
    buzz += rng.standard_normal(m) * 0.15
    f1, f2 = rng.uniform(320, 800), rng.uniform(1000, 2400)
    x = band(buzz, f1 * 0.8, f1 * 1.25, 0.12) + 0.6 * band(buzz, f2 * 0.85, f2 * 1.2, 0.12)
    return x * np.sin(np.pi * t / d) ** 0.8


def amb_harbour(rng):
    n = int(RATE * LOOP_S)
    water = band(rng.standard_normal(n), 120, 650) * periodic(n, [(3, 0.35), (5, 0.25), (8, 0.2)], rng)
    water += band(rng.standard_normal(n), 900, 3500) * 0.18 * periodic(n, [(5, 0.6), (11, 0.4)], rng)
    out = water * 1.0
    # water slapping on the piles
    for _ in range(11):
        m = int(RATE * rng.uniform(0.06, 0.12))
        slap = band(rng.standard_normal(m), 250, 1300) * env(m, 0.004, 0.03)
        place(out, slap * rng.uniform(0.6, 1.2), int(rng.uniform(0, n)))
    # gulls: three calls of two to four cries, far and near
    for at in rng.uniform(0, n, 3).astype(int):
        gain = rng.uniform(0.18, 0.4)
        for k in range(int(rng.integers(2, 5))):
            place(out, gull(rng) * gain, at + int(k * RATE * rng.uniform(0.32, 0.45)))
    for at in rng.uniform(0, n, 2).astype(int):
        place(out, creak(rng) * rng.uniform(0.25, 0.4), at)
    return out


def amb_village(rng):
    n = int(RATE * LOOP_S)
    wind = band(rng.standard_normal(n), 80, 450) * periodic(n, [(2, 0.4), (3, 0.3), (7, 0.15)], rng)
    out = wind * 0.8
    murmur = np.zeros(n)
    for _ in range(7):  # seven voices across the market
        voice_hz = rng.uniform(95, 230)
        at = int(rng.uniform(0, n))
        gain = rng.uniform(0.4, 1.0)
        while at < n * 2:
            for _ in range(int(rng.integers(2, 7))):  # a phrase
                s = syllable(rng, voice_hz)
                place(murmur, s * gain, at)
                at += len(s) + int(RATE * rng.uniform(0.01, 0.06))
            at += int(RATE * rng.uniform(0.4, 1.8))
    out += band(murmur, 150, 2600) * 0.55
    # now and then a wooden clack from a stall
    for _ in range(4):
        m = int(RATE * 0.08)
        place(out, mode(m, rng.uniform(380, 620), 0.02) * 0.35, int(rng.uniform(0, n)))
    return out


def amb_hill(rng):
    n = int(RATE * LOOP_S)
    gust = periodic(n, [(2, 0.45), (3, 0.35), (5, 0.25), (9, 0.1)], rng)
    wind = band(rng.standard_normal(n), 60, 700) * gust
    whistle = np.zeros(n)
    for centre, cycles in ((780, 2), (980, 3), (1180, 5)):  # three narrow tones that come and go with the gusts
        whistle += band(rng.standard_normal(n), centre * 0.97, centre * 1.03, 0.03) * periodic(n, [(cycles, 0.9)], rng)
    rustle = band(rng.standard_normal(n), 3000, 8000) * gust ** 2 * (0.6 + 0.4 * np.abs(band(rng.standard_normal(n), 3, 14)))
    return wind * 1.0 + whistle * 0.5 * gust + rustle * 0.15


def main(out_dir):
    steps = os.path.join(out_dir, "steps")
    loops = os.path.join(out_dir, "ambience")
    os.makedirs(steps, exist_ok=True)
    os.makedirs(loops, exist_ok=True)
    makers = {"sand": step_sand, "grass": step_grass, "wood": step_wood, "stone": step_stone}
    for k, (surface, make) in enumerate(makers.items()):
        for v in range(4):
            rng = np.random.default_rng(1000 + k * 10 + v)
            write_wav(os.path.join(steps, f"step_{surface}_{v + 1}.wav"), make(rng))
    for k, (district, make) in enumerate({"harbour": amb_harbour, "village": amb_village, "hill": amb_hill}.items()):
        write_ogg(os.path.join(loops, f"amb_{district}.ogg"), make(np.random.default_rng(2000 + k)))
    print("ok")


if __name__ == "__main__":
    main(sys.argv[1])
