#!/bin/sh
# Boots RubyOS. With QEMU installed it opens a window (click into it to
# capture the mouse; Ctrl+Alt+G releases it). Without, it runs QEMU in Docker
# and serves the screen over VNC on 127.0.0.1:5900 (no sound).
# The files are kept in build/disk.img, a 16 MB disk image made blank when
# missing; RUBYOS_DISK names another image, RUBYOS_DISK=none boots without a disk.
cd "$(dirname "$0")"
disk=${RUBYOS_DISK:-build/disk.img}
if [ "$disk" = none ]; then drive=; else
  [ -f "$disk" ] || dd if=/dev/zero of="$disk" bs=1048576 count=0 seek=16 2>/dev/null
fi
if command -v qemu-system-x86_64 >/dev/null; then
  [ "$disk" = none ] || drive="-drive file=$disk,format=raw,if=ide"
  exec qemu-system-x86_64 -m 512 -kernel build/rubyos.elf -vga std $drive \
    -audiodev "${RUBYOS_AUDIO:-sdl},id=snd" -device AC97,audiodev=snd -netdev user,id=net -device rtl8139,netdev=net -serial stdio
fi
docker build -q -t rubyos-qemu - < Dockerfile >/dev/null
echo "RubyOS: connect a VNC viewer to 127.0.0.1:5900"
if [ "$disk" != none ]; then
  disk=$(cd "$(dirname "$disk")" && pwd)/$(basename "$disk")
  mount="-v $disk:/disk.img"
  drive="-drive file=/disk.img,format=raw,if=ide"
fi
exec docker run --rm -it -p 127.0.0.1:5900:5900 -v "$PWD/build:/os:ro" $mount rubyos-qemu \
  qemu-system-x86_64 -m 512 -kernel /os/rubyos.elf -vga std -vnc :0 $drive \
  -audiodev none,id=snd -device AC97,audiodev=snd -netdev user,id=net -device rtl8139,netdev=net -serial stdio
