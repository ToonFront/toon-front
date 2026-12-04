// The first load of the web build, as served, and its ratchet (GAME_DESIGN 14.1: first load 20 MB or less).
//
//   node tools/web/first_load.mjs [--dir build_web] [--compress] [--write-assets]
//
// --compress first writes each text and binary file's precompressed twins next to it: name.br (Brotli quality 11,
// 16 MB window) and name.gz (gzip level 9, the fallback for a client without Brotli). PNG and JPEG stay as they are.
// Then it serves the folder on 127.0.0.1 (tools/web/serve.mjs), requests every file a first visit fetches with
// "Accept-Encoding: br, gzip" and adds up the bytes sent: the transfer size, not the sizes on disk.
//
// The gate is a ratchet: it FAILS when the first load grows above RATCHET_MB (today's measured value), and it WARNs
// while the first load is above the 20 MB target. Lower RATCHET_MB when a change makes the build smaller.
// Prints suite-style PASS / FAIL / WARN lines and one METRIC line. Exit 0 = within the ratchet, 1 = above, 2 = usage.
//
// The number is what a host that serves the twins sends. Vercel does not: it compresses on the fly at a lower Brotli
// level (the live wasm came as 7.45 MB, against 5.44 MB here) and serves name.br only when asked for that name. To
// make it send the twins, vercel.json would need a rewrite of /index.(wasm|pck) to /index.$1.br when the request's
// accept-encoding contains "br", plus headers on that path: Content-Encoding: br, Content-Type (application/wasm for
// the wasm), Vary: Accept-Encoding. UNVERIFIED: after a deploy (on the owner's word), check with
//   curl -sI -H 'Accept-Encoding: br' https://toonfront.ai-ag.dk/index.wasm   (content-encoding: br, the .br's length)
// and that the page still starts. The bytes a real page fetched: tools/web/frame_time.mjs reports them.
import { readdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join, resolve, extname } from 'node:path';
import { request } from 'node:http';
import { brotliCompress, gzip, constants } from 'node:zlib';
import { promisify } from 'node:util';
import { serveBuild } from './serve.mjs';

/** The first load as served must not grow above this (MB, 10^6 bytes). Feature perf measured 21.97 MB on 2026-11-22 (the base build 29.02 MB on the same server; the live site 31.7 MB); feature webload's split build (boot pack + wasm + js) 7.68 MB on 2026-11-24, so 8.5 (was 22.5). */
export const RATCHET_MB = 12.0; // the design owner, 2026-12-02: "raise the download size limit instead of trying to force everything new into an arbitrary limit". 8.8 -> 12.0 (measured 8.67; the design target below stays 20). A lane prints its delta; it does not cut a wanted feature to fit.
/** The design's target for every device class */
export const TARGET_MB = 20;

const args = process.argv.slice(2);
const DIR = resolve(args.includes('--dir') ? args[args.indexOf('--dir') + 1] : 'build_web');
if (!existsSync(join(DIR, 'index.html'))) { console.error(`first_load: no ${DIR}/index.html`); process.exit(2); }

// Every file the export makes (index.*) is fetched on a first visit: the page, the engine, the pack, the audio worklet,
// the splash, and what the service worker caches on install. Not the precompressed twins, not share.jpg (link previews).
const files = readdirSync(DIR).filter((f) => f.startsWith('index.') && !/\.(br|gz)$/.test(f)).sort();

if (args.includes('--compress')) {
  const br = promisify(brotliCompress);
  const gz = promisify(gzip);
  await Promise.all(files.filter((f) => !['.png', '.jpg'].includes(extname(f))).map(async (f) => {
    const raw = readFileSync(join(DIR, f));
    writeFileSync(join(DIR, f + '.br'), await br(raw, { params: { [constants.BROTLI_PARAM_QUALITY]: 11,
      [constants.BROTLI_PARAM_LGWIN]: 24, [constants.BROTLI_PARAM_SIZE_HINT]: raw.length } }));
    writeFileSync(join(DIR, f + '.gz'), await gz(raw, { level: 9 }));
  }));
}

const server = await serveBuild(DIR);
const transfer = (file, encoding) => new Promise((ok, fail) => {
  const req = request(`${server.url}/${file}`, { headers: { 'Accept-Encoding': encoding } }, (res) => {
    let bytes = 0;
    res.on('data', (chunk) => { bytes += chunk.length; });
    res.on('end', () => (res.statusCode === 200 ? ok(bytes) : fail(new Error(`${file}: HTTP ${res.statusCode}`))));
  });
  req.on('error', fail);
  req.end();
});
const rows = [];
for (const f of files) rows.push([f, (await transfer(f, 'identity')) / 1e6, (await transfer(f, 'br, gzip')) / 1e6, (await transfer(f, 'gzip')) / 1e6]);
server.close();

