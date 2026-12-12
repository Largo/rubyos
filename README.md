# RubyOS

A small x86-64 operating system written in Ruby, with a graphical desktop. The kernel is compiled
ahead of time by [Spinel](https://github.com/matz/spinel), and
[Fluxpinel](https://github.com/matz/spinel/tree/master/fluxpinel), HASUMI Hitoshi's Ruby interpreter
on Spinel's runtime, runs Ruby typed or written while the system runs. It boots in QEMU with no
Linux underneath.

![RubyOS running in QEMU: Code, Files and Music](screenshot.png)

This is an experiment to find out how far it can go, not a system to use for real work.

**Try it in the browser: https://largo.github.io/rubyos/** (how: see [In the browser](#in-the-browser)).

## The desktop

Everything on the screen is drawn by Ruby, pixel by pixel: the wallpaper, anti-aliased text in
DejaVu fonts, windows with shadows and rounded corners, a frosted taskbar, the start menu and the
mouse pointer. Double-click an icon or use the start menu.

| App | What it does |
|-----|--------------|
| Terminal | A shell with history (↑ ↓), line editing, Tab completion and scrollback; `help` explains each command, `run FILE` runs a Ruby file, `irb` is a prompt on the running kernel; `ping`, `host`, `curl`, `weather` and `ntp` use the network |
| Code | A Ruby editor: syntax highlighting (also across lines: heredocs, `=begin`, open strings), auto-indent, brackets that close and show their partner, find (Ctrl+F), go to line (Ctrl+G), undo and redo. **F5** runs the file with Fluxpinel and shows the output, the result or the error |
| Files | Lists, previews, sorts, renames, duplicates and deletes files; `.rb` files open in Code, `.paint` files in Paint |
| Music | A player for eight public-domain tunes in two to four voices, played by a synthesizer and an AC97 sound card driver, both in Ruby; repeat and shuffle |
| Calculator | With operator precedence, parentheses and percent as on a pocket calculator (200 + 10 % = 220), by its own parser; a history of results to use again |
| System Monitor | Memory, a CPU-busy estimate, tasks with their CPU share (and End task), PCI devices and the kernel log |
| Clock | An analog clock, a calendar, a stopwatch, a timer with presets and an alarm |
| Paint | Brush, line, rectangle, ellipse, text, flood fill, eraser, undo, a color mixer; saves to Files |
| Notes | Sticky notes: a list with search on the left, the note on the right; saved by itself as `note-N` files |
| Gem Miner | A game: dig out the rock without striking a hidden ruby. Three sizes, mouse or keyboard, best times |
| Ruby Run | A game: a string of rubies that grows with every gem it picks up and must not run into itself or the wall |
| Weather | The weather of a place, fetched from wttr.in over RubyOS's own network card driver and TCP/IP stack, with pictures drawn in Ruby ([docs/NETWORK.md](docs/NETWORK.md)) |
| Race | One Ruby file, run twice side by side: compiled into the kernel by Spinel, and the same text interpreted by Fluxpinel, with the time of each and how many times faster the compiled code was ([The race](#the-race)) |
| Settings | Five wallpapers, six accent colors, 12 or 24-hour clock with or without seconds, the time zone |
| About | The version, what is Ruby and what is not, memory, credits |

Text copied in one app can be pasted in another (Ctrl+C, Ctrl+X, Ctrl+V): Code, Calculator, Terminal and
every text field share one clipboard.

Windows: drag a title bar to the left or right edge of the screen and the window takes that half,
to the top edge and it fills the screen; drag it away and it has its old size again. The strip at the
right end of the taskbar hides all windows, and shows them again.

| Key | |
|-----|---|
| Alt+Tab | the previous window; keep Alt down and press Tab again to go through all of them (Shift: backwards) |
| Ctrl+W | closes the window |
| the logo key, or Ctrl+Esc | the start menu: arrow keys, a letter, Enter, Esc |
| Ctrl+Alt+D | hides all windows, and shows them again |

**Ctrl+C stops a running program**: one started with F5 in Code, a line at irb, or an irb `spawn`
task that does not yield. The program gets an `Interrupt` (its `ensure` blocks run), Code and the
Terminal show it, and the desktop carries on. A program that runs for more than two seconds puts
a note on the screen saying so. When nothing is running, Ctrl+C copies in Code as before.

Settings keeps its choices in the file `settings` and applies them at boot. A wallpaper other than the
default is painted by a background task, a few milliseconds at a time, so the desktop stays usable while it appears.

## The live prompt

Type `irb` in the Terminal. The compiled kernel and the interpreter are one image with one heap, so
a line you type works on the running kernel's objects:

```ruby
files["note"] = "from irb"           # Files and the shell's `cat note` see it
notify "hello"                       # a toast from the window manager
open_app "Clock"
def cmos(r) = (Port.outb(0x70, r); Port.inb(0x71).to_s(16))   # a driver, written at the prompt
spawn("count") { 3.times { |i| pause 1; puts "tick #{i}" } }  # a task for the compiled scheduler
```

`exit` goes back to the shell. An exception, even from endless recursion, ends the line or the
task and not the system.

## The race

RubyOS has the same Ruby in two forms: the kernel, which Spinel compiled ahead of time, and whatever
Fluxpinel interprets while the system runs. Race puts them side by side. Each scene is one file in
`apps/race/`. Spinel compiles it into the kernel with everything else, and the kernel also carries
the file's text (`apps/race/sources.rb`, written by `tools/race_sources.rb`) and gives it to the
interpreter. The window shows that text under the two pictures.

| Scene | What it measures |
|-------|------------------|
| Mandelbrot | Floating point in a `while` loop: a 192 × 120 picture, a little deeper into the set each time |
| Plasma | Integer arithmetic and Array lookups: four sine waves from a table, through a palette |
| Queens | Method calls and recursion, no picture: the 352 ways to place nine queens on a 9 × 9 board |

Both sides work in slices of a few milliseconds from the app's `tick`, so the desktop keeps
repainting and the other windows stay usable. Only the scene's own code is timed, with the timer
chip's counter, about a microsecond fine. Handing the pixels to the window is left out on both sides.
The ratio compares the interpreter's newest finished picture with the compiled picture of the same number.

What it showed here, on 2026-12-12, on an 8-core PC that was also running other builds. Each row is one
round read off the window; a second run gave ratios up to a third higher or lower, so take them as rough:

| Scene | Where | Compiled | Interpreted | Ratio |
|-------|-------|----------|-------------|-------|
| Mandelbrot | Browser (headless Chromium) | 1.59 ms | 358 ms | 224× |
| Plasma | Browser | 0.445 ms | 56.1 ms | 126× |
| Queens | Browser | 1.59 ms | 96.5 ms | 60× |
| Mandelbrot | PC kernel in QEMU | 25.5 ms | 3.43 s | 134× |
| Plasma | PC kernel in QEMU | 1.61 ms | 592 ms | 367× |
| Queens | PC kernel in QEMU | 5.87 ms | 687 ms | 117× |

QEMU emulated the processor here (no KVM), which makes everything slower and floating point most of
all, so the PC rows say little about a real PC: Race has not been run on real hardware.

The ratio depends on the scene and on the machine, which is the point of measuring it where it runs.
1, 2 and 3 choose the scene, Space pauses, R restarts, ↑ and ↓ scroll the source.

## What is Ruby and what isn't

About 14,500 lines of Ruby, plus generated font data, and about 270 lines of C and assembly.

| Files | What they do |
|-------|--------------|
| `lib/gfx.rb`, `lib/raster*.rb`, `lib/masks.rb`, `lib/font.rb` | Drawing and text: `Canvas` for the apps, the pixel loops in `Raster` |
| `lib/wm*.rb`, `lib/window.rb`, `lib/damage.rb` | The window manager and compositor |
| `lib/wallpaper.rb`, `lib/frost.rb` | The wallpaper and the frosted glass |
| `lib/wallpapers.rb`, `lib/wallpapers/`, `lib/preferences.rb`, `lib/wm_personal.rb` | The wallpapers of Settings and their painting task, the stored settings, what Settings changes on the desktop |
| `lib/input.rb` | PS/2 keyboard and mouse drivers |
| `lib/ac97.rb`, `lib/synth.rb`, `lib/songs.rb` | Sound card driver, synthesizer, songs |
| `lib/hw.rb`, `lib/sched.rb`, `os.rb` | PCI, the clock, the Fiber scheduler, interrupt controller and timer setup |
| `lib/rtl8139.rb`, `lib/net/` | Network card driver; Ethernet, ARP, IPv4, ICMP, UDP, TCP, DHCP, DNS, NTP and HTTP ([docs/NETWORK.md](docs/NETWORK.md)) |
| `lib/ata.rb`, `lib/rubyfs.rb`, `lib/files.rb` | IDE disk driver, the on-disk format, and the files ([docs/DISK.md](docs/DISK.md)) |
| `apps/` | The apps; `apps/race/` has the scenes of Race, which are also handed to the interpreter as text |
| `kernel.c`, `boot.S` | Multiboot entry, 64-bit mode, demand paging, interrupt entry points, the Linux system calls the runtime makes, port and memory access for Ruby |
| `wasm/` | The WebAssembly port: the machine the drivers see in the browser (screen, clock, sound card, disk, network card), Fibers by JSPI ([below](#in-the-browser)) |

The C and assembly parts have to work before Ruby can allocate any memory. Ruby reaches the
hardware through small functions such as `hw_outb` and `hw_poke32`; drivers are Ruby on top.
[docs/APPS.md](docs/APPS.md) describes how to write an app.

## How it works

Spinel turns the Ruby into C. That C, Fluxpinel and Spinel's unmodified runtime are linked
statically with musl, as for a normal Linux program. The program then runs in ring 0, where the
`syscall` instructions musl makes land in `kernel.c` instead of in Linux.

- Spinel's garbage collector reserves 17 GB of address space and uses only a little of it, so
  `kernel.c` hands out physical pages on first access.
- A stack overflow hits a guard page. `kernel.c` delivers that as the `SIGSEGV` the runtime
  expects, and the runtime raises `SystemStackError`.
- Ctrl+C works through the interpreter's own `trap`. The timer interrupt in `kernel.c` delivers
  `SIGALRM` six times a second (two lines of C); everything else is Ruby: the trap's block asks
  the scheduler (`lib/sched.rb`), which reads the keyboard ahead for Ctrl+C and raises
  `Interrupt` in the program at the interpreter's next safe point.
- The screen is the Bochs/QEMU standard VGA in a 1280 × 720 linear mode. Ruby draws into an
  Integer array and copies the changed rectangles to video memory. What is hidden behind a window
  is not drawn, and the mouse pointer is drawn straight onto the screen, so moving it draws nothing else.

## Build and run

You need git, make, gcc, Ruby, `musl-tools`, and QEMU or Docker.

```sh
./setup.sh    # once: fetches and builds Spinel and Fluxpinel at a fixed commit in vendor/
./build.sh
./run.sh
```

With QEMU installed, `run.sh` opens a window (click into it to capture the mouse, Ctrl+Alt+G
releases it) with sound. Without, it runs QEMU in Docker and serves the screen over VNC on
127.0.0.1:5900, without sound. By hand:

```sh
qemu-system-x86_64 -m 512 -kernel build/rubyos.elf -vga std -audiodev sdl,id=snd -device AC97,audiodev=snd
```

`run.sh` and `drive.sh` attach `build/disk.img`, a 16 MB disk that they create blank and RubyOS
formats on first boot; your files stay on it. By hand, add `-drive file=build/disk.img,format=raw,if=ide`.
`RUBYOS_DISK=none ./run.sh` boots without one. `tools/rubyfs.rb build/disk.img ls` lists the files
from the host (also `cat`, `put`, `rm`).

QEMU emulates the CPU unless you add `-accel kvm` on Linux, which is much faster. Emulated, the
desktop takes from half a minute to a minute to appear.

`drive.sh` boots, clicks, types and saves screenshots, for testing:

```sh
docker build -t rubyos-qemu - < Dockerfile
docker run --rm -e BOOT_WAIT=40 -v "$PWD:/os" rubyos-qemu sh /os/drive.sh shot "!dclick 66 138" "!sendkey f5"
```

`patches/` has a small fix for Fluxpinel's single-threaded build (`THREADS=0`). It is merged upstream
([matz/spinel#14615](https://github.com/matz/spinel/pull/14615)), after the commit that `setup.sh` uses.

## In the browser

Two ways, both at [largo.github.io/rubyos](https://largo.github.io/rubyos/).

### Compiled to WebAssembly

[wasm/](wasm/) is a second port of RubyOS: the same `os.rb`, `lib/` and `apps/`, compiled by Spinel to C
and by Emscripten to WebAssembly instead of x86-64. Nothing is emulated, so the desktop is there about a
second after the download, and apps open at once.

`wasm/web.c` takes the place of `kernel.c` and `boot.S`. It is the machine the Ruby drivers talk to: a
screen in memory, the hardware clock, the timer chip, a sound card, a hard disk, a network card, and "nothing there" for
every other I/O port.

| What a kernel needs | On the PC | In the browser |
|---------------------|-----------|----------------|
| Fibers (every task is one) | Spinel switches stacks in assembly | each Fiber is a stack the engine suspends, by JSPI (`wasm/fiber_jspi.c`) |
| 64-bit Integers (pixels are 0xAARRGGBB) | x86-64 | 64-bit WebAssembly memory |
| Waiting for the next interrupt | `hlt` | the kernel runs in a worker and sleeps with `Atomics.wait` |
| Screen and input | the VGA card, PS/2 | the page shares the worker's memory, draws from it and writes events into HostLink's ring |
| Sound | QEMU's AC97 card | `wasm/sound.c` is an AC97 card as far as `lib/ac97.rb` uses one; the page plays its buffers with WebAudio (`web/sound.js`) |
| Files | an IDE disk (`build/disk.img`) | `wasm/disk.c` is an IDE disk as far as `lib/ata.rb` uses one; the page keeps its sectors in the browser's storage (`web/disk.js`) |
| Network | QEMU's RTL8139 card and its user network | `wasm/net.c` is an RTL8139 card as far as `lib/rtl8139.rb` uses one; the page is the router at the other end of the cable (`web/net.js`): it answers ARP, DHCP and pings, passes DNS on, and makes the HTTP requests again with `fetch` |
| Ctrl+C for a running program | the timer interrupt | the page sets a flag in the shared memory six times a second |
| Deep recursion | a guard page, then SystemStackError | the interpreter runs on a JSPI stack of its own, whose overflow the caller survives |

Under the screen, "Paste from my clipboard" puts your clipboard's text into RubyOS's clipboard and
pastes it into the app in front, and "Full screen" does what it says. What you copy in a RubyOS app
(Ctrl+C in Code, Notes, Calculator or a text field) goes to your computer's clipboard too. A touch screen
works as the mouse.
The page address takes `?disk=new` to start over with a blank disk.

It needs a browser with JSPI and 64-bit memory (Chrome 137 or later; other browsers as they get both).
`wasm/build.sh` builds it with Emscripten 4; then `python3 web/serve.py build-wasm/site 8000`.

### The PC kernel in an emulator

`pc.html` runs the x86-64 kernel itself in [QEMU Wasm](https://github.com/ktock/qemu-wasm), QEMU compiled
to WebAssembly. Every x86 instruction is translated inside the browser, so it is many times slower: the
desktop takes about half a minute to appear.

QEMU Wasm has no display, so the page reads the screen straight from the emulated machine's video
memory. It finds it by a marker that `lib/host_link.rb` writes after the visible screen. Keys and the
mouse go the other way through a ring buffer in the same place, which the window manager polls; QEMU's
monitor and serial port proved slow to pass input on in WebAssembly. Sound and the network are off.

The `Pages` GitHub workflow builds both, QEMU Wasm (`web/build-qemu.sh`, cached) included, puts the
pages together (`web/assemble.sh`), boots the WebAssembly port in a headless browser
(`test/browser_smoke.js`), and publishes them. The pages need the headers
`Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp`, which
`web/serve.py` sends. On GitHub Pages, which can't set headers, `coi-serviceworker.js` adds them.

## Limits

- Everything runs in ring 0, with no protection between tasks.
- Multitasking is cooperative: a task that never calls `Fiber.yield` freezes the others. While
  an interpreted program runs (F5 in Code, irb) the desktop does not repaint and the pointer does
  not move; Ctrl+C stops the program, and keys typed meanwhile arrive afterwards. Compiled code
  that loops forever (an app's `tick`, a `sched.spawn` block) cannot be stopped. A program that
  rescues `Interrupt` (or `Exception`) inside its loop needs one Ctrl+C per rescue.
- Integers are 64-bit: the kernel is compiled to raise on overflow, and that applies at the prompt
  too (`2 ** 100` raises `RangeError`).
- Ruby libraries that need C, such as `set`, `json` and `date`, do not load at the prompt, because
  this build of Fluxpinel has no FFI.
- You cannot replace a compiled method from the prompt: compiled code calls it directly.
- Windows are drawn whole while they are dragged or resized: under CPU emulation that is some
  tens of milliseconds a step for a large window. A full-screen redraw takes about 0.1 s.
- Files are kept on the first IDE disk (`build/disk.img`), in RubyOS's own format; all of them
  are held in memory too. No directories, at most 128 files and 64 MB. A change reaches the disk
  a moment after it is made: `reboot` and Restart wait for that, switching QEMU off does not.
  Without a disk, files are lost on reboot. In the browser the disk is kept in that browser's storage
  for the page: another browser, a private window or cleared site data starts with a blank one, and
  two tabs open at once overwrite each other's disk. More in [docs/DISK.md](docs/DISK.md).
- The network speaks plain HTTP only: there is no TLS, so no HTTPS. It is IPv4 only, opens
  connections but accepts none, and its one card (RTL8139) was only tried in QEMU. In the browser
  the page makes the HTTP requests for RubyOS, so only servers that allow other sites' pages to read
  them (CORS) answer, and `ntp` gets the time of your own computer. More in
  [docs/NETWORK.md](docs/NETWORK.md).
- Race compares Spinel with Fluxpinel only: there is no CRuby in RubyOS to race against. Its interpreted
  side includes the few microseconds it takes to hand each slice to the interpreter. The compiled side
  makes at most one picture per frame of the desktop, however fast it is; the time shown is that of the
  picture itself. The source under the pictures cannot be edited there. While Race is open and not
  paused it uses up to about 30 ms of every frame, so the rest of the desktop is slower.
- The timer and the alarm show a notification and make no sound.
- The volume slider sets the AC97 master volume register with a curve tuned for QEMU, which scales
  the sound linearly; a real codec takes 1.5 dB per step and will sound quieter at the low end.
- System Monitor's CPU share per task counts 10 ms timer ticks, so short steps are under-counted, and
  all windows are one task (`desktop`).
- Code's bracket matching and auto-closing do not know strings from code, and its highlighter follows
  heredocs, `=begin` and open quotes across lines but not `%w[...]`, `%q(...)` or multi-line regexps.
- Settings has no light theme: the apps take their colors from constants in `Theme`. The accent color reaches
  the window manager, buttons and the new apps; the older apps keep ruby red in places.
- The hardware clock is taken as UTC and the time zone is a fixed offset, without daylight saving time.
- In the browser's WebAssembly port, interpreted Ruby can nest about 600 calls deep before SystemStackError,
  and compiled code that recurses without end stops the kernel: reload the page.
- It has only been run in QEMU and in the browser, not on a real machine.

## License

MIT. The DejaVu fonts in `lib/font_data.rb` are under their own license, in `fonts/LICENSE-DejaVu`.
