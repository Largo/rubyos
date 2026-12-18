#!/bin/sh
# Makes a VirtualBox VM "RubyOS" that boots build/rubyos.iso (or the CD image
# given), with the hardware RubyOS has drivers for, and starts it:
#
#   tools/virtualbox.sh [rubyos.iso]
#
# - graphics: VMSVGA (VBoxVGA works too)
# - network: Intel PRO/1000 MT Desktop (e1000) on NAT; RubyOS has no driver
#   for the PCnet card VirtualBox picks for "Other" guests
# - disk: 16 MB on an IDE controller, for the files; RubyOS has no SATA driver
# - sound: ICH AC97
# - firmware: BIOS; RUBYOS_VM_FIRMWARE=efi makes a VM that boots by UEFI
#
# Run it again to start the VM once more; the disk keeps the files.
# VBoxManage unregistervm RubyOS --delete removes the VM and its disk.
set -e
iso=$(realpath "${1:-$(dirname "$0")/../build/rubyos.iso}")
vm=${RUBYOS_VM:-RubyOS}
[ -f "$iso" ] || { echo "no CD image at $iso: run tools/make-iso.sh, or download rubyos.iso" >&2; exit 1; }

if ! VBoxManage showvminfo "$vm" >/dev/null 2>&1; then
  VBoxManage createvm --name "$vm" --ostype Other_64 --register >/dev/null
  folder=$(dirname "$(VBoxManage showvminfo "$vm" --machinereadable | sed -n 's/^CfgFile="\(.*\)"$/\1/p')")
  VBoxManage modifyvm "$vm" --memory 512 --vram 32 --graphicscontroller vmsvga --firmware "${RUBYOS_VM_FIRMWARE:-bios}" \
    --ioapic on --mouse ps2 --keyboard ps2 \
    --nic1 nat --nictype1 82540EM \
    --audio-controller ac97 --audio-enabled on --audio-out on \
    --boot1 dvd --boot2 disk --boot3 none --boot4 none
  VBoxManage storagectl "$vm" --name IDE --add ide --controller PIIX4
  VBoxManage createmedium disk --filename "$folder/files.vdi" --size 16 --format VDI >/dev/null
  VBoxManage storageattach "$vm" --storagectl IDE --port 0 --device 0 --type hdd --medium "$folder/files.vdi"
  VBoxManage storageattach "$vm" --storagectl IDE --port 1 --device 0 --type dvddrive --medium "$iso"
  echo "Made the VM $vm"
else
  VBoxManage storageattach "$vm" --storagectl IDE --port 1 --device 0 --type dvddrive --medium "$iso"
fi
VBoxManage startvm "$vm" ${RUBYOS_VM_TYPE:+--type "$RUBYOS_VM_TYPE"}
