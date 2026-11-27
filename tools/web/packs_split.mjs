// Splits the web export's one pack into the BOOT pack and the content packs (feature webload, 2026-11-23).
//
//   node tools/web/packs_split.mjs --dir build_web --plan <plan.json>
//
// The export makes one index.pck with every resource, exactly as before. This reads its directory (Godot 4.3 PCK,
// format 2), gives every file to one pack by the plan that scripts/front/pack_plan.gd wrote (tools/web/packs.json
// holds the rules), and writes:
//   build_web/index.pck                  the BOOT pack: what the engine, the front door and the menus need, plus
//                                        res://web_packs.json, the manifest the loader reads (MatchLoader)
//   build_web/packs/<name>.<sha8>.pck    each content pack, named by its content: a browser may cache it for good
// A file goes with its source: "x.png.import" and the .godot/imported files it names, "x.tscn.remap" and the
// .godot/exported file it names. A source the plan does not name goes to the plan's default pack (MATCH). The
// engine's own files (project.binary, the class and uid caches, the extension list) stay in BOOT.
// Exit 0 = split; 1 = the pack or the plan is not what this expects; 2 = usage.
import { readFileSync, writeFileSync, mkdirSync, rmSync, existsSync } from 'node:fs';
import { phoneFiles } from './phone_tex.mjs';
import { join, resolve } from 'node:path';
import { createHash } from 'node:crypto';

const MAGIC = 0x43504447; // "GDPC"
const ALIGN = 32;

/** The directory of a PCK file: its version and every file (absolute offset, size, md5, flags) */
export function readPck(buf) {
  if (buf.readUInt32LE(0) !== MAGIC) throw new Error('not a Godot pack (no GDPC magic)');
  const format = buf.readUInt32LE(4);
  if (format !== 2) throw new Error(`pack format ${format}, this reads format 2 (Godot 4.0-4.3)`);
  const version = [buf.readUInt32LE(8), buf.readUInt32LE(12), buf.readUInt32LE(16)];
  const flags = buf.readUInt32LE(20);
  if (flags & 1) throw new Error('the pack directory is encrypted');
  const base = Number(buf.readBigUInt64LE(24)); // flags bit 1 (relative base) changes nothing for a standalone pack
  const count = buf.readUInt32LE(96);
  let at = 100;
  const files = [];
  for (let i = 0; i < count; i++) {
    const len = buf.readUInt32LE(at); at += 4;
    const raw = buf.subarray(at, at + len); at += len;
    const nul = raw.indexOf(0);
    const path = raw.subarray(0, nul < 0 ? len : nul).toString('utf8');
    const offset = base + Number(buf.readBigUInt64LE(at)); at += 8;
    const size = Number(buf.readBigUInt64LE(at)); at += 8;
    const md5 = buf.subarray(at, at + 16); at += 16;
    const fileFlags = buf.readUInt32LE(at); at += 4;
    if (fileFlags & 1) throw new Error(`${path} is encrypted`);
    files.push({ path, data: buf.subarray(offset, offset + size), md5 });
  }
  return { version, files };
}

/** A PCK file (format 2, absolute file base) holding these files ({path, data, md5?}) in this order */
export function writePck(version, files) {
  const pad = (n, to) => (to - (n % to)) % to;
  const names = files.map((f) => Buffer.from(f.path, 'utf8'));
  let dirSize = 100;
  for (const n of names) dirSize += 4 + n.length + pad(n.length, 4) + 8 + 8 + 16 + 4;
  const base = dirSize + pad(dirSize, ALIGN);
  const offsets = [];
  let dataSize = 0;
  for (const f of files) { offsets.push(dataSize); dataSize += f.data.length + pad(f.data.length, ALIGN); }
  const out = Buffer.alloc(base + dataSize);
  out.writeUInt32LE(MAGIC, 0); out.writeUInt32LE(2, 4);
  version.forEach((v, i) => out.writeUInt32LE(v, 8 + 4 * i));
  out.writeUInt32LE(0, 20); out.writeBigUInt64LE(BigInt(base), 24);
  out.writeUInt32LE(files.length, 96);
  let at = 100;
  files.forEach((f, i) => {
    const n = names[i];
    out.writeUInt32LE(n.length + pad(n.length, 4), at); at += 4;
    n.copy(out, at); at += n.length + pad(n.length, 4);
    out.writeBigUInt64LE(BigInt(offsets[i]), at); at += 8;
    out.writeBigUInt64LE(BigInt(f.data.length), at); at += 8;
    (f.md5 || createHash('md5').update(f.data).digest()).copy(out, at); at += 16;
    out.writeUInt32LE(0, at); at += 4;
    f.data.copy(out, base + offsets[i]);
  });
  return out;
}

/** The files a .import file (path=, path.s3tc=, dest_files=: under .godot/) or a .remap file (path=) names */
export function namedFiles(name, text) {
  if (name.endsWith('.remap')) return [...text.matchAll(/^path="(res:\/\/[^"]+)"/gm)].map((m) => m[1]);
  return [...text.matchAll(/"(res:\/\/\.godot\/[^"]+)"/g)].map((m) => m[1]);
}

