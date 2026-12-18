FROM alpine:3
# virtio-gpu: a graphics card without the Bochs interface, as a PC's (poc/pcboot.sh)
RUN apk add --no-cache qemu-system-x86_64 qemu-ui-curses ovmf qemu-hw-display-virtio-gpu qemu-hw-display-virtio-gpu-pci
