module milktea;

import std::core::dstring;
import std::core::mem;
import std::collections::list;
import std::core::mem::allocators;
import std::thread;
import std::atomic;
import num;
import std::time;
import std::io;
import xray;
import utf8;

// Cursor shapes (matches Go tea.CursorShape constants)
enum CursorShape : int {
	CURSOR_BLOCK,
	CURSOR_UNDERLINE,
	CURSOR_BAR,
}

// Mouse mode — controls whether the terminal sends mouse events.
enum MouseMode : int {
	MOUSE_MODE_NONE,
	MOUSE_MODE_CELL_MOTION,
	MOUSE_MODE_ALL_MOTION,
}

// Cursor represents a cursor on the terminal screen.
// x, y are 0-indexed relative to the top-left corner of the View content.
// color is an optional hex color string (e.g. "#ff6600"). Empty = terminal default.
struct Cursor {
	sz x;
	sz y;
	CursorShape shape;
	bool blink;
	String color;
}

// View is one painted frame, as the renderer takes it: a cell grid or a
// string, and where the terminal cursor goes.
struct View {
	xray::PaintOp[] paint_ops;
	String content;
	Cursor cursor;
	bool has_cursor;
	xray::Cell[] cells;
	sz cells_width;
	sz cells_height;
	sz repaint_ms; // paint again after this long; 0 = wait for the next message
}

// view creates a View displaying the given string.
fn View view(String content) @private {
	return { .content = content };
}

// cell_view creates a View backed by a caller-owned cell grid.
//
// The slice must stay alive until the frame is rendered.
fn View cell_view(xray::Cell[] cells, sz width, sz height) @private {
	return { .cells = cells, .cells_width = width, .cells_height = height };
}

// new_cursor creates a Cursor at the given position with default shape (blinking block).
fn Cursor new_cursor(sz x, sz y) @private {
	return { .x = x, .y = y, .shape = CursorShape.CURSOR_BLOCK, .blink = true };
}

// View builder methods — enable fluent declarative View construction.
// Example: return view("hello").set_cursor(5, 3);

fn View View.set_cursor(self, sz x, sz y) {
	View v = self;
	v.has_cursor = true;
	v.cursor = new_cursor(x, y);
	return v;
}

fn View View.set_cursor_shape(self, sz x, sz y, CursorShape shape, bool blink) {
	View v = self;
	v.has_cursor = true;
	v.cursor = { .x = x, .y = y, .shape = shape, .blink = blink };
	return v;
}

fn View View.set_cursor_color(self, String color) {
	View v = self;
	v.cursor.color = color;
	return v;
}

// should_support_sync_output checks env vars to estimate whether the
// terminal supports synchronized output (mode 2026). This is a heuristic
// matching the Go version's shouldQuerySynchronizedOutput().
fn bool should_support_sync_output() @private {
	// SSH sessions — most modern SSH terminals support it
	char* ssh_tty = getenv("SSH_TTY");
	if (ssh_tty != null) return true;

	// Windows Terminal
	char* wt_session = getenv("WT_SESSION");
	if (wt_session != null) return true;

	// Check TERM_PROGRAM for known terminals
	char* term_prog = getenv("TERM_PROGRAM");
	if (term_prog != null) {
		String tp = ((ZString)term_prog).str_view();
		if (tp.starts_with("ghostty")) return true;
		if (tp.starts_with("WezTerm")) return true;
		if (tp.starts_with("Alacritty")) return true;
		if (tp.starts_with("kitty")) return true;
		if (tp.starts_with("rio")) return true;
		if (tp.starts_with("iTerm.app")) return true;
		if (tp.starts_with("vscode")) return true;
	}

	// tmux/screen — likely supports it when inside a capable outer terminal
	char* tmux = getenv("TMUX");
	if (tmux != null) return true;
	char* screen = getenv("STY");
	if (screen != null) return true;

	return false;
}

enum MsgKind : char {
	NONE,
	KEY,
	WINDOW_SIZE,
	FOCUS,
	BLUR,
	MOUSE,
	QUIT,
	TICK,
	USER,
	// PASTE carries the complete text of one bracketed paste (mode 2004).
	// Ordinal 9 — appended after USER so existing ordinals are unchanged.
	PASTE,
	// PASTE_START / PASTE_END are internal-only sentinels produced by parse_key
	// when it recognises the ESC[200~ / ESC[201~ bracketed-paste markers.
	// They are consumed in Program.run() and never forwarded to model.update().
	PASTE_START,
	PASTE_END,
	// MENU is a menu item chosen outside the view — from the platform's own
	// menu bar (see set_native_menus). Msg.tag is the item's id.
	MENU,
}

struct WindowSizeMsg {
	sz width;
	sz height;
}

struct Msg {
	MsgKind kind;
	KeyMsg key;
	WindowSizeMsg window_size;
	MouseMsg mouse;
	int tag;
	void* user;
	void* owner;
	// paste holds the raw pasted text for MsgKind.PASTE messages.
	// Lifetime: valid only during the dispatch() call that delivers it —
	// the string is a view into paste_buf which is cleared immediately after
	// dispatch returns. Do not store it; copy if the model needs it later.
	String paste;
}

// Cmd: function pointer producing a Msg. A null Cmd means "no command".
alias Cmd = fn Msg();

// Options configures program-level terminal state, fixed for the lifetime of
// the run and applied before the first frame.
//
// Per-frame state stays on the View: mouse mode, key-event reporting and
// pixel-resolution mouse reporting all vary while a program runs, so a view
// declares what it wants and the runtime applies the difference.
struct Options {
	// alt_screen runs the program on the terminal's alternate screen buffer,
	// leaving the user's scrollback untouched. The screen is entered before
	// the first frame and exited on teardown, including on a fatal signal.
	bool alt_screen;
	// The terminal modes a program starts with. Each can be changed while it
	// runs, with the call of the same name: set_mouse_mode and so on.
	MouseMode mouse_mode;
	bool mouse_pixels;
	bool report_key_events;
	String mouse_cursor;
}

interface Model {
	fn Cmd init() @optional;
	fn Cmd update(Msg msg);
	fn Node* view();
	fn void on_mount() @optional;
	fn void on_destroy() @optional;
	fn void on_focus() @optional;
	fn void on_blur() @optional;
}

// Constants
const sz MAX_BATCH  = 16;
const sz INITIAL_SEND_CAPACITY @private = 16;
const sz MAX_TIMERS = 32;
// How long to hold a lone leading ESC before flushing it as a keypress,
// giving the rest of a split escape sequence time to arrive.
const sz ESC_HOLD_MS @private = 50;
// Longest OSC 22 mouse cursor name tracked across frames. The longest CSS
// cursor keyword is "no-drop"/"nesw-resize" class at 12 chars; 32 leaves room
// for terminal-specific names. Longer names still render — they just always
// re-emit, since they can't be cached for comparison.
const sz MAX_MOUSE_CURSOR_LEN @private = 32;

struct TimerEntry @private {
	bool active;
	sz deadline_ms;
	Cmd callback;
	void* owner;
}

alias DrawHook = fn void(xray::Node* root);
alias ControlOverlayFn = fn Node*(Node* root);
alias ControlDrawFn = fn void(Node* root, xray::ScreenBuffer* buf, sz repaint_ms);
// PixelAreaFn returns the area, in layout pixels, to solve a tree in: the
// whole window for the alt screen (alt), or only what an inline tree needs.
alias PixelAreaFn = fn xray::Rect(xray::Node* root, bool alt);

// Program holds all mutable runtime state for a running TUI.
// Enables sequential multi-instance use and proper testability.
struct Program {
	bool record_paint;
	bool event_consumed;
	xray::LayoutMetrics layout_metrics;
	xray::Rect layout_area;
	Model model;
	Options options;
	TimerEntry[MAX_TIMERS] timers;
	// Buffers for tree layout (see draw / draw_inline), kept across frames
	// rather than reallocated per view. draw_buf holds the painted grid the
	// View points at; draw_scratch is used only when a node blends. Both are
	// lazily allocated on first draw and freed when the program stops.
	xray::ScreenBuffer* draw_buf;
	xray::ScreenBuffer* draw_scratch;
	bool in_alt_screen;
	// Mouse hit-testing: repopulated by draw() every frame from the just-
	// solved tree (xray::collect_click_targets), so a MOUSE_PRESS is matched
	// against the layout that was actually on screen when the click landed
	// rather than the app re-deriving widget geometry by hand. It grows as
	// needed: a fixed cap dropped the last targets of a busy screen, which
	// are the topmost ones (a dialog's buttons over a long list).
	vec::Vec{xray::ClickTarget} click_targets;
	// Last pointer position and last hovered targets, used by dispatch_hover
	// to fire on_hover_in / on_hover_out only on real edge crossings. Targets
	// themselves are not stored — the same click_targets list is filtered each
	// frame, so a frame that rebuilt the tree invalidates the comparison and
	// every previously-hovered target gets on_hover_out + on_hover_in again.
	sz hover_prev_col;
	sz hover_prev_row;
	bool hover_has_prev;
	// The target a press landed on, while the button that pressed is held
	// and the target asked for drags (see xray::Node.on_drag).
	xray::ClickTarget drag_target;
	bool pressing;
	sz press_x, press_y, drag_x, drag_y;
	bool previewing;
	MouseMsg scroll_event;
	Node* frame_overlays;
	bool dragging;
	// A frame is owed for a change no message brought (see request_redraw).
	bool redraw_wanted;
	// on_draw, when set, sees every tree draw() has just solved and painted.
	// A backend reads what it needs from the frame here — the GUI collects
	// its window drag handles — so the terminal links none of that.
	DrawHook on_draw;
	// Installed only on programs that start remote control. Direct tree
	// rendering and embedded surfaces leave the command processor unlinked.
	ControlOverlayFn control_overlay;
	ControlDrawFn control_draw;
	// pixel_area, when set, makes draw() lay out in layout_metrics' pixels.
	PixelAreaFn pixel_area;
	// Cached window size (including pixel dimensions) used to convert
	// SGR-Pixels (mode 1016) mouse coordinates to cell coordinates without
	// an ioctl per mouse event. Refreshed on init and on WINDOW_SIZE changes.
	WinSize cached_ws;
	// The modes the terminal is in, and the ones the program has asked for
	// (from Options, then set_mouse_mode and friends). Each frame brings the
	// first in line with the second.
	MouseMode mouse_mode;
	bool report_key_events;
	bool mouse_pixels;
	MouseMode want_mouse_mode;
	bool want_report_key_events;
	bool want_mouse_pixels;
	char[MAX_MOUSE_CURSOR_LEN] want_mouse_cursor_buf;
	sz want_mouse_cursor_len;
	bool debug;
	// frame_no increments once per view() call. Test scripts use it to
	// schedule fake clicks / pointer moves at a deterministic frame; the
	// GUI backend exposes the same number internally for the same purpose.
	long frame_no;
	// test_click / test_pointer pending state. Each is armed with a target
	// frame, and the running backend fires the synthetic event when its
	// own frame counter reaches that point. After firing, the slot is
	// disarmed so the event does not re-fire every subsequent frame.
	bool test_click_armed;
	sz test_pending_click_col;
	sz test_pending_click_row;
	long test_pending_click_frame;
	bool test_pointer_armed;
	sz test_pending_pointer_col;
	sz test_pending_pointer_row;
	long test_pending_pointer_frame;
	char[512] pending;
	sz pending_len;
	TerminalReply terminal_reply;
	// When pending is stuck on a leading ESC, the wall-clock time (ms) at
	// which the lone ESC is flushed as a real keypress. 0 = no hold active.
	sz esc_deadline_ms;
	// The frame clock behind frame_ms(): stamped from `clock` right before every
	// init(), update() and view() call, so one call reads one instant.
	sz now_ms;
	ClockFn clock; // null = the monotonic clock; see with_clock
	// Paint every frame until this time on the frame_ms() clock; see frames_until.
	sz frames_until_ms;
	// Recomputed by every view. A transition on a hidden page goes quiet.
	bool motion_frame;

