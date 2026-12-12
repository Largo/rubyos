#!/bin/sh
# Spinel's runtime and prism for WebAssembly, by emcc: build-wasm/rt.a.
# 64-bit memory, so that Integer stays 64 bits wide as on the PC; wasm
# exceptions carry raise/rescue (longjmp), as JSPI cannot suspend through
# the JavaScript frames of Emscripten's older longjmp.
set -e
cd "$(dirname "$0")/.."
EMCC=${EMCC:-emcc}
EMAR=${EMAR:-emar}
SP=$(cd "${SPINEL:-vendor/spinel}" && pwd)
B=$PWD/build-wasm
EMFLAGS="-sMEMORY64=1 -sSUPPORT_LONGJMP=wasm -sSHARED_MEMORY=1"
OPT="-O2 -ffp-contract=off -w $EMFLAGS"
INC="-I$SP/lib -I$SP/lib/regexp -I$SP/lib/regexp/shim"
mkdir -p "$B/rt" "$B/prism" "$B/src"
sed 's|#ifdef __EMSCRIPTEN__\n#define SP_FIBER_STACK_MAP|&|; s|^#define SP_FIBER_STACK_MAP(sz) ((void)(sz), MAP_FAILED)|#define SP_FIBER_STACK_MAP(sz) mmap(NULL, (sz), PROT_READ \| PROT_WRITE, MAP_PRIVATE \| MAP_ANONYMOUS, -1, 0)|' \
  "$SP/lib/sp_fiber.c" > "$B/src/sp_fiber.c.new"
cmp -s "$B/src/sp_fiber.c.new" "$B/src/sp_fiber.c" || mv "$B/src/sp_fiber.c.new" "$B/src/sp_fiber.c"
grep -q 'SP_FIBER_STACK_MAP(sz) mmap(NULL, (sz), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)' "$B/src/sp_fiber.c"
# Signals: nothing interrupts a wasm thread, so the safe points that run pending traps first ask
# the page whether the timer is due (wasm/web.c, rubyos_host_signals). That is Ctrl+C's way in.
sed 's|^void sp_sig_run_pending(void) {$|void rubyos_host_signals(void);\nvoid sp_sig_run_pending(void) {\n  rubyos_host_signals();|' \
  "$SP/lib/sp_cold.c" > "$B/src/sp_cold.c.new"
grep -q 'rubyos_host_signals();' "$B/src/sp_cold.c.new"
cmp -s "$B/src/sp_cold.c.new" "$B/src/sp_cold.c" || mv "$B/src/sp_cold.c.new" "$B/src/sp_cold.c"
for o in $(ar t "$SP/lib/libspinel_rt.a"); do
  b=${o%.o}; f=$SP/lib/$b.c; [ -f "$f" ] || f=$SP/lib/regexp/$b.c
  [ "$b" = sp_fiber ] && f=$B/src/sp_fiber.c
  [ "$b" = sp_cold ] && f=$B/src/sp_cold.c
  [ "$B/rt/$o" -nt "$f" ] || $EMCC $OPT $INC -c "$f" -o "$B/rt/$o" &
  [ $(jobs | wc -l) -ge ${JOBS:-6} ] && wait
done
wait
for f in "$SP"/vendor/prism/src/*.c "$SP"/vendor/prism/src/util/*.c; do
  o=$B/prism/$(basename "$f" .c).o
  [ "$o" -nt "$f" ] || $EMCC $OPT -I"$SP/vendor/prism/include" -I"$SP/vendor/prism/src" -c "$f" -o "$o" &
  [ $(jobs | wc -l) -ge ${JOBS:-6} ] && wait
done
wait
rm -f "$B/rt.a"; $EMAR rcs "$B/rt.a" "$B"/rt/*.o "$B"/prism/*.o
ls -l "$B/rt.a"
