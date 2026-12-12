// The worker the RubyOS kernel runs in. The kernel's main never returns: it
// sleeps with Atomics.wait when it is idle (wasm/web.c), which only a worker
// may do. So the page hears from here by messages, and talks back through the
// shared memory alone.
importScripts('rubyos.js');

createRubyOS({
  stdoutBytes: [], // what Ruby's puts wrote, until the window manager takes it (hw_stdout)
  stdout(byte) { if (byte !== null) this.stdoutBytes.push(byte & 0xFF); },
  printErr: (text) => postMessage({ log: text }),
  kernelLog: (line) => postMessage({ log: line }),
  reboot: () => postMessage({ reboot: true }),
  screenReady: (memory, screen, wake) => postMessage({ memory, screen, wake }),
  preRun: [(module) => {
    // a Fiber's first run: on a stack of its own that JSPI can suspend (wasm/fiber_jspi.c)
    module.enterContext = (entry) => module._rubyos_context_enter(BigInt(entry));
  }],
}).catch((error) => postMessage({ error: String(error) }));
