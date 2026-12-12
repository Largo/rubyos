// The medium of the WebAssembly port's hard disk (wasm/disk.c). The disk's
// sectors are in the kernel's memory, which the page shares and which is
// gone when the page is. This keeps a copy in the browser's storage
// (IndexedDB): it hands the copy to the kernel when it starts, and stores a
// new one each time the Ruby driver (lib/ata.rb) empties the disk's write
// cache, which the file store does after its last change.

// the cells, in 32-bit words (wasm/disk.c)
const IMAGE = 0;
const IMAGE_BYTES = 1;
const FLUSHES = 2;

const DATABASE = 'rubyos';
const STORE = 'disk';
const KEY = 'image';
const CHECK_MS = 250;

let memory = null;
let cells = 0;    // the cells' index in 32-bit words
let stored = 0;   // the disk's count of flushes that the stored image has
let storing = null;

function request(made) {
  return new Promise((resolve, reject) => {
    made.onsuccess = () => resolve(made.result);
    made.onerror = () => reject(made.error);
  });
}

function open() {
  const opening = indexedDB.open(DATABASE, 1);
  opening.onupgradeneeded = () => opening.result.createObjectStore(STORE);
  return request(opening);
}

// The image stored last time, as an ArrayBuffer, or null: nothing stored yet, or no storage.
export async function loadDisk() {
  try {
    const database = await open();
    const image = await request(database.transaction(STORE).objectStore(STORE).get(KEY));
    database.close();
    return image instanceof ArrayBuffer ? image : null;
  } catch {
    return null;
  }
}

export async function eraseDisk() {
  const database = await open();
  await request(database.transaction(STORE, 'readwrite').objectStore(STORE).delete(KEY));
  database.close();
}

async function store(flushes) {
  const words = new Int32Array(memory.buffer);
  // a copy: storage takes no shared memory, and the kernel writes on meanwhile
  const image = new Uint8Array(memory.buffer, words[cells + IMAGE], words[cells + IMAGE_BYTES]).slice().buffer;
  const database = await open();
  await request(database.transaction(STORE, 'readwrite').objectStore(STORE).put(image, KEY));
  database.close();
  stored = flushes;
}

// Stores the image if the disk was flushed since the last one. One at a time:
// a flush during a store is seen by the next call.
export function saveDisk(onFailure = () => {}) {
  if (!memory || storing) return storing || Promise.resolve();
  const flushes = Atomics.load(new Int32Array(memory.buffer), cells + FLUSHES);
  if (flushes === stored) return Promise.resolve();
  storing = store(flushes).catch(onFailure).finally(() => { storing = null; });
  return storing;
}

// Starts keeping the disk. onFailure is told once when the browser refuses to store it.
export function connectDisk(kernelMemory, cellsAddress, onFailure) {
  memory = kernelMemory;
  cells = cellsAddress / 4;
  let told = false;
  const failed = (error) => {
    if (!told) onFailure(error);
    told = true;
  };
  setInterval(() => saveDisk(failed), CHECK_MS);
  // a last look when the tab goes to the background or closes: the browser may or may not finish it
  document.addEventListener('visibilitychange', () => saveDisk(failed));
}
