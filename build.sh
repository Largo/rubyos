#!/bin/sh
# Builds build/rubyos.elf (multiboot 1). Needs musl-tools and a built Spinel tree:
#   SPINEL=/path/to/spinel ./build.sh     (default: ../spinel)
set -e
cd "$(dirname "$0")"
SP=$(cd "${SPINEL:-../spinel}" && pwd)
CC=x86_64-linux-musl-gcc
OPT="-O2 -fno-pie -ffunction-sections -fdata-sections -ffp-contract=off -DSP_INT_OVERFLOW_MODE_RAISE -w"
INC="-I$SP/lib -I$SP/lib/regexp -I$SP/lib/regexp/shim"
mkdir -p build/rt
if [ ! -f build/rt.a ]; then # Spinel's runtime, unmodified, against musl
  for o in $(ar t "$SP/lib/libspinel_rt.a"); do
    b=${o%.o}; f=$SP/lib/$b.c; [ -f "$f" ] || f=$SP/lib/regexp/$b.c
    $CC $OPT $INC -c "$f" -o build/rt/$o
  done
  ar rcs build/rt.a build/rt/*.o
fi
"$SP/spinel" os.rb -S > build/os.c
$CC $OPT $INC -c build/os.c -o build/os.o
$CC -O2 -fno-pie -fno-stack-protector -fcf-protection=none -mgeneral-regs-only -fno-tree-loop-distribute-patterns -c kernel.c -o build/kernel.o
$CC -c boot.S -o build/boot.o
$CC -static -no-pie -Wl,-T,kernel.ld -Wl,--gc-sections -Wl,--build-id=none -Wl,-z,max-page-size=4096 \
  build/boot.o build/kernel.o build/os.o build/rt.a -lm -o build/rubyos64.elf
objcopy -O elf32-i386 build/rubyos64.elf build/rubyos.elf # QEMU's -kernel wants a 32-bit container
ls -l build/rubyos.elf
