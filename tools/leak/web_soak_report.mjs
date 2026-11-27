#!/usr/bin/env node
// The web soak's report (lane websoak, 2026-11-27): turns the result JSON of each soak arm into one markdown table
// and one chart PNG per arm.
//   node tools/leak/web_soak_report.mjs [--dir .runs/report] [--out .runs/report] [--min-matches N] [arm.json ...]
// With no file arguments it reads every *.json directly in --dir (not *.server.json, not *.heap.json, and not a file
// that does not parse or has no series array). The arm name is the file's base name without .json.
// It writes <out>/table.md, <out>/<arm>.svg and <out>/<arm>.png, prints one line per file written and exits 0.
// Exit 1: no arm found, or a PNG was not rendered.
// The saved "bars" of a result are NOT trusted: every arm is scored again with the current web_soak_bars.mjs.
// The chart is an SVG made here from string templates (no chart library on this machine) and turned into a PNG by
// headless Chrome, which is given a file:// page only and a resolver rule that makes every host name fail.
import { readFileSync, writeFileSync, readdirSync, mkdirSync, rmSync, statSync, existsSync } from 'node:fs';
import { resolve, basename, join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';
import { score, BARS } from './web_soak_bars.mjs';

// ---------- arguments ----------
const argv = process.argv.slice(2);
const opt = { dir: '.runs/report', out: '.runs/report', 'min-matches': undefined };
const files = [];
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === '--dir' || a === '--out' || a === '--min-matches') opt[a.slice(2)] = argv[++i];
  else if (a.startsWith('--')) { console.error(`unknown option ${a}\nusage: node tools/leak/web_soak_report.mjs [--dir .runs/report] [--out .runs/report] [--min-matches N] [arm.json ...]`); process.exit(2); }
  else files.push(a);
}
const DIR = resolve(opt.dir), OUT = resolve(opt.out);

// ---------- small helpers ----------
const r2 = (x) => Math.round(x * 100) / 100;
const isNum = (x) => typeof x === 'number' && Number.isFinite(x);
const fmt = (x) => (isNum(x) ? String(r2(x)) : '-');
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const ARM_ORDER = ['desk_off', 'phone_on', 'phone_off', 'desk_on'];

// ---------- read and score ----------
function readArm(file) {
  let r;
  try { r = JSON.parse(readFileSync(file, 'utf8')); } catch (e) { console.error(`skipped ${file}: does not parse (${e.message})`); return null; }
  if (!r || !Array.isArray(r.series)) { console.error(`skipped ${file}: no series array`); return null; }
  r.engine = Array.isArray(r.engine) ? r.engine : [];
  r.frames = Array.isArray(r.frames) ? r.frames : [];
  const arm = { name: basename(file).replace(/\.json$/, ''), file, r, notes: [] };
  // score() prints one line per verdict: keep them out of the report's output, but keep its "no evidence" line
  const said = [], keep = console.log;
  console.log = (...xs) => { said.push(xs.join(' ')); };
  try {
    const { result, code } = score({ series: r.series, engine: r.engine, frames: r.frames, audio_kinds: r.audio_kinds || [], cpu: r.cpu,
      args: { 'min-matches': opt['min-matches'], server: r.mode === 'online' ? 'x' : undefined },
      dir: r.dir, device: r.device, audio: r.audio, minutes: r.minutes, first: r.first_frame_s, over: r.over_budget_mb, crashed: r.crashed, rescues: r.rescues || [] });
    for (const x of r.rescues || []) arm.notes.push(`the driver left match ${x.n} by the door at ${x.t} s (${x.kind})`);
    arm.bars = result.bars; arm.matches = result.matches; arm.code = code;
    for (const l of said) if (l.startsWith('FAIL') && l.includes('no evidence for')) arm.notes.push(l.replace(/^FAIL\s+/, ''));
  } catch (e) {
    arm.bars = Array.isArray(r.bars) ? r.bars : []; arm.matches = r.matches; arm.code = null;
    arm.notes.push(`the result could not be scored again (${e.message}): the verdicts are the SAVED ones`);
  } finally { console.log = keep; }
  const failed = arm.bars.filter((v) => v.gated && !v.ok);
  arm.failKeys = new Set(failed.map((v) => v.key));
  // PASS only when every gated verdict is ok; a run that crashed fails; a run with too little evidence is neither
  arm.verdict = r.crashed || failed.length ? 'FAIL' : arm.code === 1 ? 'INCOMPLETE' : 'PASS';
  if (arm.verdict === 'INCOMPLETE' && !arm.notes.length) arm.notes.push('too few ended matches or no engine rows (the scorer exits 1)');
  arm.failed = failed;
  return arm;
}

