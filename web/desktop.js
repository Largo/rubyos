// The screen and the input of a RubyOS kernel whose memory the page can see:
// the PC kernel inside QEMU Wasm (pc.js) or the WebAssembly kernel in its
// worker (native.js). The page draws the screen straight from that memory
// and writes keyboard and mouse events into a ring behind it, which HostLink
// (lib/host_link.rb) describes and the window manager polls.

export const WIDTH = 1280;
export const HEIGHT = 720;
// HostLink's mailbox after the visible screen, in 32-bit words
export const SIGNATURE = 0x52624F53;
const STAGE = 4;
const WRITTEN = 5;
const READ = 6;
const RING = 16;
const SLOTS = 256;
const DESKTOP_UP = 2;
const KEY = 1;
const MOUSE = 2;

const canvas = document.getElementById('screen');
const status = document.getElementById('status');
const context = canvas.getContext('2d');
const image = context.createImageData(WIDTH, HEIGHT);
const imagePixels = new Uint32Array(image.data.buffer);

export function showStatus(text) {
  status.textContent = text;
  status.classList.toggle('hidden', !text);
}

// --- the kernel's memory ---

let memoryBuffer = () => null; // the kernel's memory once it is there
let locateMailbox = () => -1;  // HostLink's first word in it, counted in 32-bit words; -1 until known
let afterEvent = () => {};     // called when an event was queued
let mailbox = -1;

// buffer(): the memory as an ArrayBuffer or SharedArrayBuffer, or null.
// locate(words): the mailbox's index, or -1 while it is not there yet.
// notify(words): optional, wakes a kernel that sleeps until there is input.
export function connect({ buffer, locate, notify }) {
  memoryBuffer = buffer;
  locateMailbox = locate;
  afterEvent = notify ?? afterEvent;
  requestAnimationFrame(frame);
}

function words() {
  return new Uint32Array(memoryBuffer());
}

// queues one event for HostLink#poll; drops it if the ring is full
function sendEvent(head, data) {
  if (mailbox < 0) return;
  const memory = words();
  const written = Atomics.load(memory, mailbox + WRITTEN);
  if (written - Atomics.load(memory, mailbox + READ) >= SLOTS) return;
  const slot = mailbox + RING + ((written % SLOTS) * 2);
  Atomics.store(memory, slot, head);
  Atomics.store(memory, slot + 1, data);
  Atomics.store(memory, mailbox + WRITTEN, (written + 1) >>> 0);
  afterEvent(memory);
}

// --- keyboard: KeyboardEvent.code to PS/2 scancode set 1 ---

const SCANCODES = {
  Escape: 0x01, Minus: 0x0C, Equal: 0x0D, Backspace: 0x0E, Tab: 0x0F,
  BracketLeft: 0x1A, BracketRight: 0x1B, Enter: 0x1C, ControlLeft: 0x1D,
  Semicolon: 0x27, Quote: 0x28, Backquote: 0x29, ShiftLeft: 0x2A, Backslash: 0x2B,
  Comma: 0x33, Period: 0x34, Slash: 0x35, ShiftRight: 0x36, AltLeft: 0x38, Space: 0x39,
  CapsLock: 0x3A, F11: 0x57, F12: 0x58, NumpadEnter: 0x1C,
};
const EXTENDED = {
  ControlRight: 0x1D, AltRight: 0x38, ArrowUp: 0x48, ArrowDown: 0x50, ArrowLeft: 0x4B, ArrowRight: 0x4D,
  Home: 0x47, End: 0x4F, PageUp: 0x49, PageDown: 0x51, Insert: 0x52, Delete: 0x53, NumpadEnter: 0x1C,
};
'1234567890'.split('').forEach((digit, i) => { SCANCODES[`Digit${digit}`] = 0x02 + i; });
[['QWERTYUIOP', 0x10], ['ASDFGHJKL', 0x1E], ['ZXCVBNM', 0x2C]].forEach(([row, first]) => {
  row.split('').forEach((letter, i) => { SCANCODES[`Key${letter}`] = first + i; });
});
for (let n = 1; n <= 10; n += 1) SCANCODES[`F${n}`] = 0x3A + n;

// RubyOS reads a US layout. A key that types a character is sent as the US key
// for that character, with Shift as needed, so any keyboard layout works.
const US_CHARACTERS = {};
[
  ['1234567890-=', '!@#$%^&*()_+', 0x02], ['qwertyuiop[]', 'QWERTYUIOP{}', 0x10],
  ["asdfghjkl;'`", 'ASDFGHJKL:"~', 0x1E], ['\\zxcvbnm,./', '|ZXCVBNM<>?', 0x2B],
].forEach(([plain, shifted, first]) => {
  plain.split('').forEach((character, i) => { US_CHARACTERS[character] = [first + i, false]; });
  shifted.split('').forEach((character, i) => { US_CHARACTERS[character] = [first + i, true]; });
});
US_CHARACTERS[' '] = [0x39, false];

const SHIFT = 0x2A;
const MODIFIERS = [['ctrlKey', 0x1D], ['altKey', 0x38]];
const modifierDown = { ctrlKey: false, altKey: false };
let shiftDown = false;
const pressed = {}; // event.code -> [scancode, extended] sent for its keydown