	// Test / injection support
	bool test_mode;
	sz inject_width;
	sz inject_height;
	DString* output_buf;
	char[] inject_input;
	sz inject_input_pos;
	// Ring buffer for send()-injected messages; grows when a producer gets
	// ahead of the event loop. Allocated and freed by run().
	Msg[] send_queue;
	sz send_head;
	sz send_tail;
	// Mutex protecting send_queue / send_head / send_tail.
	// Initialized lazily inside run() so send() is safe to call before
	// the program is started (send_accepting guards against that path).
	thread::Mutex send_mu;
	// True between send_mu.init() and the start of shutdown. Atomic because
	// senders run on other threads: a plain bool would be a data race, and the
	// compiler could cache the read.
	Atomic{bool} send_accepting;
	// Number of senders currently inside send(), i.e. between passing the
	// accepting check and releasing the mutex. Shutdown clears
	// send_accepting and then waits for this to reach zero before destroying
	// the mutex — clearing the flag alone only stops *new* entrants, and a
	// sender already past the check would otherwise lock a destroyed mutex.
	Atomic{sz} send_inflight;

	// Threaded input reader
	thread::Thread reader_thread;

	// Xray renderer (differential rendering + sync output)
	xray::Renderer* renderer;

	// Last emitted OSC 22 mouse cursor name; avoids re-emitting every frame.
	// Stored as owned bytes, like the name asked for in want_mouse_cursor_buf.
	// Names are short CSS cursor keywords ("pointer", "nwse-resize").
	char[MAX_MOUSE_CURSOR_LEN] last_mouse_cursor_buf;
	sz last_mouse_cursor_len;
	// False once an uncacheable (over-long) name has been emitted, forcing the
	// next frame to re-emit rather than compare against a stale buffer.
	bool last_mouse_cursor_valid;

	// Last rendered content height (rows), for clean exit in inline (non-alt-screen) mode.
	sz last_content_rows;

	// Bracketed paste accumulation state.
	// in_paste is true while ESC[200~ has been seen but ESC[201~ has not yet arrived.
	// paste_buf accumulates raw paste bytes across multiple read() calls.
	// Heap-allocated and persistent (the temp allocator doesn't survive loop iterations).
	// Initialised inside run(); freed in the cleanup defer.
	bool in_paste;
	DString paste_buf;
}

// File-scope input queue — not inside Program to avoid copies.
InputQueue g_input_queue;

// ============================================================
// InputQueue — ring buffer for raw stdin bytes.
// The reader thread pushes; the main event loop drains.
// ============================================================

const sz INPUT_BUF_SIZE @private = 4096;

struct InputQueue @private {
	char[INPUT_BUF_SIZE] buf;
	sz head;
	sz tail;
	thread::Mutex mu;
	thread::ConditionVariable cond;
	bool closed;
	// Something other than bytes wants the loop awake (see input_queue_wake).
	bool woken;
	// Bytes silently dropped because the ring was full; accumulated under mu.
	// Drained by the main loop via input_queue_take_dropped().
	sz dropped;
}

fn void? input_queue_init(InputQueue* q) @private @feat(!MILKTEA_WEB) {
	q.head = 0;
	q.tail = 0;
	q.closed = false;
	q.mu.init()!;
	q.cond.init()!;
}

// input_queue_close signals the reader thread to stop.
// It is safe to call while the reader is still running — it locks the mutex,
// sets closed, and broadcasts so the reader wakes from its cond wait.
// After this call, join the reader thread before calling input_queue_destroy.
fn void input_queue_close(InputQueue* q) @private @feat(!MILKTEA_WEB) {
	q.mu.lock();
	q.closed = true;
	q.cond.broadcast();
	q.mu.unlock();
}

fn void input_queue_destroy(InputQueue* q) @private @feat(!MILKTEA_WEB) {
	// At this point the reader thread must have already been joined.
	// Destroying the condvar and mutex while the reader is alive is UB.
	q.cond.destroy();
	q.mu.destroy();
}

fn void input_queue_push(InputQueue* q, char[] data) @private @feat(!MILKTEA_WEB) {
	q.mu.lock();
	for (sz i = 0; i < data.len; i++) {
		sz next = (q.head + 1) % INPUT_BUF_SIZE;
		if (next == q.tail) {
			// Ring is full — count remaining bytes as dropped so the main
			// loop can surface them via debug_warn without a racy g_program access here.
			q.dropped += data.len - i;
			break;
		}
		q.buf[q.head] = data[i];
		q.head = next;
	}
	q.cond.signal();
	q.mu.unlock();
}

// input_queue_take_dropped reads and resets the dropped-byte counter under
// the queue mutex. Returns 0 when nothing was dropped.
fn sz input_queue_take_dropped(InputQueue* q) @private @feat(!MILKTEA_WEB) {
	q.mu.lock();
	sz n = q.dropped;
	q.dropped = 0;
	q.mu.unlock();
	return n;
}

fn sz input_queue_drain(InputQueue* q, char[] out) @private @feat(!MILKTEA_WEB) {
	q.mu.lock();
	defer q.mu.unlock();
	sz count = 0;
	while (count < out.len && q.tail != q.head) {
		out[count] = q.buf[q.tail];
		q.tail = (q.tail + 1) % INPUT_BUF_SIZE;
		count++;
	}
	return count;
}

// input_queue_wait blocks until data is available or timeout_ms elapses.
// Called with the queue unlocked; returns with queue unlocked.
fn void input_queue_wait(InputQueue* q, sz timeout_ms) @private @feat(!MILKTEA_WEB) {
	q.mu.lock();
	if (q.tail == q.head && !q.closed && !q.woken) {
		(void)q.cond.wait_timeout(&q.mu, (time::Duration)((long)timeout_ms * time::MS));
	}
	q.woken = false;
	q.mu.unlock();
}

// input_queue_wake ends the loop's wait without giving it bytes. The flag
// outlives the call, so a wake that lands just before the loop starts to
// wait is not lost.
fn void input_queue_wake(InputQueue* q) @private {
	q.mu.lock();
	q.woken = true;
	q.cond.broadcast();
	q.mu.unlock();
}

fn bool input_queue_is_closed(InputQueue* q) @private @feat(!MILKTEA_WEB) {
	q.mu.lock();
	bool c = q.closed;
	q.mu.unlock();
	return c;
}

// ============================================================
// input_reader_thread — reads stdin, pushes bytes into InputQueue.
// Runs on a dedicated thread so the event loop is never blocked
// by stdout writes.
// ============================================================

fn int input_reader_fn(void* arg) @private @feat(!MILKTEA_WEB) {
	InputQueue* q = (InputQueue*)arg;
	char[256] tmp;
	// A piped stdin drives the program from the command line: whole lines go
	// to the control stream, not the key parser. So do the lines of the
	// command pipe, if the program has one (see control_pipe.c3).
	// A piped stdin is commands, which the loop reads itself (control_poll),
	// as it does the command pipe: this thread only wakes it when they have
	// something.
	bool cli = CONTROL_ON && !stdin_is_tty();

	while (!input_queue_is_closed(q)) {
		PollFd[3] pfds;
		sz n = 0;
		if (!cli) pfds[n++] = { .fd = STDIN_FILENO, .events = POLLIN };
		sz first_ctl = n;
		n += control_watch(pfds[n..]);
		if (poll(&pfds, (ulong)n, 50) <= 0) continue;
		for (sz i = first_ctl; i < n; i++) {
			if (pfds[i].revents == 0) continue;
			control_disarm();
			input_queue_wake(q);
			break;
		}
		if (cli || pfds[0].revents == 0) continue;
		sz got = read(STDIN_FILENO, &tmp[0], 256);
		if (got <= 0) {
			// EOF or a hard read error: no further input can ever arrive.
			// Closing the queue also releases the loop's wait at once.
			input_queue_close(q);
			break;
		}
		input_queue_push(q, tmp[:got]);
	}
	return 0;
}

// ClockFn supplies the time behind frame_ms(), in milliseconds. The runtime uses
// the monotonic clock; a test swaps in its own with with_clock.
alias ClockFn = fn sz();

// Global pointer to the currently running program.
// Set during Program.run(), cleared on exit.
// Safe because only one program can run at a time (one terminal).
Program* g_program = null;

// Mark an event handled by a model or callback so an embedding host can
// skip its own binding. This is independent of redraws and returned commands.
fn void consume_event() {
	if (g_program) g_program.event_consumed = true;
}

// screen_width and screen_height report the terminal size currently tracked by
// the running program, so models do not need to store it themselves. The size
// is refreshed on startup and on every WINDOW_SIZE change.
//
// Valid only while a program is running — that is, inside init(), update(),
// view() and on_mount(). Called before run() (or after it returns) they fall
// back to 80x24. Main thread only: the value is read without synchronization.
//
// Models that need to *react* to a resize (recompute a cached layout, reflow
// text) should still handle MsgKind.WINDOW_SIZE; these accessors only remove
// the need to store the size in order to read it back.
fn sz screen_width() {
	if (g_program == null) return 80;
	return (sz)g_program.cached_ws.ws_col;
}

fn sz screen_height() {
	if (g_program == null) return 24;
	return (sz)g_program.cached_ws.ws_row;
}

// Layout geometry is in logical pixels in GUI programs and cells in terminals.
// screen_width/screen_height continue to report whole text columns and rows.
fn xray::LayoutMetrics layout_metrics() {
	return g_program != null ? g_program.layout_metrics : (xray::LayoutMetrics){};
}

fn xray::Rect layout_area() {
	if (g_program != null && g_program.pixel_area) return g_program.layout_area;
	return xray::new_rect(0, 0, screen_width(), screen_height());
}

// dispatch_click fires on_click/on_click_outside hooks (see xray::Node.on_click,
// .on_click_outside) against the click targets collected from the last drawn
// frame — called for every MOUSE_PRESS before the raw MouseMsg reaches
// model.update(), by dispatch() in the normal event loop and directly by any
// backend (e.g. a GUI renderer) that drives a Model outside Program.run().
// Dispatch coordinates use backend layout units; callbacks receive text cells.
fn void dispatch_click(sz col, sz row) {
	if (g_program == null) return;
	g_program.stamp_now();
	if (xray::g_focus_runtime != null) xray::g_focus_runtime.click(col, row);
	xray::ClickTarget[] targs = g_program.click_targets.array_view();
	sz hit = xray::dispatch_click(targs, col, row);
	end_drag();
	if (hit < 0) return;
	xray::ClickTarget t = targs[hit];
	if (!t.payload.ptr && !t.on_drag && !t.on_activate && !t.on_release && !t.press_style) return;
	// Keep the original bounds throughout a drag, even if the handle moves.
	// A target name may belong to a frame arena that is about to be reset.
	if (t.id_str.len) t.id_str = t.id_str.copy(mem);
	g_program.drag_target = t;
	g_program.press_x = col;
	g_program.press_y = row;
	g_program.dragging = t.on_drag != null || t.payload.ptr != null;
	g_program.pressing = true;
}

// pointer_at is the pointer shape the last drawn frame asks for at (col,
// row), in the backend's layout units (see xray::Node.pointer). A drag
// keeps its target's explicit pointer until release, even off the target.
fn xray::PointerShape pointer_at(sz col, sz row) {
	if (g_program == null) return xray::PointerShape.DEFAULT;
	if (g_program.dragging && g_program.drag_target.payload.ptr) {
		return xray::drop_target(g_program.click_targets.array_view(), col, row) ? GRABBING : NOT_ALLOWED;
	}
	if (g_program.dragging && g_program.drag_target.pointer == GRAB) return GRABBING;
	if (g_program.dragging && g_program.drag_target.pointer != DEFAULT) return g_program.drag_target.pointer;
	return xray::pointer_at(g_program.click_targets.array_view(), col, row);
}

