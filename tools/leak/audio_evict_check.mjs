// The web runtime must give a sound's AudioBuffer back (lane websoak, 2026-11-27; tools/web/patch_audio.mjs, the patch
// "a sound not heard for a while gives its buffer back").
// Godot 4.3 registers each AudioStream INSTANCE it plays on the web as a sample: one AudioBuffer in GodotAudio.samples.
// Nothing in 4.3 ever unregisters one (AudioServer has no unregister_stream_as_sample for scripts, and the engine calls
// the driver's unregister nowhere), so every stream made at run time stays for the session: a gibberish voice line
// (GibberishVoice.stream_for makes a new AudioStreamWAV for each line said), the sea loop (map_root.gd duplicates it for
// each match). Measured, desktop offline, 30 minutes, 7 matches: 54 -> 139 live AudioBuffers, 23.7 -> 94.7 MB, +14
// buffers and +12 MB a match, a straight line (.runs/report/desk_off.json).
// Patched: registering a sound trims the table to a budget, least recently heard first; a sound that plays (a
// SampleNode holds its id) or was heard in the last seconds is never dropped. The engine asks the same table "is this
// stream registered?" before each play (godot_audio_sample_stream_is_registered), so a dropped sound that is played
// again is registered again.
// This runs the runtime's own class Sample, cut from an exported index.js, as shipped (patched) and with the patch
// undone (the fail-first case), against the same churn of one-play sounds.
//   node tools/leak/audio_evict_check.mjs [build_web/index.js]      exit 0 = PASS
import { readFileSync } from 'node:fs';
import { PATCHES } from '../web/patch_audio.mjs';

