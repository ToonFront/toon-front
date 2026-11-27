// Smoke run of the split web build (feature webload): serves a build folder on 127.0.0.1 (tools/web/serve.mjs), opens it
// in a fresh headless Chrome on a line held to --mbit (10 Mbit/s by default, Chrome's own network emulation), presses
// PLAY (a fresh profile goes to the beginner room: a local bot match), and records:
//   door.png, loading.png (the loading screen while the packs come), match_start.png (2 s after the last pack: the
//   CLICK TO START layer when the browser refused the pointer lock), a click on the match, match.png (--settle s after)
//   whether the pointer is locked before and after that click (document.pointerLockElement)
//   the bytes the page fetched per file as the browser counted them (index.*, packs/*), and the seconds to each step
//   the page's console errors
// Nothing leaves the machine; the server and Chrome stop when it ends.
//
//   node tools/web/packs_smoke.mjs [--dir build_web] [--out .runs/smoke] [--mbit 10] [--play 683,420] [--settle 10]
//
// Prints one JSON line (also written to <out>/smoke.json). Exit 0 = the page started, the packs a match needs came and
// the match ran for --settle seconds after them; 1 = a step never happened; 2 = usage.
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { serveBuild } from './serve.mjs';

const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, all) => {
  if (a.startsWith('--')) acc.push([a.slice(2), all[i + 1] && !all[i + 1].startsWith('--') ? all[i + 1] : '1']);
  return acc;
}, []));
const DIR = resolve(args.dir || 'build_web');
const OUT = resolve(args.out || '.runs/smoke');
const MBIT = Number(args.mbit ?? 10);
const SETTLE = Number(args.settle || 10);
const [PX, PY] = (args.play || '683,420').split(',').map(Number);
const CHROME = process.env.CHROME || 'google-chrome';
const CHROME_GL = (process.env.CHROME_GL || '--use-angle=vulkan --ignore-gpu-blocklist --enable-gpu').split(' ');
if (!existsSync(join(DIR, 'index.html'))) { console.error(`packs_smoke: no ${DIR}/index.html`); process.exit(2); }
mkdirSync(OUT, { recursive: true });

