"""Synthesizes the sounds of cover that breaks (lane breakable; own work, no third-party audio, no voice):

    python3 tools/make_break_sounds.py assets/audio/breakables

writes  break_wood.wav    a crate breaks: one sharp crack, then splinters and planks that clatter down
        break_stone.wav   a low wall breaks: a dull crunch, then stones that tumble and knock
        break_sack.wav    sandbags burst: a heavy whump, then sand that pours out
        mono 22.05 kHz, 16-bit WAV, 0.6 s each (WAV on purpose: SoundCues reads a 16-bit WAV's loudness from its
        samples, so the suite can hold these under the kill sound's level without a measured table).
        The peak is PEAK (0.5): the kill confirm peaks higher and is played louder (see tests/suites/breakable.gd).
Fixed seed: the same files every run. Needs numpy.
"""
import os, sys
import numpy as np

from make_feel_sounds import RATE, band, env, mode, place, write_wav

LENGTH_S = 0.6
PEAK = 0.5


def knock(rng, n, f0, decay_s, bright=0.3):
    """One piece of wood or stone landing: a few modes and a click."""
    body = (mode(n, f0, decay_s) + mode(n, f0 * 2.31, decay_s * 0.6, 1.0) * 0.5 + mode(n, f0 * 3.93, decay_s * 0.4, 2.0) * 0.25)
    click = band(rng.standard_normal(n), 1500, 7000) * env(n, 0.0005, 0.004) * bright
    return body + click


def wood(rng):
    n = int(RATE * LENGTH_S)
    out = np.zeros(n)
    # the crack: a very short bright burst over a low thump (the frame gives)
    crack = band(rng.standard_normal(n), 900, 8000) * env(n, 0.0005, 0.012) * 1.6
    thump = mode(n, 95.0, 0.07) * 0.9
    tear = band(rng.standard_normal(n), 400, 3500) * env(n, 0.004, 0.06) * 0.5
    out += crack + thump + tear
    for i in range(7): # planks and splinters land, thinning out
        at = rng.uniform(0.06, 0.42)
        m = n - int(RATE * at)
        out_gain = rng.uniform(0.25, 0.6) * (1.0 - at)
        place(out, knock(rng, m, rng.uniform(260, 620), rng.uniform(0.02, 0.05)) * out_gain, int(RATE * at), wrap=False)
    return out * np.clip((LENGTH_S - np.arange(n) / RATE) / 0.05, 0, 1)


def stone(rng):
    n = int(RATE * LENGTH_S)
    out = np.zeros(n)
    crunch = band(rng.standard_normal(n), 150, 2200) * env(n, 0.002, 0.07) * 1.4
    thump = mode(n, 70.0, 0.09) * 1.0
    out += crunch + thump
    for i in range(6): # stones tumble: lower and duller than wood
        at = rng.uniform(0.08, 0.45)
        m = n - int(RATE * at)
        gain = rng.uniform(0.3, 0.65) * (1.0 - at)
        place(out, knock(rng, m, rng.uniform(140, 300), rng.uniform(0.012, 0.03), bright=0.5) * gain, int(RATE * at), wrap=False)
    return out * np.clip((LENGTH_S - np.arange(n) / RATE) / 0.05, 0, 1)


def sack(rng):
    n = int(RATE * LENGTH_S)
    t = np.arange(n) / RATE
    whump = mode(n, 60.0, 0.1) * 1.2 + band(rng.standard_normal(n), 80, 700) * env(n, 0.004, 0.06) * 0.9
    # the sand pours: a hiss that swells a little and dies
    pour = band(rng.standard_normal(n), 2500, 9000) * np.clip(t / 0.08, 0, 1) * np.exp(-np.maximum(t - 0.08, 0) / 0.16) * 0.45
    rip = band(rng.standard_normal(n), 700, 3000) * env(n, 0.002, 0.03) * 0.5
    return (whump + pour + rip) * np.clip((LENGTH_S - t) / 0.05, 0, 1)


def main():
    out_dir = sys.argv[1]
    os.makedirs(out_dir, exist_ok=True)
    for name, make, seed in (("break_wood", wood, 41), ("break_stone", stone, 42), ("break_sack", sack, 43)):
        path = os.path.join(out_dir, name + ".wav")
        x = make(np.random.default_rng(seed))
        write_wav(path, x, PEAK)
        x = x / np.max(np.abs(x)) * PEAK
        window = int(RATE * 0.05)
        power = np.convolve(x * x, np.ones(window) / window, mode="valid")
        print(f"BREAKSOUND {name}.wav {os.path.getsize(path)} bytes, {len(x) / RATE:.2f} s, peak {PEAK}, loudest 50 ms RMS {10 * np.log10(np.max(power)):.1f} dBFS")


main()
