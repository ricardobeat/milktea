# Architecture

Internals of milktea: how the modules fit together, how a frame gets from a
model's `view()` to the terminal, and the conventions the code relies on.
For usage, see `README.md`. For a quick API map, see `AGENTS.md`.

## Module map

Six modules, one-way dependency chain:

```
dye     — Color, palettes, HSL/HCL/LUV colour spaces              (no internal deps)
xray    — cell grid, diff renderer, layout solver                (depends on dye)
glaze   — styles, borders, gradients → ANSI strings              (depends on dye)
milktea — event loop, input parsing, TTY control, Node/Cmd       (depends on dye, xray)
boba    — widget collection (list, textinput, viewport, ...)     (depends on milktea, glaze, xray)
taro    — QuickJS bridge (JS models drive milktea from taro.js)  (depends on milktea, glaze, xray, boba)
```

`xray` and `glaze` don't depend on each other or on milktea and are usable
standalone. `glaze` produces ANSI-styled strings; `xray` owns the persistent
cell grid and the diffing renderer. `milktea` composites the two: a model's
view is an xray node tree whose leaves are glaze strings (parsed by xray's
ANSI parser) or `Cell[]` grids copied in whole. The `dye`, `glaze` and `xray` manifests encode this same order.

`dye` sits under both. It owns the one `Color` type, its constructors, the
xterm-256 palette and the downsampling between colour depths, plus the
colour-space maths (sRGB↔linear, XYZ, LUV, HSL, HCL) that `hsl`/`hcl`/
`blend_luv` are built from. `xray` and `glaze` name it `dye::Color`
directly. Applications get it from milktea: the type as `milktea::Color`, and the constructors as
`color::hex(...)`, `color::rgb(...)` and so on, from `milktea::color`. They
never name `dye`.

The type is shared, but not every field means something to both: `dye::Color`
carries an alpha channel and a `TRANSPARENT` kind that only xray's compositor
acts on. glaze renders to a string with no layer beneath it, so it treats
`TRANSPARENT` the way it treats `NONE` — it emits nothing.

`taro/taro.c` and `vendor/quickjs/*.c` are C sources pulled in via
`c-sources`; `taro/taro.c3` declares `extern fn` bindings into that C layer.
`milktea/tty_winsize.c` is the only other C dependency, providing
`ioctl(TIOCGWINSZ)` portably.

## Core types (milktea/milktea.c3)

- `Model` — interface apps implement: `init() -> Cmd`, `update(Msg) -> Cmd`,
  `view() -> Node*`, plus optional lifecycle hooks `on_mount`, `on_destroy`,
  `on_focus`, `on_blur` (`@optional`, checked with `&self.model.on_x` before
  calling).
- `Msg` — tagged union (`MsgKind`: NONE, KEY, WINDOW_SIZE, FOCUS, BLUR,
  MOUSE, QUIT, TICK, USER) carrying a `KeyMsg`, `WindowSizeMsg`, or
  `MouseMsg` payload plus a free `tag`/`user` pointer for app messages.
  `KeyMsg.rune` is a `uint` Unicode codepoint, not a byte: `parse_key()`
  decodes multi-byte UTF-8 input (validating lead/continuation bytes,
  waiting for the full sequence) into a single RUNE key, and
  `utf8::encode()` converts a codepoint back into 1-4 bytes for
  byte-oriented text buffers. All UTF-8 handling lives in one module,
  `utf8` (`src/utf8/utf8.c3`), which every other module uses. Mouse input arrives via SGR (mode 1006) or
  legacy X10 encoding, both handled in `parse_key()` (`input.c3`).
- `Cmd` — `alias Cmd = fn Msg()`. `null` means "no command." There is no
  batch-command buffer in the current code: `update()` returns one `Cmd`,
  which `dispatch()` calls and chains through `update()` again.
- `View` (private) — one painted frame as the renderer takes it: a
  `cells: Cell[]` grid (`cells_width`/`cells_height`) or, in tests, a
  `content: String`, plus cursor state. The runtime builds it from the tree
  `view()` returns, solved against the terminal (`Options.alt_screen`) or at
  the tree's content height (inline). The alternate screen is entered once
  before `init()`; mouse mode, key events and the mouse pointer start from
  `Options` and change through `set_mouse_mode` and friends.
- `Program` — all mutable state for one run: the `Model`, a fixed
  `TimerEntry[MAX_TIMERS=32]` array, alt-screen/mouse-mode flags, the
  pending input byte buffer (`char[512]`), a `send_queue`
  (a growable `Msg[]` ring buffer for `Program.send()`, guarded by the
  `send_mu` mutex — initialized in `run()`, with `send_accepting` gating
  calls made before the program starts), the reader thread handle, and a
  pointer to the `xray::Renderer`. A single
  `Program* g_program` global is set for the duration of `run()` (cleared
  via `defer`) so free functions like `tick()`, `every()`, `cancel()` can
  reach the active program. Safe because only one `Program` runs at a
  time — `run()` is not reentrant.

