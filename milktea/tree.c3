module milktea;

import std::core::mem;
import std::collections::list;
import glaze;
import xray;

// Tree layout. A view is a tree of nodes, which the runtime solves against the
// screen and paints at the coordinates the solver chose:
//
//   fn milktea::Node* Model.view(&self) @dynamic {
//       return milktea::vstack()
//           .add(milktea::text("Title", title_s))
//           .add(milktea::text(self.body, body_s).fill(1));
//   }
//
// A whole screen built as one glaze string is a tree of one: text(s). A frame
// drawn cell by cell is canvas(buf) or grid(cells, w, h).

// Re-exports, so an app needs to import only milktea and glaze.
alias Node           = xray::Node;
alias Rect           = xray::Rect;
// Content is aliased for reference and parameter types. Declaring that a
// struct implements it still needs the xray name — `struct Foo (xray::Content)`
// — because c3c 0.8.3 does not resolve an alias in an implements-list.
alias Content        = xray::Content;
alias ContentCursor  = xray::ContentCursor;
alias Shadow         = xray::Shadow;
alias InnerShadow    = xray::InnerShadow;
alias Constraint     = xray::Constraint;

// component wraps anything implementing Content as a leaf node. Every boba
// component has its own node() — .add(self.list.node()) — so this is for
// content types an app defines itself.
alias component = xray::content_node;

alias root    = xray::root;
alias vstack  = xray::vstack;
alias hstack  = xray::hstack;
alias zstack  = xray::zstack;
alias wrap = xray::wrap;
alias shadow  = xray::shadow;
alias inner_shadow = xray::inner_shadow;

// Sizing constraints, re-exported so .with_height(cells(1)) needs no xray prefix.
alias cells    = xray::cells;
alias fill     = xray::fill;
alias percent  = xray::percent;
alias min      = xray::min;
alias max      = xray::max;
alias fit      = xray::fit;

// Alignment constants, named for what they do to a node rather than for the
// axis they act on.
const xray::JustifyContent START   = xray::JustifyContent.JUSTIFY_START;
const xray::JustifyContent CENTER  = xray::JustifyContent.JUSTIFY_CENTER;
const xray::JustifyContent END     = xray::JustifyContent.JUSTIFY_END;
const xray::JustifyContent BETWEEN = xray::JustifyContent.JUSTIFY_SPACE_BETWEEN;
const xray::JustifyContent AROUND  = xray::JustifyContent.JUSTIFY_SPACE_AROUND;
const xray::JustifyContent EVENLY  = xray::JustifyContent.JUSTIFY_SPACE_EVENLY;

const xray::AlignItems STRETCH      = xray::AlignItems.ALIGN_STRETCH;
const xray::AlignItems ALIGN_START  = xray::AlignItems.ALIGN_START;
const xray::AlignItems ALIGN_CENTER = xray::AlignItems.ALIGN_CENTER;
const xray::AlignItems ALIGN_END    = xray::AlignItems.ALIGN_END;

// StyledText is the text inside a text() node. The node holds the style's
// background, border and padding (see xray::Node.style); this holds the
// rest, and renders the string at whatever size the layout leaves inside the
// node's frame.
struct StyledText (xray::Content) @private {
	glaze::Style style;
	String text;
	bool plain;
	// Size inside the frame that the style's width and height ask for, or -1
	// when the text's own size decides.
	sz fixed_w, fixed_h;
}

fn String StyledText.render(&self, xray::Rect r) @dynamic {
	if (self.text.len == 0 || self.plain) return self.text;
	return self.style.with_width(r.w).with_height(r.h).render(self.text);
}

// measure and measure_width report what the text needs before layout has
// picked a size, not counting the node's frame. They are consulted for a
// centered modal and under draw_inline, where nothing else fixes that axis.
//
// A style carrying an explicit size names the answer outright: render() sizes
// the box to it, so measuring the text instead would hand the node a rect
// smaller than what it paints.
fn sz StyledText.measure(&self, sz width) @dynamic {
	if (self.fixed_h >= 0) return self.fixed_h;
	if (!self.plain && !self.style.nowrap) return glaze::wrapped_line_count(self.text, width);
	sz lines = 1;
	foreach (c : self.text) if (c == '\n') lines++;
	return lines;
}