// ---------- the table ----------
const COUNTERS = [
  ['js_used_mb'], ['renderer_rss_mb'], ['renderer_anon_mb'], ['wasm_mb'], ['gl_objects'], ['gl_textures'], ['gl_buffers'], ['gl_programs'],
  ['audio_live'], ['audio_live_mb'], ['audio_buffers_made'], ['dom_nodes'], ['objects'], ['nodes'], ['resources'],
  ['fw_p95_med', 'frame work p95 (fw_p95_med)'], ['ft_p95_med', 'frame interval p95 (ft_p95_med)'],
];
const ENGINE = new Set(['objects', 'nodes', 'resources']);
const FRAME = new Set(['fw_p95_med', 'ft_p95_med']);

const failShort = (v) => v.bar === 'gap' ? `gap ${v.kind} +${fmt(v.value)} %` : v.bar === 'slope' ? `slope ${fmt(v.value)}/min (worst ${fmt(v.worst)})`
  : v.bar === 'frame' ? `frame x${fmt(v.value)}` : `audio +${fmt(v.value)}`;
const failLong = (v) => v.bar === 'gap' ? `gap ${v.kind} ${v.key}: ${fmt(v.from)} -> worst ${fmt(v.worst)} (+${fmt(v.value)} %, +${fmt(v.worst - v.from)}; bar ${v.limit}, allowed +${fmt(v.allow)}; after matches ${(v.matches || []).join(' ')}: ${(v.each || []).join(' ')})`
  : v.bar === 'slope' ? `slope ${v.key}: mean ${fmt(v.value)} a minute, worst ${fmt(v.worst)} (bar ${v.limit}; each ${(v.each || []).join(' ')})`
  : v.bar === 'frame' ? `frame ${v.key}: match ${v.matches?.[0]} ${fmt(v.from)} ms -> match ${v.matches?.[1]} ${fmt(v.to)} ms (x${fmt(v.value)}; bar x${v.limit})`
  : `audio ${v.key}: ${fmt(v.from)} -> ${fmt(v.to)} (+${fmt(v.value)} made after the first gap; bar ${v.limit})`;

