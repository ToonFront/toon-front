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
  the call of a big moment (lane moments, BigMoment / MomentBanner): each in two versions, call_<id>_own.ogg for the
  caller's crew (bright) and call_<id>_foe.ogg for the other crew (the same sound a third lower and muffled).
  A call is pressed (soft clip) to peak CALL_PEAK with its loudest 0.4 s at CALL_LOUD dBFS: main's ruling M-15, a
  call is >= 2 dB over the kill sound at the same distance (tools/rolecheck/call_loudness.py checks it as played):
    call_boarding_party  a boarding horn (two brassy notes) over three drum beats
    call_flare           (the Blackout) a rising whistle
    call_pepper_pot      a loud dry rattle
    call_blazing_barrel  a fuse hiss, then a roar
    q_ready.ogg          the own Q is full: one brass bell strike with a high ring
  A second argument limits the run to the names that start with it (so a new sound does not rewrite the old files):
    python3 tools/make_kit_sounds.py assets/audio/kits call_

Every sound is a seeded sum of filtered noise and decaying partials, so a rebuild writes the same samples.
Needs numpy and ffmpeg.
"""
import os, subprocess, sys, tempfile, wave
import numpy as np

RATE = 22050
RNG = np.random.default_rng(20261125)


def decoded(path):
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", path, "-f", "s16le", "-ac", "1", "-ar", str(RATE), "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype="<i2") / 32768.0


def write_call(path, x, ceiling_db=-0.8):
    """A call: pressed and encoded, then pressed again while the DECODED file misses its marks: Vorbis overshoots a
    pressed noise (lower the peak until it stays under ceiling_db, so it never clips as played at CALL_DB 0) and drops
    some of its top (raise the loudness aim by what the file lost)."""
    peak, aim = CALL_PEAK, CALL_LOUD
    for _ in range(10):
        write_ogg(path, press(x, aim, peak), peak, "6")  # less overshoot than q 2
        y = decoded(path)
        top, loud = 20 * np.log10(np.max(np.abs(y))), loudest_db(y)
        if top <= ceiling_db and loud >= CALL_FLOOR:
            return
        if top > ceiling_db:
            peak *= 10 ** ((ceiling_db - 0.3 - top) / 20.0)
        aim += max(0.0, CALL_FLOOR - loud)
    raise SystemExit("%s: peak %.1f dBFS, loudest 0.4 s %.1f" % (path, top, loud))


def write_ogg(path, x, peak=0.7, quality="2"):
    x = np.asarray(x, dtype=np.float64)
    x = x / (np.max(np.abs(x)) or 1.0) * peak
    with tempfile.TemporaryDirectory() as tmp:
        raw = os.path.join(tmp, "s.wav")
        with wave.open(raw, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
            w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", raw, "-ac", "1", "-c:a", "libvorbis", "-q:a", quality, path], check=True)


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


# ---- lane moments: the calls. Their own generator, so the sounds above keep their samples. ----
RNG_M = np.random.default_rng(20261202)


def call_boarding_party():
    """A boarding horn: two held brassy notes (odd and even partials, a slow swell), over three drum beats."""
    t = t_axis(1.5)
    horn = np.zeros_like(t)
    for start, hz, length in ((0.0, 196.0, 0.55), (0.5, 261.6, 0.95)):
        n = int(length * RATE)
        i0 = int(start * RATE)
        tt = t[:n]
        env = np.minimum(1.0, tt / 0.06) * np.minimum(1.0, (length - tt) / 0.12)
        vib = 1.0 + 0.004 * np.sin(2 * np.pi * 5.5 * tt)
        note = sum(np.sin(2 * np.pi * hz * k * tt * vib) / k ** 1.1 for k in range(1, 9))
        horn[i0:i0 + n] += note * env
    drums = np.zeros_like(t)
    for start in (0.0, 0.5, 0.75):
        i0 = int(start * RATE)
        tt = t[: len(t) - i0]
        f = 70.0 + 60.0 * np.exp(-tt / 0.03)
        drums[i0:] += np.sin(2 * np.pi * np.cumsum(f) / RATE) * np.exp(-tt / 0.12)
    return lowpass(horn, 3200.0) * 0.5 + drums * 1.2


def call_flare():
    """A rising whistle: a pure tone sweeping up two octaves with a breath of air on it."""
    t = t_axis(1.3)
    f = 520.0 * 2.0 ** (2.0 * (t / 1.3) ** 1.5)
    ph = 2 * np.pi * np.cumsum(f) / RATE
    env = np.minimum(1.0, t / 0.08) * np.minimum(1.0, (1.3 - t) / 0.05)
    air = bandpass(RNG_M.standard_normal(len(t)), 2000.0, 6000.0) * 0.08
    return (np.sin(ph) + 0.25 * np.sin(2 * ph) + air) * env


def call_pepper_pot():
    """A loud dry rattle: hard little knocks of band noise, fast then faster, like a shaken pot of peppercorns."""
    t = t_axis(1.0)
    out = np.zeros_like(t)
    at = 0.0
    gap = 0.07
    while at < 0.9:
        i0 = int(at * RATE)
        tt = t[: len(t) - i0]
        knock = bandpass(RNG_M.standard_normal(len(tt)), 1200.0, 5200.0) * np.exp(-tt / 0.024)  # M-15: a fuller knock carries the call's loudness
        out[i0:] += knock * (0.7 + 0.3 * RNG_M.random())
        at += gap
        gap = max(0.028, gap * 0.9)
    out = out + 0.4 * tone(t, 310.0, 0.05)
    return np.tanh(2.5 * out / np.max(np.abs(out)))  # dry and loud: the knocks pressed against the ceiling


def call_blazing_barrel():
    """A fuse (a thin spitting hiss, 0.55 s), then a roar (a low swell of rumbling noise)."""
    t = t_axis(1.5)
    fuse_env = np.minimum(1.0, t / 0.02) * (t < 0.55)
    spit = (RNG_M.random(len(t)) > 0.985) * RNG_M.standard_normal(len(t)) * 2.5
    fuse = (bandpass(RNG_M.standard_normal(len(t)), 3500.0, 8000.0) * 0.4 + bandpass(spit, 2500.0, 7000.0)) * fuse_env
    tr = np.maximum(0.0, t - 0.55)
    roar_env = (t >= 0.55) * np.minimum(1.0, tr / 0.08) * np.exp(-tr / 0.38)
    roar = lowpass(RNG_M.standard_normal(len(t)), 420.0) * 3.0 + bandpass(RNG_M.standard_normal(len(t)), 300.0, 1600.0)
    out = fuse * 0.6 + roar * roar_env
    return np.tanh(2.0 * out / np.max(np.abs(out)))


CALL_PEAK = 0.75
CALL_LOUD = -6.3  # dBFS of the loudest 0.4 s the press aims at; the kill sound as played (SOUND_DB -3) is -9.5
CALL_FLOOR = -7.1  # the decoded file must reach it: kill + 2 dB (M-15) + 0.4 dB of room


def loudest_db(x, seconds=0.4):
    w = int(seconds * RATE)
    c = np.cumsum(np.r_[0.0, np.asarray(x, dtype=np.float64) ** 2])
    return 10 * np.log10(np.max(c[w:] - c[:-w]) / w) if len(x) > w else 10 * np.log10(np.mean(np.square(x)))


def press(x, loud_db=CALL_LOUD, peak=CALL_PEAK):
    """Soft clip (tanh) with the least drive that lifts the loudest 0.4 s to loud_db at the given peak."""
    x = np.asarray(x, dtype=np.float64) / (np.max(np.abs(x)) or 1.0)
    lo, hi = 1.0, 60.0
    for _ in range(40):
        drive = (lo + hi) / 2
        if loudest_db(np.tanh(drive * x) / np.tanh(drive) * peak) < loud_db:
            lo = drive
        else:
            hi = drive
    return np.tanh(hi * x) / np.tanh(hi) * peak


def q_ready():
    """One brass bell strike with a high ring over it."""
    t = t_axis(0.7)
    return (tone(t, 1174.7, 0.22) + 0.6 * tone(t, 1174.7 * 1.5, 0.3) + 0.3 * tone(t, 1174.7 * 2.76, 0.08)) * np.minimum(1.0, t / 0.003)


def darker(x):
    """The other crew's version: a third lower (played slower) and muffled."""
    n = int(len(x) * 1.26)
    low = np.interp(np.arange(n) / 1.26, np.arange(len(x)), x)
    return lowpass(low, 1100.0)


CALLS = {"call_boarding_party": call_boarding_party, "call_flare": call_flare, "call_pepper_pot": call_pepper_pot,
         "call_blazing_barrel": call_blazing_barrel}

SOUNDS = {"tool_deny": deny, "sizzle": sizzle, "pepper_puff": pepper_puff, "thud": thud, "boing": boing,
          "ting": ting, "chime": chime, "whoosh": whoosh}


def main(out_dir, only=""):
    os.makedirs(out_dir, exist_ok=True)
    made = {name: make() for name, make in SOUNDS.items()}
    for name, make in CALLS.items():
        x = make()
        made[name + "_own"] = x
        made[name + "_foe"] = darker(x)
    made["q_ready"] = q_ready()
    for name, x in made.items():
        if not name.startswith(only):
            continue
        path = os.path.join(out_dir, name + ".ogg")
        (write_call if name.startswith("call_") else write_ogg)(path, x)
        print("%s %d bytes" % (path, os.path.getsize(path)))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "assets/audio/kits", sys.argv[2] if len(sys.argv) > 2 else "")
