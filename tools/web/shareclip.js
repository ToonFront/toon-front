// The share clip's recorder (lane shareclip, 2026-11-27). Loaded by index.html before the engine (tools/web/
// shareclip_inject.mjs puts the tag in). It records the game's canvas and the game's sound into one WebM while the Play
// of the Match plays, and hands the file to the player (the results screen's "Save clip"). Nothing leaves the page.
//
// Sound: every Web Audio node the engine connects to a context's speakers is also connected to one
// MediaStreamAudioDestinationNode of that context (the tap), so the recording hears what the player hears. A node
// disconnected from the speakers is disconnected from the tap too.
// The file: MediaRecorder (VP8/VP9 + Opus) on canvas.captureStream(30) plus the tap's track. Chrome writes a WebM
// with no Duration: fixDuration() adds it to the Segment's Info, so a player shows the length and can seek.
//
// window.TFShareClip, called by scripts/shareclip/share_clip.gd through JavaScriptBridge.eval:
//   can()          true when this browser can record the canvas (MediaRecorder + captureStream + a WebM type)
//   start()        starts a new recording (drops the last); false when it cannot
//   stop()         ends it; the file is ready a moment later (state())
//   cancel()       ends it and drops it
//   state()        JSON {state: idle|recording|finishing|ready|failed, bytes, secs, mime, ms_stop_to_ready}
//   save(name)     downloads the ready file as <name>.webm; false when none is ready
//   copy(text)     puts text on the clipboard: the page's copy command (a hidden textarea, synchronous, inside the
//                  click's user activation) and the Clipboard API's writeText; true when either was accepted
(() => {
  'use strict';
  const taps = new WeakMap();
  const tapOf = (ctx) => {
    let t = taps.get(ctx);
    if (!t) { t = ctx.createMediaStreamDestination(); taps.set(ctx, t); clip.ctx = ctx; }
    return t;
  };
  if (typeof AudioNode !== 'undefined') {
    const connect = AudioNode.prototype.connect, disconnect = AudioNode.prototype.disconnect;
    AudioNode.prototype.connect = function (dest, ...rest) {
      const r = connect.call(this, dest, ...rest);
      if (typeof AudioDestinationNode !== 'undefined' && dest instanceof AudioDestinationNode) {
        try { connect.call(this, tapOf(dest.context)); } catch (e) { /* a node of another context: no tap */ }
      }
      return r;
    };
    AudioNode.prototype.disconnect = function (...args) {
      const r = disconnect.apply(this, args);
      const dest = args[0];
      if (typeof AudioDestinationNode !== 'undefined' && dest instanceof AudioDestinationNode && taps.has(dest.context)) {
        try { disconnect.call(this, taps.get(dest.context)); } catch (e) { /* was not connected */ }
      }
      return r;
    };
  }

  const TYPES = ['video/webm;codecs=vp8,opus', 'video/webm;codecs=vp9,opus', 'video/webm'];
  const VIDEO_BPS = 3000000;
  const clip = { ctx: null, rec: null, chunks: [], blob: null, state: 'idle', t0: 0, secs: 0, mime: '', tStop: 0, msReady: -1 };
  const mime = () => (typeof MediaRecorder === 'undefined' ? '' : TYPES.find((t) => MediaRecorder.isTypeSupported(t)) || '');
  const canvas = () => document.getElementById('canvas') || document.querySelector('canvas');

  // ---- WebM Duration (EBML): Segment > Info gets a Duration float (ms, the Info's TimecodeScale is 1 ms) ----
  const readVint = (b, p) => { // {len, value} of the EBML variable-size integer at p
    const first = b[p]; let len = 1, mask = 0x80;
    while (len <= 8 && !(first & mask)) { len++; mask >>= 1; }
    let v = first & (mask - 1);
    for (let i = 1; i < len; i++) v = v * 256 + b[p + i];
    return { len, value: v, unknown: v === Math.pow(2, 7 * len) - 1 };
  };
  const readId = (b, p) => { let len = 1, mask = 0x80; while (len <= 4 && !(b[p] & mask)) { len++; mask >>= 1; }
    let id = 0; for (let i = 0; i < len; i++) id = id * 256 + b[p + i]; return { len, id }; };
  function fixDuration(bytes, ms) {
    const b = new Uint8Array(bytes);
    let p = 0;
    const head = readId(b, p); if (head.id !== 0x1A45DFA3) return bytes;
    p += head.len; const hs = readVint(b, p); p += hs.len + hs.value;
    const seg = readId(b, p); if (seg.id !== 0x18538067) return bytes;
    p += seg.len; const ss = readVint(b, p); p += ss.len;
    for (let guard = 0; guard < 64 && p < b.length; guard++) { // the Segment's children up to Info
      const el = readId(b, p), sz = readVint(b, p + el.len), body = p + el.len + sz.len;
      if (el.id !== 0x1549A966) { if (sz.unknown) return bytes; p = body + sz.value; continue; }
      for (let q = body; q < body + sz.value;) { // already has a Duration: leave it
        const c = readId(b, q), cs = readVint(b, q + c.len);
        if (c.id === 0x4489) return bytes;
        q += c.len + cs.len + cs.value;
      }
      const dur = new Uint8Array(11); dur.set([0x44, 0x89, 0x88]); new DataView(dur.buffer).setFloat64(3, ms);
      const infoBody = b.subarray(body, body + sz.value);
      const newSize = infoBody.length + dur.length;
      const size8 = new Uint8Array(8); size8[0] = 0x01; let v = newSize;
      for (let i = 7; i >= 1; i--) { size8[i] = v & 255; v = Math.floor(v / 256); }
      const out = new Uint8Array(b.length + dur.length + 8 - sz.len);
      let o = 0;
      out.set(b.subarray(0, p + el.len), o); o += p + el.len;
      out.set(size8, o); o += 8;
      out.set(infoBody, o); o += infoBody.length;
      out.set(dur, o); o += dur.length;
      out.set(b.subarray(body + sz.value), o);
      return out.buffer;
    }
    return bytes;
  }

  const api = {
    can() { const c = canvas(); return !!(mime() && c && c.captureStream); },
    start() {
      if (!api.can()) return false;
      api.cancel();
      const stream = canvas().captureStream(30);
      const tap = clip.ctx && taps.get(clip.ctx);
      if (tap) tap.stream.getAudioTracks().forEach((t) => stream.addTrack(t));
      clip.mime = mime();
      clip.chunks = []; clip.blob = null; clip.msReady = -1;
      const rec = new MediaRecorder(stream, { mimeType: clip.mime, videoBitsPerSecond: VIDEO_BPS, audioBitsPerSecond: 96000 });
      rec.ondataavailable = (e) => { if (e.data && e.data.size) clip.chunks.push(e.data); };
      rec.onstop = async () => {
        if (clip.rec !== rec || clip.state !== 'finishing') return;
        try {
          const raw = await new Blob(clip.chunks, { type: 'video/webm' }).arrayBuffer();
          clip.blob = new Blob([fixDuration(raw, clip.secs * 1000)], { type: 'video/webm' });
          clip.state = 'ready';
        } catch (e) { clip.state = 'failed'; }
        clip.chunks = [];
        clip.msReady = Math.round(performance.now() - clip.tStop);
        stream.getVideoTracks().forEach((t) => t.stop());
      };
      clip.rec = rec; clip.state = 'recording'; clip.t0 = performance.now();
      rec.start(1000);
      return true;
    },
    stop() {
      if (!clip.rec || clip.state !== 'recording') return false;
      clip.tStop = performance.now();
      clip.secs = (clip.tStop - clip.t0) / 1000;
      clip.state = 'finishing';
      clip.rec.stop();
      return true;
    },
    cancel() {
      const rec = clip.rec;
      clip.rec = null; clip.chunks = []; clip.blob = null; clip.state = 'idle';
      if (rec && rec.state !== 'inactive') { try { rec.stop(); rec.stream.getVideoTracks().forEach((t) => t.stop()); } catch (e) { /* gone */ } }
      return true;
    },
    state() {
      return JSON.stringify({ state: clip.state, bytes: clip.blob ? clip.blob.size : 0, secs: Math.round(clip.secs * 100) / 100,
        mime: clip.mime, ms_stop_to_ready: clip.msReady, audio: !!(clip.ctx && taps.get(clip.ctx)) });
    },
    blob() { return clip.blob; },
    save(name) {
      if (!clip.blob) return false;
      const a = document.createElement('a');
      a.href = URL.createObjectURL(clip.blob);
      a.download = String(name || 'toon-front-clip').replace(/[^A-Za-z0-9_-]+/g, '-') + '.webm';
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 60000);
      return true;
    },
  };
  api.copy = (text) => {
    const t = String(text);
    let ok = false;
    const had = document.activeElement;
    const ta = document.createElement('textarea');
    ta.value = t;
    ta.setAttribute('readonly', '');
    ta.style.cssText = 'position:fixed;left:-9999px;top:0;opacity:0';
    document.body.appendChild(ta);
    ta.select();
    try { ok = document.execCommand('copy') === true; } catch (e) { ok = false; }
    ta.remove();
    if (had && had.focus) had.focus(); // the game's canvas keeps the keyboard
    if (navigator.clipboard && navigator.clipboard.writeText) {
      try { navigator.clipboard.writeText(t).catch(() => {}); ok = true; } catch (e) { /* the copy command stands */ }
    }
    return ok;
  };
  window.TFShareClip = api;
})();
