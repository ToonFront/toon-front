// What a content pack is made of, as served (feature webbudget): every file of a .pck, Brotli 11 on its own, summed by
// source asset (an imported file and its .import sidecar count for the asset they come from) and by class.
//
//   node tools/web/pack_assets.mjs <pack.pck> [--top N] [--tsv out.tsv]
//
// A per-file Brotli sum is close to the pack's own Brotli size (the pack is mostly compressed textures and audio, which
// Brotli cannot shrink further, and the small text files gain little from a shared window): first_load.mjs holds the
// pack to its budget; this says which assets the bytes are, so the next growth shows by name.
import { readFileSync, writeFileSync } from 'node:fs';
import { brotliCompressSync, constants } from 'node:zlib';
import { readPck } from './packs_split.mjs';

/** The source asset an imported file belongs to: res://.godot/imported/x.png-<md5>.s3tc.ctex -> the .import's source_file */
function sourceMap(files) {
  const map = new Map();
  for (const f of files.filter((f) => f.path.endsWith('.import'))) {
    const text = f.data.toString('utf8');
    const src = f.path.slice(0, -'.import'.length);
    for (const m of text.matchAll(/^(?:path(?:\.[a-z0-9_]+)?|dest_files)=(.*)$/gm)) {
      for (const p of m[1].matchAll(/"(res:\/\/[^"]+)"/g)) map.set(p[1], src);
    }
    map.set(f.path, src);
  }
  return map;
}

/** The class of an asset, for the summary: what kind of cut applies to it */
export function assetClass(path) {
  if (/\.(ogg|wav|mp3)$/.test(path)) return 'audio';
  if (/_normal\.(png|jpg|webp)$/.test(path)) return 'texture.normal';
  if (/\.(png|jpg|jpeg|webp|svg|exr|hdr)$/.test(path)) return 'texture.color';
  if (/\.(glb|gltf|obj|fbx|blend)$/.test(path)) return 'mesh';
  if (/\.(res|tres)$/.test(path)) return 'resource';
  if (/\.(tscn|scn)$/.test(path)) return 'scene';
  if (/\.(gd|gdc|gdshader|gdshaderinc)$/.test(path)) return 'code';
  return 'other';
}

/** Every source asset of a pack: [{asset, cls, raw, served, files}], largest served first. Bytes, not MB. */
export function packAssets(buf) {
  const { files } = readPck(buf);
  const src = sourceMap(files);
  const rows = new Map();
  for (const f of files) {
    const asset = src.get(f.path) || f.path;
    const served = f.data.length < 64 ? f.data.length : brotliCompressSync(f.data, { params: {
      [constants.BROTLI_PARAM_QUALITY]: 11, [constants.BROTLI_PARAM_LGWIN]: 24, [constants.BROTLI_PARAM_SIZE_HINT]: f.data.length } }).length;
    const r = rows.get(asset) || { asset, cls: assetClass(asset), raw: 0, served: 0, files: 0 };
    r.raw += f.data.length; r.served += served; r.files += 1;
    rows.set(asset, r);
  }
  return [...rows.values()].sort((a, b) => b.served - a.served);
}

/** The per-class sums: [{cls, served, raw, assets}], largest first */
export function classSums(rows) {
  const by = new Map();
  for (const r of rows) {
    const c = by.get(r.cls) || { cls: r.cls, served: 0, raw: 0, assets: 0 };
    c.served += r.served; c.raw += r.raw; c.assets += 1;
    by.set(r.cls, c);
  }
  return [...by.values()].sort((a, b) => b.served - a.served);
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const args = process.argv.slice(2);
  const top = args.includes('--top') ? Number(args[args.indexOf('--top') + 1]) : 40;
  const tsv = args.includes('--tsv') ? args[args.indexOf('--tsv') + 1] : null;
  const rows = packAssets(readFileSync(args[0]));
  const mb = (b) => (b / 1e6).toFixed(3).padStart(7);
  const total = rows.reduce((a, r) => a + r.served, 0);
  console.log(`pack ${args[0]}: ${rows.length} assets, per-file Brotli 11 sum ${mb(total)} MB`);
  for (const c of classSums(rows)) console.log(`CLASS ${c.cls.padEnd(15)} ${mb(c.served)} MB served  ${mb(c.raw)} MB raw  ${String(c.assets).padStart(4)} assets`);
  for (const r of rows.slice(0, top)) console.log(`ASSET ${mb(r.served)} MB served  ${mb(r.raw)} raw  ${r.cls.padEnd(15)} ${r.asset}`);
  if (tsv) writeFileSync(tsv, 'served\traw\tclass\tfiles\tasset\n' + rows.map((r) => `${r.served}\t${r.raw}\t${r.cls}\t${r.files}\t${r.asset}`).join('\n') + '\n');
}
