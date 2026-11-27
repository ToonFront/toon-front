"""Synthesizes the D20 weapon sounds (feature arms; own work, no third-party audio):

    python3 tools/make_arms_sounds.py assets/audio/arms

writes  arms_blunderbuss.wav   the Boarder's shot: a low boom, low-passed at 2.5 kHz
        arms_long_rifle.wav    the Lookout's shot: a sharp, bright crack with an echo off the far hills
        arms_keg_launch.wav    the Sapper's launch: a hollow thump, a sine falling 140 -> 55 Hz
        arms_keg_burst.wav     the keg's burst: a dull blast with a long rumble
        16-bit mono 22.05 kHz, peak 0.8 (WAV, so SoundCues measures the loudness from the samples)

Each sound is its own, so a shot tells which role fired it (GAME_DESIGN 4.7, "play by sound"). The brightness order
rifle > blunderbuss > keg launch is a check (tests/suites/arms_sound.gd, zero-crossing rate). Needs numpy.
"""
import os, sys
import numpy as np

from make_feel_sounds import RATE, band, env, write_wav


def sweep(n, f0, f1, decay_s):
    """A sine whose frequency falls exponentially from f0 to f1 over the sound, under an exponential decay."""
    t = np.arange(n) / RATE
    f = f1 + (f0 - f1) * np.exp(-t / (decay_s * 0.6))
    return np.sin(2 * np.pi * np.cumsum(f) / RATE) * np.exp(-t / decay_s)


def blunderbuss(rng):
    n = int(0.55 * RATE)
    blast = band(rng.standard_normal(n), 60, 2500) * env(n, 0.002, 0.09)
    body = sweep(n, 110, 48, 0.16) * 0.9
    return blast + body


def long_rifle(rng):
    n = int(0.8 * RATE)
    crack = band(rng.standard_normal(n), 1800, None) * env(n, 0.0005, 0.018)
    tail = band(rng.standard_normal(n), 900, 7000) * env(n, 0.001, 0.07) * 0.35
    shot = crack + tail
    echo = np.zeros(n)
    lag = int(0.17 * RATE)
    echo[lag:] = band(shot, 700, 5000)[: n - lag] * 0.3
    return shot + echo


def keg_launch(rng):
    n = int(0.4 * RATE)
    thump = sweep(n, 140, 55, 0.11)
    pop = band(rng.standard_normal(n), 80, 600) * env(n, 0.001, 0.025) * 0.4
    return thump + pop


def keg_burst(rng):
    n = int(1.1 * RATE)
    blast = band(rng.standard_normal(n), 40, 1200) * env(n, 0.004, 0.22)
    rumble = band(rng.standard_normal(n), 25, 160) * env(n, 0.02, 0.45) * 1.4
    return blast + rumble + sweep(n, 90, 35, 0.3) * 0.6


SOUNDS = {"arms_blunderbuss": blunderbuss, "arms_long_rifle": long_rifle, "arms_keg_launch": keg_launch, "arms_keg_burst": keg_burst}


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for k, (name, make) in enumerate(SOUNDS.items()):
        write_wav(os.path.join(out_dir, name + ".wav"), make(np.random.default_rng(3100 + k)))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "assets/audio/arms")
