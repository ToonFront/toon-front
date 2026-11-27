"""Synthesizes the ten small sounds that replace the audio the first Godot port came with (own work, no third-party
audio; the old files had no record of their source):

    python3 tools/make_port_sounds.py assets/audio

writes  blaster.ogg           the pistol's shot: a hard crack over a low thump, a short room tail
        blaster_repeater.ogg  the SMG's shot: shorter and brighter, near full scale
        weapon_change.ogg     the reload and weapon switch: two metal clicks
        enemy_hurt.ogg        a hit on a unit: a short falling grunt
        jump.ogg              a jump: a rising spring
        pop.wav               a spawn or despawn: a quick pop
        capture.wav           a flag taken: a rising two-note chime
        flag_lost.wav         a flag lost: a falling minor two-note
        victory.wav           the match won: a rising arpeggio
        defeat.wav            the match lost: a slow falling line

The .ogg files keep their names, so no scene changes. Needs numpy, and ffmpeg with libvorbis for the .ogg files.
At the end it prints the loudness of the two gun shots (loudest 50 ms RMS, dBFS) in the form
scripts/access/sound_cues.gd keeps in MEASURED_LOUDNESS_DB: paste them there when they change.
"""
import os, re, subprocess, sys, tempfile, wave
import numpy as np

RATE = 44100
rng = np.random.default_rng(7)


def t_of(seconds):
    return np.arange(int(RATE * seconds)) / RATE


def env(t, attack, decay):
    return np.minimum(1.0, t / max(attack, 1e-4)) * np.exp(-t * decay)


def lowpass(x, cutoff):
    a = 1.0 - np.exp(-2.0 * np.pi * cutoff / RATE)
    y, out = 0.0, np.empty_like(x)
    for i, s in enumerate(x):
        y += a * (s - y)
        out[i] = y
    return out


def sweep(t, f0, f1):
    f = f0 + (f1 - f0) * t / t[-1]
    return np.sin(2 * np.pi * np.cumsum(f) / RATE)


def bell(freq, seconds, decay=6.0):
    t = t_of(seconds)
    tone = np.sin(2 * np.pi * freq * t) + 0.35 * np.sin(2 * np.pi * freq * 2.01 * t) + 0.12 * np.sin(2 * np.pi * freq * 3.02 * t)
    return tone * env(t, 0.004, decay)


def place(total, parts):
    out = np.zeros(int(RATE * total))
    for start, x in parts:
        i = int(RATE * start)
        n = min(len(x), len(out) - i)
        out[i:i + n] += x[:n]
    return out


def note(n):  # MIDI note -> Hz
    return 440.0 * 2 ** ((n - 69) / 12)


def loudest_rms_db(x, window=1102):
    best = max(float(np.mean(x[i:i + window] ** 2)) for i in range(0, max(1, len(x) - window + 1), window))
    return 10 * np.log10(max(best, 1e-12))


def gun(seconds, crack_cut, thump_hz, tail_decay, drive):
    t = t_of(seconds)
    crack = lowpass(rng.uniform(-1, 1, len(t)), crack_cut) * env(t, 0.0008, 60.0)
    thump = sweep(t, thump_hz, thump_hz * 0.4) * env(t, 0.002, 30.0)
    tail = lowpass(rng.uniform(-1, 1, len(t)), 900) * env(t, 0.01, tail_decay) * 0.35
    return np.tanh(drive * (crack + 0.8 * thump + tail))


def sounds():
    s = {}
    s["blaster.ogg"] = (gun(0.6, 5000, 140, 9.0, 3.0), -7.9)
    s["blaster_repeater.ogg"] = (gun(0.32, 8000, 190, 16.0, 9.0), 0.0)
    click = lambda: lowpass(rng.uniform(-1, 1, int(RATE * 0.03)), 6000) * env(t_of(0.03), 0.0005, 180.0) + \
        0.4 * np.sin(2 * np.pi * 2900 * t_of(0.03)) * env(t_of(0.03), 0.0005, 120.0)
    s["weapon_change.ogg"] = (place(0.4, [(0.0, click()), (0.22, click() * 1.2)]), None)
    t = t_of(0.15)
    grunt = np.sign(sweep(t, 320, 170)) * 0.6 + sweep(t, 320, 170)
    s["enemy_hurt.ogg"] = (lowpass(grunt, 1400) * env(t, 0.005, 22.0), None)
    t = t_of(0.42)
    s["jump.ogg"] = (sweep(t, 200, 560) * (1 + 0.15 * np.sin(2 * np.pi * 30 * t)) * env(t, 0.005, 7.0), None)
    t = t_of(0.12)
    s["pop.wav"] = (sweep(t, 900, 180) * env(t, 0.001, 35.0) + 0.3 * rng.uniform(-1, 1, len(t)) * env(t, 0.0005, 300.0), None)
    s["capture.wav"] = (place(0.4, [(0.0, bell(note(84), 0.4, 9.0)), (0.11, bell(note(91), 0.29, 8.0))]), None)
    s["flag_lost.wav"] = (place(0.44, [(0.0, bell(note(79), 0.44, 8.0)), (0.15, bell(note(74), 0.29, 7.0))]), None)
    s["victory.wav"] = (place(0.92, [(0.0, bell(note(72), 0.92, 7.0)), (0.12, bell(note(76), 0.8, 7.0)),
                                     (0.24, bell(note(79), 0.68, 6.0)), (0.36, bell(note(84), 0.56, 4.0))]), None)
    s["defeat.wav"] = (place(0.99, [(0.0, bell(note(67), 0.99, 5.0)), (0.25, bell(note(63), 0.74, 5.0)),
                                    (0.5, bell(note(60), 0.49, 4.0))]), None)
    return s


def write_wav(path, x):
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())


def measure(path):  # the measurement sound_cues.gd names
    r = subprocess.run(["ffmpeg", "-hide_banner", "-i", path, "-af",
                        "asetnsamples=1102,astats=metadata=1:reset=1,ametadata=print:key=lavfi.astats.Overall.RMS_level",
                        "-f", "null", "-"], capture_output=True, text=True)
    vals = [float(v) for v in re.findall(r"RMS_level=(-?[\d.]+)", r.stdout + r.stderr)]
    return max(vals) if vals else float("nan")


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    measured = {}
    for name, (x, target_db) in sounds().items():
        x = x / (np.max(np.abs(x)) or 1.0) * 0.8
        if target_db is not None:  # scale to the old file's loudness, so the hearing ranges stay the same
            x = np.clip(x * 10 ** ((target_db - loudest_rms_db(x)) / 20), -1, 1)
        path = os.path.join(out_dir, name)
        if name.endswith(".wav"):
            write_wav(path, x)
            continue
        with tempfile.TemporaryDirectory() as td:
            src = os.path.join(td, "src.wav")
            write_wav(src, x)
            subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", src, "-c:a", "libvorbis",
                            "-q:a", "6", path], check=True)
        if target_db is not None:
            measured[name] = measure(path)
    print("MEASURED_LOUDNESS_DB: " + ", ".join(f'"res://assets/audio/{k}": {v:.1f}' for k, v in measured.items()))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "assets/audio")
