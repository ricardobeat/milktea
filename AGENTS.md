# milktea — agent guide

Five modules. Each has one job.

- **milktea** — Elm-style runtime loop (model/update/view, timers, input)
- **glaze** — styling; builds ANSI-escaped strings
- **xray** — geometry: layout constraints + the cell grid
- **tgp** — kitty-graphics images: glyphs, placeholders, placements
- **milktea_gui** (`gui/`) — runs a model in a window: sokol on Metal, CoreText
  glyphs. All sokol use is in `gui/backend.m`; C3 sees only the flat API bound
  in `gui/backend.c3` (window, GPU) and `gui/types.c3` (draw data, fonts).
  Check it with `MILKTEA_GUI_SHOT=out.png` and `scripts/gui-paint-test`.
  `gui/embed.c3` is the same painter for a program that draws milktea itself:
  it returns the quads, decorations and glyph atlas instead of drawing them.
  `lib/milktea_embed.c3l` builds just that, without `backend.m` or sokol.
  `lib/milktea_sokol.c3l` (`sokol/painter.c3`) draws an embed's frames with
  the host's own sokol_gfx, inside the host's render pass: for games that
  already use sokol. It speaks the sokol-c3 bindings, so it builds against the
  host's sokol, not `vendor/sokol`. It bundles milktea and the embed
  painter, so a host lists only `milktea_sokol`. C hosts
  use `bindings/milktea_sokol.h`, the same painter as a single C header.

User-facing docs cover the API in depth — this file only adds what they don't:

| I need to… | Read |
|---|---|
| images (kitty graphics) | `README.md` → "Images with tgp" |
| model/update/view/main skeleton | `README.md` → "The model", "init", "update", "view", "main" |
| styling, colors, borders | `README.md` → "Styling with glaze" |
| splitting the screen (`layout::vertical`/`horizontal`) | `README.md` → "Layout with xray::layout" |
| walkthrough | `TUTORIAL.md` (builds a pomodoro timer step by step) |
| internals (event loop, render pipeline) | `ARCHITECTURE.md` |

## milktea — runtime loop

`update` receives key/window/timer messages and returns a `Cmd` (e.g. `milktea::quit()`).
`view` returns a `Node*`: a tree, a string (`text`), or a cell grid (`canvas`/`grid`).
Launch with `milktea::@run_program(&model)`.

### Timers — `tick()` vs `every()`

