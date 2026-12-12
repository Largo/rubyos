// The loudspeaker of the WebAssembly port's sound card (wasm/sound.c). The
// Ruby driver (lib/ac97.rb) fills a ring of buffers with 16-bit stereo sound
// in the kernel's memory, which the page shares. The card's cells say which
// buffers are valid; this plays them in order, each right after the one
// before, with WebAudio.

// the cells, in 32-bit words (wasm/sound.c)
const GENERATION = 0;
const RUNNING = 1;
const RATE = 2;
const DESCRIPTORS = 3;
const VALID_BUFFERS = 4;
const VOLUME = 5;

const RING_BUFFERS = 32;
const CHECK_MS = 20;
const AHEAD_SECONDS = 1;    // how far ahead of the sound buffers are handed to WebAudio
const START_SECONDS = 0.05; // from handing over the first buffer to hearing it
const MUTE = 0x8000;
const QUIETEST_STEP = 63;

let audio = null;     // the AudioContext, once the user has clicked or typed: browsers want that
let volume = null;
let level = null;     // an AnalyserNode, for soundLevel
let memory = null;
let cells = 0;        // the cells' index in 32-bit words
let generation = -1;  // the card's, at the last look
let queued = 0;       // buffers handed to WebAudio since the card's last reset
let nextStart = 0;    // when the next buffer has to start, in the AudioContext's time
let sources = [];

function stopQueued() {
  sources.forEach((source) => source.stop());
  sources = [];
  nextStart = 0;
}

// The master volume register: steps of attenuation, left and right, as QEMU's card takes them.
function gainOf(register) {
  if (register & MUTE) return 0;
  return (QUIETEST_STEP - (register & QUIETEST_STEP)) / QUIETEST_STEP;
}

function queueBuffer(words, index, rate) {
  const descriptor = (words[cells + DESCRIPTORS] / 4) + (index * 2);
  const frames = (words[descriptor + 1] & 0xFFFF) / 2;
  const samples = new Int16Array(memory.buffer, words[descriptor], frames * 2);
  const buffer = audio.createBuffer(2, frames, rate);
  const left = buffer.getChannelData(0);
  const right = buffer.getChannelData(1);
  for (let frame = 0; frame < frames; frame += 1) {
    left[frame] = samples[frame * 2] / 32768;
    right[frame] = samples[(frame * 2) + 1] / 32768;
  }
  const source = audio.createBufferSource();
  source.buffer = buffer;
  source.connect(volume);
  nextStart = Math.max(nextStart, audio.currentTime + START_SECONDS);
  source.start(nextStart);
  nextStart += frames / rate;
  sources.push(source);
  source.onended = () => { sources = sources.filter((other) => other !== source); };
}

function play() {
  const words = new Uint32Array(memory.buffer);
  if (words[cells + GENERATION] !== generation) { // the driver reset the card: what was queued is not to be heard
    generation = words[cells + GENERATION];
    queued = 0;
    stopQueued();
  }
  const valid = words[cells + VALID_BUFFERS];
  if (!audio || audio.state !== 'running' || valid - queued > RING_BUFFERS) {
    queued = valid; // nobody hears it, or we fell a whole ring behind: go on from what comes next
    return;
  }
  volume.gain.value = gainOf(words[cells + VOLUME]);
  if (!words[cells + RUNNING] || !words[cells + DESCRIPTORS]) return;
  while (queued < valid && nextStart < audio.currentTime + AHEAD_SECONDS) {
    queueBuffer(words, queued % RING_BUFFERS, words[cells + RATE]);
    queued += 1;
  }
}

function unlock() {
  if (!audio) {
    audio = new AudioContext();
    volume = audio.createGain();
    level = audio.createAnalyser();
    volume.connect(level);
    level.connect(audio.destination);
  }
  if (audio.state === 'suspended') audio.resume();
}

// kernelMemory: the kernel's WebAssembly.Memory; address: of the card's cells in it
export function connectSound(kernelMemory, address) {
  memory = kernelMemory;
  cells = address / 4;
  ['pointerdown', 'keydown'].forEach((event) => window.addEventListener(event, unlock, { capture: true }));
  setInterval(play, CHECK_MS);
}

// how loud it is right now, 0 to 1: for tests
export function soundLevel() {
  if (!level) return 0;
  const wave = new Float32Array(level.fftSize);
  level.getFloatTimeDomainData(wave);
  return Math.sqrt(wave.reduce((sum, sample) => sum + (sample * sample), 0) / wave.length);
}