function sendScancode(code, release, extended = false) {
  if (extended) sendEvent((KEY << 24) | 0xE0, 0);
  sendEvent((KEY << 24) | code | (release ? 0x80 : 0), 0);
}

function setShift(down) {
  if (down === shiftDown) return;
  shiftDown = down;
  sendScancode(SHIFT, !down);
}

// Ctrl and Alt as the event says, so one pressed while the page had no focus still counts
function syncModifiers(event) {
  MODIFIERS.forEach(([flag, code]) => {
    if (event[flag] !== modifierDown[flag]) {
      modifierDown[flag] = event[flag];
      sendScancode(code, !event[flag]);
    }
  });
}

canvas.addEventListener('keydown', (event) => {
  if (['ShiftLeft', 'ShiftRight', 'ControlLeft', 'ControlRight', 'AltLeft', 'AltRight'].includes(event.code)) {
    event.preventDefault();
    syncModifiers(event);
    setShift(event.shiftKey);
    return;
  }
  const character = !event.ctrlKey && !event.altKey && US_CHARACTERS[event.key];
  const extended = EXTENDED[event.code];
  const physical = extended ?? SCANCODES[event.code];
  if (!character && physical === undefined) return;
  event.preventDefault();
  syncModifiers(event);
  if (character) {
    const [code, shifted] = character;
    setShift(shifted);
    pressed[event.code] = [code, false];
    sendScancode(code, false);
  } else {
    setShift(event.shiftKey);
    pressed[event.code] = [physical, extended !== undefined];
    sendScancode(physical, false, extended !== undefined);
  }
});

canvas.addEventListener('keyup', (event) => {
  if (['ShiftLeft', 'ShiftRight', 'ControlLeft', 'ControlRight', 'AltLeft', 'AltRight'].includes(event.code)) {
    syncModifiers(event);
    setShift(event.shiftKey);
    return;
  }
  const key = pressed[event.code];
  if (!key) return;
  delete pressed[event.code];
  event.preventDefault();
  sendScancode(key[0], true, key[1]);
  setShift(event.shiftKey);
});

// --- mouse: absolute positions, PS/2 button bits (1 left, 2 right, 4 middle),
// and on a press the browser's click count, so that double clicks don't
// depend on how fast the emulated system runs ---

const BUTTON_BITS = [1, 4, 2];
let pointerX = WIDTH / 2;
let pointerY = HEIGHT / 2;
let buttons = 0;
let wheel = 0;
let pointerMoved = false;

function trackPointer(event) {
  const box = canvas.getBoundingClientRect();
  pointerX = Math.max(0, Math.min(WIDTH - 1, Math.round(((event.clientX - box.left) / box.width) * WIDTH)));
  pointerY = Math.max(0, Math.min(HEIGHT - 1, Math.round(((event.clientY - box.top) / box.height) * HEIGHT)));
  pointerMoved = true;
}

function sendMouse(clicks = 0) {
  const steps = Math.max(-127, Math.min(127, wheel));
  sendEvent(((MOUSE << 24) | (buttons << 16) | ((steps + 128) << 8) | Math.min(clicks, 255)) >>> 0,
    ((pointerX << 16) | pointerY) >>> 0);
  wheel = 0;
  pointerMoved = false;
}

canvas.addEventListener('mousemove', trackPointer);
canvas.addEventListener('mousedown', (event) => {
  canvas.focus();
  trackPointer(event);
  buttons |= BUTTON_BITS[event.button] ?? 0;
  sendMouse(event.detail);
  event.preventDefault();
});
window.addEventListener('mouseup', (event) => {
  if (!buttons) return;
  trackPointer(event);
  buttons &= ~(BUTTON_BITS[event.button] ?? 0);
  sendMouse();
});
canvas.addEventListener('wheel', (event) => {
  wheel += Math.sign(event.deltaY);
  pointerMoved = true;
  event.preventDefault();
}, { passive: false });
canvas.addEventListener('contextmenu', (event) => event.preventDefault());

// --- the screen ---

function drawScreen() {
  const screen = new Uint32Array(memoryBuffer(), (mailbox - (WIDTH * HEIGHT)) * 4, WIDTH * HEIGHT);
  for (let i = 0; i < imagePixels.length; i += 1) {
    const pixel = screen[i]; // 0x00RRGGBB; the canvas wants R, G, B, A in memory order
    imagePixels[i] = 0xFF000000 | ((pixel & 0xFF) << 16) | (pixel & 0xFF00) | ((pixel >>> 16) & 0xFF);
  }
  context.putImageData(image, 0, 0);
}

let desktopUp = false;
window.rubyosDesktopUp = () => desktopUp; // for tests

function frame() {
  if (memoryBuffer() && mailbox < 0) {
    mailbox = locateMailbox(words());
    if (mailbox >= 0) showStatus('The kernel is up. Painting the wallpaper and the window chrome, in Ruby…');
  }
  if (mailbox >= 0 && !desktopUp && words()[mailbox + STAGE] === DESKTOP_UP) {
    desktopUp = true;
    showStatus('');
  }
  if (desktopUp) {
    drawScreen();
    if (pointerMoved) sendMouse();
  }
  requestAnimationFrame(frame);
}
