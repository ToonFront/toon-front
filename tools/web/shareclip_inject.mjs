// The share clip's two web pieces, added to an exported build (lane shareclip, 2026-11-27; tools/web_build.sh calls it):
//   1. shareclip.js (the canvas + sound recorder, tools/web/shareclip.js) is copied next to index.html and loaded
//      before the engine (it must wrap AudioNode.connect before the engine makes its first node).
//   2. clip.html: the page a shared link opens (https://<public host>/clip.html#<the moment>). It is index.html with the
//      engine told to start the clip page's scene (res://scripts/shareclip/clip_view.tscn) offline: it plays the moment
//      from the address's fragment, with a PLAY button under it. The fragment never reaches a server.
//   usage: node tools/web/shareclip_inject.mjs <build_web dir>       exit 0 = done, 1 = the page is not as expected
import { readFileSync, writeFileSync, copyFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

export const VIEW_SCENE = 'res://scripts/shareclip/clip_view.tscn';
const dir = process.argv[2];
if (!dir) { console.error('usage: node tools/web/shareclip_inject.mjs <build_web dir>'); process.exit(2); }
const here = dirname(fileURLToPath(import.meta.url));
const fail = (why) => { console.error(`shareclip_inject: ${why}`); process.exit(1); };

copyFileSync(join(here, 'shareclip.js'), join(dir, 'shareclip.js'));
let html = readFileSync(join(dir, 'index.html'), 'utf8');
const tag = '<script src="shareclip.js"></script>';
if (!html.includes(tag)) {
  if (!html.includes('<script src="index.js">')) fail('index.html has no <script src="index.js">');
  html = html.replace('<script src="index.js">', `${tag}\n\t\t<script src="index.js">`);
  writeFileSync(join(dir, 'index.html'), html);
}
if (!/"args":\[\]/.test(html)) fail('index.html has no empty GODOT_CONFIG args');
const page = html.replace('"args":[]', JSON.stringify({ args: [VIEW_SCENE, '--', 'offline=1', 'clip=1'] }).slice(1, -1));
writeFileSync(join(dir, 'clip.html'), page);
console.log(`shareclip_inject: shareclip.js ${readFileSync(join(dir, 'shareclip.js')).length} B, clip.html ${page.length} B`);