// dispatch_drag reports a move of the pointer, with the button held, to the
// target the press landed on, if it asked for drags; end_drag lets it go when
// the button comes up. A backend calls both, in its own layout units, as it
// calls dispatch_click. Returns whether a target took the move.
fn bool dispatch_drag(sz col, sz row) {
	if (g_program == null || !g_program.dragging) return false;
	if (g_program.drag_target.payload.ptr) {
		g_program.drag_x = col;
		g_program.drag_y = row;
		sz threshold = g_program.layout_metrics.pixels ? 3 : 1;
		sz dx = col - g_program.press_x;
		sz dy = row - g_program.press_y;
		if (dx * dx + dy * dy >= threshold * threshold) g_program.previewing = true;
	}
	g_program.drag_target.drag(col, row, col - g_program.press_x, row - g_program.press_y);
	return true;
}

fn void Program.cancel_press(&self) {
	if (self.pressing && self.drag_target.id_str.len) mem::free(self.drag_target.id_str.ptr);
	self.drag_target = {};
	self.previewing = self.dragging = self.pressing = false;
}

fn void end_drag() {
	if (g_program) g_program.cancel_press();
}

// Reconcile against the current tree so a disabled or removed control
// cannot activate on a later release.
fn sz Program.press_target(&self) {
	if (!self.pressing) return -1;
	xray::ClickTarget* p = &self.drag_target;
	foreach (i, t : self.click_targets.array_view()) {
		if (p.id_ptr != t.id_ptr || p.item_index != t.item_index || p.id_str != t.id_str || p.on_drag != t.on_drag || p.payload.ptr != t.payload.ptr
			|| p.on_activate != t.on_activate || p.on_release != t.on_release || p.press_style != t.press_style) continue;
		if (!t.id_ptr && !t.id_str.len && (t.rect.x != p.rect.x || t.rect.y != p.rect.y)) continue;
		return i;
	}
	self.cancel_press();
	return -1;
}

fn void dispatch_release(sz x, sz y) {
	if (!g_program) return;
	g_program.stamp_now();
	sz i = g_program.press_target();
	any payload = g_program.drag_target.payload;
	sz dx = x - g_program.press_x;
	sz dy = y - g_program.press_y;
	bool moved = g_program.previewing || dx * dx + dy * dy >= (g_program.layout_metrics.pixels ? 9 : 1);
	if (i < 0) {
		end_drag();
		return;
	}
	xray::ClickTarget[] targets = g_program.click_targets.array_view();
	if (payload.ptr && moved) {
		g_program.previewing = true;
		g_program.drag_x = x;
		g_program.drag_y = y;
		xray::dispatch_drop(targets, payload, x, y);
		end_drag();
		return;
	}
	end_drag();
	xray::ClickTarget target = targets[i];
	bool inside = xray::hit_target(targets, x, y) == i;
	target.fire(target.on_release, x, y);
	if (inside) target.fire(target.on_activate, x, y);
}

fn void dispatch_context(sz x, sz y) {
	if (!g_program) return;
	g_program.stamp_now();
	xray::dispatch_context(g_program.click_targets.array_view(), x, y);
}

// A registered wheel handler consumes the event. Without one it still
// reaches Model.update, including phase-only trackpad messages.
fn bool dispatch_scroll(MouseMsg mouse) {
	if (!g_program || (mouse.button != MOUSE_WHEEL_UP && mouse.button != MOUSE_WHEEL_DOWN
		&& mouse.action != MOUSE_SCROLL_PHASE)) return false;
	xray::LayoutMetrics metrics = layout_metrics();
	sz x = metrics.pixels ? mouse.px : mouse.col;
	sz y = metrics.pixels ? mouse.py : mouse.row;
	xray::ClickTarget[] targets = g_program.click_targets.array_view();
	sz hit = xray::hit_target(targets, x, y, true);
	if (hit < 0) return false;
	xray::ClickTarget target = targets[hit];
	target.local(x, y, &mouse.col, &mouse.row);
	mouse.px = xray::event_px();
	mouse.py = xray::event_py();
	g_program.scroll_event = mouse;
	target.on_scroll(target.id_ptr, target.id_str, mouse.col, mouse.row);
	return true;
}

fn MouseMsg scroll_event() => g_program.scroll_event;

// dispatch_hover walks the last drawn frame's click targets and fires
// on_hover_in / on_hover_out on targets whose rect changed side relative to
// the last pointer event. A press at (col, row) also counts as motion for
// the purposes of hover tracking — the press location becomes the new
// pointer position. (-1, -1) on the first call skips every prior target.
//
// Returns whether a hover callback or hover style went in or out, which is
// the only way a bare pointer move changes the screen.
fn bool dispatch_hover(sz col, sz row) {
	if (g_program == null) return false;
	xray::ClickTarget[] targs = g_program.click_targets.array_view();
	sz pc = g_program.hover_has_prev ? g_program.hover_prev_col : -1;
	sz pr = g_program.hover_has_prev ? g_program.hover_prev_row : -1;
	bool changed = xray::dispatch_hover(targs, col, row, targs, (sz)targs.len, pc, pr);
	g_program.hover_prev_col = col;
	g_program.hover_prev_row = row;
	g_program.hover_has_prev = true;
	return changed;
}

// ---- keyboard focus --------------------------------------------------------

// focus gives keyboard focus to the node with this ref() pointer. The
// focus state and its logic live in xray (see xray/focus.c3) and are linked
// only into programs that use them.
fn void focus(void* id) => xray::focus_set(id);

// focus_named gives keyboard focus to the node with this id() name.
fn void focus_named(String id) => xray::focus_set_named(id);

// blur leaves nothing focused.
fn void blur() => xray::focus_clear();

// is_focused reports whether the node with this ref() pointer has focus.
fn bool is_focused(void* id) => xray::focus_is(id);

// is_focused_named reports whether the node with this id() name has focus.
fn bool is_focused_named(String id) => xray::focus_is_named(id);

// has_focus reports whether any node has focus.
fn bool has_focus() => xray::focus_any();

// Follow the tree's Tab order for another navigation binding. A pending
// pointer release must not activate the control the keyboard just left.
fn bool step_focus(bool backwards = false) {
	if (!xray::g_focus_runtime || !xray::g_focus_runtime.step(backwards)) return false;
	end_drag();
	dispatch_hover(-1, -1);
	consume_event();
	request_redraw();
	return true;
}

// dispatch_focus_key moves focus on Tab and Shift-Tab when the last frame had
// anything focusable. Returns true when it took the key, which then does not
// reach update().
fn bool dispatch_focus_key(KeyMsg k) {
	if (k.action == KEY_RELEASE || k.ctrl || k.alt || k.super) return false;
	if (k.code == ESC && g_program && g_program.previewing) {
		end_drag();
		request_redraw();
		return true;
	}
	if (!xray::g_focus_runtime) return false;
	if (k.code == TAB) return step_focus(k.shift);
	if (k.action == KEY_PRESS && (k.code == ENTER || (k.code == RUNE && k.rune == ' '))) {
		if (g_program) g_program.stamp_now();
		return xray::activate_focus();
	}
	return false;
}

// frame_no returns how many times the running program has rendered the
// model's view. Tests use it to schedule fake clicks / pointer moves at a
// deterministic point in the loop, and the GUI backend keeps a parallel
// counter for the same purpose.
fn long frame_no() => g_program != null ? g_program.frame_no : 0;

// test_click schedules a synthetic left-button press at (col, row) to fire
// after the next `after_frame` render calls complete. after_frame=0 means
// "next frame"; the GUI and terminal backends both honour it through their
// own fake-click paths. The press fires through the same dispatch_click
// the real mouse uses, so target lookup, id forwarding, and the resulting
// on_click / on_hover_in chains all behave exactly as they would in a
// real session — the only thing missing is the pixel the pointer was at.
//
// Test scripts prefer this over MILKTEA_DEBUG_CLICK_AT: it is deterministic,
// has a programmatic return value, and does not depend on the env-var
// parsing happening to produce a valid cell.
fn void test_click(sz col, sz row, long after_frame) {
	if (g_program == null) return;
	g_program.test_pending_click_col = col;
	g_program.test_pending_click_row = row;
	g_program.test_pending_click_frame = g_program.frame_no + after_frame;
	g_program.test_click_armed = true;
}

// test_pointer schedules a synthetic hover at (col, row), firing after
// `after_frame` frames the same way test_click does. Useful for asserting
// that hover effects render without driving a real mouse.
fn void test_pointer(sz col, sz row, long after_frame) {
	if (g_program == null) return;
	g_program.test_pending_pointer_col = col;
	g_program.test_pending_pointer_row = row;
	g_program.test_pending_pointer_frame = g_program.frame_no + after_frame;
	g_program.test_pointer_armed = true;
}

// set_mouse_mode turns mouse reporting on or off from the next frame. A
// program starts in Options.mouse_mode.
fn void set_mouse_mode(MouseMode mode) {
	if (g_program == null) return;
	g_program.want_mouse_mode = mode;
}

// set_mouse_pixels opts in to DEC mode 1016 (SGR-Pixels mouse reporting).
// When enabled (and mouse_mode is not MOUSE_MODE_NONE), the terminal reports
// mouse coordinates in pixels relative to the terminal window in addition to
// cell coordinates; MouseMsg.px/py carry the raw 0-based pixel values while
// row/col continue to carry the cell position (converted from pixels using
// the terminal's reported window/cell size). Terminals that don't support
// mode 1016 simply ignore it and continue sending cell coordinates — in that
// case px/py stay 0 and row/col behave exactly as before this option existed.
fn void set_mouse_pixels(bool on) {
	if (g_program == null) return;
	g_program.want_mouse_pixels = on;
}

// set_report_key_events opts in to the kitty keyboard protocol's key-release
// and key-repeat reporting (progressive enhancement flag 2). When enabled,
// KeyMsg.action carries KEY_PRESS / KEY_REPEAT / KEY_RELEASE; terminals that
// don't support the kitty protocol are unaffected (the extra push/pop is
// silently ignored, same as the base kitty keyboard layer). Apps that never
// call this see byte-identical KeyMsg.action == KEY_PRESS behavior to before
// this option existed.
fn void set_report_key_events(bool on) {
	if (g_program == null) return;
	g_program.want_report_key_events = on;
}

// set_mouse_cursor sets the mouse pointer's shape by its CSS name ("pointer",
// "crosshair"), or puts the terminal's own back with "". The name is copied,
// so it need not outlive the call; one longer than MAX_MOUSE_CURSOR_LEN is
// ignored.
fn void set_mouse_cursor(String name) {
	if (g_program == null || name.len > MAX_MOUSE_CURSOR_LEN) return;
	for (sz i = 0; i < name.len; i++) g_program.want_mouse_cursor_buf[i] = name[i];
	g_program.want_mouse_cursor_len = name.len;
}

// debug_warn appends a timestamped line to milktea-debug.log.
// Only writes when the running program has debug=true; silently swallows all
// I/O errors so a logging failure never disrupts the TUI surface.
// Never touches stdout/stderr — those are the terminal rendering surface.
fn void debug_warn(String msg, String detail = "") @local {
	if (g_program == null || !g_program.debug) return;
	// Open in append mode so successive calls accumulate in one file.
	File? f = io::file::open("milktea-debug.log", "a");
	if (catch f) return;
	(void)f.write((char[])msg);
	(void)f.write((char[])" ");
	(void)f.write((char[])detail);
	(void)f.write((char[])"\n");
	(void)f.close();
}

fn Msg make_quit_msg() @local {
	return { .kind = MsgKind.QUIT };
}

// tick_msg creates a TICK message for animation/timers.
fn Msg tick_msg() {
	return { .kind = MsgKind.TICK };
}

// Common cursor characters.
const String CURSOR_BLOCK     = "\xe2\x96\x88"; // █
const String CURSOR_UNDERLINE = "\xe2\x96\x84"; // ▄
const String CURSOR_BAR       = "\xe2\x96\x82"; // ▂