## Event-loop lifecycle (`Program.run`)

1. **Setup** (skipped in test mode): enter raw mode, hide the cursor,
   enable focus reporting, install the `SIGWINCH` handler and the fatal
   crash/termination handlers (`setup_signals`), spawn the input reader
   thread (`thread::Thread.create`).
2. **Model init**: call `model.init()`; if it returns a `Cmd`, invoke it
   and dispatch the resulting `Msg` (can already quit). Call `on_mount()`.
3. **Initial size**: from `with_window_size()` injection, a real
   `get_window_size()` query, or `80x24` in test mode. `WINDOW_SIZE` is
   dispatched before the first render. The `xray::Renderer` is created
   here (non-test mode), with `set_sync_supported()` enabled when
   `should_support_sync_output()` heuristically detects a capable terminal
   (`SSH_TTY`, `WT_SESSION`, `TERM_PROGRAM`, `TMUX`, `STY`).
4. **First render**: `render_current_view()`.
5. **Main loop**, each iteration: fire expired timers; drain input (from
   `inject_input` in test mode, or `g_input_queue` fed by the reader
   thread); drain `send_queue`; handle `SIGWINCH` (resize renderer,
   dispatch `WINDOW_SIZE`); append new bytes to `self.pending` and loop
   `parse_key()` over it, dispatching `KEY`/`MOUSE`/`FOCUS`/`BLUR` as
   parsed; re-render if anything changed. When idle, block on
   `input_queue_wait()` up to the soonest timer or ESC-hold deadline
   (capped at 1000ms, or 100ms if input parsing is stuck on an incomplete
   sequence) to avoid busy-waiting.
6. **Shutdown** (via `defer`, LIFO): exit alt screen if active, call
   `on_destroy()`, then (non-test mode) destroy the renderer, stop and
   join the reader thread, destroy the input queue, disable mouse/focus
   reporting, show the cursor, reset OSC cursor-color/mouse-cursor
   sequences, restore the original termios.

**ESC-hold**: a lone `0x1b` at the front of `pending` is ambiguous — it
could be the ESC key or the start of a split escape sequence. The loop
holds it for `ESC_HOLD_MS` (50ms, tracked in `Program.esc_deadline_ms`);
if more bytes arrive they restart the timer and are parsed as a sequence,
otherwise on timeout the byte is flushed as a real ESC key and the rest
of `pending` is re-parsed. In test mode, exhausted injected input flushes
immediately so tests stay deterministic.

`dispatch()` is the single message-processing primitive: calls
`model.update(m)`, and if the returned `Cmd` is non-null, calls it and
feeds the resulting `Msg` back into `update()`, chaining up to `MAX_BATCH`
(16) times or until a `Cmd` returns `NONE`/`QUIT`. `QUIT` anywhere in the
chain makes `dispatch()` return `true`, which `run()` treats as "stop."

## Render pipeline

`render_current_view()` wraps `model.view()` in `@pool()` (temp allocator
freed at block exit). The tree it returns is solved and painted into
`Program.draw_buf`, which also collects the frame's click targets and the
cursor; the resulting `View` points at that grid.

1. Toggles alt-screen SGR sequences on transition, and mouse-reporting
   sequences when the mouse mode asked for changes.
2. In test mode, renders the `View` into a `DString` capture buffer
   instead of stdout.
3. In real mode, drives the `xray::Renderer`:
   - **Direct-cell path**: if `View.cells.ptr != null`, cells are copied
     straight into `r.screen`, clamped to the smaller of the view's and
     renderer's dimensions — no string building or ANSI parsing.
   - **String path**: otherwise `View.content` is split on `\n`, each line
     parsed via `screen.render_ansi_string()` (understands SGR and CUP,
     skips other CSI).
   - `r.end_frame()`: diffs `cells` against `prev_cells`
     (`ScreenBuffer.render_diff`), wraps the diff in synchronized-output
     markers (`ESC[?2026h`/`l`, mode 2026) when supported, hides the
     cursor for the duration, writes via the injected `WriteFn`, then
     `screen.swap()`.
   - Cursor position/shape/color/blink and OSC 22 mouse-cursor shape are
     emitted once, after `end_frame()`.

`render_diff` has two modes: a full redraw (first frame or after
`resize()`) and a differential mode that, per dirty line, finds the
contiguous span of changed cells and emits only that span with one cursor
move. `Style.diff_sgr()` further limits output to SGR codes that changed
since the last cell painted. `ColorKind.TRANSPARENT` is a compositing
primitive: `set_cell()` resolves it by inheriting the existing cell's
channel, letting overlays paint partial cells.

## Threading model

Two threads exist during a real run:

- **Main thread** — the event loop: timers, dispatch, rendering,
  signal-flag polling (`g_win_resized`).
