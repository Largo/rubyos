#!/bin/sh
# Boots RubyOS in this terminal (curses VGA). Quit: Esc 2, then "quit".
cd "$(dirname "$0")"
docker build -q -t rubyos-qemu - < Dockerfile >/dev/null
exec docker run --rm -it -v "$PWD/build:/os:ro" rubyos-qemu qemu-system-x86_64 -m 256 -kernel /os/rubyos.elf -display curses
