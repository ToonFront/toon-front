// The web leak soak's bars (feature leaks, 2026-11-25), apart from the run so a saved result can be scored again:
//   node tools/leak/web_soak_bars.mjs <result.json> [--maps 3]     prints the verdicts; exit 0 pass, 3 a bar failed
// Used by tools/leak/web_soak.mjs at the end of each run.
import { readFileSync } from 'node:fs';

export function score({ series, engine, args = {}, dir = '', device = 'desktop', audio = 'sample', minutes = 0, first = 0, over = null, crashed = false }) {
  const PHONE = device === 'phone', AUDIO = audio, MINUTES = minutes, DIR = dir;
  const fit = (pts) => { // least squares: [units a minute, % of the mean a minute]
    if (pts.length < 4) return null;
    const mx = pts.reduce((a, p) => a + p[0], 0) / pts.length, my = pts.reduce((a, p) => a + p[1], 0) / pts.length;
    const sxx = pts.reduce((a, p) => a + (p[0] - mx) ** 2, 0), sxy = pts.reduce((a, p) => a + (p[0] - mx) * (p[1] - my), 0);
    const b = sxx ? sxy / sxx * 60 : 0;
    return [b, my ? b / my * 100 : 0];
  };
  const r2 = (x) => Math.round(x * 100) / 100;
  const rows = series.map((r) => ({ ...r })).concat([]);
  for (const [t, ph, k, kv] of engine) rows.push({ t, phase: ph, n: k, engine: true, ...kv });
  // live measures (a leak shows as a level that keeps rising); creation counts (audio_buffers, audio_pcm_mb) only ever rise,
  // so they are reported as a rate a minute and never gated. The JS heaps and the renderer saw-tooth with each GC: their
  // in-match slope is reported, only their door value is gated.
  const KEYS = ['wasm_mb', 'js_used_mb', 'js_backing_mb', 'renderer_anon_mb', 'gl_objects', 'gl_textures', 'gl_buffers', 'dom_nodes', 'js_listeners', 'objects', 'nodes', 'resources'];
  const SLOPE_GATED = new Set(['wasm_mb', 'gl_objects', 'gl_textures', 'gl_buffers', 'objects', 'nodes', 'resources']);
  const MADE = ['audio_buffers', 'audio_pcm_mb'];
  const MAPS = Number(args.maps || 3);
  const AUDIO_MOVED = AUDIO === 'sample' ? new Set(['wasm_mb', 'objects', 'renderer_anon_mb', 'js_backing_mb']) : new Set();
  // a match counts when it ended (a results or door row follows it); the run's last match is usually cut off
  const ended = new Set(rows.filter((r) => r.phase === 'results' || (r.phase === 'door' && r.n > 0)).map((r) => r.n));
  const matches = [...new Set(rows.filter((r) => r.phase === 'match').map((r) => r.n))].filter((m) => ended.has(m)).sort((a, b) => a - b);
  // between matches, as tests/suites/leak_soak.gd: per-map caches fill in the first lap, so the base is the door after
  // match MAPS + 1 when the run reached 2 * MAPS + 1, else match 1 (online: match 2, the first is the warm-up); it is
  // compared with the last ended match on the same map (the matches visit the maps in turn)
  const m0 = args.server ? 2 : 1, last = matches.length ? matches[matches.length - 1] : 0;
  const base = last >= 2 * MAPS + 1 ? MAPS + 1 : m0;
  const doorEnd = base + Math.floor((last - base) / MAPS) * MAPS;
  const result = { dir: DIR, device: PHONE ? 'phone' : 'desktop', mode: args.server ? 'online' : 'offline', audio: AUDIO, minutes: MINUTES, first_frame_s: first,
    matches: matches.length, door_base: base, door_end: doorEnd, over_budget_mb: over, crashed, bars: [], made: {}, series, engine };
  const verdicts = [];
  const at = (pts, m, key) => {
    const xs = args.server ? (() => { const inm = pts.filter((r) => r.phase === 'match' && r.n === m); const t0m = inm.length ? inm[0].t : 0; return inm.filter((r) => r.t - t0m >= 20 && r.t - t0m <= 40); })()
      : pts.filter((r) => r.phase === 'door' && r.n === m);
    return xs.length ? xs[xs.length - 1][key] : null;
  };
  for (const key of KEYS) {
    const pts = rows.filter((r) => key in r && r[key] !== undefined);
    // in a match (as tests/suites/leak_soak.gd): the slope of the last 60 %; the mean over the matches under 1 %/min and
    // no match over 3. The first match is the warm-up. `per_min` is the mean in units a minute, so a known rate (the
    // 4.3 audio leak: audio=sample minus audio=stream) can be subtracted.
    const per = [];
    for (const m of matches.slice(1)) {
      const inm = pts.filter((r) => r.phase === 'match' && r.n === m);
      if (inm.length < 6) continue;
      const t1 = inm[inm.length - 1].t, ta = inm[0].t, from = ta + (t1 - ta) * 0.4;
      const f = fit(inm.filter((r) => r.t >= from).map((r) => [r.t, r[key]]));
      if (f) per.push(f);
    }
    if (per.length) {
      const mean = per.reduce((a, f) => a + f[1], 0) / per.length, worst = Math.max(...per.map((f) => f[1]));
      verdicts.push({ bar: 'slope', key, matches: per.length, value: r2(mean), worst: r2(worst), per_min: r2(per.reduce((a, f) => a + f[0], 0) / per.length),
        each: per.map((f) => r2(f[1])), ok: mean < 1.0 && worst < 3.0, gated: SLOPE_GATED.has(key) && !AUDIO_MOVED.has(key) });
    }
    const doors = matches.map((m) => at(pts, m, key));
    const a = at(pts, base, key), b = at(pts, doorEnd, key);
    if (a !== null && b !== null && doorEnd > base) {
      const pct = a ? Math.round((b - a) / a * 1000) / 10 : 0;
      verdicts.push({ bar: 'door', key, from: a, to: b, value: pct, doors, ok: pct <= 2.0, gated: !AUDIO_MOVED.has(key) });
    }
  }
  for (const key of MADE) { // made a minute over the ended matches, from the first to the last door
    const pts = rows.filter((r) => key in r), a = at(pts, matches[0], key), b = at(pts, last, key);
    const ta = pts.find((r) => r.phase === 'door' && r.n === matches[0]), tb = pts.filter((r) => r.phase === 'door' && r.n === last).pop();
    if (a !== null && b !== null && ta && tb && tb.t > ta.t) result.made[key] = r2((b - a) / (tb.t - ta.t) * 60);
  }
  result.bars = verdicts;
  for (const v of verdicts) console.log(`${v.ok ? 'PASS' : v.gated ? 'FAIL' : 'INFO'}  ${result.device} ${result.mode} ${v.bar} ${v.key}: ${v.bar === 'door' ? `${v.from} -> ${v.to} (${v.value} %; door ${base} vs ${doorEnd}; each ${v.doors.join(' ')})` : `mean ${v.value}, worst ${v.worst} %/min over ${v.matches} matches (${v.per_min} a minute; each ${v.each.join(' ')})`}`);
  console.log(`MADE a minute: ${JSON.stringify(result.made)}`);
  console.log(`WEBSOAK ${result.device} ${result.mode} audio=${AUDIO} matches=${matches.length} samples=${series.length} engine_rows=${engine.length} over=${over} crashed=${crashed}`);
  const failed = verdicts.some((v) => !v.ok && v.gated);
  return { result, code: crashed ? 4 : matches.length < 2 || !engine.length ? 1 : failed ? 3 : 0 };
}

if (process.argv[1] && process.argv[1].endsWith('web_soak_bars.mjs')) {
  const r = JSON.parse(readFileSync(process.argv[2], 'utf8'));
  const i = process.argv.indexOf('--maps');
  const { code } = score({ series: r.series, engine: r.engine, args: { maps: i > 0 ? process.argv[i + 1] : undefined, server: r.mode === 'online' ? 'x' : undefined },
    dir: r.dir, device: r.device, audio: r.audio, minutes: r.minutes, first: r.first_frame_s, over: r.over_budget_mb, crashed: r.crashed });
  process.exit(code);
}
