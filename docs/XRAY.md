# X-ray: what Spinel made of the kernel

Spinel infers a type for every parameter, return value and instance variable of the whole program,
and writes C from that. The X-ray app shows the result for the kernel that is running: for each
method of RubyOS's own classes

- the **signature** Spinel inferred, with `untyped` in red,
- the bytes of **machine code** the C compiler made of it (x86-64 on the PC, WebAssembly in the browser),
- its **Ruby** source, and
- the **C** Spinel emitted for it, with the Ruby line each C line came from in the margin.

The row "About the class" shows the instance variables with their types.

| Piece | What it is |
|-------|------------|
| `tools/xray_passes.sh` | Two more passes of Spinel over `os.rb`: `--emit-symbol-map` (C function → Ruby method, file and line) and `--emit-rbs` (the signatures). They run beside the C compiler, so the build takes no longer |
| `tools/xray.rb`, `tools/xray_packer.rb` | Put the data together and write it as `build/xray_data.c`: one array of bytes and the function `hw_xray`, which returns its address. Linked into the kernel |
| `lib/xray_pack.rb` | The compression, and the unpacking the kernel does |
| `lib/xray_data.rb` | `XrayData`, `XrayClass`, `XrayMethod`: the kernel's reader. It reads the array with `HW.hw_peek8` |
| `apps/xray.rb`, `apps/xray_listing.rb` | The app |
| `test/xray_test.rb` | Tests on the host's Ruby: `ruby test/xray_test.rb` |

The data is in the kernel image and not on the disk, because the kernel runs without a disk too, and
the disk holds at most 128 files. It adds about 1 MB to the image (13 MB on the PC).

## Keys

Tab, Shift+Tab, ← and → move between the three panes; ↑ ↓ PgUp PgDn Home End choose a class or a
method, or scroll the listing; **S** (or the button at the top right) sorts classes and methods by
the size of their machine code instead of by name and by place in the file. The wheel scrolls the
pane under the pointer. In a window narrower than 520 pixels only the pane with the keyboard shows.

## How to read it

- **untyped** (a red dot in the list of methods): values of more than one type reach that parameter or
  return, so Spinel boxes it and checks the type while the kernel runs. That is by design in places:
  `Canvas` takes any number and hands Integers to `Raster`, and an app's `width` is untyped because
  a window may not be there yet. "N fully typed" at the top counts the methods without any `untyped`;
  it says how much of the kernel is statically typed, not how fast it is. The pixel loops (`Raster`)
  are typed almost throughout.
- **inline**: Spinel marked the C function "always inline" (a small method without a loop). The C
  compiler puts it into its callers, so it has no machine code of its own.
- **—**: the method is not marked inline and still has no code of its own: the C compiler inlined it
  (`initialize` goes into the class's `new`) or dropped it because nothing calls it.
- The size of a method includes what the C compiler split off it (`name.cold`, `name.part.0`) and the
  procs of its blocks. Methods inlined into it count as its code, so a large number can be the sum
  of many small methods.

## Limits

- Only RubyOS's own Ruby is listed: not Spinel's built-in classes (Array, String, `Enumerable`), not
  the runtime, not Fluxpinel. Readers and writers made by `attr_reader` and `attr_accessor` are not
  functions in the C and do not appear.
- The sizes are measured on the object file, before linking. In the WebAssembly port they are bytes of
  WebAssembly before the linker's last optimization pass, so the final numbers differ a little; and they
  are only there when the build finds Emscripten's `emnm` (`EMNM=...` names another one). Without
  it the app shows signatures, Ruby and C, and no sizes.
- The signatures come from a second run of the compiler on the same source, not from the run that
  wrote the kernel's C. Spinel is deterministic, so they agree; nothing checks it.
- The C is shown without its `#line` directives and with long lines broken to the pane. The one
  highlighter colors Ruby and C, so C is colored only roughly, and the second half of a broken
  comment line is not gray.
- A heredoc or `=begin` block inside a method is colored line by line.
- It reads only: a method cannot be changed from here.

## The data

Numbers are 32 bits, low byte first.

| Offset | |
|--------|-|
| 0 | `XRAY` |
| 4 | where the index chunk starts |
| 8 | its packed length |
| 12 … | chunks |

A chunk is text packed as `lib/xray_pack.rb` describes (runs of literal bytes and repeats of
earlier ones, up to 65,535 bytes back). Fields are separated by tabs, rows by newlines.

**The index.** First row: target (`x86-64` or `WebAssembly`), 1 when sizes are known, methods,
fully typed methods, bytes of machine code, lines of C. Then one row per class: name, `class` or
`module`, methods, fully typed methods, bytes of machine code, offset and packed length of its
list chunk, offset and packed length of its body chunk.

**A class's list.** `I` and an instance variable with its type (`@px: Array[Integer]`), or `M` and
a method: name (`self.name` for a class method), signature, bytes of machine code, 1 when marked
inline, file, line of the `def`, first line of the Ruby text (the comment above the `def` belongs
to it), then offset and length of its Ruby and offset and length of its C, both in the unpacked body.

**A class's body.** The Ruby and the C of all its methods, one after the other. Each C line is the
Ruby line number (empty when it is the same as on the line above), a tab, and the code. The body
of a class is unpacked when the first of its methods is opened; the largest is about 250 KB.
