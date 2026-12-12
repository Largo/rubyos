/* Before the kernel's C in the translation unit: its calls into the
   interpreter go through the guards of wasm/stack_guard.c. */
#define fx_api_eval rubyos_guarded_eval
#define fx_api_feed rubyos_guarded_feed
#define fx_api_call rubyos_guarded_call