// quit asks the running program to stop. It is a Cmd — the loop stops when a
// model's update() returns it — so a caller with no Cmd to return (a click
// handler, say, which is a plain void function) wants request_quit() instead.
// @nodiscard is what makes that distinction visible: `quit();` as a statement
// builds a Cmd and throws it away, which reads as "quit" and does nothing.
fn Cmd quit() @nodiscard {
	return &make_quit_msg;
}

// request_quit asks the running program to stop at the next turn, for callers
// with no Cmd to hand back — a node's click handler is a void function, and a
// window's close button is exactly that. The message goes through the send
// queue, which both backends drain every frame, so it is handled on the next
// pass of the loop rather than inside the callback that asked for it (which
// may be midway through a dispatch).
//
// Returns false when nothing is running to receive it.
// request_redraw has the running program draw a frame on its next pass,
// for a change that reached the screen by no message.
fn void request_redraw() {
	if (g_program != null) g_program.redraw_wanted = true;
}

fn bool request_quit() {
	if (g_program == null) return false;
	g_program.send(make_quit_msg());
	return true;
}

// emit writes raw terminal bytes through the same tty path the renderer uses,
// so user escapes (kitty graphics, mode sets, ...) interleave correctly with
// frame output instead of racing io::print's buffering. In test mode the
// bytes are appended to the captured output buffer like any other render.
// Must be called from the main thread (init/update/view/on_* hooks) — not
// from arbitrary threads.
fn void emit(String escape) {
	if (g_program != null && g_program.test_mode && g_program.output_buf != null) {
		g_program.output_buf.append_string(escape);
		return;
	}
	write_stdout(escape);
}

// in_alt_screen reports whether the terminal is currently showing the
// alternate screen buffer. True from the start of init() for a program run
// with Options.alt_screen, which is when the screen is entered. Useful for
// gating writes that are tied to the current screen (kitty-graphics images
// die on a screen switch) and for direct-rendering code that does not run
// under a Program.
fn bool in_alt_screen() {
	if (g_program != null) return g_program.in_alt_screen;
	return g_manual_alt_screen;
}

// frame_ms is the frame clock: the time of the init(), update() or view() call in
// progress, in monotonic milliseconds. It stays fixed for the whole call, so
// everything one view draws agrees on the instant it is drawing, and a value
// set in update() is read back in view() against the same time base.
//
// Outside a running program (a unit test, direct rendering) there is no frame,
// and frame_ms reads the live monotonic clock instead.
fn sz frame_ms() {
	if (g_program == null) return time_ms();
	return g_program.now_ms;
}

// frames_until keeps the runtime painting every frame until `deadline_ms` on
// the frame_ms() clock. This is an explicit program-wide request. Tweens
// and springs instead request one frame at a time when the active view
// reads them. Explicit requests merge, the latest
// deadline winning. Outside a program it does nothing.
fn void frames_until(sz deadline_ms) {
	if (g_program == null) return;
	if (deadline_ms > g_program.frames_until_ms) g_program.frames_until_ms = deadline_ms;
}

// stamp_now advances the frame clock to the current time. Called right before
// each model callback, never during one.
fn void Program.stamp_now(&self) {
	self.now_ms = self.clock ? self.clock() : time_ms();
}

// Cell-size accessors — the pixel size of one character cell, discovered via
// the startup probe (CSI 16 t / OSC 1337) and refreshed by runtime replies.
// 0 + cell_size_known() == false means the terminal never answered (e.g.
// alacritty, GNU Screen); callers should fall back to a guess like 10x20.
// Refreshed on WINDOW_SIZE by a fresh CSI 16 t query.
fn sz cell_width_px() {
	return (sz)g_cell_w_px;
}

fn sz cell_height_px() {
	return (sz)g_cell_h_px;
}

fn bool cell_size_known() {
	return g_cell_px_known;
}

// kitty_graphics_supported reports whether the terminal answered the kitty
// graphics protocol capability query (a=q) during the startup probe.
// Terminals that implement the protocol always reply; silence means no
// support. True as soon as any ESC_G APC reply is seen.
fn bool kitty_graphics_supported() {
	return g_tgp_replied;
}

// terminal_background reports the terminal's own background color, from the
// OSC 11 query sent during the startup probe. Terminals that do not implement
// it stay silent, so check terminal_background_known() first — the returned
// color is black when nothing answered, which is the safe assumption for a
// dark terminal but a wrong one for a light theme.
fn sz terminal_background_r() => g_term_bg_r;
fn sz terminal_background_g() => g_term_bg_g;
fn sz terminal_background_b() => g_term_bg_b;

fn bool terminal_background_known() {
	return g_term_bg_known;
}

// ============================================================
// Program options — configure a Program before run()
// ============================================================

// with_window_size sets a fixed window size, bypassing the TTY query.
fn void with_window_size(Program* self, sz w, sz h) {
	self.inject_width = w;
	self.inject_height = h;
}

// with_test_mode enables test mode: skips raw mode, cursor control,
// focus/mouse sequences, signal handling, and TTY queries.
// Output is captured to the given DString instead of stdout.
fn void with_test_mode(Program* self, DString* output) {
	self.test_mode = true;
	self.output_buf = output;
}

// with_clock replaces the clock behind frame_ms(), so a test can render an
// animation at chosen instants instead of whenever the test happens to run.
// Timers keep the real clock: this only moves what the model sees.
fn void with_clock(Program* self, ClockFn clock) {
	self.clock = clock;
}

// with_input injects raw input bytes that the event loop will consume
// instead of reading from stdin.
fn void with_input(Program* self, char[] data) {
	self.inject_input = data;
	self.inject_input_pos = 0;
}

// ============================================================
// Send — inject a message into the running event loop
// ============================================================

// send enqueues a message for the event loop to process.
//
// Thread-safe, and safe to call at any point in the program's lifetime: calls
// before run() has initialized the mutex, or after shutdown has begun, are
// silently dropped — there is no consumer to wake in either case.
//
// The handshake with shutdown is: register as in-flight, then check whether
// the program is still accepting. Shutdown does the mirror image — stop
// accepting, then wait for in-flight to drain. Registering *before* the check
// is what makes it safe; the other order would let a sender pass the check,
// stall, and then lock a mutex that shutdown had already destroyed.
//
// The ring grows when full: a burst must not discard stream chunks,
// completion messages, or requests whose producer is waiting for an answer.
fn void Program.send(Program* self, Msg msg) @feat(!MILKTEA_WEB) {
	self.send_inflight.add(1);
	if (!self.send_accepting.load()) {
		// Not running yet, or already shutting down.
		self.send_inflight.sub(1);
		return;
	}
	defer self.send_inflight.sub(1);

	self.send_mu.lock();
	// A backend that drives the loop itself (the GUI) arms send() without
	// Program.run(), so the queue is made on first use if it has none yet.
	if (self.send_queue.len == 0) {
		self.send_queue = alloc::new_array(&allocators::LIBC_ALLOCATOR, Msg, INITIAL_SEND_CAPACITY);
		self.send_head = 0;
		self.send_tail = 0;
	}
	sz capacity = self.send_queue.len;
	sz next = (self.send_head + 1) % capacity;
	if (next == self.send_tail) {
		// Producers may use a different thread-local allocator from run().
		Msg[] grown = alloc::new_array(&allocators::LIBC_ALLOCATOR, Msg, capacity * 2);
		sz count = capacity - 1;
		for (sz i = 0; i < count; i++) grown[i] = self.send_queue[(self.send_tail + i) % capacity];
		alloc::free(&allocators::LIBC_ALLOCATOR, self.send_queue.ptr);
		self.send_queue = grown;
		self.send_tail = 0;
		self.send_head = count;
		next = count + 1;
	}
	self.send_queue[self.send_head] = msg;
	self.send_head = next;
	self.send_mu.unlock();
}

// send_recv dequeues a previously sent message. Returns true if a message
// was available, false if the queue is empty.
fn bool Program.send_recv(Program* self, Msg* out) @feat(!MILKTEA_WEB) {
	self.send_mu.lock();
	if (self.send_tail == self.send_head) {
		self.send_mu.unlock();
		return false;
	}
	*out = self.send_queue[self.send_tail];
	self.send_tail = (self.send_tail + 1) % self.send_queue.len;
	self.send_mu.unlock();
	return true;
}

// dispatch processes a message through the model, returning true if QUIT was seen.
// Command chains are capped at MAX_BATCH (16) iterations. A model whose update()
// continuously returns a non-NONE Cmd will be truncated at that limit; the
// truncation is surfaced via debug_warn() so it is visible in debug mode without
// ever crashing or blocking the event loop.
fn bool dispatch(Program* self, Model model, Msg m) @private {
	if (m.kind == MsgKind.QUIT) return true;
	if (m.kind == BLUR) end_drag();
	// The "allow remote control?" dialog has the keyboard while it is up.
	if (m.kind == MsgKind.KEY && control_remote_key(m.key)) return false;
	if (m.kind == MsgKind.KEY && m.key.action != KeyAction.KEY_RELEASE && dispatch_focus_key(m.key)) return false;
	if (m.kind == MOUSE && dispatch_scroll(m.mouse)) return false;
	// A wheel notch arrives as a press, but it scrolls; it clicks nothing.
	if (m.kind == MsgKind.MOUSE && m.mouse.action == MouseAction.MOUSE_PRESS
		&& m.mouse.button == MOUSE_LEFT) {
		dispatch_click(m.mouse.col, m.mouse.row);
	}
	if (m.kind == MsgKind.MOUSE && m.mouse.action == MouseAction.MOUSE_MOTION
		&& m.mouse.button == MouseButton.MOUSE_LEFT) {
		dispatch_drag(m.mouse.col, m.mouse.row);
	}
	if (m.kind == MOUSE && m.mouse.action == MOUSE_PRESS && m.mouse.button == MOUSE_RIGHT) dispatch_context(m.mouse.col, m.mouse.row);
	if (m.kind == MOUSE && m.mouse.action == MOUSE_RELEASE && m.mouse.button != MOUSE_RIGHT) dispatch_release(m.mouse.col, m.mouse.row);
	self.stamp_now();
	if (m.kind == MsgKind.MOUSE
		&& (m.mouse.action == MouseAction.MOUSE_PRESS
			|| m.mouse.action == MouseAction.MOUSE_MOTION)) {
		dispatch_hover(m.mouse.col, m.mouse.row);
	}
	Cmd c     = model.update(m);
	sz chain = 0;
	while (c != null && chain < MAX_BATCH) {
		Msg next = c();
		if (next.kind == MsgKind.QUIT) return true;
		if (next.kind == MsgKind.NONE) break;
		self.stamp_now();
		c = model.update(next);
		chain++;
	}
	// Warn when the chain was cut off — the model may have intended more work.
	if (chain >= MAX_BATCH && c != null) {
		debug_warn("command chain exceeded MAX_BATCH; truncated");
	}
	return false;
}

// emit_sgr writes an SGR sequence to the program's output.
fn void Program.emit_sgr(Program* self, String seq) {
	if (self.test_mode) {
		if (self.output_buf != null) {
			self.output_buf.append_string(seq);
		}
	} else {
		write_stdout((char[])seq);
	}
}

