// The phone variant of a content pack (feature mobile, 2026-11-25): every 3D texture at half size, so a phone holds a
// quarter of the texture memory (tools/web/phone_gate.sh, PROGRESS.md step 2). A Godot 4.3 .ctex stored lossy or
// lossless (WebP / PNG) keeps each mip level as its own image, largest first:
//   0 "GST2" | 4 version | 8 width | 12 height | 16 data flags | 20 mipmap limit | 24..35 reserved
//   36 data format (1 PNG, 2 WebP) | 40 u16 width | 42 u16 height | 44 mip count | 48 Image format
//   52 per level: u32 size + the image
// Halving drops the first level: the image header says w/2 x h/2 and one level fewer, and nothing is re-encoded (the
// smaller levels are the ones the import made). The texture header (8, 12) keeps the full size: CompressedTexture2D
// reports that size (a size override), so a script or UV that reads the texture's size sees no change.
// Only a 3D texture is halved: one with mips (a 2D or UI texture is imported without), at least MIN_SIDE on its short
// side, and not a palette strip (a colour per texel column: halving would blend neighbouring colours).
//   node tools/web/phone_tex.mjs <pack.pck>   prints what a phone variant of that pack would hold
import { readFileSync } from 'node:fs';

export const MIN_SIDE = 256;
const MAGIC = 0x32545347; // "GST2"

/** The half-size twin of a .ctex (a Buffer), or null when this texture stays as it is */
export function halveCtex(d, path = '') {
  if (d.length < 56 || d.readUInt32LE(0) !== MAGIC || /palette/i.test(path)) return null;
  const dataFormat = d.readUInt32LE(36), w = d.readUInt16LE(40), h = d.readUInt16LE(42), mips = d.readUInt32LE(44);
  if ((dataFormat !== 1 && dataFormat !== 2) || mips < 1 || Math.min(w, h) < MIN_SIDE) return null;
  let at = 52;
  for (let i = 0; i <= mips; i++) { if (at + 4 > d.length) return null; at += 4 + d.readUInt32LE(at); }
  if (at !== d.length) return null; // not the layout above: leave it
  const first = 4 + d.readUInt32LE(52);
  const out = Buffer.concat([d.subarray(0, 52), d.subarray(52 + first)]);
  out.writeUInt16LE(Math.max(1, w >> 1), 40);
  out.writeUInt16LE(Math.max(1, h >> 1), 42);
  out.writeUInt32LE(mips - 1, 44);
  return out;
}

/** GPU bytes of a .ctex once uploaded (RGB8 counted as RGBA8, as WebGL drivers pad it), every level */
export function ctexGpuBytes(d) {
  const w = d.readUInt16LE(40), h = d.readUInt16LE(42), mips = d.readUInt32LE(44), fmt = d.readUInt32LE(48);
  const bpp = fmt === 4 || fmt === 5 ? 4 : fmt === 3 ? 2 : fmt <= 2 ? 1 : 4;
  let total = 0;
  for (let i = 0, lw = w, lh = h; i <= mips; i++, lw = Math.max(1, lw >> 1), lh = Math.max(1, lh >> 1)) total += lw * lh * bpp;
  return total;
}

/** The files of a pack with every halvable texture halved: {files, halved, gpuBefore, gpuAfter} */
export function phoneFiles(files) {
  let halved = 0, gpuBefore = 0, gpuAfter = 0;
  const out = files.map((f) => {
    if (!f.path.endsWith('.ctex')) return f;
    const before = f.data.readUInt32LE(0) === MAGIC ? ctexGpuBytes(f.data) : 0;
    const half = halveCtex(f.data, f.path);
    gpuBefore += before;
    gpuAfter += half ? ctexGpuBytes(half) : before;
    if (!half) return f;
    halved++;
    return { path: f.path, data: half }; // a new md5 (writePck computes it)
  });
  return { files: out, halved, gpuBefore, gpuAfter };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const { readPck } = await import('./packs_split.mjs');
  const { files } = readPck(readFileSync(process.argv[2]));
  const r = phoneFiles(files);
  console.log(`phone_tex: ${r.halved} textures halved, GPU ${(r.gpuBefore / 1e6).toFixed(1)} -> ${(r.gpuAfter / 1e6).toFixed(1)} MB`);
}
