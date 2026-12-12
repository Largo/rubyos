/* Stack switching for Spinel's Fibers on WebAssembly, with JSPI (JavaScript
 * Promise Integration). Spinel's portable fallback switches through
 * <ucontext.h>, which Emscripten declares but cannot implement in wasm alone:
 * a wasm function cannot leave its stack. With JSPI the engine can: a call
 * into a JavaScript function that returns a promise suspends the whole wasm
 * stack below it. So every context is one such suspended stack:
 *
 *   swapcontext(from, to)  parks the current stack on a promise kept for
 *                          `from`, and settles the promise `to` waits on,
 *                          or, for a context that never ran, enters its
 *                          function on a new stack.
 *
 * The C stack in linear memory (the address-taken locals) is the context's
 * own too: makecontext gets one from sp_fiber.c, and the stack pointer is
 * saved and restored around each switch.
 */
#include <emscripten.h>
#include <ucontext.h>
#include <stdint.h>

/* entered on a new JSPI stack: runs the context's function, which never returns */
EMSCRIPTEN_KEEPALIVE void rubyos_context_enter(void (*entry)(void)) { entry(); }

EM_JS(void, context_forget, (void *context), {
  (Module.contexts ||= new Map()).delete(Number(context));
});

EM_ASYNC_JS(void, context_switch, (void *from, void *to, void *entry, void *stack_top), {
  const contexts = (Module.contexts ||= new Map());
  const saved_stack = stackSave();
  const parked = new Promise((wake) => contexts.set(Number(from), wake));
  const wake_target = contexts.get(Number(to));
  if (wake_target) {
    contexts.delete(Number(to));
    wake_target();
  } else {
    stackRestore(stack_top);
    // not awaited: it comes back here when that stack parks itself for the first time
    Module.enterContext(entry);
  }
  await parked;
  stackRestore(saved_stack);
});

int getcontext(ucontext_t *context) { (void)context; return 0; }
int setcontext(const ucontext_t *context) { (void)context; return -1; }

void makecontext(ucontext_t *context, void (*entry)(void), int argc, ...) {
  (void)argc;
  context_forget(context); /* the memory may have been another fiber's */
  context->uc_link = (ucontext_t *)(uintptr_t)entry;
}

int swapcontext(ucontext_t *from, const ucontext_t *to) {
  uintptr_t top = ((uintptr_t)to->uc_stack.ss_sp + to->uc_stack.ss_size) & ~(uintptr_t)15;
  context_switch(from, (void *)to, to->uc_link, (void *)top);
  return 0;
}
