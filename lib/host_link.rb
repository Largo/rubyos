# A mailbox in video memory, after the visible screen, for a host that can
# read and write the emulated machine's video memory: the browser page around
# QEMU (web/). The page finds the screen by the marker, shows boot progress by
# the stage, and writes keyboard and mouse events into a ring that the window
# manager polls. This bypasses QEMU's devices, which are slow to pass input on
# when QEMU itself runs in WebAssembly.
#
# Layout, in 32-bit words from the end of the screen:
#   0 SIGNATURE   1 its complement   2 width   3 height   4 stage
#   5 events written (by the host)   6 events read (by us)
#   16.. the ring: SLOTS events of two words
# A key event is KEY << 24 | scancode (set 1), then 0. A mouse event is
# MOUSE << 24 | buttons << 16 | (wheel + 128) << 8 | clicks, then x << 16 | y;
# clicks is the host's count for a press (2: double click), 0 otherwise.
# A clipboard event is CLIPBOARD << 24 | count << 16 | two bytes, then four
# more: count bytes of text for the clipboard (lib/clipboard.rb), first byte
# highest. A count of 0 empties the clipboard, so a text arrives as one empty
# event and then its bytes, six at a time.
class HostLink
  SIGNATURE = 0x52624F53
  SLOTS = 256
  RING = 16 * 4
  SIZE = RING + (SLOTS * 8)
  BOOTING = 1
  DESKTOP_UP = 2
  KEY = 1
  MOUSE = 2
  CLIPBOARD = 3

  def initialize(lfb, width, height)
    @base = lfb + (width * height * 4)
    [SIGNATURE, SIGNATURE ^ 0xFFFFFFFF, width, height, BOOTING, 0, 0].each_with_index do |value, index|
      HW.hw_poke32(@base + (index * 4), value)
    end
  end

  def stage=(value)
    HW.hw_poke32(@base + 16, value)
  end

  # hands the events the host wrote since the last poll to the drivers
  def poll(keyboard, mouse)
    written = HW.hw_peek32(@base + 20)
    read = HW.hw_peek32(@base + 24)
    return if read == written

    while read != written
      slot = @base + RING + ((read % SLOTS) * 8)
      deliver(HW.hw_peek32(slot), HW.hw_peek32(slot + 4), keyboard, mouse)
      read = (read + 1) & 0xFFFFFFFF
    end
    HW.hw_poke32(@base + 24, read)
  end

  def deliver(head, data, keyboard, mouse)
    case head >> 24
    when KEY then keyboard.feed(head & 0xFF)
    when MOUSE
      mouse.move_to(data >> 16, data & 0xFFFF, (head >> 16) & 7, ((head >> 8) & 0xFF) - 128, head & 0xFF)
    when CLIPBOARD then receive_clipboard((head >> 16) & 0xFF, ((head & 0xFFFF) << 32) | data)
    end
  end

  # count bytes of the host's clipboard, the first in the highest of the six bytes
  def receive_clipboard(count, six_bytes)
    return Clipboard.text = +'' if count == 0

    count.times do |index|
      Clipboard.text << ((six_bytes >> (40 - (index * 8))) & 0xFF).chr
    end
  end
end
