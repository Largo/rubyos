#!/bin/sh
# Puts the pages together in OUT (default _site): web/, the WebAssembly
# kernel of wasm/build.sh (index.html), and for pc.html build/rubyos.elf and
# QEMU Wasm from QEMU (default web/qemu, see build-qemu.sh).
set -e
cd "$(dirname "$0")/.."
OUT=${1:-_site}
QEMU=${QEMU:-web/qemu}
rm -rf "$OUT"
mkdir -p "$OUT/qemu" "$OUT/rom" "$OUT/vendor"
cp web/*.html web/*.js web/style.css "$OUT/"
cp build-wasm/site/rubyos.js build-wasm/site/rubyos.wasm "$OUT/"
cp web/vendor/* "$OUT/vendor/"
cp build/rubyos.elf "$OUT/"
cp "$QEMU/out.js" "$QEMU/qemu-system-x86_64.wasm" "$QEMU/qemu-system-x86_64.worker.js" "$OUT/qemu/"
cp "$QEMU"/rom/* "$OUT/rom/"
cp "$QEMU/REVISION" "$OUT/qemu/" 2>/dev/null || true
cp screenshot.png "$OUT/" 2>/dev/null || true
ls -la "$OUT"