fn sz StyledText.measure_width(&self, sz height) @dynamic {
	if (self.fixed_w >= 0) return self.fixed_w;
	sz widest = 0;
	usz start = 0;
	for (usz i = 0; i <= self.text.len; i++) {
		if (i < self.text.len && self.text[i] != '\n') continue;
		sz w = glaze::string_width(self.text[start:i - start]);
		if (w > widest) widest = w;
		start = i + 1;
	}
	return widest;
}

// text puts a string in the tree, styled by `style` (plain by default). The
// style's background, border and padding become the node's box, and the
// string is painted inside them. A text node is a leaf: it cannot hold
// children.
//
// Unstyled, the string is painted as it is, escapes and all, rather than
// fitted to the rect: a screen built with glaze already has its own shape.
fn Node* text(String s, glaze::Style style = {}) {
	StyledText* st = mem::tnew(StyledText);
	st.text = s;
	glaze::Style plain = {};
	st.plain = mem::equals(&style, &plain, glaze::Style::size);
	st.fixed_w = -1;
	st.fixed_h = -1;
	if (style.width > 0) st.fixed_w = sz_max(style.width - frame_width(style), 0);
	if (style.height > 0) st.fixed_h = sz_max(style.height - frame_height(style), 0);

	glaze::Style ts = style;
	ts.bg = {};
	ts.bg_gradient = {};
	ts.border = {};
	ts.border_color = {};
	ts.corner_color = {};
	ts.border_bg = {};
	ts.border_gradient = {};
	ts.border_animation = glaze::BorderAnimation.NONE;
	ts.pad_top = ts.pad_right = ts.pad_bottom = ts.pad_left = 0;
	ts.width = ts.height = 0;
	st.style = ts;

	Node* n = xray::content_node(st).style(style);
	n.leaf = true;
	// Keep preformatted strings and explicitly sized Glaze boxes on the grid.
	if (!style.width && !style.height && !style.min_width && !style.max_width &&
			!style.italic && !style.underline && !style.align_h.ordinal && !style.align_v.ordinal) {
		n.label_text = s;
		n.label_nowrap = style.nowrap;
		foreach (c : s) {
			if (c < 32 && c != '\n') { n.label_text = ""; break; }
		}
	}
	return n;
}

fn sz sz_max(sz a, sz b) @local => a > b ? a : b;

// Grid is a cell grid owned by the caller, painted into the tree as it is.
struct Grid (xray::Content) @private {
	xray::Cell[] cells;
	sz w, h;
	xray::ContentCursor cursor_at;
}

fn void Grid.paint(&self, xray::ScreenBuffer* dst, xray::Rect r) @dynamic {
	dst.put_cells(self.cells, self.w, self.h, r);
}

fn sz Grid.measure(&self, sz width) @dynamic => self.h;
fn sz Grid.measure_width(&self, sz height) @dynamic => self.w;

fn xray::ContentCursor Grid.cursor(&self, xray::Rect r) @dynamic {
	if (!self.cursor_at.has_cursor) return {};
	xray::ContentCursor c = self.cursor_at;
	c.x += r.x;
	c.y += r.y;
	return c;
}

// canvas puts a ScreenBuffer's cells in the tree: a frame drawn cell by cell,
// such as a game's. `cursor`, if it has one, is relative to the buffer's top
// left. The buffer must outlive the frame; the usual owner is the model.
fn Node* canvas(xray::ScreenBuffer* buf, ContentCursor cursor = {}) {
	return grid(buf.cells, buf.width, buf.height, cursor);
}

// grid is canvas for a cell slice the caller allocated itself, `w` cells wide
// and `h` tall.
fn Node* grid(xray::Cell[] cells, sz w, sz h, ContentCursor cursor = {}) {
	Grid* g = mem::tnew(Grid);
	*g = { .cells = cells, .w = w, .h = h, .cursor_at = cursor };
	return xray::content_node(g);
}

// Queue a stack child during Model.view. Explicit layers also work when
// building a standalone tree without a running program.
fn void overlay(Node* child, Node* layer = null) {
	if (!child) return;
	if (!layer) {
		assert(g_program != null, "overlay needs a running view or an explicit stack");
		if (!g_program.frame_overlays) g_program.frame_overlays = xray::zstack();
		layer = g_program.frame_overlays;
	}
	layer.add(child);
}

