// The medium of the WebAssembly port's hard disk (wasm/disk.c). The disk's
// sectors are in the kernel's memory, which the page shares and which is
// gone when the page is. This keeps a copy in the browser's storage
// (IndexedDB): it hands the copy to the kernel when it starts, and stores a
// new one each time the Ruby driver (lib/ata.rb) empties the disk's write
// cache, which the file store does after its last change.
//
// Every viewport gets its own disk key (desktop, tablet, mobile), so the
// three views of the hypervisor never overwrite each other's files. The
// legacy key 'image' is still read as a fallback for the desktop disk, so
// files stored by an earlier single-view RubyOS survive.

// the cells, in 32-bit words (wasm/disk.c)
const IMAGE = 0;
const IMAGE_BYTES = 1;
const FLUSHES = 2;

const DATABASE = 'rubyos';
const STORE = 'disk';
const LEGACY_KEY = 'image';
const CHECK_MS = 250;

function request(made) {
  return new Promise((resolve, reject) => {
    made.onsuccess = () => resolve(made.result);
    made.onerror = () => reject(made.error);
  });
}

function finished(transaction) {
  return new Promise((resolve, reject) => {
    transaction.oncomplete = () => resolve();
    transaction.onerror = () => reject(transaction.error);
    transaction.onabort = () => reject(transaction.error);
  });
}

function open() {
  const opening = indexedDB.open(DATABASE, 1);
  opening.onupgradeneeded = () => opening.result.createObjectStore(STORE);
  return request(opening);
}

// The image stored last time under this view's key, as an ArrayBuffer, or
// null: nothing stored yet, or no storage. Desktop falls back to the old
// single-instance key if it has no namespaced image of its own.
export async function loadDisk(namespace = 'desktop') {
  try {
    const database = await open();
    const store = database.transaction(STORE).objectStore(STORE);
    let image = await request(store.get(namespace));
    if (!(image instanceof ArrayBuffer) && namespace === 'desktop') {
      image = await request(store.get(LEGACY_KEY));
    }
    database.close();
    return image instanceof ArrayBuffer ? image : null;
  } catch {
    return null;
  }
}

// Erases one view's stored disk (and the old shared key for desktop).
export async function eraseDisk(namespace = 'desktop') {
  const database = await open();
  const transaction = database.transaction(STORE, 'readwrite');
  const store = transaction.objectStore(STORE);
  store.delete(namespace);
  if (namespace === 'desktop') store.delete(LEGACY_KEY);
  await finished(transaction);
  database.close();
}

async function store(namespace, memory, cells, flushes) {
  const words = new Int32Array(memory.buffer);
  // a copy: storage takes no shared memory, and the kernel writes on meanwhile
  const image = new Uint8Array(memory.buffer, words[cells + IMAGE], words[cells + IMAGE_BYTES]).slice().buffer;
  const database = await open();
  await request(database.transaction(STORE, 'readwrite').objectStore(STORE).put(image, namespace));
  database.close();
  return flushes;
}

// One independent disk connection for one RubyOS instance.
export function createDisk(namespace = 'desktop') {
  let memory = null;
  let cells = 0;    // the cells' index in 32-bit words
  let stored = 0;   // the disk's count of flushes that the stored image has
  let storing = null;
  let timer = null;
  let abort = new AbortController();
  let stopped = false;

  // Stores the image if the disk was flushed since the last one. One at a
  // time: a flush during a store is seen by the next call.
  function save(onFailure = () => {}) {
    if (!memory || stopped) return storing || Promise.resolve();
    const flushes = Atomics.load(new Int32Array(memory.buffer), cells + FLUSHES);
    if (flushes === stored) return storing || Promise.resolve();
    if (storing) return storing;
    storing = store(namespace, memory, cells, flushes)
      .then((saved) => { stored = saved; })
      .catch(onFailure)
      .finally(() => { storing = null; });
    return storing;
  }

  // Starts keeping the disk. onFailure is told once when the browser refuses to store it.
  function connect(kernelMemory, cellsAddress, onFailure) {
    memory = kernelMemory;
    cells = cellsAddress / 4;
    let told = false;
    const failed = (error) => {
      if (!told) onFailure(error);
      told = true;
    };
    timer = setInterval(() => save(failed), CHECK_MS);
    // a last look when the tab goes to the background or closes: the browser may or may not finish it
    document.addEventListener('visibilitychange', () => save(failed), { signal: abort.signal });
    return api;
  }

  // Saves whatever is pending, waits for a store in progress, then disconnects.
  async function finish() {
    if (stopped) return Promise.resolve();
    try {
      if (storing) await storing;
      await save();
    } catch {
      // storage is best effort
    }
    stopped = true;
    abort.abort();
    if (timer) clearInterval(timer);
    timer = null;
    memory = null;
  }

  const api = {
    namespace,
    load: () => loadDisk(namespace),
    erase: () => eraseDisk(namespace),
    connect,
    save,
    finish,
    destroy() {
      stopped = true;
      abort.abort();
      if (timer) clearInterval(timer);
      timer = null;
      memory = null;
    },
  };
  return api;
}

// Backward-compatible single-instance exports for older callers/tests.
let legacy = null;
const legacyDisk = () => (legacy ||= createDisk('desktop'));

export function connectDisk(kernelMemory, cellsAddress, onFailure) {
  return legacyDisk().connect(kernelMemory, cellsAddress, onFailure);
}

export function saveDisk(onFailure = () => {}) {
  return legacyDisk().save(onFailure);
}
