#!/bin/sh
# Builds QEMU Wasm (https://github.com/ktock/qemu-wasm) for an x86_64 guest
# into OUT (default web/qemu), with the BIOS files from the same source tree.
# Needs Docker; takes about half an hour. The GitHub Pages workflow caches it.
set -e
cd "$(dirname "$0")/.."
REV=0ef7b4e2814b231705d8371dd7997f5b72e70baf
OUT=$(mkdir -p "${1:-web/qemu}" && cd "${1:-web/qemu}" && pwd)
SRC=$(mktemp -d)
git -C "$SRC" init -q
git -C "$SRC" fetch -q --depth 1 https://github.com/ktock/qemu-wasm "$REV"
git -C "$SRC" checkout -q FETCH_HEAD
# zlib.net keeps only the newest zlib; take the pinned one from zlib's GitHub releases
sed -i 's|https://zlib.net/zlib-$ZLIB_VERSION.tar.xz|https://github.com/madler/zlib/releases/download/v$ZLIB_VERSION/zlib-$ZLIB_VERSION.tar.xz|' "$SRC/Dockerfile"
grep -q 'madler/zlib/releases' "$SRC/Dockerfile"
docker build -t rubyos-qemu-wasm-build - < "$SRC/Dockerfile"
# the flags of QEMU Wasm's own x86_64 demo, without its network and file sharing
FLAGS="-O3 -g -Wno-error=unused-command-line-argument -matomics -mbulk-memory -DNDEBUG -DG_DISABLE_ASSERT -D_GNU_SOURCE \
-sASYNCIFY=1 -pthread -sPROXY_TO_PTHREAD=1 -sFORCE_FILESYSTEM -sALLOW_TABLE_GROWTH -sTOTAL_MEMORY=2300MB -sWASM_BIGINT \
-sMALLOC=emmalloc --js-library=/build/node_modules/xterm-pty/emscripten-pty.js -sEXPORT_ES6=1 -sASYNCIFY_IMPORTS=ffi_call_js"
docker run --rm -v "$SRC:/qemu" -v "$OUT:/out" rubyos-qemu-wasm-build sh -c "
  set -e
  emconfigure /qemu/configure --static --target-list=x86_64-softmmu --cpu=wasm32 --cross-prefix= \
    --without-default-features --enable-system --with-coroutine=fiber \
    --extra-cflags='$FLAGS' --extra-cxxflags='$FLAGS' \
    --extra-ldflags='-sEXPORTED_RUNTIME_METHODS=getTempRet0,setTempRet0,addFunction,removeFunction,TTY,FS'
  emmake make -j\$(nproc) qemu-system-x86_64
  cp qemu-system-x86_64 /out/out.js
  cp qemu-system-x86_64.wasm qemu-system-x86_64.worker.js /out/
"
mkdir -p "$OUT/rom"
for f in bios-256k.bin vgabios-stdvga.bin kvmvapic.bin linuxboot_dma.bin multiboot_dma.bin; do
  cp "$SRC/pc-bios/$f" "$OUT/rom/"
done
echo "$REV" > "$OUT/REVISION"
# the build ran as root in the container: clean up there, and hand the output to us
docker run --rm -v "$SRC:/qemu" -v "$OUT:/out" rubyos-qemu-wasm-build \
  sh -c "rm -rf /qemu/* /qemu/.[!.]* && chown -R $(id -u):$(id -g) /out"
rmdir "$SRC"
ls -l "$OUT"
