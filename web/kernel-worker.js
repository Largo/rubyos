// The worker the RubyOS kernel runs in. The kernel's main never returns: it
// sleeps with Atomics.wait when it is idle (wasm/web.c), which only a worker
// may do. So the page hears from here by messages, and talks back through the
// shared memory alone.
importScripts('rubyos.js?v=0.3.1b');

const stopped = (error) => postMessage({ error: String(error) });
self.onunhandledrejection = (event) => stopped(event.reason);
const stdoutBytes = []; // what Ruby's puts wrote, until the window manager takes it (hw_stdout)
const fiberStack = new URLSearchParams(location.search).get('fiber-stack') || '128k';

// Downloads the kernel and tells the page how far that is, while the browser
// compiles what has arrived. total is 0 when the server compresses: then the
// length it announces is not the one counted here.
function instantiateWithProgress(imports, done) {
  fetch('rubyos.wasm?v=0.3.1b').then((response) => {
    const total = response.headers.get('Content-Encoding') ? 0 : Number(response.headers.get('Content-Length'));
    let received = 0;
    const counted = response.body.pipeThrough(new TransformStream({
      transform(chunk, controller) {
        received += chunk.length;
        postMessage({ download: { received, total } });
        controller.enqueue(chunk);
      },
    }));
    const kernel = new Response(counted, { headers: { 'Content-Type': 'application/wasm' } });
    return WebAssembly.instantiateStreaming(kernel, imports);
  }).then(({ instance, module }) => done(instance, module)).catch(stopped);
  return {};
}

// The page's first message starts the kernel. It brings the disk's image
// from the browser's storage (web/disk.js), or none for a blank disk.
self.onmessage = ({ data }) => createRubyOS({
  diskImage: data.disk && new Uint8Array(data.disk),
  instantiateWasm: instantiateWithProgress,
  stdoutBytes,
  stdout: (byte) => { if (byte !== null) stdoutBytes.push(byte & 0xFF); },
  printErr: (text) => postMessage({ log: text }),
  kernelLog: (line) => postMessage({ log: line }),
  reboot: () => postMessage({ reboot: true }),
  screenReady: (memory, screen, wake, timer, signal, sound, disk, net) => {
    postMessage({ memory, screen, wake, timer, signal, sound, disk, net });
  },
  preRun: [(module) => {
    module.ENV.SPINEL_FIBER_STACK = fiberStack;
    module.ENV.RUBYOS_VIEWPORT_WIDTH = String(data.width);
    module.ENV.RUBYOS_VIEWPORT_HEIGHT = String(data.height);
    // a Fiber's first run: on a stack of its own that JSPI can suspend (wasm/fiber_jspi.c)
    module.enterContext = (entry) => module._rubyos_context_enter(BigInt(entry)).catch(stopped);
    // a call into the interpreter: on a stack whose overflow the caller survives
    module.enterGuarded = (body, parameters) => module._rubyos_guarded_enter(BigInt(body), BigInt(parameters));
  }],
}).catch(stopped);
