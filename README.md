# milktea

A terminal UI library for [C3](https://c3-lang.org). Write your app as a data model, an update function, and a view — milktea handles the event loop, rendering, and terminal management.

<img width="720" alt="terminal examples" src="https://github.com/user-attachments/assets/f3a990c9-3f1c-4d5e-9f73-7af488351b5c" />

## The model

Every milktea program is a struct that implements `update` and `view`, plus an optional `init`. This is the [Elm Architecture](https://guide.elm-lang.org/architecture/) — also known as TEA.

```c3
module counter;

import milktea;
import glaze;
import std::io;

struct Counter {
    int value;
}
```

Store application state in the model.

## update

`update` receives messages and mutates the model. Return a `Cmd` to schedule more work, or `null` to wait for the next message.

```c3
fn milktea::Cmd Counter.update(Counter* self, milktea::Msg msg) @dynamic {
    if (msg.kind != KEY) return null;

    switch (msg.key.code) {
        case UP:    self.value++;
        case DOWN:  self.value--;
        case CTRL_C:
        case RUNE:
            if (msg.key.rune == 'q') return milktea::quit();
        default:
    }
    return null;
}
```

Messages come in several kinds:

| `msg.kind` | What it carries |
|------------|----------------|
| `KEY` | `msg.key` — keycode, rune, modifiers |
| `MOUSE` | `msg.mouse` — action, position, button |
| `WINDOW_SIZE` | `msg.window_size` — width and height |
| `TICK` | timer fired |
| `USER` | your own message type via `msg.tag` |

## view

`view` runs after every `update` and returns a node.

```c3
fn milktea::Node* Counter.view(Counter* self) @dynamic {
    glaze::Style box = glaze::style()
        .foreground(color::hex("#00d7ff"))
        .with_bold(true)
        .padding(1, 3, 1, 3)
        .with_border(glaze::ROUNDED);

    String content = string::tformat("Counter: %d\nUse ↑↓ to change, q to quit", self.value);
    return milktea::text(box.render(content));
}
```

A view can return any of these node types:

| Node | Content |
|------|---------|
| `milktea::text(s)` | A string, styled with glaze |
| `milktea::canvas(buf)` | The grid inside an `xray::ScreenBuffer` |
| `milktea::grid(cells, w, h)` | A cell grid you own |
| `milktea::vstack()`, `root()`, … | A tree of any of these |

`canvas` and `grid` take an optional `milktea::ContentCursor`, relative to the
grid's top left, to position the terminal cursor.

## main

```c3
fn int main() {
    Counter c = { };
    return milktea::@run(&c);
}
```

`@run` handles errors by printing to stderr and returning 1. If you need to do something after the program exits (print a message, free heap memory), write the boilerplate by hand instead.

---

Milktea exports three modules:

|  | Role |
|--------|------|
| `milktea` | Runtime, event loop, message types |
| `glaze` | Styles, colors, borders, text layout |
| `xray` | Cell grid, screen buffer, constraint solver |

A simple app only needs `milktea` and `glaze` for styles.

## Styling with glaze

Glaze builds styled strings using ANSI codes. Styles are values — create them, chain methods, then call `.render(content)` to get a string.

```c3
glaze::Style s = glaze::style()
    .foreground(color::hex("#ff6600"))
    .background(color::hex("#1a1a2e"))
    .with_bold(true)
    .with_italic(true)
    .padding(1, 2, 1, 2)
    .with_border(glaze::ROUNDED);

String rendered = s.render("Hello, world");
```

### Colors

```c3
color::hex("#ff6600")     // truecolor from hex
color::ansi256(196)           // 256-color palette
color::rgb(255, 100, 0)   // truecolor RGB

// Color space utilities
color::hsl(hue, sat, light)
color::hcl(hue, chroma, light)
color::blend_luv(a, b, 0.5)     // perceptual blend
color::blend_hcl(a, b, 0.5)     // perceptual + hue-aware blend
```

### Borders

```c3
glaze::ROUNDED         // ╭─╮╰─╯
glaze::NORMAL          // ┌─┐└─┘
glaze::DOUBLE          // ╔═╗╚═╝
glaze::THICK           // ┏━┓┗━┛
glaze::HIDDEN          // invisible (takes up space)
glaze::NONE              // none
```

Set individual colors per side:

```c3
glaze::style()
    .with_border(glaze::ROUNDED)
    .border_fg(color::hex("#3b82f6"))
    .border_bg(color::hex("#1e1e2e"))
```

`border_gradient` runs the border from `border_color` on its top row to the
gradient color on its bottom row:

```c3
glaze::Style s = {
    .border = glaze::ROUNDED,
    .border_color = color::hex("#ffc832"),
    .border_gradient = color::hex("#ff5a1e"),
};
```

### Joining strings

Join strings containing ANSI codes:

```c3
// Place b below a, aligned left
String both = glaze::join_vertical(LEFT, a, b);

// Place b to the right of a, aligned top
String both = glaze::join_horizontal(a, b, /*gap=*/0);

// Join an array
glaze::join_vertical_arr(LEFT, pieces[..]);
```

---

## Layout

A view is a tree of nodes. The solver gives each node a rect, and each node
paints itself there — so pieces can overlap, nest, and size themselves.

```c3
fn milktea::Node* Model.view(&self) @dynamic {
    glaze::Style title_s  = { .fg = color::hex("#00d7ff"), .bold = true };
    glaze::Style body_s   = { .fg = color::hex("#ffffff") };
    glaze::Style status_s = { .fg = color::hex("#555555") };

    return milktea::vstack()
        .add(milktea::text("  My App", title_s))
        .add(milktea::text(self.body, body_s).fill(1))
        .add(milktea::text("  Ready", status_s));
}
```

`milktea::root()` is a stack of layers: each child added to it sits over the
ones before, which is how a modal works:

```c3
if (self.confirming_quit) {
    root.add(milktea::text("Really quit? (y/n)", modal_s).center());
}
```

`add` returns the same node, so the chained and statement forms are the same
call and conditional content is a plain `if`.

### Containers

| | |
|---|---|
| `root()` | the mandatory outermost node; a zstack |
| `vstack()` | children stacked top to bottom |
| `hstack()` | children side by side |
| `zstack()` | children share the rect, later ones on top |

Containers take `.with_gap(n)`, `.with_padding(top, right, bottom, left)`,
`.with_justify(...)` and `.with_align(...)`.

Any node takes `.style(s)`, which gives it a background, a border and padding
from a glaze style. The background covers the whole node, and the children go
inside the border and the padding:

```c3
glaze::Style panel = { .bg = color::hex("#1e1e2e"), .border = glaze::ROUNDED, .pad_left = 1 };
milktea::vstack().style(panel)
    .add(milktea::text("Title", title_s))
    .add(milktea::text(self.body, body_s));
```

A translucent background, such as `color::rgba(10, 14, 28, 178)`,
tints whatever is painted beneath the node and keeps its glyphs.

`text()` styles its own box the same way, and is a leaf: it cannot hold
children.

### Sizing

`.width()` and `.height()` are both optional on every node, and take:

```c3
milktea::cells(n)     // exactly n cells
milktea::percent(p)   // percentage of the parent
milktea::min(n)       // at least n cells
milktea::max(n)       // at most n cells
milktea::fit()        // as big as its content
```

A node given no size follows CSS flexbox. In a `vstack` or `hstack` it is as
big as its content along the stack and stretches across it; in a `zstack` or
`root` it fills the whole layer. `.fill(weight)` makes a node grow into the
space left over, divided among its siblings by weight, and `.fit()` is the
opposite: as big as its content on both axes. `.center()` sizes a node to its
content and puts it in the middle of its parent.

### GUI layout units

Leave `GuiOptions.cell_w` at zero to size columns from the selected monospace
font. A positive width keeps the grid fixed. To plan the window size before
launch, `milktea_gui::font_cell_width(font_size, height_ratio)` returns the
measured width in whole points. The height ratio defaults to 1.

The GUI solves the same node tree in logical pixels. `cells(n)`, existing
padding, gaps, and pinned offsets still use text cells; xray converts them
using the current font metrics before solving. Terminal layout stays in cells.
`xray::pixels(n, terminal_cells)` gives a node a fixed GUI size independent of
the font; the optional terminal size defaults to zero cells.

In a pixel layout, explicit decoration padding replaces the node and style
padding. Decoration `.gap(n)`, `.width(n)` and `.height(n)` override the gap
and outer dimensions in points. Zero is explicit. Omitted values keep their
normal layout behavior. For example, this bar uses a one-cell terminal gap
and a six-point GUI gap.

```c3
bar.with_gap(1).decorate(xray::linear(top_color, bottom_color).gap(6)
    .padding(4, 4, 4, 4)); // top, right, bottom, left
```

Fixed cell sizes and fit-to-content sizes include this extra inset. A one-row
bar with 4px top and bottom padding is one text row plus 8px tall. Fill and
percentage sizes use their allocated outer box, with padding taken from inside.

Text measurement and rendering still use whole columns and rows. Their pixel
origins, decorations, and mouse targets do not snap to the cell grid. Click and
hover callbacks receive content-local cell coordinates; GUI padding before the
content can produce negative coordinates. Raw `MouseMsg` coordinates and
`screen_width()` / `screen_height()` remain in cells.

For manual geometry, `milktea::layout_area()` and solved `Node.rect()` use the
backend's layout units. `milktea::layout_metrics()` supplies `unit_w()` and
`unit_h()` for conversion. `Content.render`, `Content.cursor`, and custom fit
callbacks retain cell units. Standalone xray callers opt into pixels with
`node.solve(pixel_area, { .pixels = true, .cell_w = 10, .cell_h = 20 })`.

### Components

Every boba component has a `node()` that puts it in a tree, sizing itself from
the rect it is given:

```c3
.add(self.list.node())
```

Anything else implementing `xray::Content` goes in with
`milktea::component(&thing)`. A text input also reports where the cursor belongs,
so the terminal cursor follows the layout rather than a hand-counted row.

### Controls and nested views

Run the [control gallery](examples/controls-gui/controls_gui.c3) in a terminal with
`c3c run examples/controls` or in a window with `c3c run examples/controls-gui`.
Each page owns its values. Pass their addresses to the controls, forward messages
to the active page, and build just that page in `view()`. Two instances of the
same form can keep independent state.

The [additional gallery pages](examples/controls-gui/showcase.c3) show how to
combine the controls. Try **Inputs** (7), **Values** (8), **Commands** (9),
**Explorer** (x), **Media** (m) and **Arrange** (r).

```c3
import boba;
import boba::controls;
import milktea;

String[3] locations = { "Lisbon", "London", "Porto" };

struct Profile {
    boba::TextInput name;
    controls::Select city;
    bool receipts;
}

fn void Profile.init(&self) {
    self.name = boba::new_text_input().with_placeholder("username");
    self.city = controls::combobox(locations[..]);
}

fn bool Profile.update(&self, milktea::Msg msg) {
    return self.city.update(msg) || controls::update_input(&self.name, msg);
}

fn milktea::Node* Profile.view(&self) {
    return milktea::vstack()
        .add(controls::label("Username", controls::input(&self.name, "@")))
        .add(controls::label("Location", self.city.node()))
        .add(controls::checkbox("Send read receipts", &self.receipts));
}
```

A nested component can call `milktea::overlay(popup.below(trigger))` during
`view()`. The program adds those nodes to a final zstack in call order, after
measuring the base view. The stack lasts one frame. Selects use this by
default. Pass an explicit zstack to `self.city.node(layer)` or
`milktea::overlay(popup, layer)` to control stacking locally.

Keep the model at a stable address. Selects borrow their option strings and
slices, including the flags passed to `multi_select`. Keep that storage alive
for the lifetime of the control. Use `self.city.selected` for the original
option index even when filtering. An unselected combobox starts at `-1`.

| Control | State and interaction |
|---|---|
| `checkbox`, `radio`, `tabs`, `segmented`, `button_group`, `toggle_group` | Pass a `bool*`, a shared `sz*` index, or one `bool[]` flag per toggle. Clicks change the values directly. |
| `select`, `multi_select`, `combobox` | Keep a `controls::Select`. Call `.update(msg)` for arrows, Enter, Escape, scrolling, typing and paste. |
| `input`, `textarea` | Use `boba::TextInput` or `boba::Textarea` and forward messages through `update_input` or `update_textarea`. Prefix and suffix are separate from the editable value. |
| `button`, `icon_button` | Attach an action with `.ref(...).on_activate(...)`. The older `Button` struct also supports polling `.update(msg)`. |
| `slider`, `progress`, `toggle_switch` | Store a `controls::Slider` for dragging and keyboard input, pass a fraction to progress, or pass a pointer to a 0–1 tween for a switch. |
| `table`, `viewport`, `split` | Wrap a Boba table or viewport, routing messages through `update_table` or `update_viewport`. A `controls::Split` places two nodes at its draggable ratio. Call `.free()` on the viewport when done. |
| `tooltip`, `popover` | Pass the overlay stack, a visibility flag by address, the trigger and the hint or content node. |
| `label`, `badge`, `avatar`, `chat_bubble` | Compose a field with its caption, a status badge, initials or a message. |
| `otp_input`, `tags_input` | Keep each returned value and call its `.update(msg)` and `.node()`. OTP accepts 1–12 digits. Enter or comma adds a tag, Backspace in an empty draft removes the last one. Read up to 16 tags of 128 bytes each with `.count` and `.tag(i)`. |
| `tri_checkbox`, `CheckGroup` | Pass a `CheckState*` for `UNCHECKED`, `MIXED` or `CHECKED`. A group computes its state from a borrowed `.flags` slice and toggles all flags together. |
| `range_slider`, `rating` | Store the range and forward messages to `.update(msg)`. Both endpoints are fractions. Pass a `sz*` to `rating` for the star count. |
| `fieldset`, `separator`, `spacer`, `status_bar` | Group fields under a title, draw a line, allocate flexible space or align two nodes at opposite ends of a bar. `milktea::wrap()` flows children onto new lines. |
| `keycap`, `shortcut` | Show a platform shortcut with `keycap('k')` or a literal label with `shortcut("Esc")`. Match the key in update with `controls::shortcut_pressed(msg, 'k')`. |

Inputs, text areas and filters support drag selection, Shift with movement
keys, and Cmd or Ctrl with A, C, X and V. Terminal modifier and clipboard
support depends on the terminal and host. Code blocks support selection and
copying without line numbers.

In the control gallery, wheel and trackpad gestures move table rows and option
lists independently of the selection. The table header stays fixed. The
viewport uses a separate scrollbar and stops at the content edges.

Tabs switch immediately by default. To slide the underline between tabs, keep
a `controls::TabMotion underline` in the component and pass it to
`controls::tabs(titles, &self.tab, motion: &self.underline)`.

Use `.on_click(fn)` for a press, `.on_release(fn)` for the matching release
(even outside), or `.on_activate(fn)` for a release inside or a focused
Enter/Space press. Give each focusable control a stable `.ref()` or `.id()`.
Use `.with_index(i)` for siblings sharing a ref. Read `xray::event_index()`
inside the handler. `.disabled(true)` excludes the control from focus and
pointer input. Style it with `.style(base, hover: h, focus: f, pressed: p,
disabled: d)`. These states change paint without moving the layout.

In an `.on_drag(fn)` handler, `xray::drag_dx()` and `xray::drag_dy()` give
the total displacement since the press in layout units, even when the
dragged node moves during the gesture.

An `.on_scroll(fn)` handler consumes wheel events over its node before
`update()`. It receives local cells like a click. `milktea::scroll_event()`
also carries the local position, precise deltas and trackpad phase.
For tables, `table.add_column("Name", xray::fill(1))` shares remaining space
with other flexible columns. Integer widths still specify fixed columns.
`controls::table(&table)` reserves one cell on either side of each header
and value within the column width. Pass `cell_padding: 0` for compact rows.
Use `glaze::hline(glaze::THICK, color)` or `glaze::vline()` for a line node
that fills its allocated span. Standalone Glaze offers `glaze::THICK.line(8)`
for a string of a known length.

### Actions, dialogs and notifications

Use one model-owned `controls::Action[]` for several menus. Give each trigger
its own `controls::ActionMenu` so its cursor, filter and open state are local.
Actions borrow their labels, `.children` and `.checked` flags. A row can also
be `.disabled` or a `.separator`. The shortcut string is a hint. Bind the key
in your update function.

```c3
// Initialize once, after filling self.actions.
self.menu = controls::action_menu(self.actions[..]);
self.palette = controls::command_palette(self.actions[..]);

// In update, let open menus handle keys before the page.
if (self.menu.update(msg) || self.palette.update(msg)) return true;
if (controls::shortcut_pressed(msg, 'k')) self.palette.show();

// In view, queue the palette overlay and return a trigger.
self.palette.present();
return self.menu.dropdown("File");
```

Other triggers include `.context(child)` for a right-click and
`.split_button("Save", primary_id)` for a default action plus a menu.
Read `.take()` for the chosen ID (`-1` when empty), or set `.ctx` and
`.on_pick` for a callback. The palette searches nested actions by label.

A zero-initialized `controls::Dialog` or `controls::Toasts` works immediately.
To animate entry and exit, choose a motion and duration during initialization.

```c3
self.confirm = controls::dialog(milktea::slide_down(1).fade(), 160);
self.notices = controls::toasts(milktea::slide_up(2).fade(), 160);
```

Call `self.confirm.show()` to save focus and open the dialog. Route input to
the dialog's fields and `self.confirm.update(msg)` before the underlying page.
Read `.take()` for `ACCEPTED`, `CANCELLED` or `PENDING`. Use `.showing()` in
the view so that a closing dialog can finish animating after `.open` clears.

```c3
if (self.confirm.showing()) {
    self.confirm.present("Save changes?", milktea::text("Update this draft?").fit_height(), "Save");
}
milktea::overlay(self.notices.node());
```

Push a notification with `self.notices.push("Saved", SUCCESS, 3000)`. The last
argument is its lifetime in milliseconds. Use zero for manual dismissal.
The stack retains four messages of up to 256 bytes each. The active view
requests frames for transitions and schedules the next expiration itself.

### Lists and media

* `controls::virtual_list(count, &row, ctx)` formats visible rows on demand.
  The callback `fn String row(void* ctx, sz index)` can return a frame-local
  string. Scrolling moves the viewport independently of the keyboard cursor.
* `controls::tree_view(branches)` borrows a preorder slice of `Branch` values
  with depth and expansion state. Call `.rebuild()` after external edits.
  `.selected()` returns the original index, or `-1` for an empty tree.
* `controls::code_block(source)` borrows the source. Its optional `highlight`
  callback receives a plain line and a theme and returns Glaze-styled text.
  `.selected_text()` returns the corresponding source slice.
* `controls::image_view(image)` borrows an `xray::Image*`. Scroll to zoom
  around the pointer, drag to pan, or use +, −, the arrows and 0 to reset.

Forward messages with `.update(msg)` and build each view with `.node()`.
Call `.free()` on the tree and code block when done. The image owner remains
responsible for destroying the image.

### Drag and drop

For a column of equal-height rows, initialize
`self.order = controls::reorder_list(self, &move_row)`. Build the row nodes
in model order each frame and return `self.order.node(rows[..])`. The list
moves a placeholder between rows during the drag. On a changed drop it calls
`fn void move_row(void* ctx, sz from, sz to)` once. Remove the item at
`from` and insert it at final index `to`. Escape and dropping outside cancel.

For custom in-app drops, attach `.drag_source(&item)` and
`.ref(&destination).on_drop(&receive)` to the source and destination.
Keep the payload alive for the gesture. The callback receives
`(void* ctx, any payload, sz x, sz y)`. Check `payload.type` before using
`payload.ptr`. Use `milktea::drag_info()` and `milktea::drop_hovered(&destination)`
for feedback. The default preview copies the full solved subtree above the
view, outside hit testing. Supply a custom preview as the second argument to
`.drag_source()` or use `.drag_placeholder(slot)` to paint a replacement in
the space left behind.

### Themes

The gallery's General page switches between `controls::DARK`, `controls::PAPER`,
`controls::PINE`, `controls::PLUM` and `controls::NEO`. Neo uses pastel fills,
rounded controls and soft shadows on floating surfaces. Custom controls can
use `t.emphasis()` for accent text, `t.well()` for recessed surfaces and
`t.control_face(shape)` to respect the theme's flat style.

In windows, `t.padding_x = 12` sets exactly 12 points on each side of
labeled controls. Zero removes the padding. The default `-1` uses each
preset’s absolute widths in `t.labels`. Set `t.labels.button = 18` to change
only text buttons. Custom controls can use
`shape.label_padding(t, 2, t.labels.regular)` for two points vertically and
the resolved label width horizontally. Fields use `t.field.pad_x` independently.

Pick a preset, change a copy and build the subtree inside
`milktea::@with_theme`. Controls read the closest enclosing
`controls::Theme` during construction. The default is Dark. An explicit
`t:` argument takes precedence for that control.

```c3
import milktea;
import boba;
import boba::controls;
import glaze;

// An application component can use exactly the same colors as Boba.
fn milktea::Node* heading(String title) {
    controls::Theme t = controls::current_theme();
    return milktea::text(title, { .fg = t.emphasis(), .bold = true });
}

fn milktea::Node* Profile.view(&self) {
    controls::Theme t = controls::PINE;
    t.accent = color::hex("#8ae6ce");
    t.field.radius = 3;
    milktea::@with_theme(t) {
        return milktea::vstack().style({ .bg = t.panel })
            .add(heading("Profile"))
            .add(controls::input(&self.name, "@"))
            .add(controls::checkbox("Send read receipts", &self.receipts));
    };
}
```

The [theme definitions](boba/theme.c3) also expose button padding and radius,
field padding, panel and popup radii, and the gap under a label. For stateful
Boba widgets such as a menu, list or timer, call `widget.apply_theme()` inside
the scope or `widget.apply_theme(controls::PAPER)` explicitly. This updates
the widget's stored styles in place, preserving scroll positions, selection
and input. Reapply when switching themes. Set individual style overrides
afterward. The [widget adapters](boba/widget_theme.c3) list the supported types.

A library can define its own theme without importing Boba. The type of the
fallback is the lookup key. Scopes for different types can coexist.

```c3
struct ChartTheme { sz bar_width; }
fn sz bar_width() => milktea::theme((ChartTheme){ .bar_width = 1 }).bar_width;

fn milktea::Node* chart() {
    milktea::@with_theme((ChartTheme){ .bar_width = 3 }) {
        return milktea::text("▇▇▇").width(milktea::cells(bar_width()));
    };
}
```

A scope lasts until its block exits, including an early return. It is for
synchronous view construction on the UI thread. A custom `Content.render`
runs later, so copy the values it needs into the content when building it.

### Proportional desktop labels (prototype)

Try the gallery on macOS with `MILKTEA_UI_FONT="Helvetica Neue" c3c run examples/controls-gui`.
Set `GuiOptions.font` to a family, face name or file path for UI text.
`GuiOptions.mono_font` selects the grid face (`MILKTEA_MONO_FONT` in the
gallery). Leaving `.font` empty keeps monospace rendering throughout.

Existing layout calls still work. With automatic cell width, the advance
of `0` sets the horizontal reference unit. Rows keep the configured
`cell_h`. Ordinary `milktea::text` labels use measured glyph advances for
fit, wrapping and drawing. Editors, tables, code blocks, ANSI strings and
cell grids retain their monospace rendering. The prototype uses individual
glyphs and does not yet shape complex scripts or apply kerning.

### Native controls

On macOS, `milktea_gui::native_input(&self.name)` and
`milktea_gui::native_select(&self.city)` host real AppKit controls
for a text field and a single-choice `controls::select`. They use the drawn
controls on other platforms and in screenshots. Filtered lists and multi-selects
always use the drawn controls. Native views sit above the canvas. The
[Native page](examples/controls-gui/pages.c3) switches to drawn fields while
an in-window menu is open.

`controls::file_input(native: true)` requests a native open panel where
available (macOS). The default and fallback use Boba's file picker. Pass
messages to `.update(msg)`, render `.node()`, read `.path()` and call
`.free()` on teardown. The built-in picker skips hidden files and limits
each listing to 64 entries with names of at most 63 bytes. The browser build
has no filesystem listing.

### Menu bar

`boba::MenuBar` is an application's top bar: menus as data, keyboard and mouse
handling, and, in a window, room for the platform's window buttons. On macOS the
same menus also go in the system menu bar, with ⌘ shortcuts.

```c3
self.bar = boba::menu_bar({
    boba::menu("File", { boba::item("New", 'n', NEW), boba::separator(), boba::item("Quit", 'q', QUIT) }),
});

// update(): picks arrive here however they were made (click, keys, Ctrl+N, the macOS menu)
boba::MenuEvent ev = self.bar.update(msg);
if (ev.kind == PICKED) return self.run(ev.id);

// view(): the bar on top, the open dropdown over everything else
root.add(vstack().add(self.bar.node()).add(content)).add(self.bar.dropdown());
```

The look is set with `with_styles`/`with_panel_styles` (glaze styles, used in the
terminal and in a window) and `with_shapes` (`xray::Decoration`s a window draws;
`xray::solid().round(4)` rounds the matching style's background). The empty part
of the bar drags the window.

Use `.with_titles_with_native(false)` for system-only menus on macOS while
keeping the draggable title bar. To omit the entire row when the platform
provides menus, call `bar.publish()` instead of adding `bar.node()` when
`milktea::has_native_menus()` is true. Continue to call `bar.update(msg)`
for menu actions, and `bar.free()` on teardown.

### Inline mode

Set `.alt_screen = true` for a full-screen UI:

```c3
return milktea::@run(&model, { .alt_screen = true });
```

Omit it for inline output. The tree uses only as many rows as it needs,
leaving the scrollback intact.

### Solving to rects instead

`xray::layout` solves the same constraints into plain `Rect`s, for building a
view as a string:

```c3
xray::Rect top, body, bottom;

layout::vertical(layout::screen(w, h), {
    layout::slot(xray::cells(1),  &top),
    layout::slot(xray::fill(1),   &body),
    layout::slot(xray::cells(1),  &bottom),
}, { .gap = 1 });

String doc = glaze::join_vertical(LEFT,
    top.render(title_s, "  My App"),
    body.render(body_s, self.body));
```

`layout::screen(w, h)` is shorthand for `xray::new_rect(0, 0, w, h)`.

Use `rect.render(style, content)` to fill a solved rect, or
`style.render_in(rect, content)`. Both methods live in `milktea`.

Note that joining strings discards the coordinates the solver computed, so
pieces land in argument order and cannot overlap. Reach for the tree when a
layout nests deeply, needs to overlap, or contains components.

---

## Timed updates

For visual changes, reading a moving tween or spring in the active view asks
for the next frame. This includes `.transition(...)`, `.value()`, `.moving()`
and tween interpolation helpers. Use `.animate(fps)` on a node for continuous
animation. The runtime combines the requests into one repaint timer and
recomputes them on every draw. When the parent stops building a page, its
animations stop requesting frames. Returning to the page samples the current
time, so the animation may already have finished.

A redraw rebuilds the visible tree from the root. There is no per-component
view cache. Explicit `frames_until` requests and application timers still run
independently of which page is visible. The explicit-time `_at` helpers are
pure samples and do not request frames.

Use `milktea::tick(ms)` to schedule a message after a delay, then return another tick from `update` to keep it going:

```c3
fn milktea::Cmd SpinnerModel.init(SpinnerModel* self) @dynamic {
    return milktea::tick(80);
}

fn milktea::Cmd SpinnerModel.update(SpinnerModel* self, milktea::Msg msg) @dynamic {
    if (msg.kind == TICK) {
        self.frame++;
        return milktea::tick(80);  // schedule next tick
    }
    // ...
    return null;
}
```

To generate a custom message instead of a generic tick:

```c3
const int MY_MSG = 1;

fn milktea::Msg produce_msg() {
    return { .kind = USER, .tag = MY_MSG };
}

// In init:
return milktea::tick(100, &produce_msg);
```

---

## Window size

Read the current terminal dimensions from `init`, `update`, `view` or `on_mount`:

```c3
int w = milktea::screen_width();
int h = milktea::screen_height();
```

The dimensions are available before the first `view` and refreshed on every resize. Call these accessors from the main thread only. Outside a running program they return `80x24`.

### Reacting to a resize

Handle `WINDOW_SIZE` when a resize requires work, such as reallocating a grid or reflowing cached text:

```c3
fn milktea::Cmd Model.update(&self, milktea::Msg msg) @dynamic {
    if (msg.kind == WINDOW_SIZE) {
        self.grid.resize(msg.window_size.width, msg.window_size.height);
        return null;
    }
    // ...
}
```

### Cell pixel size

For image sizing, read the pixel dimensions of a character cell. Milktea probes them at startup (`CSI 16 t`, with iTerm2's `ReportCellSize` as a fallback) and updates them on resize:

```c3
if (milktea::cell_size_known()) {
    int cw = milktea::cell_width_px();   // pixels per cell, horizontal
    int ch = milktea::cell_height_px();  // pixels per cell, vertical
}
```

`cell_size_known()` is false when the terminal never answered (alacritty, GNU Screen). Fall back to a `10x20` guess — flagged as a guess, so later answers can still correct it.

---

## Raw escape output

Terminal state that milktea does not manage (graphics, mode sets, private modes) should be written through `milktea::emit`, which shares the renderer's tty path and respects test-mode capture:

```c3
milktea::emit("\x1b_Ga=d,d=A,q=2\x1b\\"); // kitty graphics: delete all
```

Never mix in `io::print` for escape sequences — it buffers independently and interleaves badly with frame output.

Call `milktea::in_alt_screen()` to check whether the alternate screen is active. With `.alt_screen = true`, it is active before `init()` runs. Transmit graphics after entering it, since switching screens deletes images.

---

## Images with tgp

The `tgp` module wraps the [kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/). Register a *glyph* (an animated RGBA image, drawn procedurally or supplied as pre-rendered frames), then draw it inline in text or place it at absolute coordinates.

Do not copy the model after `init()`: registered glyphs retain a pointer to
its session.

```c3
struct Model {
    tgp::Session gfx;
    tgp::Glyph   spinner;
}

fn milktea::Cmd Model.init(&self) @dynamic {
    self.spinner = self.gfx.register({
        .draw = &draw_frame,       // fn void(char* rgba, int frame)
        .count = 8, .width = 32, .height = 64,
        .fps = 12, .fallback = "◌",
    })!!;
    return milktea::tick(80, &on_spin);
}

fn milktea::Cmd Model.update(&self, milktea::Msg msg) @dynamic {
    self.gfx.tick();  // advances the clock, transmits + reconciles placements
    // ...
}

fn milktea::Node* Model.view(&self) @dynamic {
    String cell = self.spinner.render();          // 1-cell image, in text
    tgp::InstId id = self.spinner.place(0, 0);    // absolute placement
    // ...
}
```

Advance the session clock with `gfx.tick()` in `update`; glyphs do not own timers.

On unsupported terminals, `placeholder` returns the glyph's fallback string and
`place` does nothing. Images are deleted on normal teardown and fatal signals.

Terminal support: placements work in kitty, WezTerm, Ghostty, Konsole, iTerm2 and Warp; everything else (foot, GNOME Terminal, Windows Terminal, tmux, alacritty) shows the fallback character. Cell pixel size answers on kitty, Ghostty, WezTerm, foot, Konsole, mintty, Windows Terminal and xterm; tmux answers approximately from its own geometry.

---

## Mouse support

Turn mouse tracking on with a program option:

```c3
return milktea::@run(&model, { .mouse_mode = MOUSE_MODE_ALL_MOTION });
```

or while the program runs, from `update`, with
`milktea::set_mouse_mode(...)`. `set_mouse_cursor("crosshair")` changes the
pointer the same way, as does the `.mouse_cursor` option.

Then handle mouse messages in `update`:

```c3
if (msg.kind == MOUSE) {
    if (msg.mouse.action == MOUSE_MOTION) {
        self.cursor_x = msg.mouse.col;
        self.cursor_y = msg.mouse.row;
    }
}
```

### Hover and focus styles

Nodes support `hover` (with mouse enabled) and `focus` styles natively:

```c3
xray::hstack().style(item, hover: { .bg = th.accent }, focus: { .bg = th.ink, .fg = th.text })
```

### Focus management

Focus management is built-in, by giving nodes an `.id()` and setting `.focusable()`. Tab / shift-tab moves focus in paint order, click focuses on an element, and `.block_pointer()` can be used to trap focus within a modal.

```
milktea::is_focused(ptr)
milktea::is_focused_named("id")
milktea::focus(ptr)
milktea::focus_named("id")
milktea::blur()
```

---

## Paste support

Pasted text arrives as a single `MsgKind.PASTE` message, including any embedded escape sequences. `msg.paste` is valid only during the current `update` call; copy it to keep it. Bracketed paste mode is enabled automatically.

```c3
if (msg.kind == PASTE) {
    // msg.paste is a String valid only during this update() call.
    // Copy it if you need it later.
    self.text.insert_string(msg.paste);
}
```

boba widgets accept paste via `handle_paste(String s)`:

- `TextInput.handle_paste(s)` — inserts up to the first newline (single-line semantics).
- `Textarea.handle_paste(s)` — inserts the text as-is, preserving newlines.

```c3
case PASTE:
    self.input.handle_paste(msg.paste);
```

## Keyboard protocol

On terminals supporting the [kitty keyboard protocol](https://sw.kovidgoyal.net/kitty/keyboard-protocol/), a bare Escape keypress arrives immediately as a distinct event. Other terminals use legacy escape-sequence parsing, which waits 50ms to distinguish Escape from the start of a sequence.

milktea enables the protocol's disambiguation flag at startup and restores the
previous mode on exit.

---

## Cleanup

If your model allocates heap memory, implement `on_destroy` and it will be called when the program exits:

```c3
fn void Model.on_destroy(&self) @dynamic {
    self.input.free();
    self.output.free();
}
```

---

## Examples

The `examples/` directory has runnable demos for most features. Here's a few you should try:

- `c3c run examples/spinner`: simple animated spinner
- `c3c run examples/color-swatches` LUV color blending, custom cursor effects
- `c3c run examples/layers`: layered rendering
- `c3c run examples/doom-fire`: cell rendering
- `c3c run examples/spotlight`: cursor movement
- `c3c run examples/nanobots`: animation and timers
- `c3c run examples/stir`: fluid simulation you stir with the mouse
- `c3c run examples/modal`: Tween animation
- `c3c run examples/dos-app`: DOS-style GUI with mouse support
- `c3c run examples/avian-assault`: a full game with keyboard & mouse support

You can run them with `c3c run examples/spinner`

| Example | What it shows |
|---------|---------------|
| `counter` | Minimal TEA loop, key handling |
| `spinner` | Timed ticks, custom messages |
| `timer` | `boba::Timer` component, pause/resume |
| `inputbox` | Layout with `layout::vertical`, text input |
| `split-editors` | `layout_h`, multiple panes, tab focus |
| `dos-app` | Complex nested layout, modals, menus |
| `color-swatches` | Color spaces, mouse motion |
| `doom-fire` | Fullscreen animation, cell-level rendering |
| `stir` | Fluid simulation, mouse motion, braille and half-block drawing |
| `wolf3d` | 3D raycaster in a terminal |

Build and run any example:

```sh
cd examples/counter
c3c run
```

---

## Testing

All tests live in `test/` — unit and integration tests plus snapshot tests for each module. Run them with:

```sh
just test        # or: c3c test
```

Snapshot tests render components and compare the output against the `.snap` files in `snapshots/`. When you intentionally change rendering, re-record them and review the diff:

```sh
just update-snapshots    # or: UPDATE_SNAPSHOTS=1 c3c test
```

---

## Credits

milktea was inspired by [Bubble Tea](https://github.com/charmbracelet/bubbletea), though it has evolved into something of its own! A heartfelt thanks to [Charm](https://charm.sh) for writing amazing software (milktea was partially developed with Crush).

## License

MIT — see [LICENSE](LICENSE).

## Browser renderer

Compile the portable examples to WebAssembly and try them in a canvas gallery:

```sh
just web-build
just web-serve
```

Open <http://localhost:8000/> for the library showcase, or
<http://localhost:8000/gallery.html?example=counter> for the complete gallery.
The browser uses the same
model/update/view API and xray cell grid, with keyboard, mouse, resize, and
paste support. Try <http://localhost:8000/inline.html> for resizable inline
embeds with lazy loading and fullscreen controls. See [web/README.md](web/README.md) for embedding, build details,
and the current platform limits.

For JavaScript model/update/view programs, run `just web-engine` and open
<http://localhost:8000/editor.html> for a live editor using the reusable
milktea WASM engine. The same bindings can be imported into your own page.
