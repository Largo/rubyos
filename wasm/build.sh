#!/bin/sh
# Builds the WebAssembly port: build-wasm/site/ with rubyos.js and rubyos.wasm.
# Needs emcc (Emscripten 4) on PATH or in EMCC, Ruby, and setup.sh run once.
# The same Ruby as build.sh compiles, with wasm/web.c in place of kernel.c.
set -e
cd "$(dirname "$0")/.."
SP=$(cd "${SPINEL:-vendor/spinel}" && pwd)
FX=$SP/fluxpinel
EMCC=${EMCC:-emcc}
B=$PWD/build-wasm
EMFLAGS="-sMEMORY64=1 -sSUPPORT_LONGJMP=wasm -sSHARED_MEMORY=1"
OPT="-O2 -ffp-contract=off -w $EMFLAGS"
INC="-I$SP/lib -I$SP/lib/regexp -I$SP/lib/regexp/shim"
mkdir -p "$B/site"
[ -f "$B/rt.a" ] || EMCC="$EMCC" SPINEL="$SP" wasm/build-rt.sh

# os.rb as a library with one entry, then the same steps as Fluxpinel's `make host`
"$SP/spinel" os.rb -c -o "$B/kernel_rb.c" --force --int-overflow raise \
  --ext-init fx_kernel_init --ext-entry RubyOS.main --ext-class all
tools/xray_passes.sh "$SP" "$B" > "$B/xray.log" 2>&1 & # what Spinel inferred, for the X-ray app (docs/XRAY.md)
XRAY_PASSES=$!
ruby tools/check_array_copies.rb "$B/kernel_rb.c"
sed '/^#include "spinel_rt.h"/q' "$B/kernel_rb.c" | grep '^#define' > "$B/kernel_defines.h" || true
ruby "$FX/tools/entry_gen.rb" RubyOS.main "$B/kernel_rb.h" > "$B/entries.c"
ruby "$FX/tools/ivar_gen.rb" "$B/kernel_rb.c" > "$B/ivars.c"
grep -q sp_user_coerce_hook_lib "$SP/lib/spinel_rt.h" && HOOK=-DFX_HOOK_LIB
grep -q sp_ext_send_kw "$SP/src/codegen.c" && KW=-DFX_EXT_KW
eval $EMCC $OPT -std=gnu11 -DSP_ONE_STRING -DSP_INT_OVERFLOW_MODE_RAISE -DFX_FFI=0 "'-D_IOC_SIZE(n)=(((n)>>16)&0x3fff)'" $HOOK $KW \
  -DFX_EMBED "'-DFX_PACKAGES_DIR=\"/@fluxpinel/packages\"'" "'-DFX_BUILTINS_DIR=\"/@fluxpinel/builtins\"'" \
  "'-DFX_LIB_DIR=\"/@fluxpinel/lib\"'" "'-DFX_VERSION=\"$(cat "$FX/VERSION")\"'" "'-DFX_SPINEL_REV=\"rubyos\"'" \
  "$(ruby "$FX/tools/engine_flags.rb" "$SP")" \
  -DFX_KERNEL=fx_kernel_init "'-DFX_KERNEL_MAIN=\"RubyOS.main\"'" \
  -I"$B" -I"$FX/src" -I"$FX/build" $INC -I"$SP/vendor/prism/include" \
  -include "$FX/src/kernel_prelude.h" -include wasm/stack_guard_names.h -include "$B/kernel_rb.c" \
  -include wasm/stack_guard.c -include "$B/entries.c" -include "$B/ivars.c" \
  "$(cat "$FX/build/off.flags")" -c "$FX/src/main.c" -o "$B/ruby.o"

$EMCC $OPT -c wasm/web.c -o "$B/web.o"
$EMCC $OPT -c wasm/sound.c -o "$B/sound.o"
$EMCC $OPT -c wasm/disk.c -o "$B/disk.o"
$EMCC $OPT -c wasm/net.c -o "$B/net.o"
$EMCC $OPT -c wasm/fiber_jspi.c -o "$B/fiber_jspi.o"
# X-ray's data: the signatures, the C and the size of each function, as one more object
wait $XRAY_PASSES || { cat "$B/xray.log"; exit 1; }
ruby tools/xray_wasm_sizes.rb "$B/ruby.o" > "$B/xray_sizes.txt"
ruby tools/xray.rb WebAssembly "$B/kernel_rb.c" "$B/xray_symbols.json" "$B/xray.rbs" "$B/xray_sizes.txt" "$B/xray_data.c"
$EMCC $OPT -c "$B/xray_data.c" -o "$B/xray.o"
# X-ray's 2D map: the graph index projected to nodes, edges and a layout
ruby tools/graph_map.rb "${GRAPH_BIN:-graphify-out/graph.bin}" "$B/graph_map.c"
$EMCC $OPT -c "$B/graph_map.c" -o "$B/graph_map.o"
# JSPI: a Fiber is a stack the engine suspends (wasm/fiber_jspi.c). The module runs in a worker.
$EMCC -O2 $EMFLAGS "$B/ruby.o" "$B/web.o" "$B/sound.o" "$B/disk.o" "$B/net.o" "$B/fiber_jspi.o" "$B/xray.o" "$B/graph_map.o" "$B/rt.a" -lm \
  -sJSPI -sJSPI_EXPORTS=rubyos_context_enter,rubyos_guarded_enter \
  -sEXPORTED_FUNCTIONS=_main,_rubyos_context_enter,_rubyos_guarded_enter \
  '-sDEFAULT_LIBRARY_FUNCS_TO_INCLUDE=$stackSave,$stackRestore' -sEXPORTED_RUNTIME_METHODS=ENV \
  -sENVIRONMENT=worker -sMODULARIZE -sEXPORT_NAME=createRubyOS \
  -sSTACK_SIZE=8MB -sINITIAL_MEMORY=256MB -sALLOW_MEMORY_GROWTH -sMAXIMUM_MEMORY=2GB \
  -o "$B/site/rubyos.js"
# enough of web/ to try it: python3 -m http.server will not do, the page needs the headers of web/serve.py
cp web/index.html web/native.js web/desktop.js web/instance.js web/driver.js web/kernel-worker.js web/sound.js web/disk.js web/net.js web/style.css web/coi-serviceworker.js "$B/site/"
mkdir -p "$B/site/scenarios"
cp apps/checkers.rb "$B/site/scenarios/checkers.rb"
ls -l "$B/site"
