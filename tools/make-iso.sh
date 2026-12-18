#!/bin/sh
# Makes build/rubyos.iso: an image on which GRUB boots build/rubyos.elf, by
# BIOS and by UEFI, from a CD or written as it is to a USB stick (a hybrid
# image: dd if=build/rubyos.iso of=/dev/sdX bs=4M).
# Needs grub-mkrescue with GRUB's BIOS and UEFI files, xorriso and mtools
# (Debian/Ubuntu: grub-pc-bin, grub-efi-amd64-bin, grub-common, xorriso,
# mtools), and ./build.sh run first.
#
#   qemu-system-x86_64 -m 512 -cdrom build/rubyos.iso -vga std
#   qemu-system-x86_64 -m 512 -cdrom build/rubyos.iso -machine q35 -bios /usr/share/ovmf/OVMF.fd
#
# RUBYOS_GFXPAYLOAD, for tests, makes GRUB set this mode instead of the one
# the kernel asks for (1280x720), for example 1024x768x32.
set -e
cd "$(dirname "$0")/.."
TREE=build/iso
rm -rf "$TREE"
mkdir -p "$TREE/boot/grub"
cp build/rubyos.elf "$TREE/boot/rubyos.elf"
# The kernel asks GRUB for a framebuffer (boot.S): all_video lets GRUB set it
# by UEFI's GOP or by a BIOS's VBE.
# Under a BIOS, GRUB's fallback when 1280x720 is missing is a small mode
# (640x480 in VirtualBox), so it gets a list of the usual larger ones first.
# Under UEFI the fallback keeps the firmware's mode, mostly the screen's own.
cat > "$TREE/boot/grub/grub.cfg" <<CONFIG
set timeout=0
set default=0
insmod all_video
if [ "\$grub_platform" = pc ]; then
  set gfxpayload=1280x720x32,1366x768x32,1280x800x32,1440x900x32,1600x900x32,1280x1024x32,1920x1080x32,1024x768x32,auto
fi
${RUBYOS_GFXPAYLOAD:+set gfxpayload=$RUBYOS_GFXPAYLOAD}
menuentry "RubyOS" {
  multiboot /boot/rubyos.elf
  boot
}
CONFIG
for p in i386-pc x86_64-efi; do
  [ -f "/usr/lib/grub/$p/modinfo.sh" ] || { echo "make-iso.sh: GRUB's $p files are missing (grub-pc-bin, grub-efi-amd64-bin)" >&2; exit 1; }
done
command -v mformat > /dev/null || { echo "make-iso.sh: mtools is missing; without it there is no UEFI boot" >&2; exit 1; }
# grub-mkrescue takes every platform GRUB has files for: here BIOS and UEFI.
# It writes the BIOS boot code, an EFI system partition and a partition
# table that firmware reads from a CD and from a USB stick alike.
# --locales= --themes= --fonts= keep the image small.
grub-mkrescue --locales= --themes= --fonts= -o build/rubyos.iso "$TREE" > build/iso.log 2>&1 || { cat build/iso.log; exit 1; }
rm -rf "$TREE"
ls -l build/rubyos.iso
