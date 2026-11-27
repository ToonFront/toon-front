// The web leak soak (feature leaks, 2026-11-25; brief step 4). Serves a soak build (tools/leak/web_soak_build.sh) on
// 127.0.0.1, opens it in a fresh headless Chrome on this machine, and lets the build's LeakSoak driver play matches
// back to back: offline (door -> match -> results -> door, the next map) or online against a local native server.
// Every 5 s it records: the wasm heap, the JS heap (used and ArrayBuffer backing), the renderer's resident and private
// memory (/proc), the AudioBuffers made, the live WebGL objects (create* minus delete* per kind), the DOM's nodes and
// JS event listeners (Memory.getDOMCounters), and the engine's own counters the driver prints ([leaksoak] lines).
// The Chrome launch, the wasm-memory catch and the memory sampler are copied from feature mobile's tools/web/frame_time.mjs.
// Nothing leaves the machine; the run stops itself when a renderer passes 3 GB (--kill-mb).
//
//   node tools/leak/web_soak.mjs --dir <build_web> [--device phone] [--minutes 10] [--cap 150] [--audio stream]
//        [--server ws://127.0.0.1:PORT] [--out result.json] [--heap-sample 16384] [--cpu 4] [--map cove]
//        [--via door|stay|mix] [--plant js,gl,audio,nodes,slow] [--sample-s 10] [--min-matches 2]
// Lane websoak (2026-11-27): the long session. One tab plays match after match (the driver's via= and, online, the
// game's own stay=1). Every --sample-s it also records the frame time of that window (rAF to rAF, and the work inside
// the callback: p50, p95), the live AudioBuffers (a FinalizationRegistry counts the ones the GC took back) and the GL
// programs. Between matches (the door, or the results step) it takes one "gap" sample after a forced GC: the level
// (each gap row also carries kinds: the AudioBuffers made so far by channels x frames @ rate, so two gaps name the
// sounds a later match decoded again; every row carries load1, this machine's load, to read a slow window against).
// the bars compare from match to match. --cpu N slows the page's CPU (default 4 on --device phone, as an S22-class
// phone against this machine). The page can only resolve 127.0.0.1: a soak never reaches the live server or site.
// --bare: the control. No page hooks (wasm, AudioBuffer, WebGL), no Runtime.enable (no console messages held for
// CDP), no 5 s sampler: only a forced GC and Runtime.getHeapUsage every 2 min, a slope in MB/min, exit 0. It separates
// the game and the engine glue from this tool's own retainers.
// --heap-sample <bytes>: V8's sampling heap profiler runs from the first frame; at the end, after a forced GC, the
// sampled allocations still alive are summed by function and by stack (<out>.heap.txt, top lines as HEAP): what holds
// the JS heap that grew. Off by default (it costs a little time per allocation).
// Bars (as tests/suites/leak_soak.gd): in the matches after the first, the slope over the last 60 % of each, mean under
// 1 %/min and no match over 3;
// the values at the door (or, online, 20-40 s into a match) after the last match equal those after the first within 2 %.
// A counter the known 4.3 audio leak moves (audio_buffers, wasm, objects with --audio sample) is reported, not gated,
// unless --audio stream took the sample path out.
// Exit 0 = all bars pass; 3 = a bar failed; 1 = no frame or fewer than 2 matches; 4 = the page crashed.
import { spawn } from 'node:child_process';
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { loadavg, tmpdir } from 'node:os';
import { serveBuild } from '../web/serve.mjs';
import { score } from './web_soak_bars.mjs';

const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, all) => {
  if (a.startsWith('--')) acc.push([a.slice(2), all[i + 1] && !all[i + 1].startsWith('--') ? all[i + 1] : '1']);
  return acc;
}, []));
const DIR = resolve(args.dir || 'build_web');
const PHONE = args.device === 'phone';
const W = PHONE ? 412 : 1366, H = PHONE ? 915 : 768, DPR = PHONE ? 2.625 : 1;
const MINUTES = Number(args.minutes || 10);
const AUDIO = args.audio || 'sample';
const KILL_MB = Number(args['kill-mb'] || 3072);
const UA = PHONE ? 'Mozilla/5.0 (Linux; Android 14; SM-S906B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36' : null;
const CPU = Number(args.cpu || (PHONE ? 4 : 1));
const SAMPLE_S = Number(args['sample-s'] || 10);
const MAP = args.map || 'cove';
const query = ['soak=1', `cap_s=${args.cap || 150}`, `soak_audio=${AUDIO}`, `via=${args.via || 'mix'}`, `map=${MAP}`].concat(args.plant ? [`plant=${args.plant}`] : [])
  .concat(args.server ? [`server=${args.server}`, 'transport=ws', 'door=1', 'stay=1'] : ['offline=1']).join('&');

