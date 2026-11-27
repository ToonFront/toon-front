#!/usr/bin/env bash
# The phone memory gate (feature mobile, 2026-11-25; the design owner's phone tab died with "Aw, Snap!"). Plays a 60 s offline
# match of a web build in headless Chrome, emulated as an Android phone (412x915 CSS px, DPR 2.625, touch), and fails
# when the page's memory grows after the warm-up or goes over the phone budget. Run it through the slot gate:
#   tools/web/phone_gate.sh [build_web] [extra frame_time.mjs options, e.g. --query ...]
# The bars (2026-11-25; PROGRESS.md step 2 says where each number comes from):
#   flat            the crash guard, first: the renderer's private memory (RssAnon) and the wasm heap may grow at most
#                   5 % from the 60 s warm-up (from PLAY) to the end of a 180 s match. The 4.3 runtime's audio copies grew
#                   without end (24.5 AudioBuffers per sound, about 1 GB): that is what killed the tab.
#   renderer        512 MB (PHONE_RENDERER_MB): the renderer's private memory at its peak over the door, the loading
#                   and the match. A WORKING number, not a cited one: no primary source gives Chrome on Android's
#                   per-tab limit (it is the OS low-memory killer's call); the design owner's S22+ settles it after the deploy
#   wasm heap       192 MB  Android Chromium has failed to grow wasm memory past ~256 MB (Unity issue tracker,
#                           "WebGL Android memory growth above 256MB causes Could Not Allocate errors"); 25 % margin
#   AudioBuffers    2 per distinct sound: a sound is decoded once (the 4.3 runtime made 39 per sound)
# frame_time.mjs stops any run whose renderer passes 3 GB (over_budget) before the kernel kills Chrome.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
dir="${1:-build_web}"; shift || true
out="${PHONE_GATE_OUT:-.runs/phone_gate}"; mkdir -p "$out"
node tools/web/frame_time.mjs --dir "$dir" --device phone --cpu 1 --play --play-wait 30 --warmup 2 --seconds "${PHONE_GATE_SECONDS:-150}" \
  --flat-from 60 --flat-pct 5 --max-wasm-mb 192 --max-renderer-mb "${PHONE_RENDERER_MB:-512}" --max-audio-ratio 2 \
  --out "$out/result.json" --shot "$out/match.png" "$@" >/dev/null || rc=$?
node -e 'const r = JSON.parse(require("fs").readFileSync(process.argv[1])); if (r.over_budget) { console.log(`FAIL phone_gate (${r.dir}): over_budget, renderer ${r.renderer_rss_mb} MB at ${r.match_s} s, run stopped`); process.exit(3); }
  if (r.crashed) { console.log(`FAIL phone_gate (${r.dir}): the page crashed at ${r.match_s_last} s (renderer peak ${JSON.stringify(r.mem_peak_mb)})`); process.exit(4); }
  const g = r.gate;
  const row = (name, v, bar) => console.log(`${v <= bar ? "PASS" : "FAIL"}  ${name.padEnd(26)} ${String(v).padStart(7)}  bar ${bar}`);
  if (g.flat) for (const k of ["renderer_anon", "wasm"]) row(`${k} growth % after 60 s`, g.flat[k].growth_pct, 5);
  row("renderer private peak MB", g.renderer_anon_peak_mb, Number(process.argv[2]));
  row("wasm heap peak MB", g.wasm_peak_mb, 192);
  row("AudioBuffers per sound", g.audio_ratio, 2);
  console.log(`${g.fails.length ? "FAIL" : "PASS"} phone_gate (${r.dir}): fps ${r.fps}, canvas ${r.canvas.join("x")}, ${r.device_class.replace(/\x1b\[[0-9;]*m/g, "")}`);' \
  "$out/result.json" "${PHONE_RENDERER_MB:-512}"
exit "${rc:-0}"
