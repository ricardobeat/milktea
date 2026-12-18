# Embedding Milktea

The host owns the GPU, window and event loop. The C3 package needs
`--libdir lib --lib milktea_embed --lib milktea`. macOS and iOS use CoreText.
The Linux targets use FreeType and fontconfig with the FreeType headers under
`/usr/include/freetype2`. The C binding and graphics examples build separately.

## C3

Keep one zero-initialized surface at a stable address per view. Serialize calls
on the UI thread. Build nodes inside the model's view or an EmbedBuilder so that
component constructors see the surface's layout metrics.

```c3
milktea_gui::Embed ui;
ui.init({ .font_size = 16, .cell_w = 10, .cell_h = 22, .scale = 2 });
defer ui.free();
ui.resize(480, 260);
ui.attach(&model);
```

Forward messages with `ui.event(msg)`, using local points for mouse px and py.
Use `ui.text_input(utf8)` for committed text and `ui.pointer()` for the cursor.
Both input functions return true when the surface handles the event. Forward
unhandled events to the rest of the application. Focus navigation, activation,
pointer hits (including `.block_pointer()`) and captured drags count automatically.
In an update or callback, call `milktea::consume_event()` when handling a shortcut
or editing text. Returning a command alone doesn't claim an event. Text input
delivers every codepoint and reports whether any was handled. To check a point
against the last rendered tree without dispatching, use `ui.hit_test(x, y)`.
Use `ui.wants_text()` to reserve printable keys while a `TEXT_FIELD` has
focus. For additional keyboard navigation bindings, `milktea::step_focus()`
and `milktea::step_focus(true)` follow the same order as Tab and Shift-Tab.

Supply clipboard callbacks in EmbedOptions. Use `ui.resize(width, height, scale)`
for a size or DPI change. Repeating the current values costs no redraw. Change
fonts with `ui.configure(options)`. Pass a family or path in `.font` for proportional
text and `.mono_font` for grid text.

For a fixed-width bitmap font, supply one-bit rows in codepoint order. The
leftmost pixel is the high bit and each row begins on a byte boundary. Keep
the font and its rows alive until the surface changes fonts or is freed.

```c3
milktea_gui::BitmapFont font = { .rows = rows, .first = 32, .width = 8, .height = 8 };
ui.configure(font.options());
```

For other formats, set `EmbedOptions.rasterize` and the borrowed `.font_data`.
The callback receives the face, codepoint and device pixel height. Fill
`MtGlyphInfo` and write one byte of coverage per pixel in row order. Return 1
on success, 0 for a missing glyph, or the negative required capacity to retry.
Each surface can use a different font. An explicit `.font` still selects a
native face for proportional labels.

On each event or scheduled wake, call `ui.needs_redraw()` to pump timers and
messages. When true, use `ui.draw()` and `ui.glyphs()`. A host managing its own
state can skip attach and use `ui.draw(&build, data)`. Set `ui.dirty = true`
when that state changes. Stop on `ui.quit`. Schedule the next wake after
`frame.repaint_ms` milliseconds. Zero means idle. Wake the host loop yourself
when sending messages from a worker.

Frame slices are borrowed until the next draw, reconfiguration or teardown.
Upload the single-channel atlas when its version changes. For each image in
`frame.uploads`, call `ui.ack_upload(img.id, img.version)` after a successful
upload. Retry failed uploads before presenting. After evicting an image, call
`ui.forget_upload(id)` so a later frame can request it again. Drop cached textures on device
loss and call `ui.reset_textures()`. The host owns texture destruction.
See [the frame contract](../gui/embed.c3) for command order and blending.

## C hosts

Run from the repository root with C3, make and a C compiler installed.

```sh
make -C bindings
make -C bindings test
make -C bindings examples
```

The first command produces `build/embed/milktea.a`. Include
[milktea_embed.h](milktea_embed.h). A C host can build a tree with
`mt_embed_create` as in [the C test](../test/embed_host.c), or link a C3
model factory into the archive as in [counter.c3](examples/counter.c3).
The Makefile shows the platform linker flags.
The mouse, key, text and focus functions return the same handled flag as C3.

Build a single example with `make -C bindings sokol`, `glfw` or `raylib`.
Run the matching binary in `build/embed/`. Click **Add one**, or press Space,
Up, Down or Backspace. `make -C bindings test` builds every host whose
library pkg-config finds.

Each host handles what a renderer has to: glyph quads, decorations, clip
rects, and keys that are not text.

- [Sokol](examples/sokol.c) draws with [milktea_sokol.h](milktea_sokol.h), a
  single-file painter for any host that uses sokol_gfx. Define
  `MT_SOKOL_IMPL` in one file, then call `mt_sokol_paint` inside your render
  pass. It draws everything the GUI backend does, with Metal or GL core.
- [GLFW](examples/glfw.c) uses a compatibility OpenGL context and draws
  decorations as flat rectangles.
- [raylib](examples/raylib.c) widens the coverage atlas to gray-alpha, batches
  quads through rlgl, and draws decorations as rounded rectangles.

GLFW and raylib leave out gradients, shadows and images. Port the decoration
shader in `gui/shaders_glsl.h` for those.