function tableRow(arm, key, label) {
  const { r, bars } = arm, s = r.series;
  const erows = r.engine.map(([t, phase, n, kv]) => ({ t, phase, n, ...kv }));
  const vs = bars.filter((v) => v.key === key);
  const gap = vs.find((v) => v.bar === 'gap' && v.kind === 'door') || vs.find((v) => v.bar === 'gap');
  const slope = vs.find((v) => v.bar === 'slope'), frame = vs.find((v) => v.bar === 'frame'), audio = vs.find((v) => v.bar === 'audio');
  let start = '-', end = '-';
  if (FRAME.has(key)) {
    // match 2 against the last match (the verdict's own pair when there is one)
    const f2 = r.frames.find((f) => f.n === 2), fl = r.frames[r.frames.length - 1];
    if (frame) { start = `${fmt(frame.from)} (m${frame.matches[0]})`; end = `${fmt(frame.to)} (m${frame.matches[1]})`; }
    else if (f2 && fl && fl.n > 2 && isNum(f2[key]) && isNum(fl[key])) { start = `${fmt(f2[key])} (m2)`; end = `${fmt(fl[key])} (m${fl.n})`; }
    else if (!r.frames.some((f) => isNum(f[key]))) return null;
  } else if (key === 'audio_buffers_made') {
    const gs = s.filter((x) => x.gap && isNum(x.audio_buffers));
    if (audio) { start = `${fmt(audio.from)} (gap)`; end = `${fmt(audio.to)} (gap)`; }
    else if (gs.length >= 2) { start = `${fmt(gs[0].audio_buffers)} (gap)`; end = `${fmt(gs[gs.length - 1].audio_buffers)} (gap)`; }
    else {
      const ms = s.filter((x) => x.phase === 'match' && isNum(x.audio_buffers));
      if (!ms.length) return null;
      start = `${fmt(ms[0].audio_buffers)} (match)`; end = `${fmt(ms[ms.length - 1].audio_buffers)} (match)`;
    }
  } else if (gap) {
    start = `${fmt(gap.from)} (${gap.kind})`;
    end = `${fmt(gap.to)} (${gap.kind}${isNum(gap.worst) && gap.worst !== gap.to ? `; worst ${fmt(gap.worst)}` : ''})`;
  } else {
    // no gap verdict: the first and last GC'd gap rows (same kind of gap when there are two), else the in-match rows
    const rows = (ENGINE.has(key) ? erows : s).filter((x) => isNum(x[key]));
    if (!rows.length) return null;
    const gapKey = new Set(s.filter((x) => x.gap).map((x) => `${x.n} ${x.phase}`));
    const atGap = (kind) => {
      if (!ENGINE.has(key)) return rows.filter((x) => x.gap && (!kind || x.phase === kind));
      const last = new Map(); // an engine counter: the driver's last row of each gap step
      for (const x of rows) if (gapKey.has(`${x.n} ${x.phase}`) && (!kind || x.phase === kind)) last.set(`${x.n} ${x.phase}`, x);
      return [...last.values()];
    };
    let pick = null, tag = '';
    for (const kind of ['door', 'results', '']) { const g = atGap(kind); if (g.length >= 2) { pick = g; tag = kind || 'gap'; break; } }
    if (!pick) { pick = rows.filter((x) => x.phase === 'match'); tag = 'match'; }
    if (!pick.length) { pick = rows; tag = 'all'; }
    start = `${fmt(pick[0][key])} (${tag})`; end = `${fmt(pick[pick.length - 1][key])} (${tag})`;
  }
  // every bar of this counter; one that had no verdict in this run is marked
  const bar = [];
  if (gap) bar.push(`gap ${gap.limit}`); else if (BARS.gap[key]) bar.push(`gap ${BARS.gap[key][0]} % or ${BARS.gap[key][1]} (not scored)`);
  if (slope && slope.limit !== null && slope.limit !== undefined) bar.push(`slope ${slope.limit}/min${slope.gated ? '' : ' (info: short matches)'}`);
  else if (!slope && BARS.slope[key] !== undefined) bar.push(`slope ${BARS.slope[key]}/min (not scored)`);
  if (frame) bar.push(`x${frame.limit}`); else if (FRAME.has(key)) bar.push(`x${BARS.frame} (not scored)`);
  if (audio) bar.push(`<= ${audio.limit}`); else if (key === 'audio_buffers_made') bar.push('none (a count of all ever made; the bar is audio_live)');
  const gated = vs.filter((v) => v.gated), bad = gated.filter((v) => !v.ok);
  const verdict = bad.length ? `FAIL ${bad.map(failShort).join('; ')}` : gated.length ? 'PASS' : 'info';
  const sl = slope ? `${fmt(slope.value)} (worst ${fmt(slope.worst)})` : '-';
  return `| ${arm.name} | ${label || key} | ${start} | ${end} | ${sl} | ${bar.join('; ') || '-'} | ${verdict} |`;
}