- **Reader thread** (`input_reader_fn`) — polls stdin with a 50ms timeout
  and pushes raw bytes into `g_input_queue`, a `char[4096]` ring buffer
  guarded by a `Mutex` + `ConditionVariable`, so a blocking `read()` never
  stalls rendering or timers.

Cross-thread shared state: `InputQueue` (all access via
`input_queue_push`/`drain`/`wait`, each taking the mutex; the reader
counts bytes it had to drop in `InputQueue.dropped`, surfaced by the main
loop), the `send_queue` (guarded by `Program.send_mu` so `Program.send()`
is callable from any thread once `run()` has initialized it), and
`g_win_resized`, an `Atomic{bool}` (`std::atomic`, relaxed ordering) set
by the `SIGWINCH` handler and consumed by the event loop.

Shutdown is two-phase: `input_queue_close()` sets `closed = true` and
broadcasts the condition variable, then `run()` joins the reader thread
(`self.reader_thread.join()`), and only then calls
`input_queue_destroy()` — the mutex is never destroyed while the reader
might still hold it.

Crash and termination signals are handled directly in
`fatal_signal_handler` (`tty.c3`), which bypasses the normal `defer`
unwind since it can fire mid-render. It restores termios, writes a
prebuilt constant (`FATAL_MODE_RESET`) that turns off every terminal mode
the loop can enable — mouse tracking (all variants plus SGR-pixels),
bracketed paste, both kitty keyboard layers, focus reporting, cursor
colour and pointer shape — and leaves the alt screen. This is what keeps
a segfaulting fullscreen app from leaving the shell stuck in
mouse-reporting mode. `setup_signals` covers the crash set
(`SIGSEGV`/`SIGBUS`/`SIGABRT`/`SIGFPE`/`SIGILL`/`SIGTRAP`, the last because a
C3 panic ends in `$$trap()`) plus `SIGHUP`/`SIGINT`/`SIGQUIT`/`SIGTERM`,
capturing each signal's prior disposition via `sigaction` so the handler can
chain to it: the C3 runtime's own `SIGSEGV`/`SIGBUS`/`SIGILL` backtrace
handler still runs after the terminal is restored.

**Capacity-drop diagnostics**: every fixed buffer that silently drops on
overflow — the timer table, the pending buffer, the input
ring — reports the drop via `debug_warn()`, which appends a timestamped
line to `milktea-debug.log` when `Program.debug` is set (never stdout or
stderr, which belong to the rendering surface).

## Memory conventions

- **Per-frame temp allocation**: the whole render runs inside `@pool()`.
  Anything from the temp allocator (`dstring::temp()`, `string::tformat()`)
  is freed at block exit — models must not stash temp-allocated strings
  across frames.
- **Heap ownership**: `xray::new_screen_buffer` and `xray::new_renderer`
  return heap pointers the caller owns.
  `Program.run()` frees the renderer in its shutdown `defer`.
- **Fixed-capacity buffers**: `Program.timers`
  (32), `Program.pending` (512 bytes),
  and `InputQueue.buf` (4096 bytes) are fixed-size
  arrays scanned linearly or treated as ring buffers — no heap churn per
  event/frame on the hot path.
- **Send queue**: starts with 16 slots and doubles when full, preserving FIFO
  order. Streaming workers can post bursts without losing payloads or an
  approval request. `run()` frees the storage after in-flight senders drain;
  it does not own application payloads referenced by messages.

## Testing strategy

- **Unit tests** (`fn void test_x() @test`) live in the `test/` directory
  (`integration_test.c3`, `keyprobe_test.c3`, `utf8_input_test.c3`,
  `test_render.c3`, `xray_test.c3`, snapshot drivers per module, and the
  shared `snapshot.c3` infrastructure). Run them with `just test`.
- **Test-mode injection** (`Program.test_mode`): `with_test_mode(&output)`
  routes rendered output into a `DString` and skips raw-mode/signal/TTY
  setup, making `run()` deterministic and TTY-free.
  `with_window_size(w, h)` fixes the reported terminal size;
  `with_input(bytes)` feeds a fixed byte sequence through
  `drain_inject_input()` instead of the reader thread. The
  `@test_program`/`@test_program_input` macros (`milktea/macros.c3`) wire
  these together for test bodies.
- **Snapshot tests**: `snapshot::assert_snapshot(subdir, name, actual)`
  compares output against `snapshots/{subdir}/{name}.snap`. Setting
  `UPDATE_SNAPSHOTS=1` regenerates the golden file instead of asserting.
  Golden files live under `snapshots/milktea/`, `snapshots/xray/`,
  `snapshots/glaze/`, `snapshots/boba/` — one directory per module.
- **Render-frame assertions**: `ScreenBuffer.render_frame()`/
  `render_frame_row()` dump the cell grid as plain text, and
  `render_diff_str()` exposes the raw diff — letting tests assert on
  rendering without a real terminal.
