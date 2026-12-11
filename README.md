# RubyOS

A small x86-64 operating system written in Ruby. The kernel is compiled ahead of time by
[Spinel](https://github.com/matz/spinel), and [Fluxpinel](https://github.com/matz/spinel/tree/master/fluxpinel),
HASUMI Hitoshi's Ruby interpreter on Spinel's runtime, gives it a live Ruby prompt. It boots in
QEMU with no Linux underneath.

![RubyOS running in QEMU](screenshot.png)

This is an experiment to find out whether it can be done, not a system to use for real work.

## The live prompt

Type `irb` in the shell. The compiled kernel and the interpreter are one image with one heap, so
a line you type works on the running kernel's objects:

```ruby
files["note"] = "from irb"           # the shell's `cat note` shows it
screen.color = 0x0A                  # the compiled VGA driver
def cmos(r) = (Port.outb(0x70, r); Port.inb(0x71).to_s(16))   # a driver, written at the prompt
spawn("count") { 3.times { |i| pause 1; puts "tick #{i}" } }  # a task for the compiled scheduler
```

`exit` goes back to the shell. An exception, even from endless recursion, ends the line or the
task and not the system.

## What is Ruby and what isn't

| File | Lines | What it does |
|------|------:|--------------|
| `os.rb` | ~430 | VGA text driver, PS/2 keyboard driver, serial log, CMOS clock, PCI scan, interrupt controller and timer setup, Fiber scheduler, in-memory files, shell |
| `kernel.c` | ~160 | Demand paging, fault and interrupt entry points, the Linux system calls the runtime makes, port and memory access for Ruby |
| `boot.S` | ~90 | Multiboot entry, switch to 64-bit mode, `syscall` entry |

The C and assembly parts have to work before Ruby can allocate any memory.

## How it works

Spinel turns `os.rb` into C. That C, Fluxpinel and Spinel's unmodified runtime are linked
statically with musl, as for a normal Linux program. The program then runs in ring 0, where the
`syscall` instructions musl makes land in `kernel.c` instead of in Linux.

- Spinel's garbage collector reserves 17 GB of address space and uses only a little of it, so
  `kernel.c` hands out physical pages on first access.
- A stack overflow hits a guard page. `kernel.c` delivers that as the `SIGSEGV` the runtime
  expects, and the runtime raises `SystemStackError`.

## Build and run

You need git, make, gcc, Ruby, `musl-tools`, and Docker (for QEMU).

```sh
./setup.sh    # once: fetches and builds Spinel and Fluxpinel at a fixed commit in vendor/
./build.sh
./run.sh
```

To quit, press Esc then 2, and type `quit`.

With your own QEMU:

```sh
qemu-system-x86_64 -m 256 -kernel build/rubyos.elf
```

`drive.sh` types commands into the shell and saves a screenshot, for testing:

```sh
docker build -t rubyos-qemu - < Dockerfile
docker run --rm -v "$PWD:/os" rubyos-qemu sh /os/drive.sh shot "ps" "irb" "2 ** 100"   # writes shot.ppm
```

`patches/` has a small fix for Fluxpinel's single-threaded build (`THREADS=0`). It is merged upstream
([matz/spinel#14615](https://github.com/matz/spinel/pull/14615)), after the commit that `setup.sh` uses.

## Shell commands

`help irb ps kill spawn mem lspci date ls cat write grep fib churn raise clear reboot`

- `spawn` starts a background task that looks for primes.
- `churn` allocates 765 MB in total, more than the RAM it is given.
- `raise` raises an exception in ring 0 and rescues it.

## Limits

- Everything runs in ring 0, with no protection between tasks.
- Multitasking is cooperative: a task that never calls `Fiber.yield` freezes the others.
- Ruby libraries that need C, such as `set`, `json` and `date`, do not load at the prompt, because
  this build of Fluxpinel has no FFI. That includes `Set`.
- `irb` is Fluxpinel's simple console, without line editing or history.
- You cannot replace a compiled method from the prompt: compiled code calls it directly.
- Files live in memory and are lost on reboot. There is no disk or network driver.
- It has only been run in QEMU, not on a real machine.

## License

MIT