function tableMd(arms) {
  const L = ['# Web soak report', '', `Scored again with the current bars of tools/leak/web_soak_bars.mjs (the saved verdicts are not used). Made ${new Date().toISOString().slice(0, 16).replace('T', ' ')} UTC.`, ''];
  for (const a of arms) {
    const r = a.r;
    L.push(`- **${a.name}**: ${r.device ?? '?'}, ${r.mode ?? '?'}, cpu ${r.cpu ?? 1}x, ${fmt(r.minutes)} minutes, ${fmt(a.matches)} matches ended, first frame ${fmt(r.first_frame_s)} s, crashed ${r.crashed ? 'YES' : 'no'}`
      + `${isNum(r.over_budget_mb) ? `, over budget ${fmt(r.over_budget_mb)} MB` : ''}: **${a.verdict}**${a.failed.length ? ` (${a.failed.length} gated verdicts failed)` : ''}${a.notes.length ? ` - ${a.notes.join('; ')}` : ''} - chart: ${a.name}.png`);
  }
  L.push('', 'start and end: the level at the GC\'d sample between matches (door = at the door, results = at the results step), after match 1 and after the last ended match; for the frame rows the median of the per-window p95 in ms of match 2 and of the last match; `(gap)` = the first and last GC\'d gap sample, `(match)` = the first and last in-match sample. slope: mean units a minute inside the matches from the second on.', '');
  L.push('| arm | counter | start | end | slope /min | bar | verdict |', '|---|---|---|---|---|---|---|');
  for (const a of arms) for (const [key, label] of COUNTERS) { const row = tableRow(a, key, label); if (row) L.push(row); }
  L.push('', '## Failed bars', '');
  const fails = [];
  for (const a of arms) {
    if (a.r.crashed) fails.push(`- ${a.name}: the page crashed`);
    for (const v of a.failed) fails.push(`- ${a.name}: ${failLong(v)}`);
    if (a.verdict === 'INCOMPLETE') for (const n of a.notes) fails.push(`- ${a.name}: INCOMPLETE, ${n}`);
  }
  L.push(...(fails.length ? fails : ['None.']), '');
  return L.join('\n');
}

// ---------- the chart ----------
const W = 1400, ML = 76, MR = 196, PW = W - ML - MR;
const COL = { blue: '#1f77b4', verm: '#d55e00', green: '#009e73', grey: '#555555' };
const TEXT = '#333333', GRID = '#d6d6d6', AXIS = '#7d7d7d', BAND = '#e9eef5';
const FONT = 'DejaVu Sans, Liberation Sans, Arial, Helvetica, sans-serif';

// round axis limits around the data and 3 to 5 ticks; the axis starts at zero only when the data sits near zero
function linAxis(min, max, whole) {
  const span = Math.max(max - min, Math.abs(max) * 0.04, 1e-9);
  let lo = min - span * 0.08; const hi = max + span * 0.08;
  if (min >= 0 && (lo < 0 || min < 0.35 * max)) lo = 0;
  for (let e = Math.floor(Math.log10(span)) - 2; e < 15; e++) {
    for (const m of [1, 2, 2.5, 5]) {
      const step = m * 10 ** e;
      if (whole && step < 1) continue;
      const a = Math.floor(lo / step + 1e-9), b = Math.ceil(hi / step - 1e-9);
      if (b - a > 4) continue;
      let dec = 0; while (dec < 6 && Math.abs(step * 10 ** dec - Math.round(step * 10 ** dec)) > 1e-9) dec++;
      const ticks = []; for (let i = a; i <= b; i++) ticks.push(Number((i * step).toFixed(dec)));
      return { lo: a * step, hi: b * step, ticks, dec, y: (v, top, h) => top + h - (v - a * step) / ((b - a) * step) * h };
    }
  }
  return { lo: min, hi: max + 1, ticks: [min, max + 1], dec: 0, y: (v, top, h) => top + h - (v - min) / (max + 1 - min) * h };
}
// a log axis for a panel whose lines are a factor 100 apart (the GL counters)
function logAxis(min, max) {
  const lo = min / 1.3, hi = max * 1.3;
  let ticks = [];
  for (const mant of [[1], [1, 3], [1, 2, 5]]) {
    ticks = [];
    for (let e = Math.floor(Math.log10(lo)); e <= Math.ceil(Math.log10(hi)); e++) for (const m of mant) { const v = m * 10 ** e; if (v >= lo && v <= hi) ticks.push(Number(v.toPrecision(3))); }
    if (ticks.length >= 3) break;
  }
  while (ticks.length > 5) ticks = ticks.filter((_, i) => i % 2 === 0);
  return { lo, hi, ticks, dec: 0, y: (v, top, h) => top + h - (Math.log(Math.max(v, lo)) - Math.log(lo)) / (Math.log(hi) - Math.log(lo)) * h };
}