Both schedule a one-shot timer that fires after the given delay, then deliver a
`TICK` message (or a custom callback's message). The model must re-arm the timer
from `update()` to keep it firing. (README "Timed updates" covers the loop and
custom messages.)

```c3
milktea::tick(16);    // fires after 16ms — use for animations/frame pacing
milktea::every(1000); // fires at the next wall-clock second boundary — use for clocks
```

**`tick(ms)`** — delay is measured from when you call it. Successive calls
drift by `update+render` time. Best for animations where the only thing that
matters is the *gap* between frames.

**`every(ms)`** — deadline is snapped to the next multiple of `ms` relative
to wall-clock time, so successive calls stay locked to absolute time
regardless of drift. Best for clocks, countdowns, and periodic sync. A 1s
display will tick exactly on `:00` forever, even if `update()` takes a few ms.

## glaze — styling

Builds ANSI-escaped strings. Chain calls, then call `.render(content)`. Full
reference (colors, border presets, joining, width measurement) is in
README → "Styling with glaze".

## xray — layout + cell grid

Two independent tools that compose.

**Layout** — solves constraints against a `Rect`. The ergonomic wrapper
(`vertical`/`horizontal`, `slot()`, `LayoutOptions.gap`, `layout::screen()`) is
documented in README → "Layout with xray::layout". The raw splitters and
constraint kinds, which README doesn't cover, live in `xray/layout.c3`:

```c3
Constraint[3] cs = { cells(1), fill(1), cells(1) };
Rect[3] out;
layout_v(area, cs[..], out[..]);        // vertical split
layout_h(area, cs[..], out[..]);        // horizontal split
layout_v_gap(area, cs[..], 1, out[..]); // with 1-row gap
```

Constraint kinds: `cells(n)` fixed, `fill(w)` weighted fill, `percent(p)`,
`min(n)`, `max(n)`, `fit()` a node's content size, `measured(measure, ctx)`
sized by a measure callback.

For flexbox-style nested trees use `FlexNode`: `flex_row()` / `flex_col()` with
`.with_direction/.with_justify/.with_align/.with_gap/.with_padding/.with_main_size/
.with_cross_size` builders, then `.solve(area)` and read `.rect()` / `.child_rect(i)`.

Shrink a rect with `rect.inset(left, top, right, bottom)`.

**ScreenBuffer** — a persistent cell grid for precise x,y drawing (not in README):

```c3
ScreenBuffer* canvas = xray::new_screen_buffer(w, h);
canvas.clear();
canvas.render_ansi_string(x, y, ansi_str, default_style(), max_row, max_col);
canvas.set_string(x, y, text, style);
canvas.draw_border(rect, rounded_border(), style);  // draws border, returns inner rect
```

**TRANSPARENT color** — compositing primitive for overlays:

```c3
xray::Style s = xray::default_style()
    .set_fg(sparkle_color)
    .set_bg(color::transparent());
canvas.set_cell(col, row, xray::new_cell(ch, 1, s));
```

`set_cell` resolves TRANSPARENT bg by inheriting from the existing cell. For block
characters (`█▀▄▌▐░▒▓` U+2580–U+259F) whose bg is NONE, the cell's fg is used instead,
since block glyphs fill the cell with their foreground. In `blit`, TRANSPARENT cells are
skipped entirely (keep what's underneath). In `diff_sgr`, TRANSPARENT channels emit no SGR
and trigger no reset.

Use `draw_border` on the `ScreenBuffer` when you need the inner `Rect` back for layout; use
glaze's `.border()` (README → Borders) when you just want a box around a string.

## Returning a view

**Simple case** — build a string (with glaze), hand it to milktea. See README → "What view returns":

```c3
return milktea::text(glaze_string);
```

**Cell-grid case** — use this only when you need the xray `ScreenBuffer` for precise x,y placement:

```c3
return milktea::canvas(self.canvas);              // grid held in a ScreenBuffer
return milktea::grid(self.cells, w, h);           // grid you allocated yourself
```

A grid is a node like any other, so UI can sit over it in a `root()` layer,
or be painted into the buffer itself with `canvas.paint(tree)`.

Alt screen is a program option, not a view flag:

```c3
return milktea::@run(&model, { .alt_screen = true });
```

## Typical view() pattern (cell-grid)

```c3
// 1. clear canvas
self.canvas.clear();

// 2. split screen with layout constraints
Rect[2] zones;
layout_v(screen, { fill(1), cells(1) }[..], zones[..]);

// 3. draw border, get inner rect
Rect inner = self.canvas.draw_border(zones[0], rounded_border(), border_sty);

// 4. paint content (render_ansi_string accepts glaze output directly)
self.canvas.render_ansi_string(inner.x, inner.y, glaze_string, ...);

// 5. return
return milktea::canvas(self.canvas);
```

## `sz` or `int`

Sizes, lengths, indices and screen geometry are `sz` (C3's signed
pointer-sized type, `ssize_t`). That covers `Rect`, every constraint, node and
`ScreenBuffer` dimension, `screen_width()`/`screen_height()`, and cell counts.
Prefer it: C3 made sizes signed precisely so this arithmetic needs no casts,
and `sz` is what the allocator and `read`/`write` already speak.

`int` is for values that are not sizes:

- **C ABI scalars** — fds, signums, return codes, `poll` timeouts, thread entry
  points (`ThreadFn` is `fn int(void*)`), and anything an `extern fn` names.
  Cast at the boundary, in the call, not by widening the field.
- **Colour channels** — `alpha`, `opacity`, and the RGB components.
- **Discriminants** — `Msg.tag`.

Rates are `sz` too: `Node.animate(fps)` takes whole frames per second.

`WinSize` keeps `ushort`, because it is the real `struct winsize` from
`TIOCGWINSZ`; `get_window_size()` widens once on the way out.

Adding a geometry parameter? Make it `sz`. If the compiler asks for a cast to
`int`, you have found an ABI boundary — cast there and leave the geometry alone.

## Tests

All tests live in `test/` (kept out of the library dirs so `milktea/**`, `tgp/**`
etc. stay test-free in build targets). Run `just test` (= `c3c test`). Snapshot tests compare
against `snapshots/*/*.snap`; re-record with `just update-snapshots` and review the
diff. See README → "Testing".

## Build

The `examples/*` targets in project.json are generated — do not hand-edit them. Change the OVERRIDES table in `scripts/gen_targets.py`, then run `just gen-targets`.