// apply_mouse_pixels converts a parsed MouseMsg's row/col — which the SGR
// parser always treats as raw coordinates from the terminal — into proper
// pixel (px/py) and cell (row/col) values when DEC mode 1016 (SGR-Pixels) is
// active.
//
// The wire format for mode 1006 and 1016 is identical; only the terminal's
// interpretation of the reported x/y differs. To tell them apart without a
// side channel, this uses two signals:
//   1. If the cached window size has no pixel dimensions (ws_xpixel/ws_ypixel
//      == 0, e.g. tmux or terminals that don't populate TIOCGWINSZ pixel
//      fields), the terminal cannot be sending pixel coordinates usefully —
//      fall back to treating row/col as cell coordinates untouched.
//   2. Otherwise, if the raw coordinates already fall within the current
//      cell grid, the terminal likely ignored mode 1016 and is still sending
//      cell coordinates — again fall back untouched (px/py stay 0).
//   3. Otherwise, treat row/col as 0-based pixel coordinates: store them in
//      px/py and derive cell row/col by dividing by the per-cell pixel size.
fn void Program.apply_mouse_pixels(Program* self, MouseMsg* mouse) {
	WinSize ws = self.cached_ws;
	if (ws.ws_xpixel == 0 || ws.ws_ypixel == 0 || ws.ws_col == 0 || ws.ws_row == 0) {
		return;
	}
	if (mouse.col < (sz)ws.ws_col && mouse.row < (sz)ws.ws_row) {
		// Coordinates already fit inside the cell grid — terminal is still
		// sending cell coordinates (mode 1016 unsupported/ignored).
		return;
	}

	sz raw_x = mouse.col;
	sz raw_y = mouse.row;

	double cell_w = (double)ws.ws_xpixel / (double)ws.ws_col;
	double cell_h = (double)ws.ws_ypixel / (double)ws.ws_row;

	sz cell_col = (sz)((double)raw_x / cell_w);
	sz cell_row = (sz)((double)raw_y / cell_h);

	if (cell_col < 0) cell_col = 0;
	if (cell_col >= (sz)ws.ws_col) cell_col = (sz)ws.ws_col - 1;
	if (cell_row < 0) cell_row = 0;
	if (cell_row >= (sz)ws.ws_row) cell_row = (sz)ws.ws_row - 1;

	mouse.px = raw_x;
	mouse.py = raw_y;
	mouse.col = cell_col;
	mouse.row = cell_row;
}

// arm_timer stores a deadline in the first free timer slot. `what` names the
// caller in the debug log when every slot is taken.
fn void arm_timer(sz deadline, Cmd callback, void* owner, String what) @private {
	for (sz i = 0; i < MAX_TIMERS; i++) {
		if (!g_program.timers[i].active) {
			g_program.timers[i].active = true;
			g_program.timers[i].deadline_ms = deadline;
			g_program.timers[i].callback = callback;
			g_program.timers[i].owner = owner;
			return;
		}
	}
	debug_warn("timer table full; dropped", what);
}

// tick registers a timer that fires after delay_ms.
// Default: 16ms (~60fps) sending a TICK message.
// When all MAX_TIMERS slots are occupied the timer is silently dropped;
// enable Program.debug to surface this in milktea-debug.log.
fn Cmd tick(sz delay_ms = 16, Cmd callback = &tick_msg, void* owner = null) {
	if (g_program == null) return null;
	arm_timer(time_ms() + delay_ms, callback, owner, "tick");
	return null;
}

// snap_delay returns how long to wait from `wall` to reach the next multiple
// of `interval_ms`. Always in (0, interval_ms], so a timer re-armed exactly on
// a boundary waits a full interval rather than firing again immediately.
fn sz snap_delay(sz wall, sz interval_ms) @private {
	if (interval_ms <= 0) return 1;
	sz elapsed = wall % interval_ms;
	return elapsed == 0 ? interval_ms : interval_ms - elapsed;
}

// every registers a timer that fires at the next clock boundary (wall-clock aligned).
// Unlike tick(), the deadline is snapped to the next multiple of interval_ms,
// so successive calls stay locked to absolute time regardless of drift.
// Use for clock displays, countdowns, and periodic sync.
// Default: 16ms (~60fps) sending a TICK message.
// When all MAX_TIMERS slots are occupied the timer is silently dropped;
// enable Program.debug to surface this in milktea-debug.log.
fn Cmd every(sz interval_ms = 16, Cmd callback = &tick_msg, void* owner = null) {
	if (g_program == null) return null;
	// A zero interval would divide-by-zero on the modulo below; clamp to 1ms.
	// Semantically, 0 means "as fast as possible" — 1ms is the smallest
	// meaningful interval and avoids crashing inside the framework.
	if (interval_ms == 0) interval_ms = 1;
	// The delay is computed against the wall clock so the deadline lands on a
	// calendar boundary (a 1s display ticks exactly on :00). The stored
	// deadline is monotonic, matching what the event loop compares against —
	// mixing the two clocks in one field would make every deadline wrong by
	// the offset between them.
	sz delay;
	$if $feat(MILKTEA_WEB):
		delay = interval_ms - (sz)(web_wall_ms() % (double)interval_ms);
	$else
		delay = snap_delay(wall_time_ms(), interval_ms);
	$endif
	sz deadline = time_ms() + delay;
	arm_timer(deadline, callback, owner, "every");
	return null;
}

fn void cancel(void* owner) {
	if (g_program == null || owner == null) return;
	for (sz i = 0; i < MAX_TIMERS; i++) {
		if (g_program.timers[i].active && g_program.timers[i].owner == owner) {
			g_program.timers[i].active = false;
		}
	}
}

// close_send stops send() and frees its queue, at the end of run().
fn void Program.close_send(Program* self) @feat(!MILKTEA_WEB) {
	// Mirror image of send()'s handshake: stop accepting, then wait for
	// senders already past their check to finish. Clearing the flag alone
	// only prevents *new* entrants — a sender that had already passed the
	// check would go on to lock a mutex we had destroyed.
	//
	// The wait is bounded in practice: an in-flight sender holds the lock
	// only for a ring-buffer push, and the main thread is not holding it
	// here. Spinning with a yield is appropriate for a wait this short and
	// avoids needing a second condvar purely for teardown.
	self.send_accepting.store(false);
	while (self.send_inflight.load() > 0) {
		thread::yield();
	}
	self.send_mu.destroy();
	alloc::free(&allocators::LIBC_ALLOCATOR, self.send_queue.ptr);
	self.send_queue = {};
	g_program = null;
}

// leave_tty puts the terminal back as run() found it.
fn void Program.leave_tty(Program* self, TtyState saved) @feat(!MILKTEA_WEB) {
	if (self.mouse_pixels) {
		disable_mouse_pixels();
		self.mouse_pixels = false;
	}
	// Mirror the frame-level transition: an all-motion program turned on
	// mode 1003 rather than 1000/1002, so it needs the all-motion off
	// sequence; otherwise the terminal keeps reporting every pointer
	// move after the program exits.
	disable_mouse(self.mouse_mode == MOUSE_MODE_ALL_MOTION);
	disable_bracketed_paste();
	disable_focus();
	show_cursor();
	// Registered cleanups (e.g. kitty-graphics tile deletion) run while
	// the terminal is still usable, before raw mode is restored.
	if (g_cleanup_fn != null) g_cleanup_fn();
	write_stdout((char[])OSC_CURSOR_COLOR_RESET);
	write_stdout((char[])OSC_MOUSE_CURSOR_RESET);
	// For inline (non-alt-screen) mode the cursor is parked at the
	// top-left of the content block. Walk it down past the last
	// rendered row so the shell prompt lands on a clean line below,
	// leaving the block itself intact in the scrollback. This is a
	// relative move: the block's absolute position is unknown, and
	// assuming it starts at row 1 would jump into unrelated output.
	if (!self.in_alt_screen && self.last_content_rows > 0) {
		write_stdout((char[])"\x1b[m");
		write_stdout((char[])num::csi(self.last_content_rows - 1, 'B'));
		write_stdout((char[])"\r\n");
	}
	// Stop dereferencing this frame's fields from signal handlers before
	// it goes away — Program is a stack local in every entry point.
	teardown_signals();
	raw_mode_restore(saved);
}

// run executes the event loop for the program.
fn void? Program.run(Program* self) @feat(!MILKTEA_WEB) {
	// run() owns the alt screen: it enters when a view asks for it and exits on
	// the way out, tracking that in in_alt_screen. Entering the alt screen
	// manually beforehand desynchronizes that — in_alt_screen stays false, so
	// the view never triggers an entry and the exit path never pops back to the
	// normal buffer, stranding the terminal in the alt screen after quit.
	// An alt-screen view is all that is needed, so the manual call is always
	// redundant: reject it rather than start and wedge the terminal.
	//
	// The caller already wrote the alt-screen entry before we got here, so
	// refusing on its own would strand the terminal just as surely. Pop back to
	// the normal buffer first, so the fault surfaces on a usable terminal.
	if (g_manual_alt_screen) {
		if (!self.test_mode) exit_alt_screen();
		g_manual_alt_screen = false;
		return ALT_SCREEN_ALREADY_ENTERED~;
	}

	g_program = self;
	self.pending_len = 0;
	self.terminal_reply = {};
	self.in_alt_screen = false;

	// A piped stdin drives the program from the command line: stdin is a
	// stream of commands and stdout carries only the replies, so there is no
	// terminal to set raw, no probe, and no render output. The reader thread
	// hands whole lines to the control stream.
	// A run given --cmd is a client of one already running: it sends the
	// command and exits here.
	if (!self.test_mode) control_client();
	stdin_probe();
	bool cli_mode = CONTROL_ON && !self.test_mode && !stdin_is_tty();
	if (cli_mode) control_start(true);
	// A program on a terminal takes commands too, from a pipe of its own
	// that the reader thread watches beside stdin.
	// Asked to at once (MILKTEA_CONTROL=1), or later with the say-so of
	// whoever is at the program (see control_remote.c3).
	if (!self.test_mode && !cli_mode && control_announce()) control_start(false);
	// No OSC 22 emitted yet, which is indistinguishable from having emitted
	// the empty (reset) name — so a first frame with no cursor stays silent.
	self.last_mouse_cursor_len = 0;
	self.last_mouse_cursor_valid = true;
	self.send_head = 0;
	self.send_tail = 0;
	for (sz i = 0; i < MAX_TIMERS; i++) {
		self.timers[i] = { };
	}
	// Initialize send_mu before marking the program as accepting, so any
	// concurrent send() that observes the flag sees a valid mutex.
	// send_inflight is deliberately NOT reset here: a sender from a previous
	// run may still be decrementing it, and storing 0 over that would lose the
	// decrement and leave the counter permanently non-zero. It is balanced by
	// construction — every add(1) has a matching sub(1) — so it returns to 0
	// on its own.
	self.send_mu.init()!;
	self.send_queue = alloc::new_array(&allocators::LIBC_ALLOCATOR, Msg, INITIAL_SEND_CAPACITY);
	self.send_accepting.store(true);
	defer self.close_send();

	TtyState saved;
	// Initialise paste accumulation buffer; freed in the cleanup defer.
	self.in_paste = false;
	self.paste_buf.init(&allocators::LIBC_ALLOCATOR, 256);

	// Tracks how far setup got, so the cleanup defer below tears down exactly
	// what was built. Setup can fail partway (queue init, thread spawn), and a
	// defer registered after the failing statement never runs — so the restore
	// must be armed before the terminal is touched, not after setup completes.
	bool tty_raw       = false;
	bool queue_created = false;
	bool reader_running = false;

	if (!self.test_mode && !cli_mode) {
		saved = raw_mode_enter()!;
		tty_raw = true;
	}

	// Armed immediately: from here on, every exit path restores the terminal.
	// The defer is a call, since C3 copies a defer to every exit.
	defer if (tty_raw) self.leave_tty(saved);

	if (!self.test_mode && !cli_mode) {
		hide_cursor();
		enable_focus();
		enable_bracketed_paste();

		// Probe cell pixel size + kitty graphics support. Runs before the
		// reader thread so it owns stdin; keystrokes typed during the probe
		// are preserved by re-injecting the leftovers into the pending buffer.
		char[64] probe_leftover;
		sz probe_leftover_len = probe_terminal_caps(probe_leftover[..]);

		for (sz i = 0; i < probe_leftover_len; i++) {
			self.pending[self.pending_len++] = probe_leftover[i];
		}
	}
	// In CLI mode too there are signals, and the reader thread turns piped
	// bytes into command lines. It starts after the probe, which owns stdin.
	if (!self.test_mode) {
		setup_signals(saved, &self.in_alt_screen);
		input_queue_init(&g_input_queue)!;
		queue_created = true;
		thread::Thread.create(&self.reader_thread, &input_reader_fn, &g_input_queue)!;
		reader_running = true;
	}

	// Defers live at function scope so they run after the event loop exits,
	// not when the if-block above closes (C3 defer is block-scoped).
	defer {
		// Free the paste accumulation buffer regardless of test mode.
		self.paste_buf.free();

		// Tree-layout buffers. A View built by draw() points into draw_buf,
		// so these outlive the last frame and are released only here.
		if (self.draw_buf != null) {
			self.draw_buf.destroy();
			mem::free(self.draw_buf);
			self.draw_buf = null;
		}
		if (self.draw_scratch != null) {
			self.draw_scratch.destroy();
			mem::free(self.draw_scratch);
			self.draw_scratch = null;
		}
		self.cancel_press();
		self.click_targets.free();
		if (xray::g_focus_runtime != null) xray::g_focus_runtime.free();

		if (self.renderer != null) {
			self.renderer.destroy();
			mem::free(self.renderer);
			self.renderer = null;
		}
		// Two-phase shutdown: first signal the reader to stop, then join
		// it so we never call input_queue_destroy while the reader thread
		// may still be executing input_queue_push / input_queue_is_closed
		// (which lock the mutex — destroying a locked mutex is UB on most
		// POSIX implementations and all ARM memory models).
		if (queue_created) {
			input_queue_close(&g_input_queue);
			if (reader_running) self.reader_thread.join();
			input_queue_destroy(&g_input_queue);
		}
	}
	defer {
		if (&self.model.on_destroy) self.model.on_destroy();
	}
	defer {
		// Kitty keyboard stacks belong to the active screen, so pop before leaving it.
		if (!self.test_mode) {
			if (self.report_key_events) {
				disable_kitty_key_events();
				self.report_key_events = false;
			}
			disable_kitty_keyboard();
		}
		if (self.in_alt_screen) {
			if (self.test_mode) {
				if (self.output_buf != null) {
					self.output_buf.append_string(SGR_ALT_OFF);
				}
			} else {
				exit_alt_screen();
			}
		}
	}

	// Enter the alt screen before init() so a model can emit screen-tied
	// output (graphics images die on a screen switch) from its first frame.
	// The defer above owns the matching exit, and setup_signals() has the
	// address of in_alt_screen so a fatal signal exits too.
	if (self.options.alt_screen && !cli_mode) {
		self.emit_sgr(SGR_ALT_ON);
		self.in_alt_screen = true;
	}

	if (!self.test_mode && !cli_mode) enable_kitty_keyboard();

	set_mouse_mode(self.options.mouse_mode);
	set_mouse_pixels(self.options.mouse_pixels);
	set_report_key_events(self.options.report_key_events);
	set_mouse_cursor(self.options.mouse_cursor);

	self.event_loop(cli_mode);
}

