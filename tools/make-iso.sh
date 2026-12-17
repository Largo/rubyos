#!/bin/sh
# Makes build/rubyos.iso: a CD image on which GRUB boots build/rubyos.elf.
# Needs grub-mkrescue with GRUB's BIOS files and xorriso
# (Debian/Ubuntu: grub-pc-bin, grub-common, xorriso), and ./build.sh run first.
#
#   qemu-system-x86_64 -m 512 -cdrom build/rubyos.iso -vga std
set -e
cd "$(dirname "$0")/.."
TREE=build/iso
rm -rf "$TREE"
mkdir -p "$TREE/boot/grub"
cp build/rubyos.elf "$TREE/boot/rubyos.elf"
cat > "$TREE/boot/grub/grub.cfg" <<'CONFIG'
set timeout=0
set default=0
menuentry "RubyOS" {
  multiboot /boot/rubyos.elf
  boot
}
CONFIG
# BIOS only: the kernel starts from the state a BIOS boot loader leaves
grub-mkrescue -d /usr/lib/grub/i386-pc -o build/rubyos.iso "$TREE" > build/iso.log 2>&1 || { cat build/iso.log; exit 1; }
rm -rf "$TREE"
ls -l build/rubyos.iso
