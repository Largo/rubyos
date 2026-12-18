// Boots the RubyOS kernel compiled to WebAssembly (wasm/), in a worker, and
// shares its memory: desktop.js draws the screen from it and writes input
// into it. The worker never returns to its event loop while the kernel runs,
// so everything between the two goes through that memory.
import { WIDTH, HEIGHT, configureViewport, connect, showStatus } from './desktop.js';
import { connectSound, soundLevel } from './sound.js';
import { connectDisk, eraseDisk, loadDisk, saveDisk } from './disk.js';
import { connectNetwork } from './net.js';

window.rubyosSoundLevel = soundLevel; // for tests

const log = document.getElementById('log');
let memory = null; // the kernel's WebAssembly.Memory
let screen = 0;    // the framebuffer's address in it
let wake = 0;      // the cell the kernel sleeps on
let timer = 0;     // the cells that are its timer interrupt (wasm/web.c)
let signal = 0;
const TIMER_MS = 10; // a hundred times a second, as kernel.c delivers SIGALRM on the PC

function supported() {
  if (typeof WebAssembly.Suspending !== 'function' || !self.crossOriginIsolated) return false;
  try {
    new WebAssembly.Memory({ initial: 1n, maximum: 1n, address: 'i64' });
    return true;
  } catch {
    return false;
  }
}

// The kernel's thread cannot be interrupted. Its safe points look at these two cells, and that
// is how the scheduler takes the CPU from an interpreted program, and how Ctrl+C reaches it.
function raiseTimer() {
  const cells = new Int32Array(memory.buffer);
  Atomics.store(cells, timer / 4, 1);
  Atomics.store(cells, signal / 4, 1);
}

function showDownload({ received, total }) {
  if (memory) return; // the kernel is already running
  const megabytes = (bytes) => (bytes / 1048576).toFixed(1);
  const progress = total ? `${Math.round((received / total) * 100)} %` : `${megabytes(received)} MB`;
  showStatus(`Downloading the RubyOS kernel: ${progress}`);
}

// ?disk=new starts on a blank disk, which the kernel formats: the stored files are erased.
async function storedDisk() {
  if (new URLSearchParams(location.search).get('disk') !== 'new') return loadDisk();
  await eraseDisk().catch(() => {});
  return null;
}

const VIEWPORTS = {
  desktop: { width: 1280, height: 720 },
  tablet: { width: 768, height: 1024 },
  mobile: { width: 360, height: 480 },
};
let booting = false;

async function boot(width, height) {
  if (!supported()) {
    showStatus('This browser lacks JSPI or 64-bit WebAssembly memory. Try a current Chrome or Firefox, '
      + 'or the slower emulated version linked below.');
    return;
  }
  showStatus('Downloading the RubyOS kernel…');
  const worker = new Worker(`kernel-worker.js${location.search}`);
  worker.onmessage = ({ data }) => {
    if (data.log !== undefined) {
      log.textContent += `${data.log}\n`;
    } else if (data.download) {
      showDownload(data.download);
    } else if (data.screen !== undefined) {
      ({ memory, screen, wake, timer, signal } = data);
      connectSound(memory, data.sound);
      connectDisk(memory, data.disk, (error) => {
        log.textContent += `The browser does not store the disk (${error}): files are lost when the page closes.\n`;
      });
      connectNetwork(memory, data.net, (line) => { log.textContent += `${line}\n`; });
      setInterval(raiseTimer, TIMER_MS);
    } else if (data.reboot) {
      // the kernel has written its files and flushed the disk: keep that before the page goes
      saveDisk().finally(() => location.reload());
    } else if (data.error) {
      showStatus(`The kernel stopped: ${data.error}`);
    }
  };
  worker.onerror = (event) => showStatus(`The kernel stopped: ${event.message} (${event.filename}:${event.lineno})`);
  connect({
    buffer: () => memory && memory.buffer,
    locate: () => (screen / 4) + (WIDTH * HEIGHT),
    notify: (words) => {
      const cell = new Int32Array(words.buffer, wake, 1);
      Atomics.store(cell, 0, 1);
      Atomics.notify(cell, 0);
    },
  });
  const disk = await storedDisk();
  worker.postMessage({ disk, width, height }, disk ? [disk] : []);
}

function start(viewName) {
  if (booting) return;
  booting = true;
  const viewport = VIEWPORTS[viewName];
  configureViewport(viewport.width, viewport.height);
  const chooser = document.getElementById('chooser');
  if (chooser) chooser.hidden = true;
  boot(viewport.width, viewport.height);
}

const query = new URLSearchParams(location.search);
const requested = query.get('viewport');
if (requested && Object.hasOwn(VIEWPORTS, requested)) {
  start(requested);
} else {
  for (const button of document.querySelectorAll('#chooser [data-view]')) {
    button.addEventListener('click', () => {
      const view = button.dataset.view;
      if (!Object.hasOwn(VIEWPORTS, view)) return;
      query.set('viewport', view);
      history.replaceState(null, '', `?${query}${location.hash}`);
      start(view);
    });
  }
}
