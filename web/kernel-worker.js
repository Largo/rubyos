// The worker the RubyOS kernel runs in. The kernel's main never returns: it
// sleeps with Atomics.wait when it is idle (wasm/web.c), which only a worker
// may do. So the page hears from here by messages, and talks back through the
// shared memory alone.
importScripts('rubyos.js');

const stopped = (error) => postMessage({ error: String(error) });
self.onunhandledrejection = (event) => stopped(event.reason);
const stdoutBytes = []; // what Ruby's puts wrote, until the window manager takes it (hw_stdout)
const fiberStack = new URLSearchParams(location.search).get('fiber-stack') || '128k';

createRubyOS({
  stdoutBytes,
  stdout: (byte) => { if (byte !== null) stdoutBytes.push(byte & 0xFF); },
  printErr: (text) => postMessage({ log: text }),
  kernelLog: (line) => postMessage({ log: line }),
  reboot: () => postMessage({ reboot: true }),
  screenReady: (memory, screen, wake, timer, signal, sound) => {
    postMessage({ memory, screen, wake, timer, signal, sound });
  },
  preRun: [(module) => {
    module.ENV.SPINEL_FIBER_STACK = fiberStack;
    // a Fiber's first run: on a stack of its own that JSPI can suspend (wasm/fiber_jspi.c)
    module.enterContext = (entry) => module._rubyos_context_enter(BigInt(entry)).catch(stopped);
    // a call into the interpreter: on a stack whose overflow the caller survives
    module.enterGuarded = (body, parameters) => module._rubyos_guarded_enter(BigInt(body), BigInt(parameters));
  }],
}).catch(stopped);
