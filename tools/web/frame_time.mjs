// Frame time of the web build in headless Chrome (GAME_DESIGN 14.1 gate: 1366x768, 4x CPU slowdown, p95 33 ms or
// less for a Chromebook). Serves a build folder on 127.0.0.1 (tools/web/serve.mjs: the precompressed files when they
// exist), opens it in a fresh headless Chrome on this machine's GPU, waits for the first frame, turns on the CPU
// slowdown, lets the match run, then records every frame. Nothing leaves the machine.
// The slowdown stretches only the page's CPU work (script and wasm); the GPU is this machine's own, at full speed, so
// this is a CPU gate and says nothing about a weak GPU (a real Chromebook calibrates that).
//
//   node tools/web/frame_time.mjs [--dir build_web] [--cpu 4] [--ua desktop|chromebook] [--dpr 1]
//                                 [--warmup 10] [--seconds 20] [--out result.json] [--shot frame.png]
//                                 [--play [--play-wait 30]]   (press PLAY: measure an offline match, not the door)
//                                 [--device phone]            (an Android phone: 412x915 CSS px at DPR 2.625, touch)
//                                 [--play-at X,Y]             (where PLAY is, in CSS px; default the door's middle)
//                                 [--door-shot door.png]      (a picture of the door before PLAY)
//                                 [--heap-sample [--heap-sample-at S]] (live JS objects by allocator at the end, and S s from PLAY)
//
// Memory (feature mobile, 2026-11-25; the phone tab died with "Aw, Snap!"): every 500 ms from the first frame to the
// end it samples the wasm heap (the engine's WebAssembly.Memory, caught when the page instantiates it), the JS heap
// (Runtime.getHeapUsage: used, and the ArrayBuffer backing stores beside it) and the resident memory of this
// Chrome's renderer and GPU processes (/proc: VmRSS and RssAnon, the private part). It reports the peak of each per
// phase: door (before PLAY), play (PLAY to the measured window: the loading and the match's start), match.
//
// It prints one JSON line: the frame interval (rAF to rAF) and the engine's own work per frame (the time inside its
// requestAnimationFrame callback, which is what the CPU slowdown stretches), p50/p95/p99 in ms, the fps, the canvas
// size, the device class the game picked, the bytes the page fetched and the seconds to the first frame.
// Exit 0 = measured (or over_budget: the 3 GB kill guard); 1 = no frame; 2 = usage; 3 = over a --max-* gate; 4 = the page crashed.
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { serveBuild } from './serve.mjs';

const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, all) => {
  if (a.startsWith('--')) acc.push([a.slice(2), all[i + 1] && !all[i + 1].startsWith('--') ? all[i + 1] : '1']);
  return acc;
}, []));
const DIR = resolve(args.dir || 'build_web');
const CPU = Number(args.cpu || 4);
const DPR = Number(args.dpr || 1);
const WARMUP = Number(args.warmup || 10);
const SECONDS = Number(args.seconds || 20);
const CHROME = process.env.CHROME || 'google-chrome';
const CHROME_GL = (process.env.CHROME_GL || '--use-angle=vulkan --ignore-gpu-blocklist --enable-gpu').split(' ');
const PHONE = args.device === 'phone';
const W = PHONE ? 412 : 1366;
const H = PHONE ? 915 : 768;
const DPR_EFF = PHONE && !args.dpr ? 2.625 : DPR; // a Samsung Galaxy S-class screen (Chrome DevTools' "Galaxy S20 Ultra" is 412x915 @ 3.5; S8-S24 run 2.625-3)
const UA = {
  desktop: null, // Chrome's own (Linux): class A
  phone: 'Mozilla/5.0 (Linux; Android 14; SM-S921B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
  chromebook: 'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
}[args.ua || (PHONE ? 'phone' : 'desktop')];
if (!existsSync(join(DIR, 'index.html'))) { console.error(`frame_time: no ${DIR}/index.html`); process.exit(2); }

const server = await serveBuild(DIR);
// a page that names no server plays offline: the door's wake ping would go to the project's public server (lane websoak, 2026-11-27)
const pageQuery = /(^|&)(server|offline)=/.test(String(args.query || '')) ? args.query : [args.query, 'offline=1'].filter((q) => q && q !== '1').join('&');
const url = `${server.url}/index.html?${pageQuery}`; // --query 'server=ws://127.0.0.1:9080&transport=ws': an online match

