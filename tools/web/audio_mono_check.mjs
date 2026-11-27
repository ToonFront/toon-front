// The mono AudioBuffer patch must not change the sound (feature mobile, 2026-11-25; tools/web/patch_audio.mjs patches 3-6).
// Godot 4.3 registers every web sound as stereo; the patch keeps a sound whose two channels are equal as ONE channel and
// up-mixes it at the bus input (a gain node: 2 channels, "explicit", "speakers"). This renders one test sound through
// Godot's bus input (a 6-way channel splitter, "discrete", into a 2-input merger) in an OfflineAudioContext:
//   unpatched   a stereo buffer with L = R, straight into the splitter
//   patched     the mono buffer, through the up-mix, into the splitter
//   no up-mix   the mono buffer straight into the splitter: the fail-first case (the right channel goes silent)
// PASS when patched equals unpatched sample for sample on both channels AND no up-mix differs (the check can fail).
// Registration (2026-11-25): the patch's OWN registration code (PATCHES in patch_audio.mjs, run as it is)
// must keep a sound stereo when its channels differ in one sample only, at the first or the last frame, and keep that
// sample; a sound with equal channels becomes 1 channel. Fail-first: the unpatched code keeps the equal sound at 2
// channels, and a mutant whose loop stops one frame early makes the last-frame stereo sound mono: both must be caught.
//   node tools/web/audio_mono_check.mjs
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { PATCHES } from './patch_audio.mjs';

