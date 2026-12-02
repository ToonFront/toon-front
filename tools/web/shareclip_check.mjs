// The share clip's browser check (lane shareclip, 2026-11-27; showpiece pillar 5, rubric D2). On the test build of
// tools/web/shareclip_build.sh (the shipped build + the ShareClipDrive autoload; its public server is a canary on
// 127.0.0.1), in a fresh headless Chrome at 1366x768:
//   1. index.html?clipdrive=1&cap_s=45&map=cove&offline=1 plays an offline match to its results; the Play of the Match
//      autoplays and is recorded. Bars (main's ruling 1): the replay starts <= 1.5 s after the results; the clip is
//      ready <= 2.0 s after the replay ends (the time from the results is reported too).
//   2. "Save clip" is clicked where the game says it is: one click downloads the WebM. ffprobe: 7.5-11 s (intro +
//      slice), an audio stream that is not silent, every frame decodes. Three frames for the LOOK sheet: intro, gag, end.
//   3. "Copy link" is clicked right after Save (the results go Home RESULTS_SECONDS 10 s after they show; check_9a
//      clicked it after 10 s of frame analysis and hit the Home screen): the clipboard holds
//      https://<public_host>/clip.html#<fragment>, fragment <= 8192 bytes. --writetext-off stubs
//      navigator.clipboard.writeText before the click (the page's copy command must still fill it: all PASS);
//      --copy-off stubs writeText and the copy command (the copy line removed): the two link checks must FAIL.
//      The host is swapped for the local server (nothing connects to the public host: Chrome resolves no name), the
//      link opens: the moment's card at once, the replay's first frame <= 10 s after (ruling 6);
//      screenshots of the page with PLAY.
//   4. Privacy of the wire: 0 connections to the canary listener (the public server's stand-in) and 0 requests to any
//      host but 127.0.0.1.
//   usage: node tools/web/shareclip_check.mjs --dir <build_web> --out <dir> [--canary 47961] [--cap 45]
//   exit 0 = every check passed
import { spawn, execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, mkdirSync, existsSync, statSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { createServer } from 'node:net';
import { serveBuild } from './serve.mjs';

const argv = process.argv.slice(2);
const opt = (k, d) => (argv.includes(`--${k}`) ? argv[argv.indexOf(`--${k}`) + 1] : d);
const DIR = resolve(opt('dir', 'build_web'));
const OUT = resolve(opt('out', '.runs/shareclip_check'));
const CANARY = Number(opt('canary', 47961));
const CAP = Number(opt('cap', 45));
// --writetext-off: the Clipboard API's writeText does nothing (a browser that refuses it): the page's copy command
//   must still fill the clipboard, every check PASSES. --copy-off: writeText AND the copy command do nothing (the copy
//   line removed, ruling 14's negative control): the two link checks must FAIL.
const COPY_OFF = argv.includes('--copy-off');
const WRITETEXT_OFF = COPY_OFF || argv.includes('--writetext-off');
const W = 1366, H = 768;
mkdirSync(OUT, { recursive: true });
let fails = 0;
const check = (label, ok, detail = '') => { if (!ok) fails++; console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '  (' + detail + ')' : ''}`); return ok; };
const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));

// the canary: the build's public server address points here
let canaryHits = 0;
const canary = createServer((s) => { canaryHits++; s.destroy(); });
await new Promise((ok) => canary.listen(CANARY, '127.0.0.1', ok));

const server = await serveBuild(DIR);
const profile = mkdtempSync(join(OUT, 'profile-'));
const chrome = spawn(process.env.CHROME || 'google-chrome', ['--headless=new', '--use-angle=vulkan', '--ignore-gpu-blocklist', '--enable-gpu',
  '--no-first-run', '--no-default-browser-check', '--disable-background-networking', '--disable-component-update', '--disable-sync',
  '--disable-default-apps', '--autoplay-policy=no-user-gesture-required', `--user-data-dir=${profile}`, `--window-size=${W},${H}`,
  '--remote-debugging-port=0', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
console.log(`shareclip_check: chrome pid ${chrome.pid}, build ${DIR}`);
const wsUrl = await new Promise((ok, fail) => {
  let buf = '';
  chrome.stderr.on('data', (d) => { buf += d; const m = buf.match(/DevTools listening on (ws:\/\/\S+)/); if (m) ok(m[1]); });
  setTimeout(() => fail(new Error('Chrome did not start')), 20000);
});
const done = (code) => { try { chrome.kill('SIGKILL'); } catch {} server.close(); canary.close(); try { rmSync(profile, { recursive: true, force: true }); } catch {} process.exit(code); };

const ws = new WebSocket(wsUrl);
await new Promise((ok) => ws.addEventListener('open', ok));
let nextId = 1;
const pending = new Map();
const lines = []; // [ms, text]
const external = [];
const downloads = [];
const t0 = Date.now();
ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) { pending.get(msg.id)(msg); pending.delete(msg.id); }
  if (msg.method === 'Runtime.consoleAPICalled') {
    const text = msg.params.args.map((a) => a.value ?? '').join(' ');
    lines.push([Date.now(), text]);
    if (/^\[(shareclip|clipdrive)\]|ERROR|SCRIPT ERROR/.test(text)) console.log(`  ${((Date.now() - t0) / 1000).toFixed(1)}s ${text.slice(0, 220)}`);
  }
  if (msg.method === 'Runtime.exceptionThrown') console.log('  EXCEPTION ' + (msg.params.exceptionDetails.exception?.description || msg.params.exceptionDetails.text).slice(0, 200));
  if (msg.method === 'Network.requestWillBeSent') {
    const u = msg.params.request.url;
    if (!/^(data:|blob:|about:|http:\/\/127\.0\.0\.1[:/])/.test(u)) external.push(u.slice(0, 120));
  }
  if (msg.method === 'Browser.downloadProgress' && msg.params.state === 'completed') downloads.push(msg.params);
});
const send = (method, params = {}, sessionId) => new Promise((ok, fail) => {
  const id = nextId++;
  pending.set(id, (m) => (m.error ? fail(new Error(`${method}: ${m.error.message}`)) : ok(m.result)));
  ws.send(JSON.stringify({ id, method, params, sessionId }));
});
const { targetInfos } = await send('Target.getTargets');
const { sessionId } = await send('Target.attachToTarget', { targetId: targetInfos.find((t) => t.type === 'page').targetId, flatten: true });
const S = (m, p) => send(m, p, sessionId);
const evaluate = async (expression, awaitPromise = false) => (await S('Runtime.evaluate', { expression, returnByValue: true, awaitPromise })).result.value;
await S('Runtime.enable');
await S('Page.enable');
await S('Network.enable');
await S('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile: false });
await S('Emulation.setFocusEmulationEnabled', { enabled: true });
await send('Browser.setDownloadBehavior', { behavior: 'allow', downloadPath: OUT, eventsEnabled: true });
await send('Browser.grantPermissions', { origin: server.url, permissions: ['clipboardReadWrite', 'clipboardSanitizedWrite'] });

const waitLine = async (re, ms, from = 0) => {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    const hit = lines.slice(from).find(([, t]) => re.test(t));
    if (hit) return hit;
    await sleep(100);
  }
  return null;
};
const click = async (x, y) => {
  for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) {
    await S('Input.dispatchMouseEvent', { type, x, y, button: type === 'mouseMoved' ? 'none' : 'left', clickCount: 1 });
    await sleep(60);
  }
};
const buttonAt = (name) => {
  const hit = [...lines].reverse().find(([, t]) => t.startsWith('[shareclip] buttons') && t.includes(`${name}=`));
  if (!hit) return null;
  const m = hit[1].match(new RegExp(`${name}=(\\d+),(\\d+)`));
  return m ? [Number(m[1]), Number(m[2])] : null;
};
const DARK = [20, 48, 72];
const MATCH_LOAD_S = 9.0;
const darkBlocks = (path) => {
  const W = 1366, H = 768;
  const b = execFileSync('ffmpeg', ['-v', 'error', '-i', path, '-frames:v', '1', '-vf', `scale=${W}:${H},format=gray`, '-f', 'rawvideo', '-'], { maxBuffer: 1 << 24 });
  return DARK.map((bar) => {
    let n = 0;
    for (let by = 0; by + 8 <= H; by += 8) for (let bx = 0; bx + 8 <= W; bx += 8) {
      let all = true;
      for (let y = 0; y < 8 && all; y++) for (let x = 0; x < 8; x++) if (b[(by + y) * W + bx + x] >= bar) { all = false; break; }
      if (all) n++;
    }
    return n;
  });
};
const shot = async (file) => {
  const { data } = await S('Page.captureScreenshot', { format: 'png' });
  writeFileSync(join(OUT, file), Buffer.from(data, 'base64'));
  return join(OUT, file);
};

// ---- 1. the match, the results, the recording ----------------------------------------------------------------
await S('Page.navigate', { url: `${server.url}/index.html?clipdrive=1&cap_s=${CAP}&map=cove&offline=1` });
const has = await waitLine(/\[clipdrive\] on/, 60000);
check('the page boots the test build (ShareClipDrive on)', !!has);
const results = await waitLine(/\[clipdrive\] results/, (CAP + 120) * 1000);
// ruling 10: PLAY -> the match runs (the loading screen fetches the match and map packs, then Main loads). Bar
// MATCH_LOAD_S; HTTPRequest's 64 KB a frame took 12.2-17.0 s here (builds 4, 6, 7, 2026-11-27/28)
{
  const play = lines.find(([, t]) => /\[clipdrive\] play ms=/.test(t));
  const match = lines.find(([, t]) => /\[clipdrive\] match map=.* ms=/.test(t));
  // the game's own clock (ms=) on both lines; a build whose driver printed no ms on the match line (builds <= 8)
  // falls back to when the lines reached the check (logged as such)
  const late = lines.find(([, t]) => /\[clipdrive\] match map=/.test(t));
  const secs = play && match ? (Number(match[1].match(/ms=(\d+)/)[1]) - Number(play[1].match(/ms=(\d+)/)[1])) / 1000
    : play && late ? (late[0] - play[0]) / 1000 : -1;
  if (play && !match && late) console.log('  PLAY -> match timed by line arrival (the match line has no ms=)');
  check(`PLAY -> the match runs in ${secs.toFixed(2)} s (<= ${MATCH_LOAD_S}, localhost)`, secs > 0 && secs <= MATCH_LOAD_S);
}
check('the match reaches its results', !!results);
if (!results) done(1);
const recApi = await evaluate('typeof window.TFShareClip === "object" && window.TFShareClip.can()');
check('the page can record (window.TFShareClip.can())', recApi === true, String(recApi));
const started = await waitLine(/\[shareclip\] potm replay started/, 15000);
check('the Play of the Match replay starts and records',
  !!started && /recording=true/.test(started[1]), started ? started[1] : 'no "[shareclip] potm replay started" line');
if (started) {
  const after = (started[0] - results[0]) / 1000;
  check(`the replay starts ${after.toFixed(2)} s after the results (<= 1.5 s + 0.5 s page-to-log slack)`, after <= 2.0);
}
// live frames of the replay while it records (ruling 9a): the clip's frames at the same offsets are compared with them
const live = [];
if (started) {
  const liveEnd = Date.now() + 15000;
  while (Date.now() < liveEnd && !lines.some(([, t]) => /\[shareclip\] replay ended/.test(t))) {
    const ms = Date.now() - started[0];
    if (ms > 1700) live.push([ms, await shot(`live_${ms}.png`)]);
    await sleep(350);
  }
}
const ended = await waitLine(/\[shareclip\] replay ended/, 30000);
const ready = await waitLine(/\[shareclip\] clip ready/, 40000);
let clipSecs = 0;
if (check('the clip file is made', !!ready, ready ? ready[1] : (lines.find(([, t]) => /\[shareclip\] clip failed/.test(t)) || [0, 'no "clip ready" line'])[1])) {
  const msEnd = Number(ready[1].match(/ms_after_end=(\d+)/)[1]);
  const msRes = Number(ready[1].match(/ms_after_results=(\d+)/)[1]);
  clipSecs = Number(ready[1].match(/secs=([\d.]+)/)[1]);
  check(`the clip is ready ${(msEnd / 1000).toFixed(2)} s after the replay ends (<= 2.0 s); ${(msRes / 1000).toFixed(2)} s after the results (reported)`, msEnd <= 2000);
}
await sleep(1500);

// ---- 2. Save clip --------------------------------------------------------------------------------------------
const save = buttonAt('SaveClipButton');
let file = '';
if (check('"Save clip" shows on the results', !!save, save ? `at ${save}` : 'no SaveClipButton in the buttons line')) {
  await shot('results.png');
  await click(save[0], save[1]);
  const end = Date.now() + 15000;
  while (Date.now() < end && !downloads.length) await sleep(100);
  file = join(OUT, 'toon-front-play.webm');
  check('one click on "Save clip" downloads the clip', downloads.length === 1 && existsSync(file), existsSync(file) ? `${statSync(file).size} B` : 'no download');
}
// "Copy link" now, while the results are still up (they go Home 10 s after they show); checked in section 3
const copy = buttonAt('CopyLinkButton');
let link = '';
let copiedLine = null;
let copyS = -1;
if (copy) {
  if (WRITETEXT_OFF) await evaluate('navigator.clipboard.writeText = () => Promise.resolve(); true');
  if (COPY_OFF) await evaluate('document.execCommand = () => false; true');
  const mark = lines.length;
  await click(copy[0], copy[1]);
  copiedLine = await waitLine(/\[shareclip\] (link copied|copy: no link)/, 5000, mark);
  copyS = results ? (Date.now() - results[0]) / 1000 : -1;
  await sleep(300);
  await S('Page.bringToFront');
  try { link = (await evaluate('navigator.clipboard.readText()', true)) || ''; } catch (e) { link = ''; }
}
if (file && existsSync(file)) {
  const probe = JSON.parse(execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration:stream=codec_type,codec_name', '-of', 'json', file]).toString());
  const dur = Number(probe.format.duration);
  const kinds = probe.streams.map((s) => `${s.codec_type}/${s.codec_name}`);
  check(`the file says its length: ${dur.toFixed(2)} s (7.5-11, intro + slice)`, dur >= 7.5 && dur <= 11.0, `recorder ${clipSecs} s`);
  check(`the file has video and audio (${kinds.join(', ')})`, kinds.some((k) => k.startsWith('video')) && kinds.some((k) => k.startsWith('audio')));
  let decodeOk = true; let nFrames = 0;
  try {
    const out = execFileSync('ffprobe', ['-v', 'error', '-count_frames', '-select_streams', 'v:0', '-show_entries', 'stream=nb_read_frames', '-of', 'csv=p=0', file]).toString();
    nFrames = Number(out.trim());
    execFileSync('ffmpeg', ['-v', 'error', '-xerror', '-i', file, '-f', 'null', '-']);
  } catch (e) { decodeOk = false; }
  check(`every frame decodes (${nFrames} frames, ${(nFrames / Math.max(dur, 0.01)).toFixed(1)} fps)`, decodeOk && nFrames >= dur * 20);
  let mean = -91;
  try {
    const err = execFileSync('bash', ['-c', `ffmpeg -hide_banner -i "${file}" -vn -af volumedetect -f null - 2>&1 | grep mean_volume`]).toString();
    mean = Number(err.match(/mean_volume: (-?[\d.]+)/)[1]);
  } catch { /* no audio */ }
  check(`the sound is not silent (mean ${mean} dB > -60)`, mean > -60);
  for (const [name, t] of [['clip_intro.png', 0.8], ['clip_gag.png', Math.min(dur - 1.0, 1.5 + (dur - 1.5) * 0.6)], ['clip_end.png', dur - 0.25]]) {
    try { execFileSync('ffmpeg', ['-v', 'error', '-y', '-ss', String(t), '-i', file, '-frames:v', '1', join(OUT, name)]); } catch { /* reported below */ }
  }
  check('three frames of the clip for the LOOK sheet (intro, gag, end)', ['clip_intro.png', 'clip_gag.png', 'clip_end.png'].every((f) => existsSync(join(OUT, f))));
  // ruling 9a: dark blocks (8x8, every pixel's luma under DARK) in the clip's frame that the live frame of the same
  // offset lacks are art the recording broke
  const rows = [];
  for (const [ms, png] of live) {
    const rec = join(OUT, `rec_${ms}.png`);
    try { execFileSync('ffmpeg', ['-v', 'error', '-y', '-ss', String(ms / 1000), '-i', file, '-frames:v', '1', rec]); } catch { continue; }
    rows.push([ms, darkBlocks(png), darkBlocks(rec)]);
  }
  console.log('  dark blocks [ms, live, clip] per luma bar ' + DARK.join('/') + ': ' + JSON.stringify(rows));
}

// ---- 3. Copy link and the link page -----------------------------------------------------------------------------
if (check('"Copy link" shows on the results', !!copy, copy ? `at ${copy}` : 'no CopyLinkButton')) {
  check(`the click on "Copy link" reaches the game ${copyS.toFixed(2)} s after the results${COPY_OFF ? ' (--copy-off: writeText and the copy command stubbed)' : WRITETEXT_OFF ? ' (--writetext-off: writeText stubbed)' : ''}`,
    !!copiedLine, copiedLine ? copiedLine[1] : 'no "[shareclip] link copied" line in 5 s');
  const host = (readFileSync(join(DIR, '..', 'project.godot'), 'utf8').match(/^front\/public_host="([^"]*)"/m) || [])[1] || '?';
  const frag = link.split('#')[1] || '';
  check(`the clipboard holds https://${host}/clip.html#... (${link.length} chars)`, link.startsWith(`https://${host}/clip.html#`), link.slice(0, 60));
  check(`the fragment is ${frag.length} bytes (<= 8192)`, frag.length > 0 && frag.length <= 8192);
  writeFileSync(join(OUT, 'link.txt'), link + '\n');
}
if (link) {
  const local = `${server.url}/clip.html#${link.split('#')[1]}`;
  const mark = lines.length;
  const tOpen = Date.now();
  await S('Page.navigate', { url: local });
  const card = await waitLine(/\[shareclip\] view card/, 30000, mark);
  const cardS = card ? (card[0] - tOpen) / 1000 : -1;
  check(`the link page shows the moment's card ${cardS.toFixed(2)} s after opening (first frame, <= 10)`, !!card && cardS <= 10.0,
    (lines.slice(mark).find(([, t]) => /\[shareclip\] view/.test(t)) || [0, 'no view line'])[1]);
  await sleep(300);
  await shot('link_page_card.png');
  const first = await waitLine(/\[shareclip\] view first frame/, 40000, mark);
  const secs = first ? (first[0] - tOpen) / 1000 : -1;
  const phases = lines.slice(mark).filter(([, t]) => /\[shareclip\] (view packs ready|stage ready)/.test(t)).map(([ts, t]) => `${((ts - tOpen) / 1000).toFixed(2)}s ${t.trim()}`);
  console.log('  phases: ' + (phases.join(' | ') || 'none'));
  // main's ruling 6: the REPLAY's first frame <= 10 s after the link opens (the card alone is a still)
  check(`the link page plays the moment: the replay's first frame ${secs.toFixed(2)} s after opening (<= 10)`, !!first && secs <= 10.0);
  await sleep(2500);
  await shot('link_page.png');
  const end = await waitLine(/\[shareclip\] view ended/, 20000, mark);
  await sleep(600);
  await shot('link_page_end.png');
  check('the link page ends on PLAY and Watch again', !!end);
}

// ---- 4. the wire -----------------------------------------------------------------------------------------------
check(`0 connections to the canary (the public server's stand-in): ${canaryHits}`, canaryHits === 0);
check(`0 requests to a host but 127.0.0.1: ${external.length}`, external.length === 0, external.slice(0, 3).join(' '));
for (const f of ['shareclip.js', 'clip.html']) {
  const p = join(DIR, f);
  console.log(`bytes ${f} ${existsSync(p) ? statSync(p).size : 0}${existsSync(p + '.br') ? ` (br ${statSync(p + '.br').size})` : ''}`);
}
console.log(`shareclip_check: ${fails ? `${fails} FAIL` : 'all PASS'}; out ${OUT}`);
done(fails ? 1 : 0);