const profile = mkdtempSync(join(tmpdir(), 'tf-frametime-'));
const chrome = spawn(CHROME, ['--headless=new', ...CHROME_GL, '--no-first-run', '--no-default-browser-check',
  '--disable-background-networking', '--disable-component-update', '--disable-sync', '--disable-default-apps',
  '--autoplay-policy=no-user-gesture-required', `--user-data-dir=${profile}`, `--window-size=${W},${H}`,
  '--remote-debugging-port=0', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
const wsUrl = await new Promise((ok, fail) => {
  let buf = '';
  chrome.stderr.on('data', (d) => { buf += d; const m = buf.match(/DevTools listening on (ws:\/\/\S+)/); if (m) ok(m[1]); });
  setTimeout(() => fail(new Error('Chrome did not start')), 20000);
});
const done = (code) => { try { chrome.kill('SIGKILL'); } catch {} server.close(); try { rmSync(profile, { recursive: true, force: true }); } catch {} process.exit(code); };

// one browser-level socket; the page is reached through a flattened session
const ws = new WebSocket(wsUrl);
await new Promise((ok) => ws.addEventListener('open', ok));
let nextId = 1;
const pending = new Map();
const consoleLines = [];
let lookReadyT = 0; // when the probe printed "[look] ready" (perf=look; LOOK_WAIT_S = 6 s of match after its camera exists)
const traceEvents = [];
// WebGL errors the browser reports (a GL id pointing at the wrong or a deleted object: INVALID_OPERATION, "object does
// not belong to this context"); Chrome logs the first 32 of a context, then "too many errors"
const WEBGL_ERR = /GL_INVALID|INVALID_(OPERATION|VALUE|ENUM|FRAMEBUFFER_OPERATION)|does not belong|deleted object|too many errors/;
const webglErrors = [];
let traceDone = () => {};
ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) { pending.get(msg.id)(msg); pending.delete(msg.id); }
  if (msg.method === 'Runtime.consoleAPICalled') consoleLines.push(msg.params.args.map((a) => a.value ?? '').join(' '));
  if (msg.method === 'Runtime.consoleAPICalled' && !lookReadyT && consoleLines.at(-1).includes('[look] ready')) lookReadyT = Date.now(); // perf=look: the match's frame froze
  if (msg.method === 'Runtime.consoleAPICalled' && WEBGL_ERR.test(consoleLines.at(-1))) webglErrors.push(consoleLines.at(-1).slice(0, 200));
  if (msg.method === 'Log.entryAdded' && WEBGL_ERR.test(msg.params.entry.text)) webglErrors.push(`${msg.params.entry.source}: ${msg.params.entry.text.slice(0, 200)}`);
  if (msg.method === 'Runtime.exceptionThrown') consoleLines.push('EXCEPTION ' + (msg.params.exceptionDetails.exception?.description || msg.params.exceptionDetails.text));
  if (msg.method === 'Inspector.targetCrashed') consoleLines.push('CRASHED renderer');
  if (msg.method === 'Tracing.dataCollected') traceEvents.push(...msg.params.value);
  if (msg.method === 'Tracing.tracingComplete') traceDone();
});
const send = (method, params = {}, sessionId) => new Promise((ok, fail) => {
  const id = nextId++;
  pending.set(id, (msg) => (msg.error ? fail(new Error(`${method}: ${msg.error.message}`)) : ok(msg.result)));
  ws.send(JSON.stringify({ id, method, params, sessionId }));
});
const { targetInfos } = await send('Target.getTargets');
const page = targetInfos.find((t) => t.type === 'page');
const { sessionId } = await send('Target.attachToTarget', { targetId: page.targetId, flatten: true });
const S = (method, params) => send(method, params, sessionId);
const evaluate = async (expression) => (await S('Runtime.evaluate', { expression, returnByValue: true })).result.value;

