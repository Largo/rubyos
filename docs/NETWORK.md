# The network

RubyOS has a network card driver and a small TCP/IP stack, both in Ruby. It asks for an address
when it boots; after that the Terminal and the Weather app can use the network.

```
ruby> ifconfig
card      RTL8139, 52:54:00:12:34:56
address   10.0.2.15
ruby> ping 10.0.2.2
answer from 10.0.2.2: seq=0 time=10 ms
ruby> host wttr.in
wttr.in has the address 5.9.243.187
ruby> ntp
pool.ntp.org (31.70.84.16) says it is 2026-12-12 13:25:15 UTC
ruby> weather Tokyo
Tokyo: Patchy light drizzle, +16°C
ruby> curl http://example.com/
<!doctype html><html lang=en>...
```

At the `irb` prompt, `fetch("http://wttr.in/Tokyo?format=3")` returns the text of a page.

## The parts

| File | What it does |
|------|--------------|
| `lib/network_card.rb` | What the stack needs from a card (`receive` and `transmit` whole Ethernet frames), and `NetworkCard.find`, which takes the first card there is a driver for |
| `lib/rtl8139.rb` | The driver of the Realtek RTL8139 card, QEMU's for RubyOS. It is polled; it uses no interrupt |
| `lib/e1000.rb` | The driver of the Intel 82540EM (e1000), VirtualBox's "Intel PRO/1000 MT Desktop": rings of descriptors in memory, polled too |
| `lib/net/network.rb` | Ethernet, ARP, IPv4, ICMP and UDP, and the `net` task that polls the card |
| `lib/net/tcp.rb` | A TCP connection from RubyOS to a server: handshake, data in order, resending, closing |
| `lib/net/dhcp.rb` | Asks for an address, the gateway and the DNS server |
| `lib/net/dns.rb` | Looks up the address of a name |
| `lib/net/ping.rb`, `lib/net/ntp.rb`, `lib/net/http.rb` | Ping, the time from a time server, an HTTP GET (redirects and chunked answers included) |
| `lib/net/operation.rb` | What these have in common |
| `apps/terminal_network.rb`, `apps/weather*.rb` | The Terminal's commands and the Weather app |
| `lib/net/capture.rb` | The tap: the newest 256 frames, kept only while somebody watches; the filter |
| `lib/net/dissect.rb`, `lib/net/dissect_detail.rb` | Read a frame: its protocol and a line in words; every header, and the bytes |
| `apps/wire.rb`, `apps/terminal_capture.rb` | The Wire app and the Terminal's `tcpdump` |

Nothing waits: something that takes a while is a `NetOperation`, which gets a `step` whenever
the `net` task polls the card. An app starts one and looks at `done?` in its `tick`:

```ruby
request = HttpRequest.new(RubyOS.net, 'http://wttr.in/Tokyo?format=3')
RubyOS.net.start(request)
# later, in tick:
if request.done?
  request.failed? ? request.error : request.body
end
```

`RubyOS.net.fetch(url)` does the waiting itself, for code that may hold the CPU (the prompt).

## Watching the packets

The **Wire** app lists every Ethernet frame the stack receives or sends while its window is open:
a number, the time (seconds since boot), the direction, the protocol, the two addresses and a line
in words. Open it, then start Weather or press **F6** (one ping to the gateway):

```
1  45.532  out ARP   10.0.2.15    10.0.2.2     Who has 10.0.2.2? Tell 10.0.2.15
2  45.577  in  ARP   10.0.2.2     10.0.2.15    10.0.2.2 is at 52:55:0a:00:02:02
3  45.579  out ICMP  10.0.2.15    10.0.2.2     Ping, sequence 0, 32 bytes
4  45.579  in  ICMP  10.0.2.2     10.0.2.15    Ping answer, sequence 0, 32 bytes
```

A click on a frame (or ↑ ↓) shows it in the lower half: the Ethernet, ARP, IPv4, ICMP, UDP and TCP
headers field by field, DHCP, DNS, NTP and the first lines of HTTP in words, whether each checksum
is correct (Wire adds it up again), and all the bytes in hexadecimal.

| Key | |
|-----|---|
| typing | the filter: `arp ip icmp udp tcp dhcp dns ntp http`, a port (`80` or `port 80`), an address (`10.0.2.2`), `in`, `out`; several words must all fit (`dns in`). The chips under the field type one for you |
| ↑ ↓ PgUp PgDn Home | choose a frame |
| End, Esc | let go of the frame and follow the newest again; Esc once more empties the filter |
| Ctrl+↑ Ctrl+↓, the wheel | scroll the lower half |
| F5 | pause and resume (the tap goes on recording; the list stands still) |
| F6 | ping the gateway once |
| Ctrl+L | empty the list |
| Ctrl+C | copy the chosen frame, headers and bytes, as text |