const sum = (i) => rows.reduce((a, r) => a + r[i], 0);
const [raw, served, gzipOnly] = [sum(1), sum(2), sum(3)];
for (const r of rows.filter((r) => r[1] > 0.05)) console.log(`  ${r[0].padEnd(28)} raw ${r[1].toFixed(2).padStart(6)} MB   served ${r[2].toFixed(2).padStart(6)} MB   gzip-only client ${r[3].toFixed(2).padStart(6)} MB`);
console.log(`METRIC first_load.served_mb ${served.toFixed(4)}`);
const detail = `served ${served.toFixed(2)} MB with Accept-Encoding br (raw ${raw.toFixed(2)} MB, a gzip-only client ${gzipOnly.toFixed(2)} MB)`;
const ok = served <= RATCHET_MB;
console.log(`${ok ? 'PASS' : 'FAIL'}  first load as served is at most the ratchet, ${RATCHET_MB} MB   [${detail}]`);
if (served > TARGET_MB) console.log(`WARN  first load as served is at most the ${TARGET_MB} MB target   [${detail}; ${(served - TARGET_MB).toFixed(2)} MB over]`);

// The content packs (feature webload, scripts/front/match_loader.gd): a match downloads the ones it lacks before it starts.
// Each one as served stays within its budget in tools/web/packs.json (measured plus about 10 %: the build fails when one
// grows past it, or has none; raise a budget on purpose when an art lane adds meshes). The first match on each map
// (this first load, then its packs) is reported as the seconds it takes at 10 and at 50 Mbit/s (transfer only).
let packsOk = true;
if (existsSync(join(DIR, 'packs'))) {
  const { readPck } = await import('./packs_split.mjs');
  const entry = readPck(readFileSync(join(DIR, 'index.pck'))).files.find((f) => f.path === 'res://web_packs.json');
  const manifest = JSON.parse(entry.data.toString('utf8'));
  const budgets = JSON.parse(readFileSync(new URL('./packs.json', import.meta.url), 'utf8')).budgets_mb || {};
  if (args.includes('--compress')) {
    for (const p of Object.values(manifest.packs)) {
      const raw = readFileSync(join(DIR, p.file));
      writeFileSync(join(DIR, p.file + '.br'), await promisify(brotliCompress)(raw, { params: { [constants.BROTLI_PARAM_QUALITY]: 11,
        [constants.BROTLI_PARAM_LGWIN]: 24, [constants.BROTLI_PARAM_SIZE_HINT]: raw.length } }));
      writeFileSync(join(DIR, p.file + '.gz'), await promisify(gzip)(raw, { level: 9 }));
    }
  }
  const packServer = await serveBuild(DIR);
  const sent = (file) => new Promise((done, fail) => {
    request(`${packServer.url}/${file}`, { headers: { 'Accept-Encoding': 'br, gzip' } }, (res) => {
      let bytes = 0;
      res.on('data', (chunk) => { bytes += chunk.length; });
      res.on('end', () => (res.statusCode === 200 ? done(bytes / 1e6) : fail(new Error(`${file}: HTTP ${res.statusCode}`))));
    }).on('error', fail).end();
  });
  const packMb = {};
  for (const [name, p] of Object.entries(manifest.packs)) packMb[name] = await sent(p.file);
  packServer.close();
  for (const [name, mb] of Object.entries(packMb)) {
    const budget = budgets[name];
    const fits = budget !== undefined && mb <= budget;
    packsOk &&= fits;
    console.log(`METRIC packs.${name}.served_mb ${mb.toFixed(4)}`);
    console.log(`${fits ? 'PASS' : 'FAIL'}  pack ${name} as served is within its budget   [${mb.toFixed(2)} MB, budget ${budget === undefined ? 'none in tools/web/packs.json' : budget + ' MB'}; raw ${(manifest.packs[name].bytes / 1e6).toFixed(2)} MB]`);
  }
  // Which assets the bytes are (feature webbudget, tools/web/pack_assets.mjs): each pack's classes as METRIC lines, its
  // largest assets, and every asset that grew by 20 KB or more against tools/web/packs_assets.tsv (the per-asset
  // baseline: rewrite it with --write-assets when a growth is accepted), so the next growth shows by name.
  const { packAssets, classSums } = await import('./pack_assets.mjs');
  const baseFile = new URL('./packs_assets.tsv', import.meta.url);
  const baseline = new Map(existsSync(baseFile) ? readFileSync(baseFile, 'utf8').trim().split('\n').slice(1)
    .map((l) => l.split('\t')).map(([pack, served, asset]) => [`${pack}|${asset}`, Number(served)]) : []);
  const assetRows = [];
  for (const [name, p] of Object.entries(manifest.packs)) {
    const rows = packAssets(readFileSync(join(DIR, p.file)));
    for (const c of classSums(rows)) console.log(`METRIC packs.${name}.${c.cls}_mb ${(c.served / 1e6).toFixed(4)}`);
    console.log(`INFO  pack ${name}, largest as served: ${rows.slice(0, 6).map((r) => `${r.asset.replace(/^res:\/\/(assets\/)?/, '')} ${(r.served / 1e6).toFixed(2)}`).join(', ')} MB`);
    const grew = rows.map((r) => [r, r.served - (baseline.get(`${name}|${r.asset}`) ?? 0)]).filter(([, d]) => d >= 20e3).sort((a, b) => b[1] - a[1]);
    if (baseline.size && grew.length) console.log(`INFO  pack ${name} grew against tools/web/packs_assets.tsv: ${grew.slice(0, 8).map(([r, d]) => `${r.asset.replace(/^res:\/\/(assets\/)?/, '')} +${(d / 1e6).toFixed(2)}${baseline.has(`${name}|${r.asset}`) ? '' : ' (new)'}`).join(', ')} MB${grew.length > 8 ? ` and ${grew.length - 8} more` : ''}`);
    for (const r of rows) assetRows.push(`${name}\t${r.served}\t${r.asset}`);
  }
  if (args.includes('--write-assets')) writeFileSync(baseFile, 'pack\tserved\tasset\n' + assetRows.join('\n') + '\n');
  // Each role body (feature webbudget): assets/characters/<faction>/<faction>_<role>.glb with the textures its import
  // extracts (<stem>_clean_albedo.*, <stem>_clean_normal.*), summed as served, within budgets_mb.role_body. Every new
  // body adds this much to a match, so the limit holds the next one before it reaches the pack budget. The faction
  // bodies (<faction>.glb) carry the clips and are not role bodies.
  const bodies = new Map();
  for (const line of assetRows) {
    const [, served, asset] = line.split('\t');
    const m = asset.match(/^res:\/\/assets\/characters\/([^/]+)\/(\1_(?!clean_)[^/.]+?)(?:_clean_(albedo|normal))?\.\w+$/);
    if (m) bodies.set(m[2], { ...(bodies.get(m[2]) || {}), [m[3] || 'glb']: Number(served) / 1e6 });
  }
  const bodyBudget = budgets.role_body;
  for (const [stem, b] of [...bodies].sort()) {
    const mb = (b.glb || 0) + (b.albedo || 0) + (b.normal || 0);
    const fits = bodyBudget !== undefined && mb <= bodyBudget;
    packsOk &&= fits;
    console.log(`${fits ? 'PASS' : 'FAIL'}  role body ${stem} as served is within its budget   [${mb.toFixed(2)} MB = glb ${(b.glb || 0).toFixed(2)} + albedo ${(b.albedo || 0).toFixed(2)} + normal ${(b.normal || 0).toFixed(2)}, budget ${bodyBudget === undefined ? 'none in tools/web/packs.json' : bodyBudget + ' MB'}]`);
  }
  if (!bodies.size) console.log('WARN  no role body (assets/characters/<faction>/<faction>_<role>.glb) in any pack: the role body check ran on nothing');
  for (const [id, need] of Object.entries(manifest.maps)) {
    const mb = served + need.reduce((a, p) => a + packMb[p], 0);
    console.log(`METRIC first_match.${id}.s_at_10mbit ${(mb / 1.25).toFixed(1)}`);
    console.log(`METRIC first_match.${id}.s_at_50mbit ${(mb / 6.25).toFixed(1)}`);
    console.log(`INFO  the first match on ${id}: ${mb.toFixed(2)} MB as served (first load ${served.toFixed(2)} + ${need.join(' + ')}), ${(mb / 1.25).toFixed(1)} s at 10 Mbit/s, ${(mb / 6.25).toFixed(1)} s at 50 Mbit/s`);
  }
  // a background pack (the commander voices) comes after the match starts: no first match waits for it
  for (const name of manifest.background || []) {
    console.log(`METRIC background.${name}.s_at_10mbit ${(packMb[name] / 1.25).toFixed(1)}`);
    console.log(`INFO  the ${name} pack comes after the match starts (background): ${packMb[name].toFixed(2)} MB as served, ${(packMb[name] / 1.25).toFixed(1)} s at 10 Mbit/s`);
  }
}
process.exit(ok && packsOk ? 0 : 1);
