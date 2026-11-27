// Patches the Godot 4.3 web runtime (build_web/index.js) so its WebGL id tables stop growing (feature mobile, 2026-11-25).
// The emscripten 3.1.64 GL glue maps the engine's GL ids to WebGL objects with one JS array per kind (GL.buffers,
// GL.textures, GL.syncs, GL.vaos, ...). GL.getNewId hands out ids from ONE counter shared by every kind, never reuses
// one, and pads the table it serves with nulls up to that counter. The engine creates GL objects every frame (a fence
// sync a frame, transient buffers), so the counter climbs for the whole match and every table that gets a create is
// padded up to it: on an emulated phone the JS heap grew 19 -> 49 MB in 5 minutes, all in genObject, getNewId and the
// glGen*/glCreate*/glFenceSync callers (tools/web/frame_time.mjs --heap-sample), and the renderer's private memory rose
// 420 -> 498 MB (median) over 600 s.
// Patched: getNewId reuses a free slot of its own table (a null: every glDelete* path sets its slot to null), never id
// 0, and no longer pads. Free slots are found by a scan of the table, which runs only when no free slot is known and
// max(16, an eighth of the table) creates were served since the last scan: a create costs O(1) amortized, and a slot
// is added only when the last scan found the table at least 7/8 full, so it stays within about 8/7 of its peak of
// live objects + 18. A slot handed out is reserved with undefined (no scan takes
// it) until the caller stores its object.
// GL.counter still counts every create: glGetProgramiv rejects a program id at or above it, and every id handed out
// stays below it (a table never has more slots than the creates made).
// The anchor must match exactly once, or the build fails: an emscripten or Godot upgrade that changes the glue must
// look here. tools/web/gl_ids_check.mjs runs both versions of getNewId against the same create/delete churn.
//
//   node tools/web/patch_gl.mjs build_web/index.js [--reverse]
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

export const PATCHES = [
  ['GL ids reuse a free slot of their own table',
    'getNewId:table=>{var ret=GL.counter++;for(var i=table.length;i<ret;i++){table[i]=null}return ret}',
    'getNewId:table=>{GL.counter++;var f=table.tfFree||(table.tfFree=[]),n=table.length,id;table.tfMade=(table.tfMade|0)+1;if(!f.length&&table.tfMade>=Math.max(16,n>>3)){table.tfMade=0;for(var i=n-1;i>0;i--)if(table[i]===null)f.push(i)}while(f.length){id=f.pop();if(table[id]===null){table[id]=undefined;return id}}if(!n)table[n++]=null;table[n]=undefined;return n}'],
];
if (import.meta.url === pathToFileURL(process.argv[1]).href) {
const file = process.argv[2];
const reverse = process.argv.includes('--reverse');
let js = readFileSync(file, 'utf8');
for (const [name, original, patched] of PATCHES) {
  const [from, to] = reverse ? [patched, original] : [original, patched];
  const n = js.split(from).length - 1;
  if (n !== 1) { console.error(`patch_gl: patch "${name}" expected 1 match of ${from.slice(0, 40)}..., found ${n}`); process.exit(1); }
  js = js.replace(from, to);
}
writeFileSync(file, js);
console.log(`patch_gl: ${PATCHES.length} patch ${reverse ? 'undone in' : 'applied to'} ${file}`);
}
