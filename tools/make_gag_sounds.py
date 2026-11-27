"""Synthesizes the kill-gag sounds (feature slapstick; own work, no third-party audio, no voice: D8):

    python3 tools/make_gag_sounds.py assets/audio/gags

writes  gag_plain_arc                 a slide whistle going up (a kill with no weapon gag)
        gag_blunderbuss_blowback      a spring's boing under a whoosh: blown back, then up
        gag_keg_skyhigh               a kettle's scream climbing: sky-high
        gag_rifle_zip                 a ricochet's zip and its ping
        gag_pepper_corkscrew          a slide whistle that warbles its way up: the corkscrew
        gag_pug_bounce                two boings, the second higher: the bounce
        gag_grapnel_twang             the Boarder's accent: a plucked rope
        gag_spyglass_pop              the Lookout's accent: a cork's pop and its ring
        gag_ladle_bell                the Cook's accent: a ladle on a pot, a small bell
        gag_sandbag_whump             the Sapper's accent: a sack's low whump
        mono 22.05 kHz, peak 0.8. Each is written as Ogg Vorbis (-q:a 3) unless its 16-bit WAV is smaller (Vorbis's
        fixed header costs about 3-4 KB: measured per file, the smaller one is kept and the other deleted). The engine
        does not hand Ogg samples to a script, so the script prints each Ogg's loudness (loudest 50 ms RMS, dBFS, the
        window SoundCues uses, read back from the decoded Ogg) for SoundCues.MEASURED_LOUDNESS_DB, and fails when the
        table there disagrees by more than 0.2 dB.

A gag's sound lasts GAG_S (0.58 s: the mix check wants it heard for 0.5 s), an accent ACCENT_S. All ten files stay
under BUDGET_BYTES together (2026-11-25: 233 KB of WAV was too much for the web pack); the script prints the bytes and fails above it. Needs numpy.
"""
import os, re, subprocess, sys, tempfile
import numpy as np

from make_feel_sounds import RATE, band, env, write_wav

GAG_S = 0.58
ACCENT_S = 0.45
BUDGET_BYTES = 80_000
PEAK = 0.8
SOUND_CUES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "access", "sound_cues.gd")


def tone(freq):
    """A sine that follows the per-sample frequency `freq` (Hz)."""
    return np.sin(2 * np.pi * np.cumsum(freq) / RATE)


def shape(n, attack_s, release_s):
    t = np.arange(n) / RATE
    return np.clip(t / attack_s, 0, 1) * np.clip((n / RATE - t) / release_s, 0, 1)


def whistle(rng, n, f0, f1, curve=1.0, wobble_hz=0.0, wobble=0.0, breath=0.12):
    """A slide whistle: a pure tone with a little second harmonic and breath, sliding f0 -> f1."""
    u = (np.arange(n) / n) ** curve
    f = f0 * (f1 / f0) ** u
    if wobble_hz > 0:
        f = f * (1.0 + wobble * np.sin(2 * np.pi * wobble_hz * np.arange(n) / RATE))
    air = band(rng.standard_normal(n), 1500, 6000) * breath
    return (tone(f) + 0.22 * tone(2 * f) + air) * shape(n, 0.012, 0.05)


def boing(n, f0, depth, rate_hz, decay_s):
    """A spring: a tone whose pitch swings wide and settles (the swing and the level decay together)."""
    t = np.arange(n) / RATE
    f = f0 * (1.0 + depth * np.exp(-t / decay_s) * np.sin(2 * np.pi * rate_hz * t))
    return (tone(f) + 0.35 * tone(2.01 * f) + 0.15 * tone(3.02 * f)) * np.exp(-t / (decay_s * 1.6)) * np.clip(t / 0.004, 0, 1)


def plain_arc(rng):
    return whistle(rng, int(GAG_S * RATE), 520, 2100, curve=0.8)


def blunderbuss_blowback(rng):
    n = int(GAG_S * RATE)
    out = boing(n, 210, 0.55, 11.0, 0.22)
    out += band(rng.standard_normal(n), 300, 2400) * env(n, 0.05, 0.12) * 0.35 # the whoosh of the blow-back
    return out * shape(n, 0.002, 0.04)


def keg_skyhigh(rng):
    n = int(GAG_S * RATE)
    return whistle(rng, n, 950, 3400, curve=1.6, wobble_hz=28.0, wobble=0.035, breath=0.2)


def rifle_zip(rng):
    n = int(GAG_S * RATE)
    t = np.arange(n) / RATE
    zip_ = tone(700 + 3600 * np.exp(-t / 0.07)) * np.exp(-t / 0.2)
    ping = np.zeros(n)
    k = int(0.16 * RATE)
    tp = t[: n - k]
    ping[k:] = (np.sin(2 * np.pi * 2350 * tp) + 0.4 * np.sin(2 * np.pi * 3900 * tp)) * np.exp(-tp / 0.16) * 0.8
    return (zip_ + ping) * shape(n, 0.002, 0.03)


def pepper_corkscrew(rng):
    return whistle(rng, int(GAG_S * RATE), 600, 1900, curve=1.0, wobble_hz=13.0, wobble=0.16)


