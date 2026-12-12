/* After the kernel's C in the translation unit (see stack_guard_names.h):
   the interpreter's entries, each run under rubyos_survives
   (fiber_jspi.c). When the engine's stack overflowed inside, every
   handler the program armed in there is gone with its frames: the handlers
   that were armed on the way in are put back, and the runtime raises
   SystemStackError to the innermost of them, as its fault handler does on
   the PC. */
#undef fx_api_eval
#undef fx_api_feed
sp_RbVal fx_api_eval(const char *source);
const char *fx_api_feed(sp_RbVal session, const char *line);
int rubyos_survives(void (*body)(void *), void *arguments);
void sp_raise_stack_overflow(void);

struct rubyos_eval_call { const char *source; sp_RbVal result; };
struct rubyos_feed_call { sp_RbVal session; const char *line; const char *reply; };

static void rubyos_eval_body(void *arguments) {
  struct rubyos_eval_call *call = arguments;
  call->result = fx_api_eval(call->source);
}

static void rubyos_feed_body(void *arguments) {
  struct rubyos_feed_call *call = arguments;
  call->reply = fx_api_feed(call->session, call->line);
}

sp_RbVal rubyos_guarded_eval(const char *source) {
  struct rubyos_eval_call call = { source };
  int handlers = sp_exc_top;
  if (!rubyos_survives(rubyos_eval_body, &call)) { sp_exc_top = handlers; sp_raise_stack_overflow(); }
  return call.result;
}

const char *rubyos_guarded_feed(sp_RbVal session, const char *line) {
  struct rubyos_feed_call call = { session, line, "" };
  int handlers = sp_exc_top;
  if (!rubyos_survives(rubyos_feed_body, &call)) { sp_exc_top = handlers; sp_raise_stack_overflow(); }
  return call.reply;
}