// event_loop runs the program from init until it quits or its input ends.
// It is apart from run() because C3 copies run()'s teardown defers to every
// return, and this loop has a dozen.
fn void Program.event_loop(Program* self, bool cli_mode) @feat(!MILKTEA_WEB) {
	self.stamp_now();
	Cmd c0 = null;
	if (&self.model.init) c0 = self.model.init();
	if (c0 != null) {
		Msg m0 = c0();
		if (m0.kind != MsgKind.NONE && dispatch(self, self.model, m0)) return;
	}

	if (&self.model.on_mount) {
		self.stamp_now();
		self.model.on_mount();
	}

	// Determine initial window size
	WinSize initial_ws;
	if (self.inject_width > 0 && self.inject_height > 0) {
		initial_ws.ws_col = (ushort)self.inject_width;
		initial_ws.ws_row = (ushort)self.inject_height;
	} else if (!self.test_mode) {
		initial_ws = get_window_size();
		if (initial_ws.ws_col == 0) initial_ws.ws_col = 80;
		if (initial_ws.ws_row == 0) initial_ws.ws_row = 24;
	} else {
		initial_ws.ws_col = 80;
		initial_ws.ws_row = 24;
	}
	self.cached_ws = initial_ws;

	// Create xray renderer for differential rendering (non-test, non-CLI mode)
	if (!self.test_mode && !cli_mode) {
		// Start at a single row. The first frame resizes to whatever the view
		// actually needs — growing from 1 costs one newline burst, whereas
		// starting at full terminal height would make an inline app shrink
		// (and erase) rows it never owned.
		self.renderer = xray::new_renderer((sz)initial_ws.ws_col, 1, &write_stdout);
		if (should_support_sync_output()) {
			self.renderer.set_sync_supported(true);
		}
	}

	Msg init_wmsg = { .kind = MsgKind.WINDOW_SIZE, .window_size = { (sz)initial_ws.ws_col, (sz)initial_ws.ws_row } };
	if (dispatch(self, self.model, init_wmsg)) return;

	// Render initial view
	self.render_current_view();

	char[256] tmp;

	while (true) {
		// Fire expired timers
		bool dirty = self.redraw_wanted;
		self.redraw_wanted = false;
		sz now     = time_ms();
		for (sz i = 0; i < MAX_TIMERS; i++) {
			if (self.timers[i].active && now >= self.timers[i].deadline_ms) {
				Cmd cb = self.timers[i].callback;
				void* owner = self.timers[i].owner;
				self.timers[i].active = false;
				Msg m = cb();
				m.owner = owner;
				if (m.kind != MsgKind.NONE && dispatch(self, self.model, m)) return;
				dirty = true;
				now = time_ms();
			}
		}

		// Read input — from injected buffer, the reader thread queue, or stdin
		sz n = 0;
		if (self.test_mode) {
			n = self.drain_inject_input(tmp[..]);
		} else {
			n = input_queue_drain(&g_input_queue, tmp[..]);
			// Check for bytes the reader thread dropped due to a full ring buffer.
			// We read and reset the counter here (main thread only) to avoid touching
			// g_program from the reader thread where it would be racy.
			sz idropped = input_queue_take_dropped(&g_input_queue);
			if (idropped > 0) {
				@pool() {
					debug_warn("input ring full; bytes dropped by the reader thread:", num::str(idropped));
				};
			}
		}

		// Drain Send()-injected messages
		Msg injected;
		while (self.send_recv(&injected)) {
			if (dispatch(self, self.model, injected)) return;
			dirty = true;
		}

		if (!self.test_mode && g_win_resized.load(RELAXED)) {
			g_win_resized.store(false, RELAXED);
			WinSize ws = get_window_size();
			self.cached_ws = ws;
			// Cell pixels may change independently of the row/col count (font
			// zoom). CSI 16 t is answered asynchronously and lands in the shared
			// cell-size state via the key parser.
			if (ws.ws_col > 0) write_stdout((char[])"\x1b[16t");
			if (self.renderer != null) {
				self.renderer.resize((sz)ws.ws_col, (sz)ws.ws_row);
			}
			Msg wm = { .kind = MsgKind.WINDOW_SIZE, .window_size = { (sz)ws.ws_col, (sz)ws.ws_row } };
			if (dispatch(self, self.model, wm)) return;
			dirty = true;
		}

		if (n > 0) {
			sz copied = 0;
			for (sz i = 0; i < n && self.pending_len < self.pending.len; i++) {
				self.pending[self.pending_len++] = tmp[(sz)i];
				copied++;
			}
			// Warn when the pending buffer filled up before all bytes were copied.
			// This normally means a very long escape sequence or burst of input
			// arrived faster than the parser can consume it.
			if (copied < n) {
				@pool() {
					debug_warn("pending buffer full; input bytes dropped:", num::str(n - copied));
				};
			}
		}

		// New bytes resolve (or restart) the lone-ESC ambiguity, so the
		// hold timer must start over.
		if (n > 0) self.esc_deadline_ms = 0;

		bool stuck   = false;
		bool reparse = true;
		while (reparse) {
			reparse = false;
			stuck   = false;

			// ---- Paste accumulation ----
			// While inside a bracketed paste, scan the pending buffer for the
			// terminator ESC[201~ rather than running parse_key byte-by-byte.
			// This ensures raw pasted bytes (including ESC sequences) are never
			// misinterpreted as key events.
			//
			// The terminator is 6 bytes: \x1b [ 2 0 1 ~
			// We may need to withhold the last 5 bytes (len-1 of the terminator)
			// when a read ends mid-terminator so we can recognise it on the next read.
			while (self.in_paste && self.pending_len > 0) {
				// Safety cap: discard bytes beyond 1 MB of paste content.
				// (1 MB = 1 048 576 bytes)
				const sz PASTE_MAX = 1048576;
				const char[] PASTE_TERM = "\x1b[201~";
				const sz PASTE_TERM_LEN = 6; // \x1b [ 2 0 1 ~

				// Scan for the terminator in pending.
				// found = true and term_pos = byte offset when the terminator is present.
				bool found = false;
				sz term_pos = 0;
				for (sz i = 0; i + PASTE_TERM_LEN <= self.pending_len; i++) {
					bool match = true;
					for (sz j = 0; j < PASTE_TERM_LEN; j++) {
						if (self.pending[i + j] != PASTE_TERM[j]) {
							match = false;
							break;
						}
					}
					if (match) {
						term_pos = i;
						found = true;
						break;
					}
				}

				if (found) {
					// Found the terminator: append everything before it.
					if (term_pos > 0) {
						if (self.paste_buf.len() + term_pos <= PASTE_MAX) {
							self.paste_buf.append_bytes(self.pending[:term_pos]);
						} else {
							debug_warn("bracketed paste exceeded 1 MB; bytes dropped");
						}
					}
					// Consume bytes before + the terminator itself.
					sz consume = term_pos + PASTE_TERM_LEN;
					self.drop_pending(consume);

					// Emit ONE PASTE message; str_view is valid during dispatch
					// because paste_buf is not touched again until after return.
					Msg pm;
					pm.kind  = MsgKind.PASTE;
					pm.paste = self.paste_buf.str_view();
					if (dispatch(self, self.model, pm)) return;
					dirty = true;

					// Reset paste state.
					self.paste_buf.clear();
					self.in_paste = false;
				} else {
					// Terminator not (fully) in pending. Withhold the last
					// (PASTE_TERM_LEN - 1) bytes in case they are a partial
					// terminator prefix split across reads. But only withhold
					// bytes that actually are a prefix of the terminator.
					//
					// Strategy: find the longest suffix of pending that is a
					// prefix of the terminator, withhold exactly that many bytes.
					sz safe = self.pending_len; // how many bytes we can safely consume
					for (sz prefix_len = PASTE_TERM_LEN - 1; prefix_len >= 1; prefix_len--) {
						// Check if the last prefix_len bytes of pending match
						// the first prefix_len bytes of the terminator.
						if (prefix_len > self.pending_len) continue;
						sz start = self.pending_len - prefix_len;
						bool match = true;
						for (sz j = 0; j < prefix_len; j++) {
							if (self.pending[start + j] != PASTE_TERM[j]) {
								match = false;
								break;
							}
						}
						if (match) {
							safe = start;
							break;
						}
					}

					// Append the safe portion to paste_buf.
					if (safe > 0) {
						if (self.paste_buf.len() + safe <= PASTE_MAX) {
							self.paste_buf.append_bytes(self.pending[:safe]);
						} else {
							debug_warn("bracketed paste exceeded 1 MB; bytes dropped");
							safe = self.pending_len; // consume all to make progress
						}
						self.drop_pending(safe);
					} else {
						// The entire pending buffer is a potential terminator prefix;
						// leave it in place and wait for more input.
						stuck = true;
					}
					break; // wait for more input in either case
				}
			}

			// ---- Normal key parsing (only when not in paste mode) ----
			while (!self.in_paste && self.pending_len > 0) {
				if (self.terminal_reply.active || (self.pending_len >= 2 &&
					self.pending[0] == 0x1b && (self.pending[1] == ']' || self.pending[1] == '_'))) {
					sz prefix = 0;
					if (!self.terminal_reply.active) {
						self.terminal_reply.begin(self.pending[1] == ']');
						prefix = 2;
					}
					sz consumed = prefix + self.terminal_reply.consume(self.pending[prefix:self.pending_len-prefix]);
					self.drop_pending(consumed);
					if (self.terminal_reply.active) { stuck = true; break; }
					continue;
				}
				ParseResult pr = parse_key(self.pending[:self.pending_len]);
				if (pr.consumed == 0) {
					stuck = true;
					break;
				}

				self.drop_pending(pr.consumed);

				if (pr.kind == MsgKind.PASTE_START) {
					// Enter paste accumulation mode; inner loop above handles the rest.
					if (self.in_paste) {
						// Nested PASTE_START while already in paste — ignore gracefully.
						debug_warn("bracketed paste: PASTE_START while already in paste mode; ignored");
					} else {
						self.in_paste = true;
					}
					reparse = true;
					break; // switch to paste loop on next iteration
				} else if (pr.kind == MsgKind.PASTE_END) {
					// PASTE_END outside of paste — spurious, ignore.
					debug_warn("bracketed paste: PASTE_END received outside of paste mode; ignored");
					continue;
				}

				if (pr.key.code == KeyCode.NONE && pr.kind == MsgKind.KEY) continue;

				Msg m;
				if (pr.kind == MsgKind.FOCUS) {
					m.kind = MsgKind.FOCUS;
					if (&self.model.on_focus) self.model.on_focus();
				} else if (pr.kind == MsgKind.BLUR) {
					m.kind = MsgKind.BLUR;
					if (&self.model.on_blur) self.model.on_blur();
				} else if (pr.kind == MsgKind.MOUSE) {
					m.kind = MsgKind.MOUSE;
					m.mouse = pr.mouse;
					if (self.mouse_pixels) {
						self.apply_mouse_pixels(&m.mouse);
					}
				} else {
					m.kind = MsgKind.KEY;
					m.key = pr.key;
				}
				if (dispatch(self, self.model, m)) return;
				dirty = true;
			}

			// ESC-hold: pending starts with an ambiguous lone ESC. Hold it
			// briefly so the rest of a split escape sequence can arrive;
			// on timeout, flush it as a real ESC key and re-parse the rest.
			// Only applies when not in paste mode (in paste mode, bytes are raw).
			if (!self.in_paste && stuck && self.pending_len > 0 && self.pending[0] == 0x1b) {
				now = time_ms();
				if (self.esc_deadline_ms == 0) self.esc_deadline_ms = now + ESC_HOLD_MS;
				// In test mode, exhausted injected input means nothing more
				// is ever coming — flush immediately to stay deterministic.
				bool flush = self.test_mode
					? self.inject_input_pos >= self.inject_input.len
					: now >= self.esc_deadline_ms;
				if (flush) {
					self.esc_deadline_ms = 0;
					self.drop_pending(1);
					Msg em = { .kind = MsgKind.KEY, .key = { KeyCode.ESC, 0, false, false, false, KeyAction.KEY_PRESS, false } };
					if (dispatch(self, self.model, em)) return;
					dirty   = true;
					reparse = true;
				}
			} else if (!self.in_paste) {
				self.esc_deadline_ms = 0;
			}
		}

		if (dirty) {
			self.render_current_view();
		}

		// A scripted click or pointer move (test_click, test_pointer) waits a
		// number of frames, so while one is armed every pass renders one.
		if (self.test_armed() && self.fire_test_events()) return;


		// In test mode there is no reader thread and no wall-clock waiting, so
		// once the injected input is consumed, the pending buffer is drained
		// and no timer is armed, nothing can ever produce another message.
		// Without this the loop spins at 100% CPU forever whenever a model
		// under test doesn't return quit() — one bad test hangs the suite.
		if (self.test_mode && self.inject_input_pos >= self.inject_input.len && self.pending_len == 0
			&& !self.has_active_timer() && self.send_head == self.send_tail && !self.test_armed()) {
			return;
		}

		control_poll();

		// Stdin reached EOF (piped input exhausted, or the terminal went away)
		// and everything already received has been processed. No further input
		// can arrive, so blocking again would spin — input_queue_wait returns
		// immediately once the queue is closed. Timers still keep the program
		// alive, so an animation driven purely by tick() is unaffected.
		if (!self.test_mode && (input_queue_is_closed(&g_input_queue) || control_ended()) && self.pending_len == 0
			&& !self.has_active_timer() && self.send_head == self.send_tail && !self.test_armed()
			&& !control_busy()) {
			return;
		}

		// Block until input arrives or the next timer fires — avoids busy-waiting.
		if (!self.test_mode && (self.pending_len == 0 || stuck)) {
			// A command line wakes the loop as a key does (control_watch),
			// so it only stays awake while commands are still to be handled.
			// A message a command sent (quit) is handled on the next pass.
			sz wait_ms = control_busy() || self.redraw_wanted || self.send_head != self.send_tail ? 0 : 1000;
			now = time_ms();
			for (sz i = 0; i < MAX_TIMERS; i++) {
				if (self.timers[i].active) {
					sz remaining = self.timers[i].deadline_ms > now ? self.timers[i].deadline_ms - now : 0;
					if (remaining < wait_ms) wait_ms = remaining;
				}
			}
			// Wake in time to flush a held lone ESC at its deadline
			if (self.esc_deadline_ms != 0) {
				sz remaining = self.esc_deadline_ms > now ? self.esc_deadline_ms - now : 0;
				if (remaining < wait_ms) wait_ms = remaining;
			}
			// When stuck on incomplete data, cap wait to avoid long hangs
			if (stuck && wait_ms > 100) wait_ms = 100;
			if (self.test_armed()) wait_ms = 0;
			if (wait_ms > 0) {
				input_queue_wait(&g_input_queue, wait_ms);
			}
		}
	}
}