const file = process.argv[2] || 'build_web/index.js';
const NAME = 'a sound not heard for a while gives its buffer back';
const patch = PATCHES.find((p) => p[0] === NAME);
let fails = 0;
const say = (ok, text) => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${text}`); if (!ok) fails++; };
if (!patch) { say(false, `patch_audio.mjs has no patch "${NAME}"`); console.log('AUDIOEVICT fails=1'); process.exit(1); }
const js = readFileSync(file, 'utf8');
const at = js.indexOf('class Sample{static getSample('), end = js.indexOf('},SampleNodeBus:class SampleNodeBus{', at);
if (at < 0 || end < 0) { say(false, `${file}: class Sample not found (did the runtime change?)`); console.log('AUDIOEVICT fails=1'); process.exit(1); }
const shipped = js.slice(at, end + 1);
const variants = { patched: shipped.includes(patch[2]) ? shipped : shipped.replace(patch[1], patch[2]), unpatched: shipped.replace(patch[2], patch[1]) };
say(shipped.includes(patch[2]), `${file} carries the patch (the build ran patch_audio.mjs)`);
say(variants.patched.includes(patch[2]) && !variants.unpatched.includes(patch[2]) && variants.unpatched.includes(patch[1]), 'both versions of class Sample were cut from the runtime');

const MB = 1048576;
// One world: the table, the nodes that play, a clock. A sound is `mb` MB of mono float32.
function world(source) {
  const clock = { t: 1000 };
  const GodotAudio = { samples: new Map(), sampleNodes: new Map() };
  GodotAudio.Sample = new Function('GodotAudio', 'performance', `return ${source}`)(GodotAudio, { now: () => clock.t });
  const register = (id, mb = 1) => GodotAudio.Sample.create({ id, audioBuffer: { length: mb * MB / 4, numberOfChannels: 1 } });
  const registered = (id) => GodotAudio.Sample.getSampleOrNull(id) != null; // godot_audio_sample_stream_is_registered
  const start = (nodeId, id) => { GodotAudio.Sample.getSample(id).getAudioBuffer(); GodotAudio.sampleNodes.set(nodeId, { streamObjectId: id }); };
  const stop = (nodeId) => { const n = GodotAudio.sampleNodes.get(nodeId); GodotAudio.Sample.getSample(n.streamObjectId); GodotAudio.sampleNodes.delete(nodeId); };
  const total = () => [...GodotAudio.samples.values()].reduce((a, s) => a + (s._audioBuffer ? s._audioBuffer.length * s._audioBuffer.numberOfChannels * 4 : 0), 0) / MB;
  return { clock, GodotAudio, register, registered, start, stop, total };
}
// The churn: an ambience loop that plays all session, a shot heard every 2 s, and 200 voice lines of 1 MB, each a new
// stream, played once for 4 s, one every 10 s (33 minutes of play).
function churn(source) {
  const w = world(source);
  w.register('loop', 2); w.start('n-loop', 'loop');
  w.register('shot', 1);
  let peak = 0, threw = '';
  try {
    for (let i = 0; i < 200; i++) {
      w.register(`line${i}`, 1); w.start(`n${i}`, `line${i}`);
      for (let s = 0; s < 10; s += 2) {
        w.clock.t += 2000;
        if (!w.registered('shot')) w.register('shot', 1);
        w.start(`s${i}-${s}`, 'shot'); w.stop(`s${i}-${s}`);
        if (s === 4) w.stop(`n${i}`);
      }
      peak = Math.max(peak, w.total());
    }
  } catch (e) { threw = String(e); }
  return { w, peak, threw, end: w.total(), count: w.GodotAudio.samples.size };
}
const base = churn(variants.unpatched), fixed = churn(variants.patched);
say(base.end >= 200 && base.count >= 200, `fail-first, the runtime as Godot ships it: 200 one-play lines leave ${base.count} sounds, ${base.end} MB (want >= 200 of each: it never drops one)`);
const BUDGET_MB = 32;
say(!fixed.threw, `patched: the churn runs without an error ${fixed.threw}`);
say(fixed.peak <= BUDGET_MB + 4, `patched: the table peaks at ${fixed.peak} MB over 200 one-play lines (want <= ${BUDGET_MB + 4}: the budget plus what plays)`);
say(fixed.w.registered('loop') && fixed.w.GodotAudio.sampleNodes.has('n-loop'), 'patched: the loop that plays all session was never dropped');
say(fixed.w.registered('line199') && !fixed.w.registered('line0'), 'patched: the newest line is kept and the oldest is gone (least recently heard first)');

// A dropped sound is registered again when it is played again, and its buffer was let go
{
  const w = world(variants.patched);
  const first = w.register('old', 1);
  w.start('n-old', 'old'); w.stop('n-old');
  w.clock.t += 60000;
  for (let i = 0; i < 40; i++) { w.register(`fill${i}`, 1); w.clock.t += 6000; }
  say(!w.registered('old') && first._audioBuffer === null, 'patched: a sound dropped from the table reports "not registered" and holds no buffer');
  w.register('old', 1); w.start('n-old2', 'old');
  say(w.registered('old'), 'patched: it registers and starts again');
}
// Never a sound that plays, never one heard in the last 5 s, never the one being registered: over budget is allowed then
{
  const w = world(variants.patched);
  for (let i = 0; i < 40; i++) { w.register(`busy${i}`, 1); w.start(`n${i}`, `busy${i}`); }
  w.clock.t += 60000;
  w.register('one-more', 1);
  say(w.total() === 41, `patched: 40 sounds that all play are all kept at ${w.total()} MB (want 41: none dropped)`);
  const v = world(variants.patched);
  for (let i = 0; i < 40; i++) { v.register(`fresh${i}`, 1); v.clock.t += 100; }
  say(v.total() === 40, `patched: 40 sounds registered within 4 s are all kept at ${v.total()} MB (want 40: a sound about to start is not dropped)`);
  v.clock.t += 6000; v.register('later', 1);
  say(v.total() <= BUDGET_MB, `patched: 6 s later the next registration trims to ${v.total()} MB (want <= ${BUDGET_MB})`);
}
console.log(`AUDIOEVICT fails=${fails}`);
process.exit(fails ? 1 : 0);