const server = await serveBuild(DIR);
const profile = mkdtempSync(join(tmpdir(), 'tf-packsmoke-'));
const chrome = spawn(CHROME, ['--headless=new', ...CHROME_GL, '--no-first-run', '--no-default-browser-check',
  '--disable-background-networking', '--disable-component-update', '--disable-sync', '--disable-default-apps',
  '--autoplay-policy=no-user-gesture-required', `--user-data-dir=${profile}`, '--window-size=1366,768',
  '--remote-debugging-port=0', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
const wsUrl = await new Promise((ok, fail) => {
  let buf = '';
  chrome.stderr.on('data', (d) => { buf += d; const m = buf.match(/DevTools listening on (ws:\/\/\S+)/); if (m) ok(m[1]); });
  setTimeout(() => fail(new Error('Chrome did not start')), 20000);
});
const result = { dir: DIR, mbit: MBIT, steps: {}, files: {}, console_errors: [], ok: false };
const finish = (code, why) => {
  if (why) result.failed = why;
  result.ok = code === 0;
  writeFileSync(join(OUT, 'smoke.json'), JSON.stringify(result, null, 2) + '\n');
  console.log(JSON.stringify(result));
  try { chrome.kill('SIGKILL'); } catch {}
  server.close();
  try { rmSync(profile, { recursive: true, force: true }); } catch {}
  process.exit(code);
};

const ws = new WebSocket(wsUrl);
await new Promise((ok) => ws.addEventListener('open', ok));
let nextId = 1;
const pending = new Map();
const requests = new Map(); // requestId -> {url, start, end, bytes, status, failed}
const t0 = Date.now();
const now = () => (Date.now() - t0) / 1000;
ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) { pending.get(msg.id)(msg); pending.delete(msg.id); }
  const p = msg.params || {};
  if (msg.method === 'Runtime.consoleAPICalled') {
    const line = p.args.map((a) => a.value ?? '').join(' ');
    if (p.type === 'error' || /ERROR|Failed loading/.test(line)) result.console_errors.push(line.slice(0, 300));
  }
  if (msg.method === 'Runtime.exceptionThrown') result.console_errors.push(`exception: ${p.exceptionDetails?.exception?.description || p.exceptionDetails?.text}`.slice(0, 300));
  if (msg.method === 'Network.requestWillBeSent') requests.set(p.requestId, { url: p.request.url, start: now() });
  if (msg.method === 'Network.responseReceived' && requests.has(p.requestId)) requests.get(p.requestId).status = p.response.status;
  if (msg.method === 'Network.loadingFinished' && requests.has(p.requestId)) Object.assign(requests.get(p.requestId), { end: now(), bytes: p.encodedDataLength });
  if (msg.method === 'Network.loadingFailed' && requests.has(p.requestId)) Object.assign(requests.get(p.requestId), { end: now(), failed: p.errorText });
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
const sleep = (s) => new Promise((ok) => setTimeout(ok, s * 1000));
const shot = async (name) => writeFileSync(join(OUT, name), Buffer.from((await S('Page.captureScreenshot', { format: 'png' })).data, 'base64'));
const packReqs = () => [...requests.values()].filter((r) => new URL(r.url).pathname.startsWith('/packs/'));

await S('Runtime.enable');
await S('Page.enable');
await S('Network.enable');
await S('Network.setCacheDisabled', { cacheDisabled: false });
if (MBIT > 0) await S('Network.emulateNetworkConditions', { offline: false, latency: 40, downloadThroughput: (MBIT * 1e6) / 8, uploadThroughput: (MBIT * 1e6) / 8 });
await S('Emulation.setDeviceMetricsOverride', { width: 1366, height: 768, deviceScaleFactor: 1, mobile: false });
await S('Page.navigate', { url: `${server.url}/index.html?offline=1` }); // offline=1: the door never pings the public server
for (let i = 0; i < 1500 && !result.steps.first_frame_s; i++) { // up to 5 minutes on a loaded machine
  await sleep(0.2);
  if (await evaluate("document.getElementById('status') === null")) result.steps.first_frame_s = now();
}
if (!result.steps.first_frame_s) finish(1, 'the page never showed a frame');
await sleep(4);
await shot('door.png');
for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) {
  await S('Input.dispatchMouseEvent', { type, x: PX, y: PY, button: 'left', clickCount: type === 'mouseMoved' ? 0 : 1 });
}
result.steps.play_s = now();
for (let i = 0; i < 150 && packReqs().length === 0; i++) await sleep(0.2);
if (packReqs().length === 0) { await shot('after_play.png'); finish(1, 'PLAY fetched no pack (after_play.png)'); }
result.steps.first_pack_request_s = packReqs()[0].start;
await sleep(2);
await shot('loading.png');
// every pack the match needs is in when no pack request is open and the page asks for no new one for 3 s
let quiet = 0;
for (let i = 0; i < 3000 && quiet < 15; i++) { // up to 10 minutes
  await sleep(0.2);
  quiet = packReqs().some((r) => r.end === undefined) ? 0 : quiet + 1;
}
const failedPacks = packReqs().filter((r) => r.failed || (r.status && r.status !== 200));
if (failedPacks.length) finish(1, `a pack failed: ${failedPacks.map((r) => `${r.url} ${r.failed || r.status}`).join(', ')}`);
result.steps.packs_done_s = Math.max(...packReqs().map((r) => r.end || 0));
await sleep(2);
await shot('match_start.png'); // the match's first seconds (the loading screen changes scene after the last pack mounts)
const locked = "document.pointerLockElement !== null";
result.steps.locked_before_click = await evaluate(locked);
for (const type of ['mousePressed', 'mouseReleased']) { // the click CLICK TO START asks for
  await S('Input.dispatchMouseEvent', { type, x: PX, y: PY, button: 'left', clickCount: 1 });
}
await sleep(1);
result.steps.locked_after_click = await evaluate(locked);
await shot('after_click.png');
await sleep(Math.max(0, SETTLE - 3));
await shot('match.png');
result.steps.match_shot_s = now();
for (const r of requests.values()) {
  const path = new URL(r.url).pathname;
  if (!r.bytes) continue;
  result.files[path] = { mb: Math.round(r.bytes / 1e4) / 100, s: r.end !== undefined ? Math.round((r.end - r.start) * 10) / 10 : null };
}
result.pack_mb = Math.round(packReqs().reduce((a, r) => a + (r.bytes || 0), 0) / 1e4) / 100;
result.total_mb = Math.round([...requests.values()].reduce((a, r) => a + (r.bytes || 0), 0) / 1e4) / 100;
finish(0);
