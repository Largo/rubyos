# HTTPS

`curl https://...`, `fetch('https://...')` and `HttpRequest` speak HTTPS. How depends on where RubyOS runs:

| | On the PC (QEMU, VirtualBox, a real one) | In the browser |
|---|---|---|
| Who speaks TLS | RubyOS, with [Mbed TLS](https://github.com/Mbed-TLS/mbedtls) 4.1 in the kernel | the browser: a page cannot open a TCP connection for RubyOS to speak TLS over |
| Versions | TLS 1.3 and 1.2 | the browser's |
| Who checks the certificate | RubyOS, against the 112 roots in `tls/roots.pem` | the browser |
| Which servers | all | those that let other sites' pages read them (CORS), on port 443 |

`curl -v https://...` also prints the version, the cipher and who signed the certificate (on the PC).

## The parts

| File | What it does |
|------|--------------|
| `lib/net/tls.rb` | `TlsConnection`: a `TcpConnection` with TLS over it, with the same methods |
| `lib/net/http.rb` | Takes `https://` addresses, and says no when an answer was cut off |
| `tls/tls.c` | Mbed TLS between queues of bytes. It never waits: Ruby carries the bytes to and from TCP |
| `tls/random.c` | The randomness for the keys |
| `tls/mbedtls_config.h`, `tls/crypto_config.h` | Which parts of Mbed TLS are compiled: a client, AES-GCM and ChaCha20-Poly1305, X25519 and the NIST curves, RSA and ECDSA signatures |
| `tls/roots.pem`, `tools/roots.rb` | The root certificates, and the script that turns them into C |
| `tls/build.sh` | Compiles all of it into `build/tls.a`. `setup.sh` fetches Mbed TLS, checked by its SHA-256 |

TLS is C and not Ruby on purpose: cryptography has to take the same time whatever the key is, which
Ruby compiled by Spinel cannot promise, and mistakes in it do not show.

## What is checked

- The certificate must be signed, over intermediates, by one of the roots, be valid today, and be for
  the host in the address (a name, a wildcard or an IP address). There is no way to switch this off.
- Signatures with SHA-1 and RSA keys under 2048 bits are refused, and so are TLS 1.1 and older.
- An answer must be complete. If the TCP connection ends without the goodbye of TLS, somebody on the
  way may have cut it: the answer then counts only if its `Content-Length` or its last chunk says
  that nothing is missing.
- A redirect from `https://` to `http://` is refused.

## Randomness

Whoever can guess the keys can read along. `tls/random.c` mixes two sources with SHA-256:

- the processor's generator (RDSEED, RDRAND), where there is one;
- the moments at which interrupts arrive (timer, PS/2 keyboard and mouse), in processor cycles. Each
  counts as one bit at most, and only if the distance to the ones before is irregular.

Without a processor's generator (QEMU's default CPU has none), HTTPS waits until 256 moments were
counted, about three seconds after the start. Those moments are an estimate, as on every system
without a generator: an emulator that runs in lockstep (`qemu -icount`) would make them predictable.

## The clock

Whether a certificate is valid depends on the date, which is the hardware clock's, taken as UTC. If
the clock is wrong (an empty battery), every certificate looks expired or not valid yet, and the error
says so. `ntp` shows how far the clock is off. A clock that keeps local time, as Windows sets it, is
hours off, which matters only for certificates issued or expiring within those hours.

## New roots

The list is Mozilla's, as the Linux package `ca-certificates` has it (version 20261130). Without the
limits Mozilla adds to a few of them, such as "only certificates issued before a date".

```sh
ruby tools/roots.rb --collect /usr/share/ca-certificates/mozilla > tls/roots.pem
```

`RUBYOS_ROOTS=my.pem ./build.sh` builds a kernel that trusts the certificates in that file instead, for
a test server of your own.

## Tests

`ruby test/tls_test.rb` compiles `tls/` for the host and runs the Ruby of `lib/net` against OpenSSL
servers: versions, ciphers and curves, bad certificates of every kind, changed and cut answers, redirects.
`test/browser_smoke.js` fetches an `https://` address in the browser.

In QEMU the kernel fetched pages from OpenSSL servers on the host with TLS 1.3 and 1.2, with and without a
processor's generator, and refused an expired certificate, one for another name and one signed by nobody
it knows. It has not been tried yet with servers on the internet, nor on a real PC.

## Limits

- A certificate that was revoked is not noticed: RubyOS asks neither OCSP nor revocation lists.
- No client certificates, no session tickets (every request makes a new handshake), no HTTP/2.
- The keys are in the kernel's memory, which every program in RubyOS can read.
- The desktop stands still during the cryptography of a handshake: a whole one took about 0.1 s in
  QEMU, which emulated the processor.
- Only GET requests, as before.
