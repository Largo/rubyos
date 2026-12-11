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
