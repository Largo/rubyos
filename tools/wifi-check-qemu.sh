#!/bin/sh
# tools/wifi-check-qemu.sh [ncm|ecm|rndis] : boots build/rubyos.elf in QEMU
# (which must be installed) and plugs a pretend Wi-Fi stick (tools/usb_adapter.rb)
# into its USB 3 controller. Without an argument it tries all three
# protocols, at the same time. It checks, by the serial log:
#   - the stick is found while RubyOS runs, and gets an address by DHCP once
#     it has joined its network, some seconds later
#   - the network is lost and comes back: a new address
#   - the stick is pulled out and plugged in again: a new address
# QEMU plays the router at 10.0.2.2 on the other side of the stick.
# The logs go to poc/out/wifi-PROTOCOL.*
cd "$(dirname "$0")/.." || exit 1
mkdir -p poc/out
if [ $# -eq 0 ]; then
  "$0" ncm & ncm=$!
  "$0" ecm & ecm=$!
  "$0" rndis & rndis=$!
  failed=0
  for check in $ncm $ecm $rndis; do wait "$check" || failed=1; done
  exit $failed
fi

protocol=$1
case $protocol in
  ncm) port=47101 ;;
  ecm) port=47102 ;;
  rndis) port=47103 ;;
  *) echo "unknown protocol $protocol" >&2; exit 1 ;;
esac
out=poc/out/wifi-$protocol
rm -f "$out".log "$out".stick "$out".qemu "$out".usb
qemu-system-x86_64 -m 512 -kernel build/rubyos.elf -vga std -display none -monitor none -serial "file:$out.log" \
  -device qemu-xhci -chardev "socket,id=usb,path=$out.usb,server=on,wait=off" -device usb-redir,chardev=usb \
  -netdev user,id=router -netdev hubport,hubid=0,id=port0,netdev=router \
  -netdev "socket,id=stick,listen=127.0.0.1:$port" -netdev hubport,hubid=0,id=port1,netdev=stick 2> "$out.qemu" &
qemu=$!
stick=
trap 'kill $qemu $stick 2>/dev/null' EXIT

# waits up to 60 seconds until the log has a line with TEXT for the COUNTth time
expect() { # COUNT TEXT
  tries=0
  until [ -f "$out.log" ] && [ "$(grep -c "$2" "$out.log")" -ge "$1" ]; do
    tries=$((tries + 1))
    if [ $tries -gt 300 ]; then
      echo "$protocol: FAILED, no \"$2\" ($1)"
      cat "$out.log" "$out.stick" 2>/dev/null
      exit 1
    fi
    sleep 0.2
  done
  echo "$protocol: $2 ($1)"
}
plug_in() { # SECONDS until it joins its network
  ruby tools/usb_adapter.rb "$protocol" "$out.usb" $port "$1" >> "$out.stick" 2>&1 &
  stick=$!
}

expect 1 'first frame'
plug_in 3
expect 1 'net: address'
kill -USR1 $stick
expect 2 'the network is gone' # the first time was before it had joined
kill -USR1 $stick
expect 2 'net: address'
kill $stick
expect 1 'unplugged'
plug_in 0
expect 3 'net: address'
echo "$protocol: passed"
