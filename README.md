# RubyOS

A small x86-64 operating system written in Ruby. It is compiled ahead of time by
[Spinel](https://github.com/matz/spinel) and boots in QEMU with no Linux underneath.

![RubyOS running in QEMU](screenshot.png)

This is an experiment to find out whether it can be done, not a system to use for real work.

## What is Ruby and what isn't

| File | Lines | What it does |
|------|------:|--------------|
| `os.rb` | ~300 | VGA text driver, PS/2 keyboard driver, CMOS clock, PCI scan, interrupt controller and timer setup, Fiber scheduler, in-memory files, shell |
| `kernel.c` | ~120 | Demand paging, fault and interrupt entry points, about 20 Linux system calls, port and memory access for Ruby |
| `boot.S` | ~90 | Multiboot entry, switch to 64-bit mode, `syscall` entry |

The C and assembly parts have to work before Ruby can allocate any memory.

## How it works

Spinel turns `os.rb` into C. That C and Spinel's unmodified runtime are linked statically with
musl, as for a normal Linux program. The program then runs in ring 0, where the `syscall`
instructions musl makes land in `kernel.c` instead of in Linux.

Spinel's garbage collector reserves 17 GB of address space and uses only a little of it, so
`kernel.c` hands out physical pages on first access.

## Build and run

You need `musl-tools`, Docker (for QEMU) and a built Spinel checkout. It was developed with
Spinel `004399ca6`; other revisions may need changes.

```sh
SPINEL=/path/to/spinel ./build.sh
./run.sh
```

To quit, press Esc then 2, and type `quit`.

With your own QEMU:

```sh
qemu-system-x86_64 -m 256 -kernel build/rubyos.elf
```

`drive.sh` types commands into the shell and saves a screenshot, for testing:

```sh
docker run --rm -v "$PWD:/os" rubyos-qemu sh /os/drive.sh shot "ps" "mem"   # writes shot.ppm
```

## Shell commands

`help ps kill spawn mem lspci date ls cat write grep fib churn raise clear reboot`

- `spawn` starts a background task that looks for primes.
- `churn` allocates 765 MB in total, which only works if the garbage collector does.
- `raise` raises an exception in ring 0 and rescues it.

## Limits

- Everything runs in ring 0, with no protection between tasks.
- Multitasking is cooperative: a task that never calls `Fiber.yield` freezes the others.
- Files live in memory and are lost on reboot. There is no disk or network driver.
- It has only been run in QEMU, not on a real machine.

## License

MIT
