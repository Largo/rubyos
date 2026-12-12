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
| `lib/rtl8139.rb` | The driver of the Realtek RTL8139 card: `receive` and `transmit` whole Ethernet frames. It is polled; it uses no interrupt |
| `lib/net/network.rb` | Ethernet, ARP, IPv4, ICMP and UDP, and the `net` task that polls the card |
| `lib/net/tcp.rb` | A TCP connection from RubyOS to a server: handshake, data in order, resending, closing |
| `lib/net/dhcp.rb` | Asks for an address, the gateway and the DNS server |
| `lib/net/dns.rb` | Looks up the address of a name |
| `lib/net/ping.rb`, `lib/net/ntp.rb`, `lib/net/http.rb` | Ping, the time from a time server, an HTTP GET (redirects and chunked answers included) |
| `lib/net/operation.rb` | What these have in common |
| `apps/terminal_network.rb`, `apps/weather*.rb` | The Terminal's commands and the Weather app |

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
- The RTL8139 is the only card. It has not been tried on a real one.