def pug_bounce(rng):
    n = int(GAG_S * RATE)
    out = np.zeros(n)
    first = boing(int(0.2 * RATE), 300, 0.45, 16.0, 0.07)
    out[: len(first)] += first
    k = int(0.17 * RATE)
    out[k:] += boing(n - k, 430, 0.5, 13.0, 0.17)
    return out * shape(n, 0.002, 0.04)


def grapnel_twang(rng):
    n = int(ACCENT_S * RATE)
    t = np.arange(n) / RATE
    f = 165 * (1.0 + 0.09 * np.exp(-t / 0.05)) # the pluck bends the rope sharp, then it settles
    out = sum(tone(f * h) * np.exp(-t / (0.22 / h ** 0.7)) / h for h in range(1, 9))
    return out * shape(n, 0.001, 0.05)


def spyglass_pop(rng):
    n = int(ACCENT_S * RATE)
    t = np.arange(n) / RATE
    pop = tone(240 + 700 * np.exp(-t / 0.012)) * np.exp(-t / 0.045)
    click = band(rng.standard_normal(n), 1200, 7000) * np.exp(-t / 0.006) * 0.6
    ring = np.sin(2 * np.pi * 1320 * t) * np.exp(-t / 0.12) * 0.18 # the brass tube after the cork
    return (pop + click + ring) * shape(n, 0.0005, 0.04)


def ladle_bell(rng):
    n = int(ACCENT_S * RATE)
    t = np.arange(n) / RATE
    out = np.zeros(n)
    for ratio, gain, decay in ((1.0, 1.0, 0.3), (2.76, 0.6, 0.2), (5.4, 0.35, 0.12), (8.93, 0.2, 0.07)):
        out += np.sin(2 * np.pi * 940 * ratio * t) * np.exp(-t / decay) * gain if 940 * ratio < RATE / 2 else 0.0
    out += band(rng.standard_normal(n), 2000, 8000) * np.exp(-t / 0.004) * 0.5 # the strike
    return out * shape(n, 0.0005, 0.05)


def sandbag_whump(rng):
    n = int(ACCENT_S * RATE)
    t = np.arange(n) / RATE
    thump = tone(48 + 70 * np.exp(-t / 0.05)) * np.exp(-t / 0.13)
    sack = band(rng.standard_normal(n), 80, 900) * env(n, 0.004, 0.06) * 0.7
    return (thump + sack) * shape(n, 0.001, 0.05)


SOUNDS = (plain_arc, blunderbuss_blowback, keg_skyhigh, rifle_zip, pepper_corkscrew, pug_bounce,
          grapnel_twang, spyglass_pop, ladle_bell, sandbag_whump)


def loudness_db(samples):
    """SoundCues.loudness_db on 16-bit mono samples: the loudest 50 ms RMS, the window stepping a quarter of itself."""
    x = samples.astype(np.float64) / 32768.0
    window = max(1, int(RATE * 0.05))
    best = 0.0
    for start in range(0, len(x), window // 4):
        part = x[start:start + window]
        best = max(best, float(np.mean(part * part)))
    return 10.0 * np.log10(max(best, 1e-12))


def decode(path):
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", path, "-f", "s16le", "-ac", "1", "-ar", str(RATE), "-"],
                         check=True, capture_output=True).stdout
    return np.frombuffer(raw, dtype="<i2")


def write_smaller(out_dir, name, x):
    """Writes <name>.ogg or <name>.wav, whichever is smaller; returns (path, wav bytes, loudness of an Ogg or None)."""
    wav = os.path.join(out_dir, name + ".wav")
    ogg = os.path.join(out_dir, name + ".ogg")
    write_wav(wav, x, PEAK)
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-c:a", "libvorbis", "-q:a", "3", "-ac", "1",
                    "-fflags", "+bitexact", "-flags:a", "+bitexact", ogg],
                   check=True)
    wav_bytes = os.path.getsize(wav)
    if os.path.getsize(ogg) < wav_bytes:
        level = loudness_db(decode(ogg))
        os.remove(wav)
        return ogg, wav_bytes, level
    os.remove(ogg)
    return wav, wav_bytes, None


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    total = wav_total = 0
    table = {}
    for k, make in enumerate(SOUNDS):
        path, wav_bytes, level = write_smaller(out_dir, "gag_%s" % make.__name__, make(np.random.default_rng(4200 + k)))
        size = os.path.getsize(path)
        total += size
        wav_total += wav_bytes
        if level is not None:
            table["res://assets/audio/gags/" + os.path.basename(path)] = level
        print("%-34s %6d bytes (WAV %6d)%s" % (os.path.basename(path), size, wav_bytes,
                                              "" if level is None else "  %.1f dBFS" % level))
    print("total %d bytes (WAV %d, budget %d)" % (total, wav_total, BUDGET_BYTES))
    for key, level in table.items():
        print('\t"%s": %.1f,' % (key, level))
    known = dict((m.group(1), float(m.group(2))) for m in re.finditer(r'"(res://[^"]+)":\s*(-?[0-9.]+)', open(SOUND_CUES).read()))
    stale = [key for key, level in table.items() if key not in known or abs(known[key] - level) > 0.2]
    if stale:
        print("SoundCues.MEASURED_LOUDNESS_DB is missing or off for: %s" % ", ".join(stale))
    return 0 if total <= BUDGET_BYTES and not stale else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "assets/audio/gags"))