// drop_pending removes the first n bytes of pending, which were handled.
fn void Program.drop_pending(Program* self, sz n) {
	self.pending_len -= n;
	mem::move(&self.pending, &self.pending[n], self.pending_len);
}

fn bool Program.test_armed(Program* self) @inline => self.test_click_armed || self.test_pointer_armed;

// fire_test_events sends whichever scripted click or pointer move has reached
// its frame through dispatch(), as a real mouse event, then renders, which
// also counts the frame the others are waiting for. Returns true on quit.
fn bool Program.fire_test_events(Program* self) @feat(!MILKTEA_WEB) {
	if (self.test_click_armed && self.frame_no >= self.test_pending_click_frame) {
		self.test_click_armed = false;
		Msg m = { .kind = MsgKind.MOUSE, .mouse = { .button = MouseButton.MOUSE_LEFT,
			.action = MouseAction.MOUSE_PRESS, .row = self.test_pending_click_row,
			.col = self.test_pending_click_col } };
		if (dispatch(self, self.model, m)) return true;
	}
	if (self.test_pointer_armed && self.frame_no >= self.test_pending_pointer_frame) {
		self.test_pointer_armed = false;
		Msg m = { .kind = MsgKind.MOUSE, .mouse = { .button = MouseButton.MOUSE_NONE,
			.action = MouseAction.MOUSE_MOTION, .row = self.test_pending_pointer_row,
			.col = self.test_pending_pointer_col } };
		if (dispatch(self, self.model, m)) return true;
	}
	self.render_current_view();
	return false;
}

// has_active_timer reports whether any timer slot is armed.
fn bool Program.has_active_timer(Program* self) {
	for (sz i = 0; i < MAX_TIMERS; i++) {
		if (self.timers[i].active) return true;
	}
	return false;
}

// mouse_cursor_matches reports whether `name` is already the emitted OSC 22
// cursor shape. A name too long to cache never matches, so it re-emits each
// frame — correct, just not deduplicated.
fn bool Program.mouse_cursor_matches(Program* self, String name) {
	if (!self.last_mouse_cursor_valid) return false;
	if (name.len > MAX_MOUSE_CURSOR_LEN) return false;
	if (name.len != self.last_mouse_cursor_len) return false;
	for (sz i = 0; i < name.len; i++) {
		if (self.last_mouse_cursor_buf[i] != name[i]) return false;
	}
	return true;
}

// remember_mouse_cursor copies `name` into the owned buffer. Names longer than
// the buffer record a length of 0, so the next frame compares unequal and
// re-emits rather than matching a truncated prefix.
fn void Program.remember_mouse_cursor(Program* self, String name) {
	if (name.len > MAX_MOUSE_CURSOR_LEN) {
		self.last_mouse_cursor_valid = false;
		return;
	}
	for (sz i = 0; i < name.len; i++) {
		self.last_mouse_cursor_buf[i] = name[i];
	}
	self.last_mouse_cursor_len = name.len;
	self.last_mouse_cursor_valid = true;
}

// view_content_rows returns how many terminal rows a view's content occupies.
// For the cell path that is the grid height; for the string path it is the
// newline count plus one. Inline rendering needs this to size the screen
// buffer to the content rather than to the terminal.
fn sz view_content_rows(View v) @private {
	if (v.cells.ptr != null) return v.cells_height;
	sz rows = 1;
	for (sz i = 0; i < v.content.len; i++) {
		if (v.content[i] == '\n') rows++;
	}
	return rows;
}

// skip_escape returns the index just past the escape sequence starting at
// start, which must point at ESC. OSC, DCS and APC bodies run until BEL or ST
// and contain letters of their own, so they are scanned separately from a CSI,
// whose payload cannot contain anything above 0x7e.
fn sz skip_escape(String s, sz start) @private {
	sz i = start + 1; // past ESC
	if (i >= s.len) return s.len;

	char kind = s[i];
	if (kind == ']' || kind == 'P' || kind == '_' || kind == '^' || kind == 'X') {
		i++;
		while (i < s.len) {
			if (s[i] == 0x07) return i + 1; // BEL
			if (s[i] == 0x1b && i + 1 < s.len && s[i + 1] == '\\') return i + 2; // ST
			i++;
		}
		return s.len;
	}
	if (kind == '[') {
		i++;
		while (i < s.len) {
			if (s[i] >= 0x40 && s[i] <= 0x7e) return i + 1;
			i++;
		}
		return s.len;
	}
	// Two-byte escapes (ESC M, ESC 7, ...) and anything unrecognised.
	return i + 1;
}

// view_content_cols returns the widest display column the view's content
// reaches. Inline blocks are sized to this rather than the terminal width so
// the renderer never paints trailing blanks over columns it does not own.
fn sz view_content_cols(View v) @private {
	if (v.cells.ptr != null) return v.cells_width;
	sz widest = 0;
	sz cur = 0;
	sz i = 0;
	while (i < v.content.len) {
		char c = v.content[i];
		// Escape sequences occupy no display columns.
		if (c == 0x1b) {
			i = skip_escape(v.content, i);
			continue;
		}
		if (c == '\n') {
			if (cur > widest) widest = cur;
			cur = 0;
			i++;
			continue;
		}
		if (c == '\r') {
			cur = 0;
			i++;
			continue;
		}
		// A tab is counted as one column, as it was before widths were
		// measured per codepoint. Its real advance depends on the current
		// column, which this pass does not model.
		if (c == '\t') {
			cur += 1;
			i++;
			continue;
		}
		// Count display columns, not bytes: a wide glyph takes two.
		uint cp;
		sz n = utf8::decode(v.content[i..], &cp);
		if (n <= 0) n = 1;
		cur += xray::char_width(cp);
		i += n;
	}
	if (cur > widest) widest = cur;
	return widest;
}

