// The GL id patch keeps every id valid and the tables bounded (feature mobile, 2026-11-25; tools/web/patch_gl.mjs).
// Runs the glue's getNewId as it ships and as patched (the very text of PATCHES, nothing copied) against the same
// churn as a match: 400 persistent objects (meshes, textures, shaders) made first, then per frame a fence sync made
// and the one from 2 frames ago deleted, 3 transient buffers made and last frame's 3 deleted, every 30th frame a
// texture and a VAO made and an older one deleted; 60,000 frames (about 17 minutes at 60 fps).
// Bars, each checked at every create: the id is never 0, never the slot of a live object of its table, and below
// GL.counter (glGetProgramiv rejects a program id at or above it); at the end each table holds at most
// 1.15 x its peak of live objects + 20 slots (the patch's bound is 8/7 x + 18). Fail-first: the shipped getNewId must
// FAIL the size bar (it pads every table to the shared counter) and a mutant whose scan reaches slot 0 must FAIL the id-0 bar.
//   node tools/web/gl_ids_check.mjs
import { PATCHES } from './patch_gl.mjs';

const [, shipped, patched] = PATCHES[0];
const mutant = patched.replace('i>0;i--', 'i>=0;i--');
if (mutant === patched) { console.log('FAIL gl_ids_check: the mutant did not change the patch (scan text moved?)'); process.exit(1); }

const run = (src) => {
  const GL = { counter: 1 };
  const { getNewId } = new Function('GL', `return {${src}}`)(GL);
  const tables = { buffers: [], syncs: [], textures: [], vaos: [], shaders: [] };
  const live = Object.fromEntries(Object.keys(tables).map((k) => [k, new Set()]));
  const peak = Object.fromEntries(Object.keys(tables).map((k) => [k, 0]));
  const bad = [];
  let serial = 0;
  const create = (k) => {
    const t = tables[k], id = getNewId(t);
    if (id === 0) bad.push(`${k}: id 0`);
    if (live[k].has(id)) bad.push(`${k}: id ${id} is live`);
    if (id >= GL.counter) bad.push(`${k}: id ${id} >= counter ${GL.counter}`);
    t[id] = { serial: ++serial }; // the caller stores its object, as genObject does
    live[k].add(id);
    peak[k] = Math.max(peak[k], live[k].size);
    return id;
  };
  const del = (k, id) => { tables[k][id] = null; live[k].delete(id); }; // every glDelete* path
  for (let i = 0; i < 400; i++) create(['buffers', 'textures', 'shaders', 'vaos'][i % 4]);
  const syncs = [], bufs = [], texs = [], vaos = [];
  for (let f = 0; f < 60000 && bad.length < 5; f++) {
    syncs.push(create('syncs'));
    if (syncs.length > 2) del('syncs', syncs.shift());
    for (const id of bufs.splice(0)) del('buffers', id);
    for (let b = 0; b < 3; b++) bufs.push(create('buffers'));
    if (f % 30 === 0) {
      texs.push(create('textures')); vaos.push(create('vaos'));
      if (texs.length > 20) { del('textures', texs.shift()); del('vaos', vaos.shift()); }
    }
  }
  const sizes = Object.fromEntries(Object.entries(tables).map(([k, t]) => [k, [t.length, peak[k]]]));
  const over = Object.entries(sizes).filter(([, [len, pk]]) => len > 1.15 * pk + 20).map(([k, [len, pk]]) => `${k} ${len} slots for ${pk} live`);
  return { bad, over, sizes, counter: GL.counter };
};

const p = run(patched), s = run(shipped), m = run(mutant);
const okPatched = !p.bad.length && !p.over.length;
const shippedFails = s.over.length > 0, mutantFails = m.bad.some((b) => b.includes('id 0'));
const fmt = (r) => Object.entries(r.sizes).map(([k, [len, pk]]) => `${k} ${len}/${pk}`).join(', ');
console.log(`gl_ids_check patched: slots/peak live ${fmt(p)}; ${p.bad.concat(p.over).join('; ') || 'no bad id'}`);
console.log(`gl_ids_check shipped (must fail the size bar): ${fmt(s)}`);
console.log(`gl_ids_check mutant, scan reaches slot 0 (must fail the id-0 bar): ${m.bad.slice(0, 2).join('; ') || 'not caught'}`);
const ok = okPatched && shippedFails && mutantFails;
console.log(`${ok ? 'PASS' : 'FAIL'} gl_ids_check: patched ${okPatched ? 'valid and bounded' : 'BROKEN'}, shipped ${shippedFails ? 'caught' : 'NOT caught'}, mutant ${mutantFails ? 'caught' : 'NOT caught'}`);
process.exit(ok ? 0 : 1);
