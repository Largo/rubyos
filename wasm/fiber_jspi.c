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
#include <stdlib.h>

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

/* ---- a call that survives the overflow of the engine's stack ----
 *
 * On the PC a stack that overflows runs into a guard page, and the fault
 * becomes SystemStackError. Here the stack that overflows first is the
 * engine's own, which wasm code cannot see, and its overflow is a trap: no
 * handler inside the module ever gets it. But a trap only takes down the
 * stack it happened on. So the body runs on a new JSPI stack, and the caller
 * waits for it on its own, as for a Fiber. */

EMSCRIPTEN_KEEPALIVE void rubyos_guarded_enter(void (*body)(void *), void *arguments) { body(arguments); }
EMSCRIPTEN_KEEPALIVE void rubyos_guarded_release(void *stack) { free(stack); }

/* 1 when the body returned, 0 when its stack overflowed. A longjmp out of
   the body (a Ruby exception on its way to a rescue of the caller) goes on
   in the caller. The body's stack is given back on every way out. */
EM_ASYNC_JS(int, call_on_new_stack, (void *body, void *parameters, void *stack, void *stack_top), {
  const saved_stack = stackSave();
  stackRestore(stack_top);
  try {
    await Module.enterGuarded(body, parameters);
    return 1;
  } catch (error) {
    if (!(error instanceof RangeError)) throw error;
    return 0;
  } finally {
    stackRestore(saved_stack);
    _rubyos_guarded_release(stack);
  }
});

#define GUARDED_STACK_BYTES (1 << 20) /* of C stack in memory; the engine's own stack is what runs out */

int rubyos_survives(void (*body)(void *), void *arguments) {
  char *stack = malloc(GUARDED_STACK_BYTES);
  uintptr_t top = ((uintptr_t)stack + GUARDED_STACK_BYTES) & ~(uintptr_t)15;
  return call_on_new_stack((void *)(uintptr_t)body, arguments, stack, (void *)top);
}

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
