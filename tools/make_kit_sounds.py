"""Synthesizes the role kits' sounds (own work, no third-party audio, no voice):

    python3 tools/make_kit_sounds.py assets/audio/kits

writes OGG Vorbis mono 22.05 kHz, peak 0.7, each under a second or two:
    tool_deny.ogg   a dull wooden click: a press that did nothing (feature kits, step 1)
  the effect on a body an ability hits (KitFx.SOUNDS, feature kits step 6; no voice, D8):
    sizzle.ogg      burn (Blazing Barrel): crackling high noise that fades
    pepper_puff.ogg pepper (Pepper Pot): a soft "pfff" of band noise with a little rising whistle
    thud.ogg        barge (Shoulder Barge): a padded low body thump
    boing.ogg       launch (Keg Mine): a spring - a falling-then-rising wobbly tone
    ting.ogg        spot (Signal Bell, Flare): one small bright bell strike
    chime.ogg       heal (Field Bandage): two soft rising notes
    whoosh.ogg      party (Boarding Party): a swelling air rush

Every sound is a seeded sum of filtered noise and decaying partials, so a rebuild writes the same samples.
Needs numpy and ffmpeg.
"""
import os, subprocess, sys, tempfile, wave
import numpy as np

RATE = 22050
RNG = np.random.default_rng(20261125)


def write_ogg(path, x, peak=0.7):
    x = np.asarray(x, dtype=np.float64)
    x = x / (np.max(np.abs(x)) or 1.0) * peak
    with tempfile.TemporaryDirectory() as tmp:
        raw = os.path.join(tmp, "s.wav")
        with wave.open(raw, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
            w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", raw, "-ac", "1", "-c:a", "libvorbis", "-q:a", "2", path], check=True)


def t_axis(seconds):
    return np.arange(int(seconds * RATE)) / RATE


def lowpass(x, hz):
    spec = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1.0 / RATE)
    return np.fft.irfft(spec / (1.0 + (f / hz) ** 4), len(x))


def bandpass(x, lo, hi):
    spec = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1.0 / RATE)
    mask = 1.0 / (1.0 + (lo / np.maximum(f, 1.0)) ** 4) / (1.0 + (f / hi) ** 4)
    return np.fft.irfft(spec * mask, len(x))


def tone(t, hz, decay, phase=0.0):
    return np.sin(2 * np.pi * hz * t + phase) * np.exp(-t / decay)


def deny():
    """A dull click: a short low knock (two damped partials) and a muffled tick, then nothing."""
    t = t_axis(0.16)
    knock = tone(t, 190.0, 0.03) + 0.5 * tone(t, 410.0, 0.018)
    tick = lowpass(RNG.standard_normal(len(t)), 1400.0) * np.exp(-t / 0.006)
    return knock + 0.6 * tick


def sizzle():
    """Crackle: sparse noise pops over a hiss, both fading over 0.9 s."""
    t = t_axis(0.9)
    hiss = bandpass(RNG.standard_normal(len(t)), 2500.0, 7000.0) * 0.35
    pops = (RNG.random(len(t)) > 0.996) * RNG.standard_normal(len(t)) * 3.0
    pops = bandpass(pops, 1500.0, 6000.0)
    return (hiss + pops) * np.minimum(1.0, t / 0.02) * np.exp(-t / 0.4)


def pepper_puff():
    """A soft puff of air (band noise, quick swell and fall) with a faint rising whistle on top."""
    t = t_axis(0.55)
    env = np.minimum(1.0, t / 0.05) * np.exp(-np.maximum(0.0, t - 0.05) / 0.14)
    air = bandpass(RNG.standard_normal(len(t)), 600.0, 3500.0) * env
    whistle = np.sin(2 * np.pi * (1800.0 * t + 900.0 * t * t)) * env * 0.12
    return air + whistle


def thud():
    """A padded body thump: a low sine with a fast pitch drop and a muffled slap."""
    t = t_axis(0.32)
    f = 95.0 + 80.0 * np.exp(-t / 0.03)
    body = np.sin(2 * np.pi * np.cumsum(f) / RATE) * np.exp(-t / 0.09)
    slap = lowpass(RNG.standard_normal(len(t)), 900.0) * np.exp(-t / 0.012) * 0.7
    return body + slap


def boing():
    """A spring: a tone that dips then rises with a fast wobble, fading over 0.7 s."""
    t = t_axis(0.7)
    f = 220.0 + 260.0 * t / 0.7 + 60.0 * np.sin(2 * np.pi * 14.0 * t) * np.exp(-t / 0.3)
    ph = 2 * np.pi * np.cumsum(f) / RATE
    return (np.sin(ph) + 0.3 * np.sin(2 * ph)) * np.minimum(1.0, t / 0.005) * np.exp(-t / 0.3)


def ting():
    """One small bright bell strike (inharmonic partials, the high ones die first)."""
    t = t_axis(0.8)
    return (tone(t, 2093.0, 0.25) + 0.5 * tone(t, 2093.0 * 2.76, 0.09) + 0.3 * tone(t, 2093.0 * 5.40, 0.04)) * np.minimum(1.0, t / 0.002)


def chime():
    """Two soft rising notes (a fifth apart), the second over the first's tail."""
    t = t_axis(0.9)
    a = tone(t, 880.0, 0.25) + 0.3 * tone(t, 1760.0, 0.12)
    d = int(0.16 * RATE)
    b = np.zeros_like(t)
    tb = t[: len(t) - d]
    b[d:] = tone(tb, 1318.5, 0.3) + 0.3 * tone(tb, 2637.0, 0.14)
    return (a + b) * np.minimum(1.0, t / 0.01)


def whoosh():
    """A swelling air rush: band noise whose band and level rise, then a quick fall."""
    t = t_axis(0.8)
    noise = RNG.standard_normal(len(t))
    lo = bandpass(noise, 300.0, 1500.0)
    hi = bandpass(noise, 1500.0, 5000.0)
    mix = np.clip(t / 0.6, 0.0, 1.0)
    env = np.sin(np.pi * np.clip(t / 0.8, 0.0, 1.0)) ** 2
    return (lo * (1.0 - mix) + hi * mix) * env


SOUNDS = {"tool_deny": deny, "sizzle": sizzle, "pepper_puff": pepper_puff, "thud": thud, "boing": boing,
          "ting": ting, "chime": chime, "whoosh": whoosh}


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for name, make in SOUNDS.items():
        path = os.path.join(out_dir, name + ".ogg")
        write_ogg(path, make())
        print("%s %d bytes" % (path, os.path.getsize(path)))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "assets/audio/kits")
