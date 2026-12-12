# Writing RubyOS apps

Everything on screen is drawn by Ruby: `lib/gfx.rb` (canvas, fonts, theme),
`lib/wm.rb` (windows, taskbar, start menu), `lib/app.rb` (the app contract).
`Canvas` takes any number and hands Integers to `Raster` (`lib/raster*.rb`),
which has the pixel loops.
Spinel compiles all of it, with `os.rb`, into one C file that becomes the kernel.

## Rules

1. **Ruby first.** Write apps, drivers and file formats in Ruby. Add C to
   `kernel.c` only for a single CPU instruction or a memory access Ruby can't
   express, and keep it to a few lines (see `hw_poke32`, `hw_dma`).
2. **Readable Ruby.** Descriptive names (`cursor_line`, not `cl`), small
   methods, a comment where the why isn't obvious. `rubocop` must report no
   offenses; don't relax `.rubocop.yml` to get there.
3. **Spinel's subset.** No `eval`, `define_method`, `method_missing`,
   `instance_variable_get`, refinements or `ObjectSpace`. Keep a variable to
   one type (Integer *or* nil, not both, in hot code). Integers are 64-bit and
   raise on overflow. Use `while` loops in per-pixel code: a block per pixel
   is fine for 10,000 pixels, too slow for a million.
4. **One app per file** in `apps/`, registered in `apps/registry.rb`
   (`NAMES` and `make`). Each new file is `require_relative`d from
   `os.rb`. Avoid editing the other `lib/` files; if you need a helper there,
   add it, keep it general and mention it in your summary.

## The app contract (`lib/app.rb`)

```ruby
class Notes < App
  def title = 'Notes'          # window title and taskbar label
  def icon_glyph = '✎'          # one or two characters for the desktop icon
  def icon_color = 0xFF3B82F6   # icon tile color, 0xAARRGGBB
  def initial_size = [520, 360] # client area, without the 34 px title bar

  def initialize
    super
    @text = +''
  end

  def draw(canvas)              # repaint everything; canvas is the client area, (0, 0) at its top left
    canvas.clear(Theme::WINDOW)
    canvas.text(16, 16, @text, Theme::TEXT)
  end

  def key(event)                # event.name ('a', 'enter', 'f5', 'up'...), .char, .shift, .ctrl, .alt
    @text << event.char if event.char
    invalidate                  # ask for draw on the next frame
  end
end
```

- `draw(canvas)` runs only after `invalidate`. Window size: `width`, `height`.
- `mouse(event)`: `event.kind` is `down`, `up`, `drag`, `move` or `wheel`;
  `event.x`, `event.y` are client coordinates; `event.clicks` is 2 on a
  double click; `event.wheel` is -1 for up (away from the user) and 1 for down.
  Drags keep coming while the button is held. When the pointer leaves the
  client area, the app gets one last `move` with `x` and `y` both -1: clear
  the hover highlight there (an app that looks up what is under `x`, `y`
  finds nothing and needs no special case).
- `tick` runs every frame (about 30–60 per second under QEMU); for animation, check
  `Port.ticks` (100 per second) and call `invalidate` when something changed.
- `resized(width, height)`, `closed`, `open_file(name)` (when opened with a file).
- `title` may change while the app runs (a file name, a `*` for unsaved): the
  window manager compares it every frame and redraws the title bar and the
  taskbar button, without `invalidate`.
- `write(text)` gets what `puts` prints while `RubyOS.stdout_sink == self`.
- Alt+Tab, Ctrl+W, Ctrl+Alt+D, the logo key and Ctrl+Esc go to the window
  manager, and so does every key while the start menu is open; every other
  key goes to the focused app.

What users expect of every app:

