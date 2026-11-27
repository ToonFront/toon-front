// The web soak's bars (feature leaks, 2026-11-25; rewritten by lane websoak, 2026-11-27), apart from the run so a saved
// result can be scored again:
//   node tools/leak/web_soak_bars.mjs <result.json> [--min-matches 4]     prints the verdicts; exit 0 pass, 3 a bar failed
// Used by tools/leak/web_soak.mjs at the end of each run. The question: is the tab after 30 minutes as small and as
// fast as in minute 2? Four families of bars, each with a planted leak that makes it FAIL (web_soak_driver.gd plant=):
//   gap    between matches the tool forces a GC and takes one sample at the door (offline) or at the results step
//          (online, and offline after a Stay). The level after match N is held against the level after the FIRST match
//          with a gap of the same kind on the same map: growth <= max(pct %, abs). This is the door-to-door bar.
//   slope  inside each match from the second on, after its first 2 minutes (or 40 % of a short match): least squares,
//          units a minute, the mean over the matches under the bar and no match over 3 x the bar.
//          A bar only in matches with 80 s of play after that start (a 240 s match has 120 s); INFO in the short soak.
//   frame  the last ended match against match 2 on the same map: the median of the per-window p95 (robust against one
//          stall from another process on this machine), work inside the frame callback and frame interval, ratio <=
//          1.15 (or within FRAME_FLOOR_MS: under that the timer and the vsync step decide, not the game).
//   audio  AudioBuffers made after the first gap (every sound is decoded in match 1; later matches reuse them).
// Where the numbers come from: .runs/report/ of lane websoak (the first clean run of each arm, and the planted run).
import { readFileSync } from 'node:fs';

export const BARS = {
  gap: { // key: [pct, abs]
    js_used_mb: [15, 4], wasm_mb: [2, 1], renderer_anon_mb: [10, 40], gl_objects: [2, 10], gl_textures: [2, 4], gl_buffers: [2, 8], gl_programs: [5, 6],
    audio_live_mb: [5, 0.5], dom_nodes: [5, 5], objects: [3, 0], nodes: [3, 0], resources: [3, 0] },
  // at the RESULTS step the match is still loaded: what it drew last (bodies, effects, a shader first used late) moves
  // the GL counts by a few per cent from match to match (clean 30 min arm: 4906..5085 objects, 206..214 programs)
  // gl_programs (agent 4, three clean 30 min arms): door 141 141 146, results 203..226 and not rising (213 213 224 218
  // 218 226 218): a shader variant first compiled late (Godot 4.3 compiles on first use), bounded by the variants
  // renderer_anon at the results (agent 4): clean arms swing and come back (desk_on3 457 445 446 513 448; desk_off_fix
  // 403..496); the audio leak (desk_off, old build) 444 -> 536 and the plant 516 -> 645 still fail at 60 MB
  gap_results: { gl_objects: [6, 30], gl_buffers: [6, 24], gl_programs: [8, 16], renderer_anon_mb: [10, 60] },
  // slope bars (agent 4): the clean arms desk_off, desk_off_fix, desk_on churn 2100..2300 GL buffers inside a match and
  // give all of it back at the results (door 506 506 507); their worst match means are gl_objects 58, gl_buffers 39,
  // renderer_anon 3.5 (one warm-up match at 22.3). The planted leak (long_plant): gl_objects 248, gl_buffers 126,
  // renderer_anon 25 a minute. Each bar sits about halfway: clean x2, plant x0.5.
  slope: { js_used_mb: 1.0, renderer_anon_mb: 8.0, wasm_mb: 0.3, gl_objects: 120, gl_textures: 2, gl_buffers: 70, audio_live: 2, dom_nodes: 2, objects: 60, nodes: 30, resources: 20 },
  slope_info: ['renderer_rss_mb', 'js_backing_mb', 'js_listeners', 'gl_programs'],
  slope_min_s: 80,
  // counters that fill on first use (a wasm heap step, a shader or texture first seen in match 2 or 3, the sample
  // table up to its budget): their gap bar starts at the gap after match settle_from
  // nodes (agent 4): the door grows by 2 nodes once, after the 3rd match (short_fix: 43 43 45 45; the 30 min arms flat
  // at 46 or 47 from match 2): the door shows more to a player who has played; a node leak keeps climbing
  settle: ['wasm_mb', 'renderer_anon_mb', 'gl_textures', 'gl_programs', 'audio_live_mb', 'nodes'], settle_from: 3,
  frame: 1.15, frame_floor_ms: 0.5, frame_load: 1.25,
  audio_live_after_settle: 8,
};
const ENGINE = new Set(['objects', 'nodes', 'resources']);