function chartSvg(arm) {
  const r = arm.r, s = r.series;
  const erows = r.engine.map(([t, phase, n, kv]) => ({ t, phase, n, ...kv }));
  // an engine row stands in for a gap sample when it is the driver's last row of a step that has a GC'd sample
  const gapStep = new Set(s.filter((x) => x.gap).map((x) => `${x.n} ${x.phase}`)), lastOf = new Map();
  erows.forEach((x, i) => { if (gapStep.has(`${x.n} ${x.phase}`)) lastOf.set(`${x.n} ${x.phase}`, i); });
  const egap = new Set(lastOf.values());
  erows.forEach((x, i) => { x.gap = egap.has(i); });
  const tmax = Math.max(60, ...s.map((x) => x.t).filter(isNum), ...erows.map((x) => x.t).filter(isNum));
  const X = (t) => ML + t / tmax * PW;
  const inMatch = s.filter((x) => x.phase === 'match' && !x.gap);
  const matchNs = [...new Set(s.filter((x) => x.phase === 'match').map((x) => x.n))];
  const bands = matchNs.map((n) => { const xs = s.filter((x) => x.phase === 'match' && x.n === n); return { n, t0: xs[0].t, t1: xs[xs.length - 1].t }; });

  const line = (rows, key, label, color, o = {}) => ({ key, label: label || key, color, dash: o.dash || '', width: o.width || 1.9, opacity: o.opacity || 1,
    runs: (o.perMatch ? matchNs.map((n) => rows.filter((x) => x.n === n)) : [rows]).map((xs) => xs.filter((x) => isNum(x[key]) && isNum(x.t)).map((x) => [x.t, x[key], !!x.gap])).filter((xs) => xs.length) });
  const DASH = ['', '8 4', '2 3', '10 3 2 3'];
  const panels = [
    { title: 'JS heap (MB)', h: 120, keys: ['js_used_mb'], lines: [line(s, 'js_used_mb', 'used', COL.blue), line(s, 'js_backing_mb', 'backing', COL.grey, { width: 1.1, dash: DASH[1] })] },
    { title: 'Renderer memory (MB)', h: 120, keys: ['renderer_rss_mb', 'renderer_anon_mb'], lines: [line(s, 'renderer_rss_mb', 'rss', COL.blue), line(s, 'renderer_anon_mb', 'anon', COL.verm, { dash: DASH[1] })] },
    { title: 'wasm heap (MB)', h: 90, keys: ['wasm_mb'], lines: [line(s, 'wasm_mb', 'wasm', COL.blue)] },
    { title: 'GL objects (count, log scale)', h: 180, log: true, keys: ['gl_objects', 'gl_textures', 'gl_buffers', 'gl_programs'],
      lines: [line(s, 'gl_objects', 'all objects', COL.blue), line(s, 'gl_buffers', 'buffers', COL.verm, { dash: DASH[1] }), line(s, 'gl_textures', 'textures', COL.green, { dash: DASH[2] }), line(s, 'gl_programs', 'programs', COL.grey, { dash: DASH[3] })] },
    { title: 'AudioBuffers alive (count)', h: 80, whole: true, keys: ['audio_live', 'audio_buffers_made'], lines: [line(s, 'audio_live', 'alive', COL.blue)] },
    { title: 'AudioBuffers alive (MB)', h: 80, keys: ['audio_live_mb'], lines: [line(s, 'audio_live_mb', 'alive MB', COL.blue)] },
    { title: 'DOM nodes (count)', h: 80, whole: true, keys: ['dom_nodes'], lines: [line(s, 'dom_nodes', 'DOM nodes', COL.blue)] },
    { title: 'Engine counters (count, printed by the game)', h: 130, whole: true, keys: ['objects', 'nodes', 'resources'],
      lines: [line(erows, 'objects', 'objects', COL.blue), line(erows, 'nodes', 'nodes', COL.verm, { dash: DASH[1] }), line(erows, 'resources', 'resources', COL.green, { dash: DASH[2] })] },
    { title: 'Frame time per window, in matches only (ms)', h: 140, cap: true, keys: ['fw_p95_med', 'ft_p95_med'],
      lines: [line(inMatch, 'fw_p50', 'work p50', COL.blue, { width: 1.1, opacity: 0.45, perMatch: true }), line(inMatch, 'fw_p95', 'work p95', COL.blue, { perMatch: true }), line(inMatch, 'ft_p95', 'interval p95', COL.verm, { dash: DASH[1], perMatch: true })] },
    { title: 'Machine load (load1)', h: 80, keys: [], lines: [line(s, 'load1', 'load1', COL.grey)] },
  ].map((p) => ({ ...p, lines: p.lines.filter((l) => l.runs.length) })).filter((p) => p.lines.length);

  const out = [];
  const T = (x, y, text, o = {}) => out.push(`<text x="${r2(x)}" y="${r2(y)}" font-size="${o.size || 13}"${o.anchor ? ` text-anchor="${o.anchor}"` : ''}${o.bold ? ' font-weight="bold"' : ''} fill="${o.fill || TEXT}">${esc(text)}</text>`);
  // the chart's title and how to read it
  const vcol = arm.verdict === 'PASS' ? COL.green : arm.verdict === 'FAIL' ? COL.verm : COL.grey;
  const head = `${arm.name}: ${r.device ?? '?'}, ${r.mode ?? '?'}, cpu ${r.cpu ?? 1}x, ${fmt(r.minutes)} minutes, ${fmt(arm.matches)} matches ended`;
  out.push(`<text x="${ML}" y="30" font-size="20" font-weight="bold" fill="${TEXT}">${esc(head)}  <tspan fill="${vcol}">${esc(arm.verdict)}${arm.failed.length ? ` (${arm.failed.length} gated verdicts failed)` : ''}</tspan></text>`);
  T(ML, 52, 'Shaded bands: matches (numbered at the top). Dots: samples taken after a forced GC between matches. x axis: minutes from page start.', { fill: '#555555' });

  let top = 74;
  panels.forEach((p, pi) => {
    const bad = p.keys.filter((k) => arm.failKeys.has(k));
    out.push(`<text x="${ML}" y="${top + 14}" font-size="14" font-weight="bold" fill="${TEXT}">${esc(p.title)}${bad.length ? `<tspan fill="${COL.verm}">   FAIL: ${esc(bad.join(', '))}</tspan>` : ''}</text>`);
    let y0 = top + 22;
    if (pi === 0) { // the match numbers, once, in their own row over the top panel
      y0 += 16;
      for (const b of bands) { const w = X(b.t1) - X(b.t0); T((X(b.t0) + X(b.t1)) / 2, y0 - 4, w >= 64 ? `match ${b.n}` : String(b.n), { anchor: 'middle', size: 12, fill: '#555555' }); }
    }
    const h = p.h, vals = p.lines.flatMap((l) => l.runs.flatMap((run) => run.map((q) => q[1])));
    let lo = Math.min(...vals), hi = Math.max(...vals), over = 0;
    if (p.cap) { // one stall must not flatten the rest: cut the axis off and say how much is above it
      const sorted = [...vals].sort((a, b) => a - b), p95 = sorted[Math.floor((sorted.length - 1) * 0.95)];
      if (hi > 3 * p95 && p95 > 0) { over = vals.filter((v) => v > p95 * 1.6).length; hi = p95 * 1.6; }
    }
    const ax = p.log && lo > 0 ? logAxis(lo, hi) : linAxis(lo, hi, p.whole);
    const Y = (v) => ax.y(v, y0, h);
    if (over) T(ML + PW, y0 - 6, `${over} sample${over > 1 ? 's' : ''} above the axis (highest ${fmt(Math.max(...vals))})`, { anchor: 'end', size: 12, fill: '#555555' });
    // match bands, grid and axes
    for (const b of bands) out.push(`<rect x="${r2(X(b.t0))}" y="${y0}" width="${r2(Math.max(2, X(b.t1) - X(b.t0)))}" height="${h}" fill="${BAND}"/>`);
    for (const t of ax.ticks) {
      const y = r2(Y(t));
      out.push(`<line x1="${ML}" y1="${y}" x2="${ML + PW}" y2="${y}" stroke="${GRID}" stroke-width="1"/>`);
      T(ML - 8, y + 4.5, t.toFixed(ax.dec), { anchor: 'end' });
    }
    out.push(`<path d="M${ML} ${y0}V${y0 + h}H${ML + PW}" fill="none" stroke="${AXIS}" stroke-width="1"/>`);
    const stepMin = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60].find((k) => tmax / 60 / k <= 16) || 120;
    for (let i = 0; i * stepMin * 60 <= tmax + 1e-6; i++) {
      const m = Number((i * stepMin).toFixed(2));
      out.push(`<line x1="${r2(X(m * 60))}" y1="${y0 + h}" x2="${r2(X(m * 60))}" y2="${y0 + h + 5}" stroke="${AXIS}" stroke-width="1"/>`);
      if (pi === panels.length - 1) T(X(m * 60), y0 + h + 20, String(m), { anchor: 'middle' });
    }
    // the lines, cut to the panel, then the gap dots and a label at each line's end
    out.push(`<clipPath id="c${pi}"><rect x="${ML}" y="${y0 - 1}" width="${PW}" height="${h + 2}"/></clipPath><g clip-path="url(#c${pi})">`);
    const ends = [];
    for (const l of p.lines) {
      for (const run of l.runs) {
        const d = run.map((q, i) => `${i ? 'L' : 'M'}${r2(X(q[0]))} ${r2(Y(q[1]))}`).join('');
        if (run.length === 1) out.push(`<circle cx="${r2(X(run[0][0]))}" cy="${r2(Y(run[0][1]))}" r="1.6" fill="${l.color}" opacity="${l.opacity}"/>`);
        else out.push(`<path d="${d}" fill="none" stroke="${l.color}" stroke-width="${l.width}" stroke-linejoin="round"${l.dash ? ` stroke-dasharray="${l.dash}"` : ''}${l.opacity < 1 ? ` opacity="${l.opacity}"` : ''}/>`);
      }
      for (const run of l.runs) for (const q of run) if (q[2]) out.push(`<circle cx="${r2(X(q[0]))}" cy="${r2(Y(q[1]))}" r="3.6" fill="${l.color}" stroke="#ffffff" stroke-width="1"/>`);
      const lastRun = l.runs[l.runs.length - 1], last = lastRun[lastRun.length - 1];
      ends.push({ l, v: last[1], y: Math.min(y0 + h, Math.max(y0, Y(last[1]))) });
    }
    out.push('</g>');
    // labels at the line ends: keep them 15 px apart and inside the panel's height
    ends.sort((a, b) => a.y - b.y);
    for (let i = 1; i < ends.length; i++) ends[i].y = Math.max(ends[i].y, ends[i - 1].y + 15);
    const spill = ends.length ? ends[ends.length - 1].y - (y0 + h + 4) : 0;
    if (spill > 0) { ends[ends.length - 1].y -= spill; for (let i = ends.length - 2; i >= 0; i--) ends[i].y = Math.min(ends[i].y, ends[i + 1].y - 15); }
    for (const e of ends) {
      out.push(`<line x1="${ML + PW + 4}" y1="${r2(e.y)}" x2="${ML + PW + 22}" y2="${r2(e.y)}" stroke="${e.l.color}" stroke-width="${e.l.width}"${e.l.dash ? ` stroke-dasharray="${e.l.dash}"` : ''}${e.l.opacity < 1 ? ` opacity="${e.l.opacity}"` : ''}/>`);
      T(ML + PW + 27, e.y + 4.5, `${e.l.label} ${fmt(e.v)}`, { fill: e.l.color, bold: true });
    }
    top = y0 + h + 18;
  });
  T(ML + PW / 2, top + 22, 'minutes', { anchor: 'middle' });
  const H = Math.ceil(top + 36);
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" font-family="${FONT}">\n<rect width="${W}" height="${H}" fill="#ffffff"/>\n${out.join('\n')}\n</svg>\n`;
  return { svg, H };
}