- **Any size.** A window can be made as small as 200 × 120. Lay out from
  `width` and `height`; drop the least important parts when there is no room
  (Files drops the sidebar's labels, then the preview, then the search box)
  and cut text with `UI.text_fit` instead of letting it run over its neighbor.
- **Hover goes away.** A `move` outside your buttons must clear the hover
  state, or a button stays lit. The apps also clear it on a mouse event of
  kind `leave`, for a window manager that sends one when the pointer leaves
  the window.
- **Keys.** Every action needs a key; show the keys in a hint or in `help`.
  Ctrl+C, Ctrl+X and Ctrl+V use `Clipboard`. The control that has the
  keyboard gets the blue ring (`UI::FOCUS`, `UI.focus_ring`).
- **Cheap frames.** Draw what changed: Terminal and Code draw only the
  cursor's line for a blink, Music and Paint keep the parts that stay in a
  backdrop Canvas.

## The system

- `RubyOS.launch('Notes')`, `RubyOS.open_file('Code', 'hello.rb')`
- `RubyOS.wm.notify('Saved')` shows a toast.
- `RubyOS.files`: the files, by name. `[]`, `read`, `[]=`, `names`, `exist?`, `delete`. They are in
  memory, and a change is written to the disk a moment later, if there is one: `persistent?`,
  `storage` (a few words for a status bar), `unsaved?` ([DISK.md](DISK.md)).
- `RubyOS.reboot` saves what is not on the disk yet, then resets the machine.
- `RubyOS.sched.spawn('name') { ... Fiber.yield ... }`: a cooperative task.
  Everything shares one CPU: a long loop in `tick` or in such a task freezes the desktop.
  Only interpreted tasks are preempted (`Program`, below).
- `Clock.hour`, `Clock.minute`, `Clock.year`, `Clock.date` etc. are local time: the hardware
  clock (UTC) plus `Clock.offset` minutes, which Settings sets. `Clock.label` is the time as the
  taskbar shows it (12 or 24 hours, with or without seconds). `Port.ticks` counts 10 ms.
- `Preferences` (`lib/preferences.rb`) holds what Settings stores in the file `settings`
  (`key=value` lines) and applies it at boot.
- `RubyOS.wm.wallpaper = canvas` replaces the desktop background (a Canvas of the screen's size).
  `Wallpapers.choose(name)` paints one of `Wallpapers::NAMES` in a background task. To add a
  wallpaper, subclass `WallpaperDesign` in `lib/wallpapers/` (it paints one row per call, so the
  task can stop after any row) and add it to `Wallpapers::NAMES` and `Wallpapers.design`.
- `Dice.new(seed)` (`lib/dice.rb`): repeatable random numbers, `roll(limit)` and `between(low, high)`.
- Hardware: `Port.inb/outb/inw/outw/inl/outl`, `Port.peek32/poke32(address)`,
  `PCI.find(vendor, device)` → device number or -1, `PCI.bar(device, n)`,
  `PCI.enable(device)` (bus mastering), `HW.hw_dma(bytes)` → physically
  contiguous memory (1 MB in total), `HW.hw_map(phys, bytes)` for MMIO.
  `HW.hw_peek8/poke8/peek16/poke16/peek32/poke32` access memory by address.
- The network ([NETWORK.md](NETWORK.md)): `RubyOS.net.up?`, `RubyOS.net.start(HttpRequest.new(RubyOS.net, url))`,
  then `done?`, `failed?`, `error`, `status` and `body` in `tick`. Plain HTTP only.
- `Fluxpinel.eval(source)` runs Ruby source in the interpreter and returns the
  value; an error in it raises in the caller (rescue `StandardError`). Set
  `RubyOS.stdout_sink = self` first and call `RubyOS.wm.drain_stdout` after it
  to receive the output. The interpreter sees the compiled classes
  (`RubyOS`, `Canvas`, `Port`...).
- `Program.new(name, source, self).start` (`lib/program.rb`) runs a program the user wrote
  as a task of its own: the timer takes the CPU from it every hundredth of a second or two, so
  the desktop and your app go on. Use it for anything that may loop. What the program prints
  reaches your `write(text)` while it runs, whatever `RubyOS.stdout_sink` is. In `tick`, ask
  `program.done?`; then `program.state` is `Program::FINISHED` (`program.value` is the
  inspected result), `STOPPED` (by `program.stop`, which is what Ctrl+C should call: the
  program gets `Interrupt`), `FAILED` (`error_class`, `error_message`) or `KILLED` (its task
  was ended). `program.ticks` is how long it ran. Call `program.stop` in `closed`.
  `IrbLine.new(session, line, self).start` is the same for one line of an irb session
  (`reply`, `session_closed`). Code and the Terminal show both in use.
- `Fluxpinel.run(source)` is the older way: `eval` inside your own step, so the desktop
  stands still until it returns. Ctrl+C stops it, and `Interrupt` (not a `StandardError`) is
  raised in the caller. `Fluxpinel.run_line(session, line)` is the same for an irb session; the
  reply then satisfies `Fluxpinel.stopped?(reply)`. `RubyOS.wm.announce(text)` paints a message at
  once, for code that holds the CPU and so gets no frame.
- In an interpreted task, compiled code that has to wait may call `Fiber.yield` in a loop
  (`RubyOS.sched.in_interpreted_task?` says whether it is in one; `Network#wait_for` does this).

## Drawing (`lib/gfx.rb`)

Colors are `0xAARRGGBB` Integers; alpha below 255 blends. `Gfx.rgb(r, g, b, a = 255)`,
`Gfx.mix(from, to, amount_0_to_255)`, `Gfx.alpha(color, a)`.

| Canvas method | |
|---|---|
| `clear(color)`, `fill(x, y, w, h, color)` | |
| `grad(x, y, w, h, from, to, horizontal: false)` | gradient |
| `rrect(x, y, w, h, radius, color)`, `rrect_line(...)` | rounded rectangle, anti-aliased |
| `circle(cx, cy, radius, color)`, `line(x0, y0, x1, y1, color)`, `tri(x0, y0, x1, y1, x2, y2, color)` | |
| `shadow(x, y, w, h, radius, size, alpha)` | soft drop shadow |
| `text(x, y, str, color, font = Gfx::UI)` → x after the text | `y` is the top of the line |
| `text_w(str, font)`, `font_h(font)`, `text_center(x, y, w, h, str, color, font)` | |
| `button(x, y, w, h, label, hot: false, primary: false)` | standard button |
| `clip(x, y, w, h)`, `noclip` | |
| `draw(src, x, y)`, `draw_alpha(src, x, y)`, `blit(src, dx, dy, sx:, sy:, w:, h:, alpha:, per_pixel:)`, `blit_round(src, dx, dy, radius, which)`, `scale(src, x, y, w, h)` | other canvases; `per_pixel: true` blends by each source pixel's alpha |

Fonts: `Gfx::UI` (14 px), `BOLD`, `MONO` (14 px, fixed width), `SMALL` (12),
`TITLE` (22), `HUGE` (56). Glyphs: ASCII, Latin-1 letters and
`—–‘’“”•…▶◀■●○♪♫✓✕↑↓←→↖↗↘↙☰★☀°±×÷€£¥©⏸⏮⏭⏹⚙⌫▲▼◆█▌│─`; others draw as `?`.
To add glyphs, extend `EXTRA` in `tools/mkfont.py` and regenerate
`lib/font_data.rb`.

Colors from `Theme`: `WINDOW` (app background), `PANEL`, `FIELD`, `BORDER`,
`TEXT`, `DIM`, `FAINT`, `ACCENT` (ruby red), `ACCENT2`, `BLUE`, `GREEN`,
`YELLOW`, `ORANGE`, `SELECTION`. `Theme.accent` is the accent color chosen in Settings
(`Theme::ACCENT` is its default) and `Theme.accent_light` a lighter shade of it. Use them so the apps look like one system:
dark surfaces, 8–10 px rounded corners, 16 px margins, one accent color.

## Shared pieces (`lib/ui.rb`, `lib/clipboard.rb`)

- `Clipboard.text`, `Clipboard.text=`, `Clipboard.empty?`: one text for the whole system.
- `UI.text_fit(canvas, x, y, text, room, color, font)` draws text cut with an
  ellipsis to `room` pixels; `UI.ellipsis` only cuts.
- `UI.wrap(text, columns)` → lines broken at spaces.
- `UI.scrollbar(canvas, x, y, w, h, first, shown, total)`, `UI.inside?(rect, x, y)`,
  `UI.disabled_button(canvas, x, y, w, h, label)`, `UI.mono_w`.
- `TextField.new(text, limit)`: a one-line field with a cursor, Home/End,
  Delete, select-all and the clipboard. Pass keys to `key(event)` (true when it
  used the key) and draw it with `draw(canvas, x, y, w, h, focused:, placeholder:)`.
- `DropList.new(empty_text)`: a list that drops down from a button:
  `open(items, x, y, w, room_h)`, `hover?(x, y)`, `item_at(x, y)`, `draw(canvas, current)`.
- `Serial.lines`: the last 200 lines of the kernel log. `Task#busy_ticks`: the
  10 ms ticks the scheduler counted inside a task's steps.

## Build and test

```sh
SPINEL=/root/workspace/rubyos/vendor/spinel RUBYOS_RT=/root/workspace/rubyos/build/rt.a ./build.sh
docker run --rm -e BOOT_WAIT=30 -v $PWD:/os rubyos-qemu sh /os/drive.sh NAME "!dclick 66 46" "!sleep 3" "~print 1" "!sendkey f5" "!shot NAME-a"
python3 -c "from PIL import Image; Image.open('NAME-a.ppm').save('NAME-a.png')"   # then look at it
```

The build takes about a minute; the desktop is up about 30 s after boot
(QEMU emulates the CPU). `drive.sh` arguments: plain text is typed and Enter
pressed; `~text` is typed without Enter; `!click X Y` / `!dclick X Y` click
at screen coordinates; `!sendkey f5` (or `ctrl-s`, `ret`, `up`...) sends a key;
`!sleep N`; `!shot NAME` saves `NAME.ppm`. The serial log (`Serial.log` and
crashes) goes to `NAME.log`, the sound card's output to `NAME.wav`.
To drag, hold the button with monitor commands: `"!home" "!mouse_move 200 79" "!mouse_button 1"
"!mouse_move 60 40" "!mouse_button 0"`. `!mouse_move 0 0 -1` turns the wheel one step down
(`event.wheel` is 1) and `!mouse_move 0 0 1` one step up. `!sendkey alt-tab 3000` presses Alt,
Tab three seconds later, and lets go after three more: the way to see the window switcher.
Files written in one run are there in the next: the disk is `build/disk.img`. Delete it for a fresh
one, or pass `-e RUBYOS_DISK=/os/build/other.img` or `-e RUBYOS_DISK=none`.
Desktop icons sit in a column at x = 66, y = 46 + 92 × index (7 per column, next column
104 px to the right), in `Apps::NAMES` order;
the start menu lists 9 apps per column;
the start menu button is at (28, 696). The screen is 1280 × 720.
