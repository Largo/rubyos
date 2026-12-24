#!/bin/sh
# Fetches and builds Spinel (with Fluxpinel, which lives in its repository) in
# vendor/spinel, and the C files that Fluxpinel's own build generates.
set -e
cd "$(dirname "$0")"
REV=ed262c0091b7e8e075fe81fa404194f46df0343f
mkdir -p vendor/spinel
cd vendor/spinel
if [ ! -d .git ]; then
  git init -q
  git fetch -q --depth 1 https://github.com/matz/spinel $REV
  git checkout -q FETCH_HEAD
  git apply ../../patches/*.patch
fi
make deps
make -j"$(nproc)"
cd fluxpinel
make FFI=0 THREADS=0 EMBED=1 build/bop_gen_out.c build/prelude.inc build/responds.inc build/gem_dirs.h build/off.flags build/embed.inc

# Mbed TLS, for HTTPS on the PC (tls/)
cd ../../..
MBEDTLS=4.1.2
SHA256=392215e5e4846df04e2f4c4516079303bd73edde837d8f3e68fb4d4d7ddf0126
if [ "$(cat vendor/mbedtls/.version 2>/dev/null)" != $MBEDTLS ]; then
  archive=vendor/mbedtls-$MBEDTLS.tar.bz2
  curl -fsSL -o "$archive" "https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-$MBEDTLS/mbedtls-$MBEDTLS.tar.bz2"
  echo "$SHA256  $archive" | sha256sum -c -
  rm -rf vendor/mbedtls
  mkdir vendor/mbedtls
  tar xjf "$archive" -C vendor/mbedtls --strip-components=1
  rm "$archive"
  echo $MBEDTLS > vendor/mbedtls/.version
fi