In the Terminal, `tcpdump` prints the same lines as they happen, and `tcpdump dns` or
`tcpdump tcp 80` only those that fit. The prompt stays usable, so the next command's packets
appear between its output; Ctrl+C or a second `tcpdump` stops it.

```
ruby> tcpdump udp
ruby> ntp
10.059 out DNS   10.0.2.15 → 10.0.2.3  Question: the address of pool.ntp.org?
10.110 in  DNS   10.0.2.3 → 10.0.2.15  Answer: pool.ntp.org is 185.51.192.61 (4 records)
10.111 out NTP   10.0.2.15 → 185.51.192.61  Question: what time is it?
```

How it works: `Network` has a tap, `RubyOS.net.capture` (a `PacketCapture`). A watcher calls
`watch`, takes the frames it has not seen with `after(number)` in its `tick`, and calls `unwatch`
when it closes. While nobody watches, the tap costs one comparison per frame and keeps nothing;
while somebody does, it keeps the newest 256 frames (the Arrays the stack made anyway, not copies)
with a time stamp. `ruby test/capture_test.rb` runs the tap, the filter and the dissector on the
host against a network card that is an Array.

What it does not do:

- It shows only what passed while a Wire window or a `tcpdump` was open, so not the DHCP exchange
  at boot, and of that the newest 256 frames. Nothing is saved; there is no pcap file.
- The time is when the stack took the frame from the card (it polls), to the millisecond; frames
  taken in one poll have almost the same time.
- A frame RubyOS sends is shown as the stack built it: the card pads a short one to 60 bytes on
  the cable. Received frames come without the Ethernet checksum at their end.
- TCP sequence numbers are the real ones, not counted from the start of the connection, and
  segments are not put together: only a segment that starts with an HTTP line is called HTTP.
  DHCP, DNS and NTP are recognized by their port.
- `tcpdump` in the Terminal runs one at a time per window, and its lines are cut by the window's
  width like all Terminal output.
- In the browser these are the frames between RubyOS and the page that plays the router (see
  below), not what leaves your computer; the page's answers have no UDP checksum, and Wire says so.

## In VirtualBox

`tools/virtualbox.sh` gives the VM an Intel PRO/1000 MT Desktop card on NAT. VirtualBox plays the
router at 10.0.2.2, like QEMU, and hands out the host's DNS server. With QEMU, `-device e1000` instead of
`-device rtl8139` uses the same driver.

## In QEMU

`run.sh` gives the machine an RTL8139 card on QEMU's user network
(`-netdev user,id=net -device rtl8139,netdev=net`). QEMU plays the router at 10.0.2.2 and the
DNS server at 10.0.2.3 and passes UDP and TCP on to the host's network. QEMU answers pings to
the router itself; pings to other addresses only get through if the host lets QEMU send them.

## In the browser

A web page cannot put Ethernet frames on a network. So the WebAssembly port has the same card
(`wasm/net.c`, an RTL8139 as far as the driver uses one), and its cable ends in the page:
`web/net.js` reads every frame RubyOS sends and plays the router.

| What RubyOS sends | What the page does |
|-------------------|--------------------|
| ARP, DHCP, a ping of 10.0.2.2 or 10.0.2.3 | answers it |
| A DNS question | passes it, as it is, to a DNS-over-HTTPS server (Cloudflare) and returns the answer |
| An NTP question | answers with the clock of your computer, whichever server was asked |
| A TCP connection to port 80 | ends the connection itself: it reads the HTTP request, makes it again with `fetch` over HTTPS, and sends the answer back down the connection |
| Anything else | no answer, or a reset for other TCP ports |

So in the browser the Ruby stack does all of its work (the page sees real ARP, DHCP, DNS and
TCP packets, with checksums and acknowledgements), but what leaves your computer is the
browser's own HTTPS request. Two things follow:

- Only servers that allow pages of other sites to read them (CORS) answer. wttr.in does;
  most web sites do not, and `curl` then prints the router's explanation (HTTP 502).
- A server sees a browser, not RubyOS. wttr.in sends a browser a web page around its line of
  text; `WeatherReport.line` takes the line out again.

The page in the emulator (`pc.html`) has no network card.

## Limits

- No TLS, so no HTTPS: `curl https://...` says so. (In the browser the page's `fetch` uses
  HTTPS, but RubyOS itself speaks plain HTTP to the router.)
- IPv4 only. No fragments, no IP options, no TCP window scaling or selective acknowledgement.
  RubyOS opens connections; it does not accept any, so it cannot be a server yet.
- An HTTP answer is held in memory whole. Text arrives as UTF-8; the fonts draw `?` for
  characters they do not have.
- The RTL8139 and the e1000 are the only cards, and neither has been tried on a real one.
