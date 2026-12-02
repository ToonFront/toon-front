// Reads the "[prof]" lines of a profile-overlay run (a console file of frame_time.mjs --console, or a godot log) and
// prints the median over the windows: the step, the bot brain's total, and the biggest sections.
//   node tools/perf/prof_read.mjs <log> [--skip 2] [--top 12] [--min-units 8]
import { readFileSync } from 'node:fs';
const [file, ...rest] = process.argv.slice(2);
const opt = (k, d) => { const i = rest.indexOf(`--${k}`); return i < 0 ? d : Number(rest[i + 1]); };
const SKIP = opt('skip', 2), TOP = opt('top', 12), MIN_UNITS = opt('min-units', 8);
const med = (a) => { const s = [...a].sort((x, y) => x - y); return s.length ? s[Math.floor(s.length / 2)] : 0; };
const rows = readFileSync(file, 'utf8').split('\n').filter((l) => l.includes('[prof] ')).map((l) => {
  const [head, tail] = l.slice(l.indexOf('[prof] ') + 7).split(' | ');
  const h = Object.fromEntries(head.split(' ').map((p) => p.split('=')).map(([k, v]) => [k, Number(v)]));
  const k = Object.fromEntries((tail || '').split(' ').filter(Boolean).map((p) => { const [key, v] = p.split('='); const [ms, n] = v.split('/'); return [key, [Number(ms), Number(n)]]; }));
  return { h, k };
}).filter((r) => r.h.units >= MIN_UNITS && r.h.steps > 0).slice(SKIP);
if (!rows.length) { console.log('prof_read: no window'); process.exit(1); }
const keys = [...new Set(rows.flatMap((r) => Object.keys(r.k)))];
const m = keys.map((key) => [key, med(rows.map((r) => (r.k[key] || [0])[0])), med(rows.map((r) => (r.k[key] || [0, 0])[1] / (key.startsWith('pr:') ? r.h.frames : r.h.steps)))]);
const hm = (k) => med(rows.map((r) => r.h[k]));
const line = (pred) => m.filter(([k]) => pred(k)).sort((a, b) => b[1] - a[1]).slice(0, TOP).map(([k, ms, n]) => `${k}=${ms.toFixed(3)}(x${n.toFixed(1)})`).join(' ');
const sum = (pred) => m.filter(([k]) => pred(k)).reduce((s, r) => s + r[1], 0);
console.log(`windows=${rows.length} units=${hm('units')} alive=${hm('alive')} steps/win=${hm('steps')} frames/win=${hm('frames')} step_med=${hm('step_med').toFixed(3)} step_p95=${hm('step_p95').toFixed(3)} step_mean=${hm('step_mean').toFixed(3)}`);
console.log(`brain=${(m.find(([k]) => k === 'pp:bot_brain') || [0, 0])[1].toFixed(3)} scripts_pp_sum=${sum((k) => k.startsWith('pp:')).toFixed(3)} scripts_pr_sum=${sum((k) => k.startsWith('pr:')).toFixed(3)}  (ms a step; pr = ms a frame; xN = calls a step or frame)`);
console.log('STEP  ' + line((k) => k.startsWith('pp:')));
console.log('BRAIN ' + line((k) => k.startsWith('b:')));
console.log('FRAME ' + line((k) => k.startsWith('pr:')));