await S('Runtime.enable');
await S('Log.enable');
await S('Page.enable');
await S('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: DPR_EFF, mobile: PHONE });
if (PHONE) await S('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
if (UA) await S('Emulation.setUserAgentOverride', { userAgent: UA });
// every requestAnimationFrame callback is timed: its frame timestamp and the work done inside it
await S('Page.addScriptToEvaluateOnNewDocument', { source: `(() => {
  const raf = window.requestAnimationFrame.bind(window);
  const ft = window.__ft = { on: false, frames: [], mem: null };
  // the engine's wasm memory: emscripten makes it inside the module and exports it; catch the instance
  const keep = (r) => { const i = r.instance || r; if (i.exports && i.exports.memory) ft.mem = i.exports.memory; return r; };
  // the decoded audio: Godot 4.3's web build plays sounds as Web Audio samples, one AudioBuffer of float32 PCM each
  ft.audio = { n: 0, bytes: 0, sig: {}, big: [] };
  // every growth of the wasm heap: when, by how much, and the JS stack that asked (wasm frames are numbered only)
  ft.grows = [];
  const grow = WebAssembly.Memory.prototype.grow;
  WebAssembly.Memory.prototype.grow = function (pages) {
    const before = this.buffer.byteLength;
    const r = grow.call(this, pages);
    ft.grows.push({ t: performance.now(), from_mb: Math.round(before / 1e5) / 10, to_mb: Math.round(this.buffer.byteLength / 1e5) / 10,
      frame: ft.frameN || 0, stack: String(new Error().stack).split('\\n').slice(2, 14).map((l) => l.trim().slice(0, 90)) });
    return r;
  };
  ft.frameN = 0;
  // the audio output (feature mobile, 2026-11-25): Godot's worklet posts {cmd: 'read', data: n} for every 128-frame
  // quantum it could fill from the engine's ring buffer, and plays silence (a gap) for one it could not. Frames
  // delivered against the AudioContext's clock give the gap frames, with no change to the worklet.
  ft.aout = { ctx: null, samples: 0, ch: 2 };
  if (window.AudioWorkletNode) {
    const AWN = window.AudioWorkletNode;
    window.AudioWorkletNode = class extends AWN {
      constructor(ctx, name, opts) {
        super(ctx, name, opts);
        if (name !== 'godot-processor') return;
        ft.aout.ctx = ctx;
        ft.aout.ch = (opts && opts.outputChannelCount && opts.outputChannelCount[0]) || 2;
        this.port.addEventListener('message', (e) => { if (e.data && e.data.cmd === 'read') ft.aout.samples += e.data.data; });
      }
    };
  }
  // --audio-tap (feature mobile, 2026-11-25: stock vs custom web template): what the page plays. Every buffer source's
  // start (sound = channels x frames @ rate, with its playbackRate), and the level of everything that reaches the
  // speakers: a tap on each connection to the destination sums the squares and the peak per 1 s bin.
  ft.tap = { starts: {}, bins: [] };
  ft.tapOn = () => {
    const st = AudioBufferSourceNode.prototype.start;
    AudioBufferSourceNode.prototype.start = function (...a) {
      const b = this.buffer, k = b ? b.numberOfChannels + 'x' + b.length + '@' + b.sampleRate + ' r' + Math.round(this.playbackRate.value * 100) / 100 : 'none';
      ft.tap.starts[k] = (ft.tap.starts[k] || 0) + 1;
      return st.apply(this, a);
    };
    const taps = new Map();
    const conn = AudioNode.prototype.connect;
    AudioNode.prototype.connect = function (dest, ...rest) {
      const r = conn.call(this, dest, ...rest);
      if (dest instanceof AudioDestinationNode) {
        let t = taps.get(dest.context);
        if (!t) {
          t = dest.context.createScriptProcessor(4096, 2, 2);
          let bin = null;
          t.onaudioprocess = (e) => {
            const now = performance.now();
            if (!bin || now - bin.t >= 1000) { bin = { t: now, n: 0, sq: 0, peak: 0 }; ft.tap.bins.push(bin); }
            for (let c = 0; c < e.inputBuffer.numberOfChannels; c++) {
              const d = e.inputBuffer.getChannelData(c);
              for (let i = 0; i < d.length; i++) { const v = d[i]; bin.sq += v * v; if (v > bin.peak) bin.peak = v; else if (-v > bin.peak) bin.peak = -v; }
              bin.n += d.length;
            }
          };
          conn.call(t, dest.context.destination); // the processor must run; its output stays silent
          taps.set(dest.context, t);
        }
        conn.call(this, t);
      }
      return r;
    };
  };
  ft.aoutSnap = () => ft.aout.ctx ? [ft.aout.ctx.currentTime, ft.aout.samples / ft.aout.ch, ft.aout.ctx.sampleRate, ft.aout.ctx.state] : null;
  const cb = BaseAudioContext.prototype.createBuffer;
  BaseAudioContext.prototype.createBuffer = function (ch, len, rate) { ft.audio.n++; ft.audio.bytes += ch * len * 4; const k = ch + 'x' + len + '@' + rate; ft.audio.sig[k] = (ft.audio.sig[k] || 0) + 1; if (ch * len * 4 > 1e6) ft.audio.big.push([Math.round(performance.now()), k]); return cb.call(this, ch, len, rate); };
  for (const k of ['instantiate', 'instantiateStreaming']) {
    const f = WebAssembly[k];
    WebAssembly[k] = function (...a) { return f.apply(this, a).then(keep); };
  }
  window.requestAnimationFrame = (cb) => raf((t) => {
    const s = performance.now();
    ft.frameN++;
    cb(t);
    if (ft.on) ft.frames.push([t, performance.now() - s]);
  });
})();` });
// --device phone: navigator.deviceMemory as an S22+ reports it (8 GB; --device-memory N to change it). Headless Chrome
// reports the host's (capped at 8), and DeviceClass picks the Android pixel ratio from it.
const DEV_MEM = args['device-memory'] ? Number(args['device-memory']) : PHONE ? 8 : 0;
if (args['audio-tap']) await S('Page.addScriptToEvaluateOnNewDocument', { source: 'window.__ft.tapOn()' });
if (DEV_MEM) await S('Page.addScriptToEvaluateOnNewDocument', { source: `Object.defineProperty(Navigator.prototype, 'deviceMemory', { get: () => ${DEV_MEM}, configurable: true });` });
const t0 = Date.now();
let playT = 0; // when PLAY was pressed (ms, Date.now()); the match clock starts there
await S('Page.navigate', { url });
let firstFrame = 0;
for (let i = 0; i < 1200 && !firstFrame; i++) { // up to 4 minutes on a loaded machine
  await new Promise((ok) => setTimeout(ok, 200));
  if (await evaluate("document.getElementById('status') === null")) firstFrame = (Date.now() - t0) / 1000;
}
if (!firstFrame) { console.error('frame_time: the page never showed a frame'); console.error(consoleLines.slice(-10).join('\n')); done(1); }
// the memory sampler: one sample every 500 ms, peaks kept per phase
const MB = (b) => Math.round(b / 1e5) / 10;
const procs = () => { // this Chrome's processes: pid -> type (renderer, gpu-process, ...)
  const kids = new Map();
  for (const d of readdirSync('/proc')) {
    if (!/^\d+$/.test(d)) continue;
    try { const st = readFileSync(`/proc/${d}/stat`, 'utf8'); kids.set(Number(d), Number(st.slice(st.lastIndexOf(')') + 2).split(' ')[1])); } catch {}
  }
  const mine = new Set([chrome.pid]);
  for (let grew = true; grew;) { grew = false; for (const [pid, pp] of kids) if (!mine.has(pid) && mine.has(pp)) { mine.add(pid); grew = true; } }
  const out = [];
  for (const pid of mine) {
    try {
      const cmd = readFileSync(`/proc/${pid}/cmdline`, 'utf8');
      const type = (cmd.match(/--type=([a-z-]+)/) || [, 'browser'])[1];
      const st = readFileSync(`/proc/${pid}/status`, 'utf8');
      const kb = (k) => Number((st.match(new RegExp(`^${k}:\\s+(\\d+)`, 'm')) || [, 0])[1]) * 1024;
      out.push({ pid, type, rss: kb('VmRSS'), anon: kb('RssAnon') });
    } catch {}
  }
  return out;
};
// (No MEMFS walk: the export does not export FS, and touching engine.rtenv.FS calls the runtime's abort(), which
// stops the engine. The downloaded packs sit in MEMFS as JS typed arrays: they show in js_backing_mb.)
const mem = { phase: 'door', peaks: {}, steps: [], samples: 0, last: null, series: [] };
// The kill guard (2026-11-25): a Chrome the kernel kills for memory gives the design owner a GNOME pop-up. Every 2 s, from
// /proc only (a hung page cannot block it): a renderer above --kill-mb (default 3072) stops the run, writes
// "over_budget": true with the peak and when it was reached, and exits 0.
const KILL_MB = Number(args['kill-mb'] || 3072);
const guard = setInterval(() => {
  const r = procs().filter((p) => p.type === 'renderer').reduce((m, p) => Math.max(m, p.rss), 0);
  if (r / 1e6 <= KILL_MB) return;
  const out = { dir: DIR, device: PHONE ? 'phone' : 'desktop', over_budget: true, renderer_rss_mb: MB(r), kill_mb: KILL_MB,
    at_s: Math.round((Date.now() - t0) / 100) / 10, match_s: playT ? Math.round((Date.now() - playT) / 100) / 10 : null, phase: mem.phase,
    mem_peak_mb: mem.peaks, series: mem.series };
  console.log(JSON.stringify(out));
  console.error(`frame_time: over_budget: renderer ${MB(r)} MB > ${KILL_MB} at ${out.at_s} s; run stopped`);
  if (args.out) writeFileSync(args.out, JSON.stringify(out, null, 2) + '\n');
  done(0);
}, 2000);
const sampleMem = async () => {
  const [wasm, audioN, audioBytes] = await evaluate('[window.__ft.mem ? window.__ft.mem.buffer.byteLength : 0, window.__ft.audio.n, window.__ft.audio.bytes]');
  const heap = await S('Runtime.getHeapUsage');
  const ps = procs();
  const sum = (t, k) => ps.filter((p) => p.type === t).reduce((m, p) => Math.max(m, p[k]), 0);
  const row = { wasm_mb: MB(wasm), js_used_mb: MB(heap.usedSize), js_backing_mb: MB(heap.backingStorageSize || 0),
    renderer_rss_mb: MB(sum('renderer', 'rss')), renderer_anon_mb: MB(sum('renderer', 'anon')),
    gpu_rss_mb: MB(sum('gpu-process', 'rss')), gpu_anon_mb: MB(sum('gpu-process', 'anon')), audio_buffers: audioN, audio_pcm_mb: MB(audioBytes) };
  mem.last = row;
  mem.series.push([playT ? Math.round((Date.now() - playT) / 100) / 10 : null, row.renderer_anon_mb, row.wasm_mb, row.audio_buffers, row.js_backing_mb, row.gpu_anon_mb]);
  const pk = mem.peaks[mem.phase] ||= {};
  for (const [k, v] of Object.entries(row)) pk[k] = Math.max(pk[k] || 0, v);
  const last = mem.steps[mem.steps.length - 1];
  if (!last || last[2] !== row.wasm_mb) mem.steps.push([Math.round((Date.now() - t0) / 100) / 10, mem.phase, row.wasm_mb]);
  mem.samples++;
};
let memTimer = null;
const memLoop = async () => { try { await sampleMem(); } catch {} memTimer = setTimeout(memLoop, 500); };
memLoop();
// --play: the page opens on the front door since feature frontdoor, so without it this measures the menu. Press PLAY
// (the button's middle on the 1366x768 door) and wait for the match: with no server set, PLAY plays offline here.
if (args.play) {
  await new Promise((ok) => setTimeout(ok, 2000));
  if (args['door-shot']) writeFileSync(args['door-shot'], Buffer.from((await S('Page.captureScreenshot', { format: 'png' })).data, 'base64'));
  const [px, py] = (args['play-at'] || (PHONE ? '206,474' : '710,437')).split(',').map(Number);
  mem.phase = 'play';
  playT = Date.now();
  if (PHONE) { // a finger: the phone's first input is a touch, as on the design owner's phone
    await S('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: px, y: py }] });
    await S('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  } else {
    for (const type of ['mousePressed', 'mouseReleased'])
      await S('Input.dispatchMouseEvent', { type, x: px, y: py, button: 'left', clickCount: 1 });
  }
  await new Promise((ok) => setTimeout(ok, Number(args['play-wait'] || 30) * 1000));
}
mem.phase = 'match';
await S('Emulation.setCPUThrottlingRate', { rate: CPU });
await new Promise((ok) => setTimeout(ok, WARMUP * 1000));
// --cpu-profile: Chrome's sampling profiler over the measured window. The engine's wasm has no names (wasm-function[N]),
// but its JS glue does: the WebGL calls (_gl*), Web Audio (godot_audio*), the garbage collector. Self time per function
// and per group goes into the result (cpu_profile).
if (args['cpu-profile']) { await S('Profiler.enable'); await S('Profiler.setSamplingInterval', { interval: 500 }); await S('Profiler.start'); }
// --heap-sample: V8's sampling heap profiler over the measured window; read after the forced GC below, so it lists only
// what is still alive at the end, by the JS function that allocated it (heap_sample, MB). Names a JS-heap leak.
if (args['heap-sample']) { await S('HeapProfiler.enable'); await S('HeapProfiler.startSampling', { samplingInterval: 32768 }); }
// the live sampled objects by allocating function (MB, top 20), and the emscripten WebGL glue's share of them (gl_mb:
// its id tables, GL.getNewId and the gl* functions that call it; feature mobile, 2026-11-25: they grew without end)
const GL_ALLOC = /^(genObject|getNewId|registerContext|_?gl[A-Z]\w*|_?emscripten_gl\w*) /;
const readHeapSample = async () => {
  const { profile } = await S('HeapProfiler.getSamplingProfile');
  const by = {};
  const walk = (n) => {
    const f = n.callFrame, k = `${f.functionName || '(anonymous)'} ${String(f.url).split('/').pop()}:${f.lineNumber}:${f.columnNumber}`;
    by[k] = (by[k] || 0) + n.selfSize; (n.children || []).forEach(walk);
  };
  walk(profile.head);
  const gl = Object.entries(by).filter(([k]) => GL_ALLOC.test(k)).reduce((a, [, v]) => a + v, 0);
  return { gl_mb: MB(gl), top: Object.entries(by).sort((a, b) => b[1] - a[1]).slice(0, 20).map(([k, v]) => [k, MB(v)]) };
};
await evaluate('window.__ft.on = true');
const playWindowStart = Date.now();
const aout0 = await evaluate('window.__ft.aoutSnap()');
// --heap-sample-at S: also read the heap sample S seconds from PLAY (after a forced GC), so a grower shows as the
// difference between then and the end (main's bar: the GL allocators flat between 60 s and 600 s)
let heapSampleAt = null;
const endAt = Date.now() + SECONDS * 1000;
if (args['heap-sample'] && args['heap-sample-at']) {
  const at = playT + Number(args['heap-sample-at']) * 1000;
  if (at > Date.now() && at < endAt) {
    await new Promise((ok) => setTimeout(ok, at - Date.now()));
    try { await S('HeapProfiler.collectGarbage'); heapSampleAt = { match_s: Math.round((Date.now() - playT) / 100) / 10, ...(await readHeapSample()) }; }
    catch (e) { heapSampleAt = { error: String(e).slice(0, 120) }; }
  } else heapSampleAt = { error: `--heap-sample-at ${args['heap-sample-at']} is outside the measured window` };
}
await new Promise((ok) => setTimeout(ok, Math.max(0, endAt - Date.now())));
let cpuProfile = null;
if (args['cpu-profile']) {
  const { profile } = await S('Profiler.stop');
  const self = new Map();
  const byId = new Map(profile.nodes.map((n) => [n.id, n]));
  profile.samples.forEach((id, i) => self.set(id, (self.get(id) || 0) + (profile.timeDeltas[i] || 0) / 1000));
  const group = (cf) => /^\(/.test(cf.functionName) ? cf.functionName : /wasm/.test(cf.url) || /^(\$|wasm-function)/.test(cf.functionName) ? 'wasm (engine)'
    : /^_?(emscripten_)?gl[A-Z]|webgl/i.test(cf.functionName) || /GL\./.test(cf.functionName) ? 'WebGL glue (render API)'
    : /audio|Audio|Sample/.test(cf.functionName) ? 'Web Audio glue' : 'other JS';
  const fn = new Map(), grp = new Map();
  for (const [id, ms] of self) {
    const cf = byId.get(id).callFrame;
    const k = `${cf.functionName || '(anonymous)'} ${cf.url ? cf.url.split('/').pop() : ''}`.trim();
    fn.set(k, (fn.get(k) || 0) + ms);
    grp.set(group(cf), (grp.get(group(cf)) || 0) + ms);
  }
  const top = (m, n) => [...m].sort((a, b) => b[1] - a[1]).slice(0, n).map(([k, v]) => [k, Math.round(v)]);
  cpuProfile = { window_s: SECONDS, groups_ms: top(grp, 12), top_functions_ms: top(fn, 20) };
  if (args['cpu-profile'] !== '1') writeFileSync(args['cpu-profile'], JSON.stringify(profile));
}
const frames = await evaluate('window.__ft.on = false, window.__ft.frames');
const aout1 = await evaluate('window.__ft.aoutSnap()');
// the audio output over the measured window: frames the AudioContext played, frames the engine delivered, the gap
// (silence put in by the worklet: an audible click or drop-out when the engine plays its sounds as a stream)
const aout = aout0 && aout1 ? (() => {
  const played = Math.round((aout1[0] - aout0[0]) * aout1[2]), got = Math.round(aout1[1] - aout0[1]);
  return { ctx_state: aout1[3], rate: aout1[2], played_frames: played, delivered_frames: got, gap_frames: Math.max(0, played - got),
    gap_quanta: Math.round(Math.max(0, played - got) / 128), gap_pct: played ? Math.round(Math.max(0, played - got) / played * 1000) / 10 : null };
})() : null;
if (!Array.isArray(frames)) { // the page is gone (a renderer crash shows Chrome's error page, which has no __ft)
  const out = { dir: DIR, device: PHONE ? 'phone' : 'desktop', crashed: true, url_now: await evaluate('location.href').catch(() => null),
    match_s_last: mem.series.filter((r) => r[0] !== null).at(-1)?.[0] ?? null, mem_peak_mb: mem.peaks, mem_series: mem.series, console_tail: consoleLines.slice(-30) };
  console.log(JSON.stringify({ crashed: true, match_s_last: out.match_s_last, url_now: out.url_now }));
  console.error('frame_time: the page lost its probe (crash or reload); see console_tail');
  if (args.out) writeFileSync(args.out, JSON.stringify(out, null, 2) + '\n');
  if (args.console) writeFileSync(args.console, consoleLines.join('\n') + '\n');
  done(4);
}
const navStart = await evaluate('performance.timeOrigin');
const canvas = await evaluate("(() => { const c = document.querySelector('canvas'); return [c.width, c.height, window.devicePixelRatio]; })()");
const gpu = await evaluate("(() => { const gl = document.createElement('canvas').getContext('webgl2'); const x = gl && gl.getExtension('WEBGL_debug_renderer_info'); return x ? gl.getParameter(x.UNMASKED_RENDERER_WEBGL) : 'unknown'; })()");
await S('Emulation.setCPUThrottlingRate', { rate: 1 });
clearTimeout(memTimer);
try { await sampleMem(); } catch {}
clearInterval(guard);
// --mem-dump: Chrome's own memory-infra dump of every process after the match (what each allocator holds: v8, the
// ArrayBuffer partition, malloc, the GPU's textures), the part of Chrome's memory a /proc number cannot split
let memDump = null;
if (args['mem-dump']) {
  try {
    await send('Tracing.start', { traceConfig: { includedCategories: ['disabled-by-default-memory-infra'], memoryDumpConfig: { triggers: [] } }, transferMode: 'ReportEvents' });
    await send('Tracing.requestMemoryDump', { levelOfDetail: 'detailed' });
    const complete = new Promise((ok) => { traceDone = ok; });
    await send('Tracing.end');
    await complete;
    const names = {};
    for (const e of traceEvents) if (e.ph === 'M' && e.name === 'process_name') names[e.pid] = e.args.name;
    memDump = {};
    for (const e of traceEvents) {
      const al = e.ph === 'v' && e.args && e.args.dumps && e.args.dumps.allocators;
      if (!al) continue;
      const who = names[e.pid] || String(e.pid);
      if (!/Renderer|GPU/i.test(who)) continue;
      const rows = {};
      for (const [k, v] of Object.entries(al)) {
        const depth = k.split('/').length;
        const keep = args['mem-dump'] === 'all' ? depth <= 3 : depth === 1 || /^(v8\/main\/heap|partition_alloc\/partitions|gpu\/gl|malloc\/partitions|web_audio)/.test(k) && depth <= 4; // --mem-dump all: every allocator 3 deep
        const size = v.attrs && v.attrs.size ? parseInt(v.attrs.size.value, 16) : 0;
        if (keep && size >= (args['mem-dump'] === 'all' ? 1e6 : 2e6)) rows[k] = MB(size);
      }
      memDump[`${who} ${e.pid}`] = Object.fromEntries(Object.entries(rows).sort((a, b) => b[1] - a[1]).slice(0, args['mem-dump'] === 'all' ? 60 : 18));
    }
  } catch (e) { memDump = { error: String(e) }; }
}
// --smaps: the main renderer's resident memory by mapping (Linux): the wasm heap (the mapping as big as the wasm
// memory), code (executable anonymous: the compiled wasm and JS), and each named anonymous region Chrome labels
// ([anon:partition_alloc], [anon:v8], ...). The allocator dump above leaves out the wasm heap and the code.
let smaps = null;
if (args.smaps) {
  try {
    const wasmBytes = await evaluate('window.__ft.mem ? window.__ft.mem.buffer.byteLength : 0');
    const r = procs().filter((p) => p.type === 'renderer').sort((a, b) => b.anon - a.anon)[0];
    const text = readFileSync(`/proc/${r.pid}/smaps`, 'utf8');
    const groups = {};
    let cur = null;
    for (const line of text.split('\n')) {
      const h = line.match(/^([0-9a-f]+)-([0-9a-f]+) (\S+) \S+ \S+ \S+\s*(.*)$/);
      if (h) {
        const size = parseInt(h[2], 16) - parseInt(h[1], 16);
        const name = size === wasmBytes ? 'wasm heap' : h[3].includes('x') && (!h[4] || h[4].startsWith('[anon')) ? 'code (anon exec)' : h[4] || '[anon]';
        cur = groups[name] ||= { rss: 0, anon: 0 };
        continue;
      }
      const f = line.match(/^(Rss|Anonymous):\s+(\d+) kB/);
      if (f && cur) cur[f[1] === 'Rss' ? 'rss' : 'anon'] += Number(f[2]) * 1024;
    }
    smaps = Object.fromEntries(Object.entries(groups).filter(([, g]) => g.anon >= 1e6).sort((a, b) => b[1].anon - a[1].anon)
      .slice(0, 16).map(([k, g]) => [k, MB(g.anon)]));
  } catch (e) { smaps = { error: String(e).slice(0, 120) }; }
}
// what the match holds once garbage is collected (a peak can include garbage V8 had not collected yet)
try { await S('HeapProfiler.enable'); await S('HeapProfiler.collectGarbage'); mem.phase = 'after_gc'; await sampleMem(); } catch {}
let heapSample = null;
if (args['heap-sample']) {
  try { heapSample = await readHeapSample(); await S('HeapProfiler.stopSampling'); } catch (e) { heapSample = { error: String(e).slice(0, 120) }; }
}
if (args.shot) writeFileSync(args.shot, Buffer.from((await S('Page.captureScreenshot', { format: 'png' })).data, 'base64'));

// several callbacks can share one frame timestamp: a frame is one timestamp, its work the sum
const byFrame = new Map();
for (const [t, w] of frames) byFrame.set(t, (byFrame.get(t) || 0) + w);
const stamps = [...byFrame.keys()].sort((a, b) => a - b);
const intervals = stamps.slice(1).map((t, i) => t - stamps[i]).sort((a, b) => a - b);
const work = [...byFrame.values()].sort((a, b) => a - b);
const pct = (xs, p) => (xs.length ? Math.round(xs[Math.min(xs.length - 1, Math.floor(p * xs.length))] * 10) / 10 : null);
const classLine = consoleLines.find((l) => l.includes('[device class]')) || '';
const result = {
  dir: DIR, ua: args.ua || (PHONE ? 'phone' : 'desktop'), device: PHONE ? 'phone' : 'desktop', viewport: [W, H], cpu_slowdown: CPU, dpr: DPR_EFF, seconds: SECONDS,
  first_frame_s: firstFrame, look_ready_s: playT && lookReadyT ? Math.round((lookReadyT - playT) / 100) / 10 : null, fetched_mb: Math.round(server.stats.bytes / 1e4) / 100,
  frames: stamps.length, fps: Math.round((stamps.length / SECONDS) * 10) / 10,
  interval_ms: { p50: pct(intervals, 0.5), p95: pct(intervals, 0.95), p99: pct(intervals, 0.99) },
  work_ms: { p50: pct(work, 0.5), p95: pct(work, 0.95), p99: pct(work, 0.99) },
  canvas: canvas.slice(0, 2), page_pixel_ratio: canvas[2], device_class: classLine, gpu,
  cpu_profile: cpuProfile, heap_sample: heapSample, heap_sample_at: heapSampleAt,
  webgl_errors: { n: webglErrors.length, first: webglErrors.slice(0, 8) }, shader_errors: consoleLines.filter((l) => /SHADER ERROR|Shader compilation failed|does not exist\. Create it/.test(l)).length, mem_peak_mb: mem.peaks, mem_dump_mb: memDump, smaps_anon_mb: smaps,
  // the same sound decoded again: channels x frames @ rate, how many AudioBuffers of it (top 8, more than one)
  audio_repeats: Object.entries(await evaluate('window.__ft.audio.sig')).filter((e) => e[1] > 1).sort((a, b) => b[1] - a[1]).slice(0, 8),
  audio_distinct: Object.keys(await evaluate('window.__ft.audio.sig')).length,
  // the biggest sounds decoded: channels x frames @ rate, MB of one, how many times
  audio_biggest: Object.entries(await evaluate('window.__ft.audio.sig')).map(([k, n]) => { const [c, rest] = k.split('x'); return [k, MB(Number(c) * Number(rest.split('@')[0]) * 4), n]; }).sort((a, b) => b[1] - a[1]).slice(0, 5), mem_wasm_steps: mem.steps, mem_samples: mem.samples,
  // series: [match s (from PLAY), renderer anon, wasm, AudioBuffers made, ArrayBuffers, GPU anon] every 500 ms
  mem_series: mem.series, wasm_grows: (await evaluate('window.__ft.grows')).map((g) => ({ ...g, match_s: playT ? Math.round((g.t + navStart - playT) / 100) / 10 : null })),
  // AudioBuffers over 1 MB: [match s, channels x frames @ rate] (a big sound registered late grows the wasm heap)
  audio_big: (await evaluate('window.__ft.audio.big')).map(([t, k]) => [playT ? Math.round((t + navStart - playT) / 100) / 10 : null, k]),
  audio_out: aout,
  // --audio-tap: buffer starts per sound, and the speaker level (RMS and peak, dBFS) at the door (before PLAY) and in
  // the measured window
  audio_tap: args['audio-tap'] ? await (async () => {
    const t = await evaluate('JSON.stringify(window.__ft.tap)').then(JSON.parse);
    const at = (b) => (b.t + navStart - playT) / 1000, db = (x) => (x > 0 ? Math.round(20 * Math.log10(x) * 10) / 10 : -999);
    const lvl = (bins) => { const n = bins.reduce((a, b) => a + b.n, 0), sq = bins.reduce((a, b) => a + b.sq, 0);
      return { bins: bins.length, rms_db: db(Math.sqrt(sq / Math.max(1, n))), peak_db: db(Math.max(0, ...bins.map((b) => b.peak))),
        silent_bins: bins.filter((b) => b.peak === 0).length }; };
    const winFrom = (playWindowStart - playT) / 1000;
    return { starts_total: Object.values(t.starts).reduce((a, b) => a + b, 0), starts: Object.fromEntries(Object.entries(t.starts).sort((a, b) => b[1] - a[1])),
      door: lvl(t.bins.filter((b) => playT && at(b) < 0)), match: lvl(t.bins.filter((b) => playT && at(b) >= winFrom)) };
  })() : undefined,
  net_lines: consoleLines.filter((l) => /\[net|connect|WELCOME|offline/i.test(l)).slice(0, 4).map((l) => l.slice(0, 120)),
};
// --max-renderer-mb / --max-wasm-mb / --max-audio-ratio: the phone memory gate (feature mobile, PROGRESS.md step 2).
// The peaks are over door, play and match. The audio ratio is AudioBuffers made per distinct sound: a sound decoded
// once is 1; the 4.3 runtime's copy on every play made 815 buffers of 21 sounds (39).
const peakOf = (k) => Math.max(0, ...['door', 'play', 'match'].map((p) => (mem.peaks[p] || {})[k] || 0));
const gate = [];
const audioRatio = Math.round((mem.last ? mem.last.audio_buffers : 0) / Math.max(1, result.audio_distinct) * 100) / 100;
result.gate = { renderer_anon_peak_mb: peakOf('renderer_anon_mb'), wasm_peak_mb: peakOf('wasm_mb'), audio_ratio: audioRatio };
if (args['max-renderer-mb'] && peakOf('renderer_anon_mb') > Number(args['max-renderer-mb'])) gate.push(`renderer private peak ${peakOf('renderer_anon_mb')} MB > ${args['max-renderer-mb']}`);
if (args['max-wasm-mb'] && peakOf('wasm_mb') > Number(args['max-wasm-mb'])) gate.push(`wasm heap peak ${peakOf('wasm_mb')} MB > ${args['max-wasm-mb']}`);
if (args['max-audio-ratio'] && audioRatio > Number(args['max-audio-ratio'])) gate.push(`AudioBuffers per sound ${audioRatio} > ${args['max-audio-ratio']}`);
// --flat-from S [--flat-pct 5]: the crash guard (2026-11-25). After the warm-up (S seconds from PLAY) neither the
// renderer's private memory nor the wasm heap may grow: the peak after S over the peak of the 15 s before S, at most
// flat-pct % more. A run that ends before S + 60 s cannot show it and fails.
if (args['flat-from']) {
  const from = Number(args['flat-from']), pctMax = Number(args['flat-pct'] || 5), last = mem.series.filter((r) => r[0] !== null).at(-1);
  const peak = (i, a, b) => Math.max(0, ...mem.series.filter((r) => r[0] !== null && r[0] > a && r[0] <= b).map((r) => r[i]));
  const flat = {};
  for (const [i, k] of [[1, 'renderer_anon'], [2, 'wasm']]) {
    const early = peak(i, from - 15, from), late = peak(i, from, Infinity);
    flat[k] = { early_peak_mb: early, late_peak_mb: late, growth_pct: early ? Math.round((late / early - 1) * 1000) / 10 : null };
    if (!early || late > early * (1 + pctMax / 100)) gate.push(`${k} grew ${flat[k].growth_pct} % after ${from} s (${early} -> ${late} MB; bar ${pctMax} %)`);
  }
  flat.until_s = last ? last[0] : 0;
  if (!last || last[0] < from + 60) gate.push(`flat: the run ended at ${flat.until_s} s, before ${from + 60} s`);
  result.gate.flat = flat;
}
result.gate.fails = gate;
console.log(JSON.stringify(result));
for (const f of gate) console.error(`FAIL frame_time: ${f}`);
if (args.out) writeFileSync(args.out, JSON.stringify(result, null, 2) + '\n');
if (args.console) writeFileSync(args.console, consoleLines.join('\n') + '\n'); // --console log.txt: the page's console
done(gate.length ? 3 : 0);
