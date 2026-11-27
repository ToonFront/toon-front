#!/usr/bin/env node
// Web smoke test of a build (tools/web_build.sh): serves it on localhost, loads it in headless Chrome with the
// software WebGL2 renderer, waits in real time, saves a screenshot and prints the page's console.
//   node tools/map_kit/web_smoke.mjs <build_web dir> <out.png> [seconds=45] [port=8765]
// Exit 0 when the console holds no error line except the expected "Pointer Lock" one (no click in a headless run).
// Why not chrome --screenshot --virtual-time-budget: the budget runs out while the engine's wasm still compiles,
// and the picture is the loading bar. This drives Chrome over its DevTools port (Node 22: WebSocket and fetch are
// built in; nothing to install). Start on another map: build from a throwaway copy with ROTATION reordered.
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { readFile, writeFile, rm, mkdtemp } from "node:fs/promises";
import { tmpdir } from "node:os";
import { extname, join, resolve } from "node:path";

const [build, out, secondsArg, portArg] = process.argv.slice(2);
if (!build || !out) { console.error("usage: web_smoke.mjs <build_web dir> <out.png> [seconds] [port]"); process.exit(2); }
const seconds = Number(secondsArg ?? 45), port = Number(portArg ?? 8765), debugPort = port + 1;
const types = { ".html": "text/html", ".js": "text/javascript", ".wasm": "application/wasm", ".pck": "application/octet-stream", ".png": "image/png", ".json": "application/json", ".jpg": "image/jpeg" };
const server = createServer(async (req, res) => {
  const path = join(resolve(build), decodeURIComponent(new URL(req.url, "http://x").pathname).replace(/^\/$/, "/index.html"));
  try { const body = await readFile(path); res.writeHead(200, { "Content-Type": types[extname(path)] ?? "application/octet-stream" }); res.end(body); }
  catch { res.writeHead(404); res.end(); }
}).listen(port, "127.0.0.1");
const profile = await mkdtemp(join(process.env.TMPDIR ?? tmpdir(), "web-smoke-"));
const chrome = spawn("google-chrome", ["--headless=new", "--no-first-run", "--disable-extensions", `--user-data-dir=${profile}`, "--use-angle=swiftshader", "--enable-unsafe-swiftshader",
  "--window-size=1280,720", `--remote-debugging-port=${debugPort}`, "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost", "about:blank"], { stdio: "ignore" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let target = null;
for (let i = 0; i < 50 && !target; i++) {
  await sleep(200);
  try { target = (await (await fetch(`http://127.0.0.1:${debugPort}/json`)).json()).find((t) => t.type === "page"); } catch { /* not up yet */ }
}
const lines = [];
let code = 1;
try {
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  let id = 0; const waiting = new Map();
  const send = (method, params = {}) => new Promise((r) => { waiting.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
  ws.onmessage = (m) => {
    const msg = JSON.parse(m.data);
    if (msg.id && waiting.has(msg.id)) { waiting.get(msg.id)(msg.result); waiting.delete(msg.id); }
    if (msg.method === "Runtime.consoleAPICalled") lines.push(`${msg.params.type}: ${msg.params.args.map((a) => a.value ?? a.description ?? "").join(" ")}`);
    if (msg.method === "Runtime.exceptionThrown") lines.push(`error: Uncaught ${msg.params.exceptionDetails.exception?.description ?? msg.params.exceptionDetails.text}`);
    if (msg.method === "Log.entryAdded") lines.push(`${msg.params.entry.level}: ${msg.params.entry.text} ${msg.params.entry.url ?? ""}`);
  };
  await send("Runtime.enable"); await send("Log.enable"); await send("Page.enable");
  await send("Page.navigate", { url: `http://127.0.0.1:${port}/index.html?offline=1` }); // offline=1: the door never pings the public server
  await sleep(seconds * 1000);
  const shot = await send("Page.captureScreenshot", { format: "png" });
  await writeFile(out, Buffer.from(shot.data, "base64"));
  ws.close();
  const bad = lines.filter((l) => /^(error|warning: .*(failed|Uncaught))/i.test(l) && !/Pointer Lock/i.test(l));
  for (const l of [...new Set(lines)]) console.log("CONSOLE", l.slice(0, 300));
  console.log(`WEB_SMOKE ${out}: ${lines.length} console lines, ${bad.length} errors besides Pointer Lock`);
  code = bad.length === 0 ? 0 : 1;
} finally {
  chrome.kill();
  server.close();
  await sleep(500);
  await rm(profile, { recursive: true, force: true });
}
process.exit(code);