// headless Chrome turns the SVG into a PNG; it gets a throw-away profile and no way to resolve a host name
function renderPng(svgPath, pngPath, H, profile) {
  rmSync(pngPath, { force: true });
  const res = spawnSync(process.env.CHROME || 'google-chrome', ['--headless=new', '--no-first-run', '--disable-gpu', '--host-resolver-rules=MAP * ~NOTFOUND', '--hide-scrollbars',
    `--user-data-dir=${profile}`, `--window-size=${W},${H}`, `--screenshot=${pngPath}`, pathToFileURL(svgPath).href], { encoding: 'utf8', timeout: 120000 });
  if (res.error) return `Chrome did not run (${res.error.message})`;
  if (!existsSync(pngPath)) return `Chrome wrote no PNG (exit ${res.status}): ${(res.stderr || '').trim().split('\n').slice(-2).join(' / ')}`;
  const size = statSync(pngPath).size;
  if (size <= 10000) return `the PNG is only ${size} bytes`;
  return null;
}

// ---------- main ----------
const paths = files.length ? files.map((f) => resolve(f))
  : (existsSync(DIR) ? readdirSync(DIR) : []).filter((f) => f.endsWith('.json') && !f.endsWith('.server.json') && !f.endsWith('.heap.json')).sort().map((f) => join(DIR, f));
