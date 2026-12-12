# RubyOS

A small x86-64 operating system written in Ruby, with a graphical desktop. The kernel is compiled
ahead of time by [Spinel](https://github.com/matz/spinel), and
[Fluxpinel](https://github.com/matz/spinel/tree/master/fluxpinel), HASUMI Hitoshi's Ruby interpreter
on Spinel's runtime, runs Ruby typed or written while the system runs. It boots in QEMU with no
Linux underneath.

![RubyOS running in QEMU: Code, Files and Music](screenshot.png)

This is an experiment to find out how far it can go, not a system to use for real work.

**Try it in the browser: https://largo.github.io/rubyos/** (slow: see [In the browser](#in-the-browser)).

## The desktop

Everything on the screen is drawn by Ruby, pixel by pixel: the wallpaper, anti-aliased text in
DejaVu fonts, windows with shadows and rounded corners, a frosted taskbar, the start menu and the
mouse pointer. Double-click an icon or use the start menu.

| App | What it does |
|-----|--------------|
| Terminal | A shell (`help` lists the commands) and `irb` on the running kernel |
| Code | A Ruby editor with syntax highlighting, auto-indent, undo and a clipboard. **F5** runs the file with Fluxpinel and shows the output, the result or the error |
| Files | Lists, opens, renames and deletes files; `.rb` files open in Code |
| Music | A player for five public-domain tunes, played by a synthesizer and an AC97 sound card driver, both in Ruby |
| Calculator | With operator precedence and parentheses, by its own parser |
| System Monitor | Memory, a CPU-busy estimate, tasks (with End task) and PCI devices |
| Clock | An analog clock, a calendar, a stopwatch and a timer |
| Paint | Brush, line, rectangle, ellipse, flood fill, eraser, undo; saves to Files |
| Notes | Sticky notes: a list with search on the left, the note on the right; saved by itself as `note-N` files |
| Gem Miner | A game: dig out the rock without striking a hidden ruby. Three sizes, mouse or keyboard, best times |
| Ruby Run | A game: a string of rubies that grows with every gem it picks up and must not run into itself or the wall |
| Settings | Five wallpapers, six accent colors, 12 or 24-hour clock with or without seconds, the time zone |
| About | The version, what is Ruby and what is not, memory, credits |

Keys for the window manager: Alt+Tab switches windows and Ctrl+W closes one.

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

## What is Ruby and what isn't

About 7,300 lines of Ruby, plus generated font data, and about 270 lines of C and assembly.

| Files | What they do |
|-------|--------------|
| `lib/gfx.rb`, `lib/wm.rb`, `lib/wallpaper.rb` | Drawing, text, the window manager and the wallpaper |
| `lib/wallpapers.rb`, `lib/wallpapers/`, `lib/preferences.rb`, `lib/wm_personal.rb` | The wallpapers of Settings and their painting task, the stored settings, what Settings changes on the desktop |
| `lib/input.rb` | PS/2 keyboard and mouse drivers |
| `lib/ac97.rb`, `lib/synth.rb`, `lib/songs.rb` | Sound card driver, synthesizer, songs |
| `lib/hw.rb`, `lib/sched.rb`, `os.rb` | PCI, the clock, the Fiber scheduler, in-memory files, interrupt controller and timer setup |
| `apps/` | The apps |
| `kernel.c`, `boot.S` | Multiboot entry, 64-bit mode, demand paging, interrupt entry points, the Linux system calls the runtime makes, port and memory access for Ruby |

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
- The screen is the Bochs/QEMU standard VGA in a 1280 × 720 linear mode. Ruby draws into an
  Integer array and copies the changed rectangles to video memory.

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

[web/](web/) runs the same kernel in [QEMU Wasm](https://github.com/ktock/qemu-wasm), QEMU compiled to
WebAssembly. Every x86 instruction is translated inside the browser, so it is many times slower than
QEMU on a PC: the desktop takes one to three minutes to appear.

QEMU Wasm has no display, so the page reads the screen straight from the emulated machine's video
memory. It finds it by a marker that `lib/host_link.rb` writes after the visible screen. Keys and the
mouse go the other way through a ring buffer in the same place, which the window manager polls; QEMU's
monitor and serial port proved slow to pass input on in WebAssembly. Sound is off.

The `Pages` GitHub workflow builds QEMU Wasm (`web/build-qemu.sh`, cached), the kernel, and the page
(`web/assemble.sh`), and publishes it. Locally, after `web/build-qemu.sh`, serve the output of
`web/assemble.sh` with the headers `Cross-Origin-Opener-Policy: same-origin` and
`Cross-Origin-Embedder-Policy: require-corp`. On GitHub Pages, which can't set headers,
`coi-serviceworker.js` adds them.

## Limits

- Everything runs in ring 0, with no protection between tasks.
- Multitasking is cooperative: a task that never calls `Fiber.yield` freezes the others. That
  includes an endless loop run with F5 in Code.
- Integers are 64-bit: the kernel is compiled to raise on overflow, and that applies at the prompt
  too (`2 ** 100` raises `RangeError`).
- Ruby libraries that need C, such as `set`, `json` and `date`, do not load at the prompt, because
  this build of Fluxpinel has no FFI.
- You cannot replace a compiled method from the prompt: compiled code calls it directly.
- Files live in memory and are lost on reboot. There is no disk or network driver.
- Settings has no light theme: the apps take their colors from constants in `Theme`. The accent color reaches
  the window manager, buttons and the new apps; the older apps keep ruby red in places.
- The hardware clock is taken as UTC and the time zone is a fixed offset, without daylight saving time.
- It has only been run in QEMU, not on a real machine.

## License

MIT. The DejaVu fonts in `lib/font_data.rb` are under their own license, in `fonts/LICENSE-DejaVu`.