// draw solves the tree against the whole terminal and paints it.
fn View draw(Node* root) {
	return draw_in(root, screen_width(), screen_height(), true);
}

// draw_inline sizes the tree to its content height, so the painted block is
// only as tall as the tree needs. The block is capped at the terminal height:
// taller than that cannot be addressed relatively without scrolling.
fn View draw_inline(Node* root) @private {
	sz w = screen_width();
	if (g_program != null && g_program.pixel_area) return draw_in(root, w, 1, false);
	sz h = root != null ? root.natural_height(w) : 0;
	if (h < 1) h = 1;
	if (h > screen_height()) h = screen_height();
	return draw_in(root, w, h, false);
}

fn View draw_in(Node* root, sz w, sz h, bool alt) @local {
	// The painted grid lives on the Program so it can be reused across frames
	// and freed when the program stops. A view is rebuilt on every keystroke;
	// a fresh grid each time would churn the heap.
	if (root == null || w < 1 || h < 1 || g_program == null) return {};
	if (g_program.frame_overlays) root = xray::root().add(root).add(g_program.frame_overlays);
	if (g_program.control_overlay) root = g_program.control_overlay(root);

	xray::LayoutMetrics metrics = g_program.layout_metrics;
	xray::Rect area = xray::new_rect(0, 0, w, h);
	// A backend laying out in pixels picks the area itself; the grid is then
	// as many whole text cells as cover it.
	if (g_program.pixel_area) {
		area = g_program.pixel_area(root, alt);
		w = (area.w + metrics.unit_w() - 1) / metrics.unit_w();
		h = (area.h + metrics.unit_h() - 1) / metrics.unit_h();
	}
	if (g_program.draw_buf == null) {
		g_program.draw_buf = xray::new_screen_buffer((sz)w, (sz)h);
	} else if (g_program.draw_buf.width != (sz)w || g_program.draw_buf.height != (sz)h) {
		g_program.draw_buf.resize((sz)w, (sz)h);
	}
	xray::ScreenBuffer* buf = g_program.draw_buf;
	buf.clear();

	root.solve(area, metrics);
	buf.record_paint = g_program.record_paint;
	buf.pointer_on = g_program.hover_has_prev && g_program.hover_prev_col >= 0 && g_program.hover_prev_row >= 0;
	buf.pointer_x = g_program.hover_prev_col;
	buf.pointer_y = g_program.hover_prev_row;
	if (xray::g_focus_runtime != null) xray::g_focus_runtime.update(root);
	// Mouse hit-testing wants this frame's geometry, not last frame's — clear
	// and refill every draw() so a click always lands against what is
	// actually on screen right now.
	if (!g_program.click_targets.is_initialized()) g_program.click_targets.init(mem);
	g_program.click_targets.clear();
	xray::collect_click_targets(root, &g_program.click_targets);
	sz capture = g_program.press_target();
	buf.pressed = capture >= 0 ? &g_program.click_targets.array_view()[capture] : null;
	Node* source;
	Node* preview = g_program.previewing ? g_program.preview_node(root, area, &source) : null;
	xray::PaintResult res = buf.paint(root, &g_program.draw_scratch, frame_ms(), preview, source);
	buf.pressed = null;
	if (g_program.on_draw) g_program.on_draw(root);
	if (g_program.control_draw) g_program.control_draw(root, buf, res.repaint_ms);

	View v = {
		.paint_ops = buf.recording() ? buf.paint_ops.array_view() : {},
		.cells        = buf.cells,
		.cells_width  = (sz)w,
		.cells_height = (sz)h,
	};
	// A drawn cursor is already in the grid, so the terminal cursor stays
	// hidden — showing both would put two cursors on screen.
	if (res.cursor.has_cursor && res.cursor.draw == null) {
		v = v.set_cursor_shape(res.cursor.x, res.cursor.y,
			(CursorShape)res.cursor.shape, res.cursor.blink);
		if (res.cursor.color.len > 0) v = v.set_cursor_color(res.cursor.color);
	}
	// A node that animates asks to be painted again rather than making the
	// app run a timer for it; the tree's soonest request becomes the view's.
	v.repaint_ms = res.repaint_ms;
	return v;
}
