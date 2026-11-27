// A static server for a web build folder on 127.0.0.1, used by first_load.mjs and frame_time.mjs. It serves a file's
// precompressed twin (index.wasm.br, index.wasm.gz) when the request accepts that encoding, as a host that serves
// precompressed files does, and otherwise the file as it is (no compression on the fly). It counts the bytes it sends.
import { createServer } from 'node:http';
import { readFileSync, existsSync, statSync } from 'node:fs';
import { join, extname, resolve } from 'node:path';

const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.pck': 'application/octet-stream',
  '.png': 'image/png', '.jpg': 'image/jpeg', '.json': 'application/json' };

export async function serveBuild(dir) {
  const root = resolve(dir);
  const stats = { bytes: 0 };
  const server = createServer((req, res) => {
    const path = join(root, decodeURIComponent(req.url.split('?')[0]).replace(/^\/$/, '/index.html'));
    if (!path.startsWith(root) || !existsSync(path) || statSync(path).isDirectory()) { res.writeHead(404); res.end(); return; }
    const headers = { 'Content-Type': TYPES[extname(path)] || 'application/octet-stream', 'Cache-Control': 'no-store' };
    const accepts = req.headers['accept-encoding'] || '';
    let file = path;
    for (const [enc, ext] of [['br', '.br'], ['gzip', '.gz']]) {
      if (accepts.includes(enc) && existsSync(path + ext)) { file = path + ext; headers['Content-Encoding'] = enc; break; }
    }
    const body = readFileSync(file);
    stats.bytes += body.length;
    res.writeHead(200, { ...headers, 'Content-Length': body.length });
    res.end(body);
  });
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  return { url: `http://127.0.0.1:${server.address().port}`, stats, close: () => server.close() };
}