const arms = paths.map(readArm).filter(Boolean);
if (!arms.length) { console.error(`no arm found (${files.length ? 'none of the files given is a soak result' : `no soak result *.json in ${DIR}`})`); process.exit(1); }
const rank = (a) => { const i = ARM_ORDER.indexOf(a.name); return i < 0 ? ARM_ORDER.length : i; };
arms.sort((a, b) => rank(a) - rank(b) || a.name.localeCompare(b.name));

mkdirSync(OUT, { recursive: true });
const profile = join(OUT, '.chrome-profile');
let failed = false;
try {
  for (const a of arms) {
    const { svg, H } = chartSvg(a);
    const svgPath = join(OUT, `${a.name}.svg`), pngPath = join(OUT, `${a.name}.png`);
    writeFileSync(svgPath, svg);
    console.log(`wrote ${svgPath}`);
    rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
    mkdirSync(profile, { recursive: true });
    const err = renderPng(svgPath, pngPath, H, profile);
    if (err) { console.error(`ERROR ${a.name}.png: ${err}`); failed = true; } else console.log(`wrote ${pngPath}`);
  }
} finally { rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); }
const tablePath = join(OUT, 'table.md');
writeFileSync(tablePath, tableMd(arms));
console.log(`wrote ${tablePath}`);
process.exit(failed ? 1 : 0);