const profile = mkdtempSync(join(tmpdir(), 'tf-mono-'));
const chrome = spawn(process.env.CHROME || 'google-chrome', ['--headless=new', '--no-first-run', `--user-data-dir=${profile}`,
  '--remote-debugging-port=0', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
const wsUrl = await new Promise((ok, fail) => {
  let buf = '';
  chrome.stderr.on('data', (d) => { buf += d; const m = buf.match(/DevTools listening on (ws:\/\/\S+)/); if (m) ok(m[1]); });
  setTimeout(() => fail(new Error('Chrome did not start')), 20000);
});
const ws = new WebSocket(wsUrl);
await new Promise((ok) => ws.addEventListener('open', ok));
let id = 1;
const pending = new Map();
ws.addEventListener('message', (ev) => { const m = JSON.parse(ev.data); if (pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); } });
const send = (method, params = {}, sessionId) => new Promise((ok) => { const i = id++; pending.set(i, ok); ws.send(JSON.stringify({ id: i, method, params, sessionId })); });
const { result: { targetInfos } } = await send('Target.getTargets');
const { result: { sessionId } } = await send('Target.attachToTarget', { targetId: targetInfos.find((t) => t.type === 'page').targetId, flatten: true });
const page = `(async () => {
  const RATE = 48000, N = RATE; // one second
  const sig = new Float32Array(N);
  let s = 1; // a fixed noise plus a sine: every sample differs
  for (let i = 0; i < N; i++) { s = (s * 16807) % 2147483647; sig[i] = 0.5 * Math.sin(i * 0.05) + 0.3 * (s / 2147483647 - 0.5); }
  const render = async (mode) => {
    const ctx = new OfflineAudioContext(2, N, RATE);
    const buf = ctx.createBuffer(mode === 'unpatched' ? 2 : 1, N, RATE);
    buf.copyToChannel(sig, 0, 0);
    if (mode === 'unpatched') buf.copyToChannel(sig, 1, 0);
    const src = ctx.createBufferSource(); src.buffer = buf;
    const split = ctx.createChannelSplitter(6); // Godot's bus input: NUMBER_OF_WEB_CHANNELS = 6, outputs L 0 and R 1
    const merge = ctx.createChannelMerger(2);
    split.connect(merge, 0, 0); split.connect(merge, 1, 1);
    merge.connect(ctx.destination);
    if (mode === 'patched') {
      const up = ctx.createGain(); up.channelCount = 2; up.channelCountMode = 'explicit'; up.channelInterpretation = 'speakers';
      src.connect(up); up.connect(split);
    } else src.connect(split);
    src.start();
    const out = await ctx.startRendering();
    return [out.getChannelData(0), out.getChannelData(1)];
  };
  const a = await render('unpatched'), b = await render('patched'), c = await render('no_upmix');
  const diff = (x, y) => { let m = 0; for (let ch = 0; ch < 2; ch++) for (let i = 0; i < N; i++) m = Math.max(m, Math.abs(x[ch][i] - y[ch][i])); return m; };
  let energy = 0; for (let i = 0; i < N; i++) energy += a[1][i] * a[1][i];
  return JSON.stringify({ frames: N, right_energy_unpatched: Math.round(energy), max_diff_patched: diff(a, b), max_diff_no_upmix: diff(a, c) });
})()`;
const [, regOriginal, regPatched] = PATCHES.find((p) => p[0] === 'mono when both channels match');
const regMutant = regPatched.replace('i<framesTotal;', 'i<framesTotal-1;');
if (regMutant === regPatched) { console.log('FAIL audio_mono_check: the mutant did not change the patch (loop text moved?)'); process.exit(1); }
const reg = `(() => {
  const ctx = new OfflineAudioContext(2, 1024, 48000), GodotAudio = { ctx };
  const run = (code, l, r) => new Function('GodotAudio', 'numberOfChannels', 'framesTotal', 'sampleRate', 'subLeft', 'subRight',
    code + 'return [audioBuffer.numberOfChannels, audioBuffer.getChannelData(audioBuffer.numberOfChannels - 1)[framesTotal - 1], audioBuffer.getChannelData(audioBuffer.numberOfChannels - 1)[0]];')(GodotAudio, 2, l.length, 48000, l, r);
  const N = 1000, L = new Float32Array(N).map((_, i) => Math.sin(i * 0.1));
  const lastDiff = L.slice(); lastDiff[N - 1] += 1e-6; const firstDiff = L.slice(); firstDiff[0] += 1e-6;
  const p = ${JSON.stringify(regPatched)}, o = ${JSON.stringify(regOriginal)}, m = ${JSON.stringify(regMutant)};
  return JSON.stringify({ equal: run(p, L, L.slice()), last: run(p, L, lastDiff), first: run(p, L, firstDiff),
    unpatched_equal: run(o, L, L.slice()), mutant_last: run(m, L, lastDiff), want_last: lastDiff[N - 1], want_first: firstDiff[0] });
})()`;
const gr = await send('Runtime.evaluate', { expression: reg, returnByValue: true }, sessionId);
if (!gr.result.result || gr.result.exceptionDetails) { console.log('FAIL audio_mono_check registration: ' + JSON.stringify(gr.result.exceptionDetails || gr).slice(0, 400)); process.exit(1); }
const g = JSON.parse(gr.result.result.value);
const regOk = g.equal[0] === 1 && g.last[0] === 2 && g.last[1] === g.want_last && g.first[0] === 2 && g.first[2] === g.want_first;
const regCanFail = g.unpatched_equal[0] === 2 && g.mutant_last[0] === 1;
console.log(`${regOk && regCanFail ? 'PASS' : 'FAIL'} audio_mono_check registration: equal channels -> ${g.equal[0]} ch (want 1), last frame differs -> ${g.last[0]} ch (want 2, sample kept ${g.last[1] === g.want_last}), first frame differs -> ${g.first[0]} ch (want 2, kept ${g.first[2] === g.want_first}); fail-first: unpatched equal -> ${g.unpatched_equal[0]} ch, mutant (loop stops 1 early) last-differs -> ${g.mutant_last[0]} ch (both must be caught)`);
const r = await send('Runtime.evaluate', { expression: page, awaitPromise: true, returnByValue: true }, sessionId);
chrome.kill('SIGKILL'); try { rmSync(profile, { recursive: true, force: true }); } catch {}
const v = JSON.parse(r.result.result.value);
const ok = v.right_energy_unpatched > 0 && v.max_diff_patched === 0 && v.max_diff_no_upmix > 0.1;
console.log(`${ok ? 'PASS' : 'FAIL'} audio_mono_check: patched vs unpatched max diff ${v.max_diff_patched} (bar 0), no up-mix ${v.max_diff_no_upmix.toFixed(3)} (must differ), ${v.frames} frames, right energy ${v.right_energy_unpatched}`);
process.exit(ok && regOk && regCanFail ? 0 : 1);
