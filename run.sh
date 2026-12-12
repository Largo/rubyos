#!/bin/sh
# Boots RubyOS. With QEMU installed it opens a window (click into it to
# capture the mouse; Ctrl+Alt+G releases it). Without, it runs QEMU in Docker
# and serves the screen over VNC on 127.0.0.1:5900 (no sound).
cd "$(dirname "$0")"
if command -v qemu-system-x86_64 >/dev/null; then
  exec qemu-system-x86_64 -m 512 -kernel build/rubyos.elf -vga std \
    -audiodev "${RUBYOS_AUDIO:-sdl},id=snd" -device AC97,audiodev=snd -serial stdio
fi
docker build -q -t rubyos-qemu - < Dockerfile >/dev/null
echo "RubyOS: connect a VNC viewer to 127.0.0.1:5900"
exec docker run --rm -it -p 127.0.0.1:5900:5900 -v "$PWD/build:/os:ro" rubyos-qemu \
  qemu-system-x86_64 -m 512 -kernel /os/rubyos.elf -vga std -vnc :0 \
  -audiodev none,id=snd -device AC97,audiodev=snd -serial stdio