export function score({ series, engine, frames = [], audio_kinds = [], cpu = 1, args = {}, dir = '', device = 'desktop', audio = 'sample', minutes = 0, first = 0, rescues = [], over = null, crashed = false }) {
  const r2 = (x) => Math.round(x * 100) / 100;
  const mode = args.server ? 'online' : 'offline';
  const MIN = Number(args['min-matches'] || 2);
  const fit = (pts) => { // least squares, units a minute
    if (pts.length < 4) return null;
    const mx = pts.reduce((a, p) => a + p[0], 0) / pts.length, my = pts.reduce((a, p) => a + p[1], 0) / pts.length;
    const sxx = pts.reduce((a, p) => a + (p[0] - mx) ** 2, 0), sxy = pts.reduce((a, p) => a + (p[0] - mx) * (p[1] - my), 0);
    return sxx ? sxy / sxx * 60 : 0;
  };
  const erows = engine.map(([t, phase, n, kv]) => ({ t, phase, n, ...kv }));
  const rowsOf = (key) => (ENGINE.has(key) ? erows : series).filter((r) => typeof r[key] === 'number');
  // a match counts when it ended (a results or door row follows it); the run's last match is usually cut off
  const all = series.concat(erows);
  const endedSet = new Set(all.filter((r) => r.phase === 'results' || (r.phase === 'door' && r.n > 0)).map((r) => r.n));
  const matches = [...new Set(all.filter((r) => r.phase === 'match').map((r) => r.n))].filter((m) => endedSet.has(m)).sort((a, b) => a - b);
  const mapOf = (m) => (series.find((r) => r.n === m && r.phase === 'match' && r.map) || {}).map || '';
  // the gap value of a key after match m: the tool's GC'd gap sample; for an engine counter the driver's last row of that step
  // (a match that ends by the door has two gaps: its results step and the door after it)
  const gapAt = (key, m, kind) => {
    if (!series.some((r) => r.gap && r.n === m && r.phase === kind)) return null;
    const xs = rowsOf(key).filter((r) => r.n === m && r.phase === kind && (ENGINE.has(key) || r.gap));
    return xs.length ? xs[xs.length - 1][key] : null;
  };
  const verdicts = [];
  // the slope is a bar only where a match has BARS.slope_min_s of play after its first 2 minutes: in a short match (the
  // short soak's 60 s) the fit sees the first-use fills of that match and nothing else, so it is printed as INFO there
  const spanOf = (m) => { const xs = series.filter((r) => r.phase === 'match' && r.n === m && !r.gap); return xs.length ? xs[xs.length - 1].t - xs[0].t : 0; };
  const longRun = matches.slice(1).some((m) => spanOf(m) - Math.min(120, spanOf(m) * 0.4) >= BARS.slope_min_s);
  for (const [key, doorBar] of Object.entries(BARS.gap)) {
    for (const kind of ['door', 'results']) {
      const [pctBar, absBar] = kind === 'results' && BARS.gap_results[key] ? BARS.gap_results[key] : doorBar;
      const ms = matches.filter((m) => gapAt(key, m, kind) !== null);
      if (ms.length < 2) continue;
      // a counter that fills on first use (BARS.settle) is held against the gap after match 3, not match 1; a run with
      // no gap after that one holds its last gap against the one before it
      const later = ms.filter((m) => m >= BARS.settle_from);
      // (agent 4) the wasm heap never shrinks and grows in steps: one step late in a run is the heap's size, not a leak
      // (desk_on: 144.7 -> 173.7 after match 4, then flat for 4 matches). It is held against the middle of the later gaps:
      // a leak steps again and again (the dead match: 144.7 -> 300.2 MB in 29 min)
      const step = key === 'wasm_mb' && later.length >= 4 ? later[Math.floor((later.length - 1) / 2)] : null;
      const base = !BARS.settle.includes(key) ? ms[0] : step ?? (later.length >= 2 ? later[0] : ms[ms.length - 2]);
      const a = gapAt(key, base, kind), same = ms.filter((m) => m > base && mapOf(m) === mapOf(base));
      if (!same.length) continue;
      const each = ms.map((m) => gapAt(key, m, kind)), worst = Math.max(...same.map((m) => gapAt(key, m, kind))), allow = Math.max(a * pctBar / 100, absBar);
      verdicts.push({ bar: 'gap', kind, key, from: a, to: gapAt(key, same[same.length - 1], kind), worst, value: a ? r2((worst - a) / a * 100) : 0, allow: r2(allow), limit: `${pctBar} % or ${absBar}`,
        matches: ms, base, each, ok: worst - a <= allow, gated: true });
    }
  }
  for (const key of Object.keys(BARS.slope).concat(BARS.slope_info)) {
    const per = [];
    for (const m of matches.slice(1)) {
      const inm = rowsOf(key).filter((r) => r.phase === 'match' && r.n === m && !r.gap);
      if (inm.length < 6) continue;
      const ta = inm[0].t, len = inm[inm.length - 1].t - ta, from = ta + Math.min(120, len * 0.4);
      if (longRun && len - (from - ta) < BARS.slope_min_s) continue;
      const f = fit(inm.filter((r) => r.t >= from).map((r) => [r.t, r[key]]));
      if (f !== null) per.push(r2(f));
    }
    if (!per.length) continue;
    const mean = r2(per.reduce((a, b) => a + b, 0) / per.length), worst = Math.max(...per), bar = BARS.slope[key];
    verdicts.push({ bar: 'slope', key, value: mean, worst, each: per, limit: bar ?? null, ok: !longRun || bar === undefined || (mean <= bar && worst <= 3 * bar), gated: longRun && bar !== undefined });
  }
  const fm = new Map(frames.filter((f) => matches.includes(f.n) && f.windows >= 3).map((f) => [f.n, f]));
  const fbase = fm.get(2); let flast = null;
  // this machine's load in a match (the mean load1 of its samples): the two matches compare only when their loads are
  // within BARS.frame_load of each other; else the verdict is INFO (another lane's run, not the game, moved the frame time)
  const loadOf = (m) => { const xs = series.filter((r) => r.n === m && r.phase === 'match' && typeof r.load1 === 'number').map((r) => r.load1); return xs.length ? r2(xs.reduce((x, y) => x + y, 0) / xs.length) : null; };
  const la = loadOf(2), evenWith = (m) => { const lb = loadOf(m); return la === null || lb === null || Math.max(la, lb) <= BARS.frame_load * Math.max(Math.min(la, lb), 1); };
  // the last match on the same map whose load is like match 2's; when there is none, the last match, as INFO
  const fcand = fbase ? [...fm.values()].filter((f) => f.n > 2 && f.map === fbase.map) : [];
  flast = fcand.filter((f) => evenWith(f.n)).pop() || fcand.pop() || null;
  if (fbase && flast) {
    const lb = loadOf(flast.n), even = evenWith(flast.n);
    for (const key of ['fw_p95_med', 'ft_p95_med']) {
      const ratio = fbase[key] ? r2(flast[key] / fbase[key]) : 0;
      verdicts.push({ bar: 'frame', key, from: fbase[key], to: flast[key], value: ratio, limit: BARS.frame, matches: [2, flast.n], each: [...fm.values()].map((f) => f[key]), load: [la, lb],
        ok: ratio <= BARS.frame || flast[key] - fbase[key] <= BARS.frame_floor_ms, gated: even });
    }
  }
  // AudioBuffers ALIVE (after a forced GC) at the last gap against the gap after match 3 (with fewer gaps: the gap before
  // the last). The count of buffers ever MADE is not a bar: a voice line makes one each time, and the runtime gives it back.
  const gaps = matches.filter((m) => series.some((r) => r.gap && r.n === m));
  if (gaps.length >= 2) {
    const lastGap = (m) => series.filter((r) => r.gap && r.n === m).pop();
    const later = gaps.filter((m) => m >= BARS.settle_from), base = later.length >= 2 ? later[0] : gaps[gaps.length - 2];
    const a = lastGap(base), after = gaps.filter((m) => m > base), worst = Math.max(...after.map((m) => lastGap(m).audio_live));
    verdicts.push({ bar: 'audio', key: 'audio_live', from: a.audio_live, to: lastGap(gaps[gaps.length - 1]).audio_live, value: worst - a.audio_live, limit: BARS.audio_live_after_settle, matches: gaps, base,
      each: gaps.map((m) => lastGap(m).audio_live), made: gaps.map((m) => lastGap(m).audio_buffers), ok: worst - a.audio_live <= BARS.audio_live_after_settle, gated: true });
  }
  const lastRow = series[series.length - 1] || {};
  // a match the driver left by the door because the server was lost or the match never ended is not an ended match:
  // it stays in the tables, and the run says so (a drop on a loaded bench is not a leak; it is reported, not hidden)
  for (const x of rescues) console.log(`INFO  ${device} ${mode} rescue: ${x.kind} in match ${x.n} at ${x.t} s, the driver went back to the door`);
  const result = { rescues, dir, device, mode, audio, cpu, minutes, first_frame_s: first, matches: matches.length, over_budget_mb: over, crashed,
    audio_ratio: lastRow.audio_distinct ? r2(lastRow.audio_buffers / lastRow.audio_distinct) : null, audio_kinds, frames, bars: verdicts, series, engine };
  for (const v of verdicts) {
    const head = `${!v.gated ? 'INFO' : v.ok ? 'PASS' : 'FAIL'}  ${device} ${mode} ${v.bar} ${v.kind ? v.kind + ' ' : ''}${v.key}: `;
    if (v.bar === 'gap') console.log(`${head}${v.from} -> worst ${v.worst} (${v.value} %; bar ${v.limit}${v.base !== v.matches[0] ? `, against match ${v.base}` : ''}; after matches ${v.matches.join(' ')}: ${v.each.join(' ')})`);
    else if (v.bar === 'slope') console.log(`${head}mean ${v.value} a minute, worst ${v.worst} (bar ${v.limit ?? 'none'}; each ${v.each.join(' ')})`);
    else if (v.bar === 'frame') console.log(`${head}match ${v.matches[0]} ${v.from} ms -> match ${v.matches[1]} ${v.to} ms (x${v.value}; bar x${v.limit}; load1 ${v.load.join(' -> ')}; each ${v.each.join(' ')})`);
    else console.log(`${head}alive after match ${v.base} ${v.from} -> worst after it +${v.value} (bar +${v.limit}; alive at each gap ${v.each.join(' ')}; made ${v.made.join(' ')})`);
  }
  console.log(`INFO  ${device} ${mode} AudioBuffers made per distinct sound: ${result.audio_ratio} (${lastRow.audio_buffers} made, ${lastRow.audio_distinct} distinct, ${lastRow.audio_live} alive); most made: ${audio_kinds.slice(0, 4).map((k) => `${k[0]} x${k[1]}`).join(', ')}`);
  for (const f of frames) console.log(`INFO  ${device} ${mode} frames match ${f.n} ${f.map}: work p50 ${f.fw_p50} p95 ${f.fw_p95} ms, interval p50 ${f.ft_p50} p95 ${f.ft_p95} ms, ${f.frames} frames${matches.includes(f.n) ? '' : ' (cut off)'}`);
  // a frame verdict that is INFO because the machine's load differed is evidence looked at, not evidence missing
  const families = new Set(verdicts.filter((v) => v.gated || v.bar === 'frame').map((v) => v.bar));
  const missing = ['gap', 'slope', 'frame', 'audio'].filter((b) => !families.has(b) && (b !== 'slope' || longRun));
  if (missing.length) console.log(`FAIL  ${device} ${mode} no evidence for: ${missing.join(', ')} (too few ended matches)`);
  console.log(`WEBSOAK ${device} ${mode} cpu=${cpu}x audio=${audio} matches=${matches.length} (want >= ${MIN}) rescues=${rescues.length} samples=${series.length} engine_rows=${engine.length} over=${over} crashed=${crashed}`);
  const failed = verdicts.some((v) => !v.ok && v.gated);
  return { result, code: crashed ? 4 : matches.length < MIN || !engine.length || missing.length ? 1 : failed ? 3 : 0 };
}

if (process.argv[1] && process.argv[1].endsWith('web_soak_bars.mjs')) {
  const r = JSON.parse(readFileSync(process.argv[2], 'utf8'));
  const i = process.argv.indexOf('--min-matches');
  const { code } = score({ series: r.series, engine: r.engine, frames: r.frames, audio_kinds: r.audio_kinds, cpu: r.cpu, args: { 'min-matches': i > 0 ? process.argv[i + 1] : undefined, server: r.mode === 'online' ? 'x' : undefined },
    dir: r.dir, device: r.device, audio: r.audio, minutes: r.minutes, first: r.first_frame_s, over: r.over_budget_mb, crashed: r.crashed, rescues: r.rescues || [] });
  process.exit(code);
}