// resize_inline grows or shrinks the inline content block to `rows`.
//
// Growing needs blank lines to exist below the cursor before the renderer can
// address them: at the bottom of the screen the terminal would otherwise
// scroll under us and every tracked row would be off by one. Emitting the
// newlines first, then returning to the block's top-left, makes the space
// real and keeps the origin correct whether or not the screen scrolled.
fn void Program.resize_inline(Program* self, xray::Renderer* r, sz rows, sz cols) {
	sz old_rows = r.screen.height;
	if (rows > old_rows) {
		DString grow = dstring::temp();
		for (sz i = old_rows; i < rows; i++) grow.append_char('\n');
		// Come back up to the top-left of the (now taller) block.
		if (rows > 1) grow.append_string(num::csi(rows - 1, 'A'));
		grow.append_char('\r');
		write_stdout((char[])grow.str_view());
	} else if (rows < old_rows) {
		// Shrinking: erase the rows we are giving back before forgetting
		// about them, or their content would linger above the prompt.
		DString shrink = dstring::temp();
		for (sz i = rows; i < old_rows; i++) {
			shrink.append_string("\x1b[1B\r\x1b[K");
		}
		if (old_rows > rows) shrink.append_string(num::csi(old_rows - rows, 'A'));
		shrink.append_char('\r');
		write_stdout((char[])shrink.str_view());
	}
	r.resize(cols, rows);
}

// All backends start a fresh set of animation requests before building the
// view. Sampling a moving value anywhere in the active tree, including a
// Content.render callback, requests just the next frame. Reads in update()
// or a click callback cannot keep an inactive component alive.
fn View Program.draw_model(&self, Model model, bool inline_mode = false) {
	self.stamp_now();
	self.motion_frame = false;
	Node* previous = self.frame_overlays;
	self.frame_overlays = null;
	defer self.frame_overlays = previous;
	Node* root = model.view();
	View v = inline_mode ? draw_inline(root) : draw(root);
	if (self.motion_frame && (v.repaint_ms <= 0 || v.repaint_ms > FRAME_MS)) v.repaint_ms = FRAME_MS;
	return v;
}

fn void motion_frame() @private {
	if (g_program != null) g_program.motion_frame = true;
}

// schedule_repaint arms the runtime's one repaint timer after each frame: at
// the rate the drawn tree animates at (`ms`, from Node.animate), or every
// frame while something is still on its way (see frames_until), whichever is
// sooner. Cancel first: every frame re-arms it, and without that each would
// leave another timer behind. The program doubles as the owner token.
fn void Program.schedule_repaint(&self, sz ms) {
	cancel(self);
	if (self.now_ms < self.frames_until_ms && (ms <= 0 || FRAME_MS < ms)) ms = FRAME_MS;
	if (ms <= 0) return;
	// Land on the next multiple of the interval on the monotonic clock, the
	// one frame_ms() reads. Content that picks its frame from frame_ms() then changes on
	// every repaint and holds each frame for exactly one interval; a delay
	// counted from the end of this frame would drift against it and now and
	// then show a frame twice.
	sz t = time_ms();
	tick(snap_delay(t, ms), &repaint_msg, self);
}

// repaint_msg is what the repaint timer delivers: no message at all, so the
// runtime paints again without calling update(). Nothing changed in the
// model; only the time it is drawn at.
fn Msg repaint_msg() @local => {};

// render_current_view renders the model's current view, handling
// alt-screen transitions and output routing (stdout vs capture buffer).
// In non-test mode, uses xray's differential renderer with synchronized output.
fn void Program.render_current_view(Program* self) @feat(!MILKTEA_WEB) {
	self.frame_no++;
	@pool() {
		View v = self.draw_model(self.model, !self.options.alt_screen);
		self.schedule_repaint(v.repaint_ms);
		// Enable/disable mouse reporting when mouse_mode changes
		if (self.want_mouse_mode != self.mouse_mode) {
			if (self.want_mouse_mode == MOUSE_MODE_NONE) {
				self.emit_sgr(self.mouse_mode == MOUSE_MODE_ALL_MOTION ? SGR_MOUSE_ALL_OFF : SGR_MOUSE_SGR_OFF);
				// Mouse reporting itself was just turned off — 1016 no longer
				// applies. Reset it so re-enabling mouse_mode later re-asserts
				// it explicitly rather than relying on terminal state.
				if (self.mouse_pixels) {
					self.emit_sgr(SGR_MOUSE_PIXELS_OFF);
				}
			} else {
				self.emit_sgr(self.want_mouse_mode == MOUSE_MODE_ALL_MOTION ? SGR_MOUSE_ALL_ON : SGR_MOUSE_SGR_ON);
				// Re-assert pixel reporting: some terminals reset SGR-Pixels
				// mode (1016) when the base mouse tracking mode changes, so
				// if pixel mode is on, turn it back on here too.
				if (self.mouse_pixels) {
					self.emit_sgr(SGR_MOUSE_PIXELS_ON);
				}
			}
			self.mouse_mode = self.want_mouse_mode;
		}
		// Enable/disable SGR-Pixels mouse reporting (DEC mode 1016) when
		// mouse_pixels changes. Only meaningful while mouse_mode is active;
		// still track the flag even if mouse_mode is currently NONE so it
		// gets asserted the moment mouse_mode turns on (handled above).
		if (self.want_mouse_pixels != self.mouse_pixels) {
			if (self.want_mouse_pixels) {
				if (self.want_mouse_mode != MOUSE_MODE_NONE) {
					self.emit_sgr(SGR_MOUSE_PIXELS_ON);
				}
			} else {
				if (self.mouse_mode != MOUSE_MODE_NONE) {
					self.emit_sgr(SGR_MOUSE_PIXELS_OFF);
				}
			}
			self.mouse_pixels = self.want_mouse_pixels;
		}
		// Enable/disable kitty key event reporting (press/repeat/release) when
		// report_key_events changes. Pushed/popped as an extra enhancement layer
		// on top of the base disambiguate layer pushed at startup.
		if (self.want_report_key_events != self.report_key_events) {
			if (self.want_report_key_events) {
				self.emit_sgr(SGR_KITTY_KEY_EVENTS_ON);
			} else {
				self.emit_sgr(SGR_KITTY_KEY_EVENTS_OFF);
			}
			self.report_key_events = self.want_report_key_events;
		}
		if (self.test_mode) {
			if (self.output_buf != null) {
				render_view_to(v, self.output_buf);
			}
		} else {
			// Use xray renderer for differential output
			xray::Renderer* r = self.renderer;
			if (r != null) {
				// Select the coordinate model. An alt-screen program owns
				// the terminal and addresses it absolutely; an inline one
				// shares the screen with the user's scrollback and must
				// position relative to where it started.
				xray::PositionMode want = self.options.alt_screen
					? xray::PositionMode.ABSOLUTE
					: xray::PositionMode.RELATIVE;
				if (r.screen.position_mode != want) r.set_position_mode(want);

				// An inline buffer is exactly as tall as its content: the
				// rows below it are the user's, not ours to paint or clear.
				// Alt-screen keeps the full terminal height.
				if (!self.options.alt_screen) {
					sz want_rows = view_content_rows(v);
					if (want_rows < 1) want_rows = 1;
					// Never exceed the terminal: a block taller than the
					// screen cannot be addressed relatively without scrolling.
					if (want_rows > (sz)self.cached_ws.ws_row) want_rows = (sz)self.cached_ws.ws_row;
					sz want_cols = view_content_cols(v);
					if (want_cols < 1) want_cols = 1;
					if (want_cols > (sz)self.cached_ws.ws_col) want_cols = (sz)self.cached_ws.ws_col;
					if (want_rows != r.screen.height || want_cols != r.screen.width) {
						self.resize_inline(r, want_rows, want_cols);
					}
				} else if (r.screen.height != (sz)self.cached_ws.ws_row) {
					r.resize((sz)self.cached_ws.ws_col, (sz)self.cached_ws.ws_row);
				}

				// Clear the screen buffer and write new content
				if (v.cells.ptr != null) {
					// Direct cell path — write cells straight into the screen buffer.
					// No string building, no CSI parsing. The diff engine handles the rest.
					// cells_width/cells_height travel in the View separately from
					// the cells slice, so they can overstate it — a resize that
					// reallocates the grid between building a View and rendering
					// it is enough. The per-cell loop this replaced indexed
					// through bounds-checked slice access, so a stale pair was
					// survivable; mem::copy takes raw pointers and a byte count,
					// so the same staleness walks off the allocation. Bound every
					// extent by what the slices actually hold.
					sz src_w = v.cells_width;
					sz cols  = src_w > r.screen.width ? r.screen.width : src_w;
					sz rows  = v.cells_height;
					if (rows > r.screen.height) rows = r.screen.height;
					sz src_rows = src_w > 0 ? v.cells.len / src_w : 0;
					if (rows > src_rows) rows = src_rows;
					sz dst_rows = r.screen.width > 0 ? r.screen.cells.len / r.screen.width : 0;
					if (rows > dst_rows) rows = dst_rows;
					if (rows > (sz)r.screen.dirty_lines.len) rows = (sz)r.screen.dirty_lines.len;

					if (rows > 0 && cols > 0) {
						// Strided copy row-by-row
						sz row_bytes = cols * xray::Cell::size;
						xray::Cell empty = xray::empty_cell();
						for (sz row = 0; row < rows; row++) {
							mem::copy(r.screen.cells.ptr + row * r.screen.width, v.cells.ptr + row * src_w, row_bytes);
							for (sz col = cols; col < r.screen.width; col++) {
								r.screen.cells[row * r.screen.width + col] = empty;
							}
							r.screen.dirty_lines[row] = true;
						}
					}

					// Clear any untouched bottom rows
					if (rows < r.screen.height) {
						r.screen.clear_range(rows, r.screen.height);
					}
					self.last_content_rows = rows;
				} else {
					// String path — parse ANSI content into screen buffer.
					String content = v.content;
					r.screen.clear();
					sz cur_row   = 0;
					sz col       = 0;
					sz line_start = 0;
					for (sz i = 0; i <= content.len; i++) {
						if (i == content.len || content[i] == '\n') {
							sz line_len = i - line_start;
							if (line_len > 0) {
								String line = content[line_start:line_len];
								if (line.len > 0 && line[0] == '\r') {
									line = line[1..];
								}
								r.screen.render_ansi_string(col, cur_row, line, xray::default_style());
							}
							cur_row++;
							col = 0;
							line_start = i + 1;
						}
					}
					self.last_content_rows = cur_row;
				}

				// Cursor positioning (CUP) is emitted after end_frame, below.
				r.end_frame();

				// Emit OSC 22 mouse cursor shape when it changes.
				String mouse_cursor = (String)self.want_mouse_cursor_buf[:self.want_mouse_cursor_len];
				if (!self.mouse_cursor_matches(mouse_cursor)) {
					if (mouse_cursor.len > 0) {
						write_stdout((char[])mouse_cursor_seq(mouse_cursor));
					} else {
						write_stdout((char[])OSC_MOUSE_CURSOR_RESET);
					}
					self.remember_mouse_cursor(mouse_cursor);
				}

				// Emit cursor positioning and shape after the diff frame
				if (v.has_cursor) {
					DString cursor_seq = dstring::temp();
					append_cursor(&cursor_seq, v);
					cursor_seq.append_string(SGR_SHOW_CURSOR);
					write_stdout((char[])cursor_seq.str_view());
				} else if (self.options.alt_screen) {
					// Park the hidden cursor at top-left to prevent artifacts in some terminals
					write_stdout("\x1b[1;1H");
				}
			}
			// No renderer means CLI mode, where stdout carries only replies.
		}
	};
}

// drain_inject_input copies bytes from the injected input buffer into buf.
// Returns the number of bytes copied (0 when exhausted).
fn sz Program.drain_inject_input(Program* self, char[] buf) {
	sz remaining = self.inject_input.len - self.inject_input_pos;
	if (remaining == 0) return 0;
	sz n = remaining < buf.len ? remaining : buf.len;
	buf[:n] = self.inject_input[self.inject_input_pos:n];
	self.inject_input_pos += n;
	return n;
}

// run is a convenience wrapper that creates a Program and runs it.
fn void? run(Model model) {
	Program p = { .model = model };
	return p.run();
}
