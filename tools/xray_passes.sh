#!/bin/sh
# For the X-ray app: asks Spinel what it inferred about os.rb, in two more
# passes of the compiler (about 20 s each). build.sh and wasm/build.sh start
# this beside the C compiler. Usage: tools/xray_passes.sh SPINEL_DIR BUILD_DIR
set -e
FLAGS="--force --int-overflow raise --ext-init fx_kernel_init --ext-entry RubyOS.main --ext-class all"
"$1/spinel" os.rb --emit-symbol-map -o "$2/xray_symbols.json" $FLAGS
"$1/spinel" os.rb --emit-rbs -o "$2/xray.rbs" $FLAGS