const server = await serveBuild(DIR);
const profile = mkdtempSync(join(tmpdir(), 'tf-leaksoak-'));
const chrome = spawn(process.env.CHROME || 'google-chrome', ['--headless=new', ...(process.env.CHROME_GL || '--use-angle=vulkan --ignore-gpu-blocklist --enable-gpu').split(' '),
  '--no-first-run', '--no-default-browser-check', '--disable-background-networking', '--disable-component-update', '--disable-sync',
  '--disable-default-apps', '--autoplay-policy=no-user-gesture-required', `--user-data-dir=${profile}`, `--window-size=${W},${H}`,
  '--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1 , EXCLUDE localhost', '--remote-debugging-port=0', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
const wsUrl = await new Promise((ok, fail) => {
  let buf = '';
  chrome.stderr.on('data', (d) => { buf += d; const m = buf.match(/DevTools listening on (ws:\/\/\S+)/); if (m) ok(m[1]); });
  setTimeout(() => fail(new Error('Chrome did not start')), 20000);
});
const done = (code) => { try { chrome.kill('SIGKILL'); } catch {} server.close(); try { rmSync(profile, { recursive: true, force: true }); } catch {} process.exit(code); };

const ws = new WebSocket(wsUrl);
await new Promise((ok) => ws.addEventListener('open', ok));
let nextId = 1, crashed = false;
const pending = new Map();
const engine = []; // [t_s, phase, n, {objects, nodes, orphans, resources, static_mb}]
const consoleTail = [], rescues = []; // rescues: the driver left a dead online match by the door (lost, stalled)
let phase = 'door', n = 0, map = '', phaseAt = Date.now(), gapDone = false;
ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) { pending.get(msg.id)(msg); pending.delete(msg.id); }
  if (msg.method === 'Inspector.targetCrashed') crashed = true;
  if (msg.method !== 'Runtime.consoleAPICalled') return;
  const line = msg.params.args.map((a) => a.value ?? '').join(' ');
  consoleTail.push(line); if (consoleTail.length > 40) consoleTail.shift();
  const rs = line.match(/\[leaksoak\] rescue kind=(\w+) n=(\d+)/);
  if (rs) rescues.push({ t: Math.round((Date.now() - t0) / 100) / 10, kind: rs[1], n: Number(rs[2]) });
  const m = line.match(/\[leaksoak\] (?:t=[\d.]+ )?phase=(\w+) n=(\d+)(.*)/);
  if (!m) return;
  if (m[1] !== phase || Number(m[2]) !== n) { phaseAt = Date.now(); gapDone = false; }
  phase = m[1]; n = Number(m[2]);
  const mm = m[3].match(/ map=(\w+)/); if (mm) map = mm[1];
  const kv = Object.fromEntries([...m[3].matchAll(/(\w+)=([\d.]+)/g)].map((x) => [x[1], Number(x[2])]));
  if ('objects' in kv) engine.push([Math.round((Date.now() - t0) / 100) / 10, phase, n, kv]);
});
const send = (method, params = {}, sessionId) => new Promise((ok, fail) => {
  const id = nextId++;
  pending.set(id, (msg) => (msg.error ? fail(new Error(`${method}: ${msg.error.message}`)) : ok(msg.result)));
  ws.send(JSON.stringify({ id, method, params, sessionId }));
});
const { targetInfos } = await send('Target.getTargets');
const { sessionId } = await send('Target.attachToTarget', { targetId: targetInfos.find((t) => t.type === 'page').targetId, flatten: true });
const S = (method, params) => send(method, params, sessionId);
const evaluate = async (expression) => (await S('Runtime.evaluate', { expression, returnByValue: true })).result.value;
const BARE = !!args.bare;
if (!BARE) await S('Runtime.enable');
await S('Page.enable');
await S('Inspector.enable').catch(() => {});
await S('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: DPR, mobile: PHONE });
if (PHONE) {
  await S('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
  await S('Emulation.setUserAgentOverride', { userAgent: UA });
  await S('Page.addScriptToEvaluateOnNewDocument', { source: "Object.defineProperty(Navigator.prototype, 'deviceMemory', { get: () => 8 })" });
}
if (!BARE) await S('Page.addScriptToEvaluateOnNewDocument', { source: `(() => {
  const ls = window.__ls = { mem: null, audio: 0, audio_bytes: 0, audio_live: 0, audio_live_bytes: 0, audio_kinds: {}, gl: {}, ft: [], fw: [] };
  // every frame: the interval from the frame before, and the work inside the callbacks of that frame
  const raf = window.requestAnimationFrame.bind(window);
  let lastT = 0;
  window.requestAnimationFrame = (cb) => raf((t) => {
    const s = performance.now(); cb(t); const w = performance.now() - s;
    if (t === lastT) { if (ls.fw.length) ls.fw[ls.fw.length - 1] += w; return; }
    if (lastT && ls.ft.length < 6000) { ls.ft.push(Math.round((t - lastT) * 10) / 10); ls.fw.push(w); }
    lastT = t;
  });
  // every AudioBuffer made, and the ones still alive (the registry's callback runs after the GC took one back)
  const gone = new FinalizationRegistry((b) => { ls.audio_live--; ls.audio_live_bytes -= b; });
  const seen = (buf) => {
    if (!buf || typeof buf.length !== 'number') return buf;
    const bytes = buf.numberOfChannels * buf.length * 4, k = buf.numberOfChannels + 'x' + buf.length + '@' + buf.sampleRate;
    ls.audio++; ls.audio_bytes += bytes; ls.audio_live++; ls.audio_live_bytes += bytes; ls.audio_kinds[k] = (ls.audio_kinds[k] || 0) + 1;
    gone.register(buf, bytes); return buf;
  };
  const keep = (r) => { const i = r.instance || r; if (i.exports && i.exports.memory) ls.mem = i.exports.memory; return r; };
  for (const f of ['instantiate', 'instantiateStreaming']) { const o = WebAssembly[f]; WebAssembly[f] = function (...a) { return o.apply(this, a).then(keep); }; }
  const cb = BaseAudioContext.prototype.createBuffer;
  BaseAudioContext.prototype.createBuffer = function (ch, len, rate) { return seen(cb.call(this, ch, len, rate)); };
  const da = BaseAudioContext.prototype.decodeAudioData;
  BaseAudioContext.prototype.decodeAudioData = function (...a) { const p = da.apply(this, a); p.then(seen, () => {}); return p; };
  window.AudioBuffer = new Proxy(window.AudioBuffer, { construct: (T, a) => seen(new T(...a)) });
  for (const C of [window.WebGL2RenderingContext, window.WebGLRenderingContext]) {
    if (!C) continue;
    for (const kind of ['Texture', 'Buffer', 'Framebuffer', 'Renderbuffer', 'Program', 'Shader', 'VertexArray', 'Query', 'Sampler', 'Sync']) {
      const mk = C.prototype['create' + kind] || C.prototype['fence' + kind], rm = C.prototype['delete' + kind];
      if (!mk || !rm) continue;
      C.prototype[mk === C.prototype['fence' + kind] ? 'fence' + kind : 'create' + kind] = function (...a) { const o = mk.apply(this, a); if (o) ls.gl[kind] = (ls.gl[kind] || 0) + 1; return o; };
      C.prototype['delete' + kind] = function (o) { if (o) ls.gl[kind] = (ls.gl[kind] || 0) - 1; return rm.call(this, o); };
    }
  }
})()` });

const t0 = Date.now();
await S('Page.navigate', { url: `${server.url}/index.html?${query}` });
let first = 0;
for (let i = 0; i < 1200 && !first; i++) {
  await new Promise((ok) => setTimeout(ok, 200));
  if (await evaluate("document.getElementById('status') === null").catch(() => false)) first = (Date.now() - t0) / 1000;
}
if (!first) { console.error('web_soak: the page never showed a frame\n' + consoleTail.join('\n')); done(1); }

const MB = (b) => Math.round(b / 1e5) / 10;
if (args['heap-sample']) { await S('HeapProfiler.enable'); await S('HeapProfiler.startSampling', { samplingInterval: Number(args['heap-sample']) > 1 ? Number(args['heap-sample']) : 16384 }); }
// the live sampled allocations, summed by the allocating function and by its stack (6 frames), largest first
const heapReport = async () => {
  const { profile } = await S('HeapProfiler.getSamplingProfile');
  const byFn = new Map(), byStack = new Map();
  const name = (f) => `${f.functionName || '(anon)'} ${(f.url || '').split('/').pop()}:${f.lineNumber + 1}:${f.columnNumber + 1}`;
  const walk = (node, stack) => {
    const here = [name(node.callFrame), ...stack];
    if (node.selfSize > 0) {
      byFn.set(here[0], (byFn.get(here[0]) || 0) + node.selfSize);
      const k = here.slice(0, 6).join(' < ');
      byStack.set(k, (byStack.get(k) || 0) + node.selfSize);
    }
    for (const c of node.children || []) walk(c, here);
  };
  walk(profile.head, []);
  const total = [...byFn.values()].reduce((a, b) => a + b, 0);
  const top = (m, k) => [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, k).map(([n, b]) => `${MB(b).toFixed(1).padStart(7)} MB  ${n}`);
  const text = [`live sampled allocations since the first frame: ${MB(total)} MB`, '-- by function', ...top(byFn, 25), '-- by stack (6 frames)', ...top(byStack, 25)].join('\n');
  if (args.out) writeFileSync(`${args.out}.heap.txt`, text + '\n');
  console.log(text.split('\n').slice(0, 16).map((l) => 'HEAP ' + l).join('\n'));
};
const procs = () => {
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
      const type = (readFileSync(`/proc/${pid}/cmdline`, 'utf8').match(/--type=([a-z-]+)/) || [, 'browser'])[1];
      const st = readFileSync(`/proc/${pid}/status`, 'utf8');
      const kb = (k) => Number((st.match(new RegExp(`^${k}:\\s+(\\d+)`, 'm')) || [, 0])[1]) * 1024;
      out.push({ type, rss: kb('VmRSS'), anon: kb('RssAnon') });
    } catch {}
  }
  return out;
};
if (CPU > 1) await S('Emulation.setCPUThrottlingRate', { rate: CPU });
const series = []; // {t, phase, n, ...counters}
const pct = (xs, q) => { if (!xs.length) return 0; const a = [...xs].sort((x, y) => x - y); return Math.round(a[Math.min(a.length - 1, Math.floor(q * a.length))] * 100) / 100; };
const perMatch = new Map(); // n -> {map, ft, fw, win: [[ft_p95, fw_p95]]}: the frames of each match after its first 20 s
let over = null;
const sample = async (gap = false) => {
  const ls = await evaluate(`(() => { const l = window.__ls, f = [l.ft, l.fw]; l.ft = []; l.fw = [];
    return [l.mem ? l.mem.buffer.byteLength : 0, l.audio, l.audio_bytes, l.gl, l.audio_live, l.audio_live_bytes, Object.keys(l.audio_kinds).length, f[0], f[1], ${gap ? '{ ...l.audio_kinds }' : 'null'}]; })()`);
  const ft = ls[7] || [], fw = ls[8] || [];
  if (phase === 'match' && !gap && Date.now() - phaseAt >= 20000 + SAMPLE_S * 1000 && ft.length) {
    const pm = perMatch.get(n) || { map, ft: [], fw: [], win: [] };
    pm.ft.push(...ft); pm.fw.push(...fw); pm.win.push([pct(ft, 0.95), pct(fw, 0.95)]); perMatch.set(n, pm);
  }
  const heap = await S('Runtime.getHeapUsage');
  const dom = await S('Memory.getDOMCounters');
  const ps = procs().filter((p) => p.type === 'renderer');
  const rss = ps.reduce((m, p) => Math.max(m, p.rss), 0), anon = ps.reduce((m, p) => Math.max(m, p.anon), 0);
  if (MB(rss) > KILL_MB) over = MB(rss);
  const gl = ls[3] || {};
  series.push({ t: Math.round((Date.now() - t0) / 100) / 10, phase, n, map, ...(gap ? { gap: true, kinds: ls[9] || {} } : {}), load1: loadavg()[0] ? Math.round(loadavg()[0] * 10) / 10 : 0, frames: ft.length, ft_p50: pct(ft, 0.5), ft_p95: pct(ft, 0.95), fw_p50: pct(fw, 0.5), fw_p95: pct(fw, 0.95),
    audio_live: ls[4], audio_live_mb: MB(ls[5]), audio_distinct: ls[6], gl_programs: gl.Program || 0, wasm_mb: MB(ls[0]), js_used_mb: MB(heap.usedSize), js_backing_mb: MB(heap.backingStorageSize || 0),
    renderer_rss_mb: MB(rss), renderer_anon_mb: MB(anon), audio_buffers: ls[1], audio_pcm_mb: MB(ls[2]),
    gl_objects: Object.values(gl).reduce((a, b) => a + b, 0), gl_textures: gl.Texture || 0, gl_buffers: gl.Buffer || 0,
    dom_nodes: dom.nodes, js_listeners: dom.jsEventListeners });
};
// the user's first touch or click (audio unlock, as a player's); the driver presses PLAY itself
const [px, py] = PHONE ? [206, 474] : [710, 437];
if (PHONE) { await S('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: px, y: py }] }); await S('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }); }
else for (const type of ['mousePressed', 'mouseReleased']) await S('Input.dispatchMouseEvent', { type, x: px, y: py, button: 'left', clickCount: 1 });
if (BARE) {
  const pts = [];
  await S('HeapProfiler.enable');
  for (const stop = Date.now() + MINUTES * 60000; Date.now() < stop && !crashed;) {
    await new Promise((ok) => setTimeout(ok, 120000));
    await S('HeapProfiler.collectGarbage');
    const heap = await S('Runtime.getHeapUsage');
    const anon = procs().filter((p) => p.type === 'renderer').reduce((m, p) => Math.max(m, p.anon), 0);
    pts.push({ t: Math.round((Date.now() - t0) / 1000), js_used_mb: MB(heap.usedSize), renderer_anon_mb: MB(anon) });
    console.log(`BARE t=${pts.at(-1).t} js_used_mb=${pts.at(-1).js_used_mb} renderer_anon_mb=${pts.at(-1).renderer_anon_mb}`);
  }
  const fit = (k) => { const n = pts.length, mt = pts.reduce((a, p) => a + p.t, 0) / n, mv = pts.reduce((a, p) => a + p[k], 0) / n;
    return 60 * pts.reduce((a, p) => a + (p.t - mt) * (p[k] - mv), 0) / pts.reduce((a, p) => a + (p.t - mt) ** 2, 0); };
  const out = { bare: true, device: PHONE ? 'phone' : 'desktop', audio: AUDIO, minutes: MINUTES, crashed, points: pts,
    js_used_mb_min: Math.round(fit('js_used_mb') * 100) / 100, renderer_anon_mb_min: Math.round(fit('renderer_anon_mb') * 100) / 100 };
  console.log(`BARE slope js_used ${out.js_used_mb_min} MB/min, renderer_anon ${out.renderer_anon_mb_min} MB/min (GC'd reads every 2 min)`);
  if (args.out) writeFileSync(args.out, JSON.stringify(out, null, 1) + '\n');
  done(crashed ? 4 : 0);
}
const end = Date.now() + MINUTES * 60000;
await S('HeapProfiler.enable');
let lastSample = 0;
while (Date.now() < end && !crashed && over === null) {
  // between matches, once per door or results step, after it settled: a forced GC, then the gap sample
  const settle = phase === 'door' ? 7000 : phase === 'results' ? 5000 : 0;
  try {
    if (settle && n > 0 && !gapDone && Date.now() - phaseAt >= settle) {
      const at = [phase, n];
      await S('HeapProfiler.collectGarbage'); await new Promise((ok) => setTimeout(ok, 300));
      if (phase === at[0] && n === at[1]) { await sample(true); gapDone = true; lastSample = Date.now(); }
    } else if (Date.now() - lastSample >= SAMPLE_S * 1000) { lastSample = Date.now(); await sample(); }
  } catch { if (crashed) break; }
  await new Promise((ok) => setTimeout(ok, 500));
}
try { await S('HeapProfiler.collectGarbage'); phase += '_gc'; await sample(); } catch {}
const audioKinds = await evaluate('Object.entries(window.__ls.audio_kinds).sort((a, b) => b[1] - a[1]).slice(0, 12)').catch(() => []);
const med = (xs) => pct(xs, 0.5);
const frames = [...perMatch.entries()].map(([k, pm]) => ({ n: k, map: pm.map, frames: pm.ft.length, ft_p50: pct(pm.ft, 0.5), ft_p95: pct(pm.ft, 0.95), fw_p50: pct(pm.fw, 0.5), fw_p95: pct(pm.fw, 0.95),
  ft_p95_med: med(pm.win.map((w) => w[0])), fw_p95_med: med(pm.win.map((w) => w[1])), windows: pm.win.length }));
if (args['heap-sample']) await heapReport().catch((e) => console.error('web_soak: heap report: ' + e.message));

const { result, code } = score({ series, engine, frames, audio_kinds: audioKinds, cpu: CPU, args, dir: DIR, device: PHONE ? 'phone' : 'desktop', audio: AUDIO, minutes: MINUTES, first, over, crashed, rescues });
if (args.out) writeFileSync(args.out, JSON.stringify(result, null, 1) + '\n');
done(code);
