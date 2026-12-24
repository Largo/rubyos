# Wi-Fi

RubyOS gets onto a Wi-Fi network through a USB adapter that does the radio, the password and the
encryption itself and looks like a wired network card to the PC. **No real adapter has been tried
yet**: everything here was tested in QEMU, with QEMU's own USB network card and with a pretend stick.

The Wi-Fi chip built into a PC is not driven. Each family of chips needs a driver of its own and firmware
that may not be given away with RubyOS in every case, and RubyOS would have to speak WPA itself. A USB
Wi-Fi stick from a shop has such a chip too, so **it does not work either**.

In the browser and in a virtual machine nothing is needed: RubyOS uses your computer's connection there.

## What works as an adapter

| Adapter | Protocol | What to do |
|---------|----------|------------|
| ESP32-S3 or ESP32-S2 board with its native USB port, Raspberry Pi Pico W or Pico 2 W | NCM | Put [TinyWifiDongle](https://github.com/pschatzmann/TinyWifiDongle) on it once ([below](#a-stick-of-your-own)) |
| An Android phone in your Wi-Fi | RNDIS or NCM | Connect it by USB and switch on "USB tethering"; most phones then share their Wi-Fi connection, some only mobile data |
| A wired USB network card that offers ECM or NCM as a standard | ECM, NCM | Plug it in. Not Wi-Fi, but the same driver |

iPhones share their connection by a protocol of Apple's, which RubyOS does not have.

The PC needs an xHCI (USB 3) controller, as for USB keyboards. The adapter may be in any USB port, also
behind a USB 2 hub, and may be plugged in while RubyOS runs.

## A stick of your own

With the Arduino IDE and the TinyWifiDongle library, this is the whole program:

```cpp
#include "TinyWifiDongle.h"

TinyWifiDongle dongle;

void setup() {
  dongle.begin("name of your Wi-Fi", "its password");
}

void loop() {}
```

- ESP32-S3, ESP32-S2: choose **USB Mode: USB-OTG (TinyUSB)** and use the port marked USB or OTG, not UART.
  The original ESP32 and the C3 and C6 have no such port and do not work.
- Pico W, Pico 2 W: with the arduino-pico core, USB Stack "Pico SDK" (the default).

The name and the password are in the stick, not in RubyOS. The library's `TinyWifiDongleSetup` sets them
from a phone instead of in the program. Its author measured about 600 KB/s on an ESP32-S3 and 250 KB/s
on a Pico 2 W.

## In RubyOS

There is nothing to set. `ifconfig` in the Terminal shows the adapter and its address:

```
card      USB Pretend Wi-Fi stick (NCM), 52:54:00:57:4c:4e
address   10.0.2.15
```

- While a USB adapter is plugged in it is used in place of the PC's own network card. Pull it out and
  RubyOS goes back to that card. One USB adapter is used at a time.
- A stick needs some seconds to join its network, so RubyOS asks for an address again, after 10 seconds
  and then less often, until somebody answers.
- When the adapter says that its network was lost and came back, RubyOS asks for a new address.
- Wi-Fi encrypts only up to your router. What RubyOS sends is plain HTTP, as on a cable.

If it does not work, the kernel log in System Monitor has lines that begin with `usb:` and `net:`:

| Line | What it means |
|------|---------------|
| `usb: port 5: ... (NCM)` | the adapter was found and started |
| `usb: port 5: class ..., not used` | it speaks no protocol RubyOS knows |
| `..., did not start` | it refused a step of the setup |
| `net: ...: the network is gone` | the stick is not in its Wi-Fi network: the name, the password, the distance |
| `net: no DHCP server answered` | no address came; RubyOS asks again |

## How it works

| File | What it does |
|------|--------------|
| `lib/usb/usb_bulk.rb` | Bulk endpoints: the buffers, several transfers under way at once, going on after an error |
| `lib/usb/usb_network.rb` | Finds the network function in a device's descriptors; what the protocols share; ECM (a transfer is a frame) |
| `lib/usb/usb_ncm.rb` | NCM: blocks that hold several frames |
| `lib/usb/usb_rndis.rb` | RNDIS: a header before each frame, and messages for the setup |
| `lib/net/network.rb` | Going over to another card, asking for an address again |

The adapter's own address is used for every frame, because a Wi-Fi network takes frames only from the
address that joined it. Offsets and lengths in what an adapter sends are checked before use.

## Tests

- `ruby test/usb_network_test.rb`: descriptors, blocks and packets, also damaged ones, on the host.
- `tools/wifi-check-qemu.sh`: boots RubyOS in QEMU with a pretend stick (`tools/usb_adapter.rb`) that joins
  its network late, loses it, is pulled out and plugged in again, once for each protocol. The stick checks
  NCM blocks by the rules of TinyUSB, the library in the real ones.
- QEMU's own adapter: `-device qemu-xhci -netdev user,id=n -device usb-net,netdev=n` instead of the RTL8139.
  RubyOS uses its ECM; its RNDIS was tried once with a kernel that preferred it.
