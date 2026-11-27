// Patches the Godot 4.3 web runtime (build_web/index.js) so a sound is not copied every time it plays (feature mobile,
// 2026-11-25). Godot 4.3 plays web sounds as Web Audio samples: one AudioBuffer of stereo float32 PCM at the context's
// rate per sound. Two things in its runtime turned that into hundreds of MB on a phone (tools/web/frame_time.mjs
// --device phone, PROGRESS.md step 1):
//   1. GodotAudio.Sample.getAudioBuffer() returns a full copy of the sound (a Float32Array per channel, then a new
//      AudioBuffer) for every start and every resume. The copy is never written to: Web Audio lets any number of
//      AudioBufferSourceNodes share one AudioBuffer (the spec acquires the buffer's content when a source starts).
//      Patched: it returns the sample's own buffer.
//   2. SampleNode.pause(false) restarts the node (a new source and a new copy) even when it is not paused, and
//      AudioStreamPlayer.stream_paused = false reaches it every time the property is set (DistrictAmbience sets it each
//      frame): 117 copies of an 11 s loop, 4.2 MB each, in one minute. Patched: pause/resume only change a node whose
//      state differs.
// Each pattern must match exactly once, or the build fails: a Godot upgrade that changes the runtime must look here.
//
//   node tools/web/patch_audio.mjs build_web/index.js [--reverse]
// --reverse undoes them all (each patched text must match once): the game-side guard is measured without the patch.
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

// exported for tools/web/audio_mono_check.mjs, which runs the mono patch's own code
export const PATCHES = [
  ['one buffer per sound', 'getAudioBuffer(){return this._duplicateAudioBuffer()}', 'getAudioBuffer(){return this._audioBuffer}'],
  ['resume only a paused node', 'pause(enable=true){if(enable){this._pause();return}this._unpause()}',
    'pause(enable=true){if(enable){if(!this.isPaused)this._pause();return}if(this.isPaused)this._unpause()}'],
  // 3-5: a sound whose two channels are the same (a mono file: Godot registers every sound as stereo) is kept as ONE
  // channel, half the memory. Its bus input up-mixes it back to stereo first (a gain node, 2 channels, "speakers": mono
  // goes to left and right). Without it the 6-way channel splitter ("discrete") would put mono on the left only.
  ['mono when both channels match',
    'const audioBuffer=GodotAudio.ctx.createBuffer(numberOfChannels,framesTotal,sampleRate);audioBuffer.copyToChannel(new Float32Array(subLeft),0,0);audioBuffer.copyToChannel(new Float32Array(subRight),1,0);',
    'let mono=true;for(let i=0;i<framesTotal;i++){if(subLeft[i]!==subRight[i]){mono=false;break}}const audioBuffer=GodotAudio.ctx.createBuffer(mono?1:numberOfChannels,framesTotal,sampleRate);audioBuffer.copyToChannel(new Float32Array(subLeft),0,0);if(!mono)audioBuffer.copyToChannel(new Float32Array(subRight),1,0);'],
  ['bus input up-mixes to stereo',
    'this._channelSplitter=GodotAudio.ctx.createChannelSplitter(NUMBER_OF_WEB_CHANNELS);',
    'this._channelSplitter=GodotAudio.ctx.createChannelSplitter(NUMBER_OF_WEB_CHANNELS);this._upmix=GodotAudio.ctx.createGain();this._upmix.channelCount=2;this._upmix.channelCountMode="explicit";this._upmix.channelInterpretation="speakers";this._upmix.connect(this._channelSplitter);'],
  ['sources connect to the up-mix', 'getInputNode(){return this._channelSplitter}', 'getInputNode(){return this._upmix}'],
  ['clear frees the up-mix', 'clear(){this._bus=null;this._channelSplitter.disconnect();',
    'clear(){this._bus=null;this._upmix.disconnect();this._upmix=null;this._channelSplitter.disconnect();'],
];
if (import.meta.url === pathToFileURL(process.argv[1]).href) {
const file = process.argv[2];
const reverse = process.argv.includes('--reverse');
let js = readFileSync(file, 'utf8');
for (const [name, original, patched] of PATCHES) {
  const [from, to] = reverse ? [patched, original] : [original, patched];
  const n = js.split(from).length - 1;
  if (n !== 1) { console.error(`patch_audio: patch "${name}" expected 1 match of ${from.slice(0, 40)}..., found ${n}`); process.exit(1); }
  js = js.replace(from, to);
}
writeFileSync(file, js);
console.log(`patch_audio: ${PATCHES.length} patches ${reverse ? 'undone in' : 'applied to'} ${file}`);
}
