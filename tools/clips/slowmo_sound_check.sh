#!/usr/bin/env bash
# Checks that slow motion in a rendered clip SOUNDS slow: a 1 kHz tone rendered with Movie Maker at 0.5x must
# measure 500 Hz (an octave down) in the movie's sound track, and 1000 Hz at full speed.
#   tools/clips/slowmo_sound_check.sh [work dir, default build/clips/slowmo_check]
# Exit 0 = PASS. Needs what the clip factory needs: godot 4.3 (GODOT=...), mutter, dbus-run-session, ffmpeg, numpy.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GODOT="${GODOT:-godot}"
WORK="$(realpath -m "${1:-$ROOT/build/clips/slowmo_check}")"
mkdir -p "$WORK"
rm -f "$WORK/tone.avi" "$WORK/tone.log"
dbus-run-session -- mutter --headless --wayland --virtual-monitor 640x360 --wayland-display "tf-replay-tone-$$" -- sh -c "
  env -u WAYLAND_DISPLAY '$GODOT' --display-driver x11 --path '$ROOT' --resolution 640x360 --fullscreen --fixed-fps 60 \
    --write-movie '$WORK/tone.avi' --script tools/clips/slowmo_sound_probe.gd -- speed=0.5 > '$WORK/tone.log' 2>&1" 2>/dev/null || true
LINE="$(grep -h '^PROBE_FRAMES' "$WORK/tone.log" || true)"
[ -n "$LINE" ] || { echo "FAIL  the probe did not run (see $WORK/tone.log)"; exit 1; }
python3 - "$WORK/tone.avi" $LINE <<'PY'
import subprocess, sys
import numpy as np
avi, f0, f1, f2 = sys.argv[1], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
speed = float(sys.argv[6].split("=")[1]); tone = float(sys.argv[7].split("=")[1])
pcm = subprocess.run(["ffmpeg", "-v", "error", "-i", avi, "-vn", "-ac", "1", "-ar", "48000", "-f", "f32le", "-"], capture_output=True).stdout
a = np.frombuffer(pcm, dtype=np.float32)
def peak_hz(frame_a, frame_b): # the middle of the part, clear of the switch
    x = a[int((frame_a + 20) / 60 * 48000):int((frame_b - 20) / 60 * 48000)]
    spec = np.abs(np.fft.rfft(x * np.hanning(len(x))))
    return float(np.fft.rfftfreq(len(x), 1 / 48000)[spec.argmax()]), float(np.sqrt((x ** 2).mean()))
normal, rms_n = peak_hz(f0, f1)
slow, rms_s = peak_hz(f1, f2)
ok = abs(normal - tone) < tone * 0.02 and abs(slow - tone * speed) < tone * speed * 0.02 and rms_n > 0.01 and rms_s > 0.01
print(f"{'PASS' if ok else 'FAIL'}  slow-motion sound: a {tone:.0f} Hz tone measures {normal:.0f} Hz at full speed and {slow:.0f} Hz at {speed}x "
      f"(want {tone * speed:.0f} Hz: an octave down at 0.5x); level {rms_n:.3f} / {rms_s:.3f}")
sys.exit(0 if ok else 1)
PY