/** {pack name: [files]} for a pack's files and a plan {default, boot: "boot", files: {res path: pack}} */
export function assign(files, plan) {
  const byPath = new Map(files.map((f) => [f.path, f]));
  const owner = new Map(); // a pack file -> its source's res:// path
  for (const f of files) {
    const m = f.path.match(/^(.*)\.(import|remap)$/);
    if (!m) continue;
    owner.set(f.path, m[1]);
    for (const named of namedFiles(f.path, f.data.toString('utf8'))) if (byPath.has(named)) owner.set(named, m[1]);
  }
  const packs = {};
  const unplanned = [];
  for (const f of files) {
    let source = owner.get(f.path) || f.path;
    let pack = plan.files[source];
    if (!pack) {
      // the engine's own files, and a .godot file no source names: BOOT. Any other unplanned source: the default
      if (source.startsWith('res://.godot/') || source === 'res://project.binary') pack = plan.boot;
      else { pack = plan.default; unplanned.push(source); }
    }
    (packs[pack] ||= []).push(f);
  }
  return { packs, unplanned: [...new Set(unplanned)] };
}

const sha = (buf) => createHash('sha256').update(buf).digest('hex');

if (import.meta.url === `file://${process.argv[1]}`) {
  const args = process.argv.slice(2);
  const opt = (k) => (args.includes(k) ? args[args.indexOf(k) + 1] : null);
  const DIR = resolve(opt('--dir') || 'build_web');
  const PLAN = opt('--plan');
  if (!PLAN || !existsSync(join(DIR, 'index.pck'))) { console.error('usage: packs_split.mjs --dir build_web --plan plan.json'); process.exit(2); }
  const plan = JSON.parse(readFileSync(PLAN, 'utf8'));
  const { version, files } = readPck(readFileSync(join(DIR, 'index.pck')));
  const { packs, unplanned } = assign(files, plan);
  // every file of the export in exactly one pack
  const placed = Object.values(packs).flat();
  if (placed.length !== files.length || new Set(placed.map((f) => f.path)).size !== files.length) {
    console.error(`packs_split: ${files.length} files in the export, ${placed.length} placed: a file is lost or doubled`);
    process.exit(1);
  }
  for (const [id, need] of Object.entries(plan.maps)) for (const p of need) if (p !== plan.boot && !packs[p] && p === plan.default) {
    console.error(`packs_split: map ${id} needs the ${p} pack, which holds no file`);
    process.exit(1);
  }
  rmSync(join(DIR, 'packs'), { recursive: true, force: true });
  mkdirSync(join(DIR, 'packs'));
  const manifest = { format: 1, packs: {}, maps: plan.maps };
  const background = new Set(plan.background || []);
  for (const [name, list] of Object.entries(packs).sort()) {
    if (name === plan.boot) continue;
    const pck = writePck(version, list);
    const hash = sha(pck);
    const file = `packs/${name}.${hash.slice(0, 8)}.pck`;
    writeFileSync(join(DIR, file), pck);
    manifest.packs[name] = { file, bytes: pck.length, sha256: hash, files: list.length, probe: (plan.probes || {})[name] || '' };
    if (background.has(name)) manifest.packs[name].background = true;
    // the phone class (DeviceClass.pack_variant) downloads a twin with its 3D textures at half size (phone_tex.mjs)
    const phone = phoneFiles(list);
    if (phone.halved) {
      const twin = writePck(version, phone.files);
      const twinHash = sha(twin);
      const twinFile = `packs/${name}.phone.${twinHash.slice(0, 8)}.pck`;
      writeFileSync(join(DIR, twinFile), twin);
      manifest.packs[name].phone = { ...manifest.packs[name], file: twinFile, files: phone.files.length, bytes: twin.length, sha256: twinHash, halved: phone.halved,
        tex_gpu_mb: [Math.round(phone.gpuBefore / 1e5) / 10, Math.round(phone.gpuAfter / 1e5) / 10] };
    }
  }
  // every pack a map needs must exist (an empty map pack is left out of the manifest and of the map's list); a
  // background pack (fetched after the match starts, MatchLoader.start_background) is in no map's list
  for (const [id, need] of Object.entries(plan.maps)) manifest.maps[id] = need.filter((p) => manifest.packs[p] && !background.has(p));
  manifest.background = Object.keys(manifest.packs).filter((p) => background.has(p));
  const boot = (packs[plan.boot] || []).concat([{ path: 'res://web_packs.json', data: Buffer.from(JSON.stringify(manifest, null, 1)) }]);
  writeFileSync(join(DIR, 'index.pck'), writePck(version, boot));
  const total = files.reduce((a, f) => a + f.data.length, 0);
  console.log(`packs_split: ${files.length} files, ${(total / 1e6).toFixed(2)} MB of data -> boot ${boot.length} files + ${Object.keys(manifest.packs).length} packs`);
  for (const [name, p] of Object.entries(manifest.packs)) console.log(`  ${name.padEnd(18)} ${String(p.files).padStart(5)} files  ${(p.bytes / 1e6).toFixed(2).padStart(6)} MB raw  ${p.file}${p.phone ? `  (phone twin ${(p.phone.bytes / 1e6).toFixed(2)} MB, ${p.phone.halved} textures halved, GPU ${p.phone.tex_gpu_mb[0]} -> ${p.phone.tex_gpu_mb[1]} MB)` : ''}${p.background ? '  (background)' : ''}`);
  if (unplanned.length) console.log(`  ${unplanned.length} sources the plan does not name went to ${plan.default}: ${unplanned.slice(0, 8).join(' ')}${unplanned.length > 8 ? ' ...' : ''}`);
}
