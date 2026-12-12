// Boots the RubyOS kernel compiled to WebAssembly (wasm/), in a worker, and
// shares its memory: desktop.js draws the screen from it and writes input
// into it. The worker never returns to its event loop while the kernel runs,
// so everything between the two goes through that memory.
import { WIDTH, HEIGHT, connect, showStatus } from './desktop.js';

const log = document.getElementById('log');
let memory = null; // the kernel's WebAssembly.Memory
let screen = 0;    // the framebuffer's address in it
let wake = 0;      // the cell the kernel sleeps on

function supported() {
  if (typeof WebAssembly.Suspending !== 'function' || !self.crossOriginIsolated) return false;
  try {
    new WebAssembly.Memory({ initial: 1n, maximum: 1n, address: 'i64' });
    return true;
  } catch {
    return false;
  }
}

function boot() {
  if (!supported()) {
    showStatus('This browser lacks JSPI or 64-bit WebAssembly memory. Try a current Chrome or Firefox, '
      + 'or the slower emulated version linked below.');
    return;
  }
  showStatus('Downloading the RubyOS kernel (about 13 MB of WebAssembly)…');
  const worker = new Worker(`kernel-worker.js${location.search}`);
  worker.onmessage = ({ data }) => {
    if (data.log !== undefined) {
      log.textContent += `${data.log}\n`;
    } else if (data.screen !== undefined) {
      ({ memory, screen, wake } = data);
    } else if (data.reboot) {
      location.reload();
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
}

boot();
