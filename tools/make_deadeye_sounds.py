"""Synthesizes the Corsair's sounds (lane deadeye; own work, no third-party audio, no voice):

    python3 tools/make_deadeye_sounds.py assets/audio/kits

writes OGG Vorbis mono 22.05 kHz, peak 0.7:
    knife_swish.ogg    stab (the Corsair's knife, KitFx.SOUNDS): a blade through air, then a small steel tick
    blackout_call.ogg  the Blackout's call (BigMoment stub): a flare gun's thump and the canister's falling whistle
    blackout_hiss.ogg  the Blackout's smoke stands up (BlackoutSmoke): a pop, then a long hiss of gas

Every sound is a seeded sum of filtered noise and decaying partials, so a rebuild writes the same samples.
Needs numpy and ffmpeg. The helpers are tools/make_kit_sounds.py's (that file belongs to feature kits: not changed).
"""
import os, sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_kit_sounds as kit

RNG = np.random.default_rng(20261202)


def knife_swish():
    """A fast air swish (band noise whose band rises, 0.14 s) and a small steel tick at its end."""
    t = kit.t_axis(0.3)
    noise = RNG.standard_normal(len(t))
    env = np.minimum(1.0, t / 0.03) * np.exp(-np.maximum(0.0, t - 0.05) / 0.035)
    air = (0.6 * kit.bandpass(noise, 900.0, 3000.0) + 0.6 * kit.bandpass(noise, 2500.0, 7000.0) * np.minimum(1.0, t / 0.08)) * env
    tick_t = np.maximum(0.0, t - 0.1)
    tick = (kit.tone(tick_t, 3520.0, 0.03) + 0.5 * kit.tone(tick_t, 3520.0 * 2.4, 0.015)) * (t >= 0.1) * 0.35
    return air + tick


def blackout_call():
    """A flare gun: a low thump (a falling sine and a noise burst), then the canister's thin falling whistle (0.9 s)."""
    t = kit.t_axis(1.2)
    noise = RNG.standard_normal(len(t))
    thump = np.sin(2 * np.pi * (140.0 * t - 180.0 * t * t).clip(0.0, None)) * np.exp(-t / 0.07) * 0.9
    burst = kit.bandpass(noise, 300.0, 2200.0) * np.exp(-t / 0.05) * 0.7
    wt = np.maximum(0.0, t - 0.12)
    whistle = np.sin(2 * np.pi * (2300.0 * wt - 650.0 * wt * wt)) * np.minimum(1.0, wt / 0.05) * np.exp(-wt / 0.45) * (t >= 0.12) * 0.22
    return thump + burst + whistle


def blackout_hiss():
    """The canister opens: a dull pop, then gas hissing out (band noise, slow fade over 2.2 s)."""
    t = kit.t_axis(2.4)
    noise = RNG.standard_normal(len(t))
    pop = kit.bandpass(noise, 200.0, 1200.0) * np.exp(-t / 0.035) * 0.9
    hiss = kit.bandpass(noise, 2500.0, 8000.0) * np.minimum(1.0, t / 0.12) * np.exp(-np.maximum(0.0, t - 0.3) / 0.75) * 0.55
    low = kit.bandpass(noise, 500.0, 1500.0) * np.minimum(1.0, t / 0.2) * np.exp(-np.maximum(0.0, t - 0.3) / 0.5) * 0.25
    return pop + hiss + low


SOUNDS = {"knife_swish": knife_swish, "blackout_call": blackout_call, "blackout_hiss": blackout_hiss}


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for name, make in SOUNDS.items():
        path = os.path.join(out_dir, name + ".ogg")
        kit.write_ogg(path, make())
        print("%s %d bytes" % (path, os.path.getsize(path)))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "assets/audio/kits")
