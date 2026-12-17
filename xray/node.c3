module xray;

import dye;

import std::core::mem;

// Content is anything that can fill a solved rect with text.
//
// Content rects remain in text cells in both backends. GUI painting retains
// the exact pixel origin separately from these whole-cell coordinates.
// render is called after layout, so the rect it receives is the size the
// solver chose. Implementations return a string sized to that rect; it may
// carry ANSI escapes, which paint decodes with render_ansi_string. xray does
// not know how those escapes are produced — milktea builds them with glaze.
//
// Content that already holds cells, such as a game's frame, implements paint
// instead: it writes straight into the buffer, inside r, and render is not
// called.
//
// measure reports how tall the content wants to be at a given width, and
// measure_width how wide it wants to be at a given height. Both are consulted
// only when nothing else fixes that axis — CFIT sizing, which is what place()
// and center() produce, and draw_inline. Content that is happy to fill can
// leave either unimplemented; an unimplemented axis measures 0, which for a
// leaf under center() means it collapses on that axis, so implement the ones
// that matter.
//
// cursor reports where the terminal cursor belongs, in screen coordinates,
// given the rect the content was painted in. Content that does not own a
// cursor leaves it unimplemented. Content that owns one only when focused
// should return has_cursor = false when it is not, rather than relying on
// paint order.
// Role is what kind of thing a node is, as a person using it would put it:
// what selectors match with a role name, and what accessibility will report.
// NONE is a node with no role of its own, a layout container.
enum Role : char {
	NONE,
	GROUP,
	BUTTON,
	LINK,
	CHECKBOX,
	TEXT,
	TEXT_FIELD,
	LIST,
	LIST_ITEM,
	MENU_BAR,
	MENU,
	MENU_ITEM,
	DIALOG,
	TAB,
	SCROLLBAR,
	STATUS,
	IMAGE,
}

interface Content {
	fn String render(Rect r) @optional;
	fn void paint(ScreenBuffer* dst, Rect r) @optional;
	fn sz measure(sz width) @optional;
	fn sz measure_width(sz height) @optional;
	fn ContentCursor cursor(Rect r) @optional;
}

// Insets holds a size in layout units for each side of a rect.
struct Insets {
	sz top, right, bottom, left;
}

// DrawCursorFn paints the cursor itself instead of leaving it to the
// terminal. It is called after everything else is on screen, so `under` is
// the character already at that cell — a crosshair or a matrix rain effect
// can show it through rather than hiding it. Returning an empty string
// leaves the cell as it was.
//
// blink alternates on the interval the cursor asked for; a callback that
// animates on its own clock can ignore it.
alias DrawCursorFn = fn String(sz x, sz y, bool blink, String under);

// ClickFn fires when a mouse press lands inside (on_click) or outside
// (on_click_outside) the node's solved rect, and when the pointer crosses the
// node's edges (on_hover_in / on_hover_out).
//
// id is the node's private context, set with ref() or ref_index(), and
// id_str its name, set with id(); either may be empty. They are the
// callback's context: on_click / on_click_outside / on_hover_* take no other.
// col and row are the press position in cells, useful only when a node spans
// a region it does not want to divide into sub-targets.
alias DropFn = fn void(void* ctx, any payload, sz col, sz row);
alias ClickFn = fn void(void* id, String id_str, sz col, sz row);

// place_cursor puts a caret at a column and row inside a content area, which
// is a node's rect less whatever frame its content draws around itself.
//
// col and row are relative to the text, so content passes its own caret
// position and the layout supplies the origin. A caret scrolled out of view
// reports no cursor rather than one clamped to the edge, which would sit on a
// line it is not on.
fn ContentCursor place_cursor(Rect text, sz col, sz row, CursorStyle cs = { }) {
	if (col < 0 || row < 0 || row >= text.h || col >= text.w) return { };
	return {
		.x = text.x + col,
		.y = text.y + row,
		.has_cursor = true,
		.draw = cs.draw,
		.draw_style = cs.draw_style,
		.blink_ms = cs.blink_ms,
		.shape = cs.shape,
		.blink = cs.blink,
		.color = cs.color,
	};
}

// CursorStyle is how a caret looks. Leaving draw null gives the terminal's own
// cursor with the given shape, blink and color; setting it paints the cursor
// into the grid instead, and the terminal cursor stays hidden.
//
// shape is an index into whatever shapes the host defines
// (milktea::CursorShape); xray does not name them.
struct CursorStyle {
	sz shape;
	bool blink;
	String color;
	DrawCursorFn draw;
	sz blink_ms;
	Style draw_style;
}

// ContentCursor is what Content.cursor returns. x and y are absolute screen
// coordinates. has_cursor = false means "not mine this frame".
//
// Leaving draw null gives the real terminal cursor at that position, with
// the given shape and blink. Setting it paints the cursor into the grid
// instead, and the terminal cursor stays hidden.
struct ContentCursor {
	sz x;
	sz y;
	bool has_cursor;
	DrawCursorFn draw;
	// Milliseconds per blink phase for a drawn cursor. 0 uses the default.
	sz blink_ms;
	// Terminal cursor appearance, used only when draw is null. shape is an
	// index into whatever shapes the host defines (milktea::CursorShape);
	// color is a hex string such as "#ff6600", empty for the default.
	sz shape;
	bool blink;
	String color;
	Style draw_style;
}

// JustifyContent positions children along a container's main axis;
// AlignItems sizes and positions them across it.
enum JustifyContent : char {
	JUSTIFY_START,
	JUSTIFY_CENTER,
	JUSTIFY_END,
	JUSTIFY_SPACE_BETWEEN,
	JUSTIFY_SPACE_AROUND,
	JUSTIFY_SPACE_EVENLY
}

enum AlignItems : char {
	ALIGN_STRETCH,
	ALIGN_START,
	ALIGN_CENTER,
	ALIGN_END
}

// Direction of a container's main axis. STACK has no main axis: every child
// is solved against the parent's whole rect, and later children paint over
// earlier ones.
enum NodeDirection : char @private {
	ROW,
	COLUMN,
	STACK,
}

// Room for this many children comes with the first add(); past it the array
// doubles. Children live in the temp allocator with the node itself.
const sz NODE_CHILDREN_INITIAL @private = 8;

struct StatePaint {
	Box box;
	dye::Color fg;
}

// Node is one box in a layout tree. It can have a box style (see style()),
// content, and children. The box is painted across the node's whole rect, and
// the content and the children go inside its border and padding. A node with
// both content and children paints the content first and the children on
// top of it.
//
// Nodes are temp-allocated: a tree lives for one frame and is rebuilt by the
// next view() call. Do not store a Node* across frames.
struct Node {
	// Sizing is stored per real axis, not per main/cross axis, because a node
	// is built before it is added to anything: .width(6) cannot know whether
	// it will end up in a row or a column. The parent picks which of the two
	// is its main axis at solve time.
	Constraint size_w;
	Constraint size_h;

	// The first child_count entries are the children; the slice's length is
	// the room it has, so indexing it is bounds-checked.
	Node*[] children;
	sz child_count;

	NodeDirection direction;
	JustifyContent justify;
	AlignItems align;
	sz gap;

	sz pad_top, pad_right, pad_bottom, pad_left;

	// The node's background, border and box padding, set by with_box() (or
	// milktea's Node.style, which converts a glaze::Style to a Box).
	Box box;

	// Text colour for the node's own text and everything under it that does
	// not set one (see style()). Unset inherits from the nearest ancestor
	// that has one.
	dye::Color fg;

	// What changes while the pointer is over the node (see with_box()'s
	// hover). Only paint fields are kept, so hovering never moves anything.
	Box hover_box;
	dye::Color hover_fg;

	// Layout units its content is drawn shifted up by, less than a row, for
	// smooth scrolling in a window (see scroll_shift).
	sz scroll_shift_px;
	// The same sideways: layout units the content is drawn shifted left by,
	// less than a column, outside the fixed columns at either edge (see
	// scroll_shift_x and fixed_cols).
	sz scroll_shift_x_px;
	sz fixed_left_cols;
	sz fixed_right_cols;

	// The node can take keyboard focus (see focusable()), and what changes
	// while it has it — kept like hover_box.
	bool can_focus;
	Box focus_box;
	dye::Color focus_fg;

	Content content;

	// A leaf cannot hold children: add() on it is an error. text() makes
	// leaves, because a child would be laid out over the text.
	bool leaf;
	String label_text;
	bool label_nowrap;

	// Effects applied when this node paints. shadow lands under the content,
	// inner_shadow over it, and alpha blends the content's colors into
	// whatever is already on screen. alpha_value is 255 (opaque) by default;
	// paint skips a node whose alpha is 0.
	LayerStyle layer_style;
	char alpha_value;

	// Fixed offset inside the parent, used only when pinned (see at()).
	sz offset_x, offset_y;
	bool pinned;
	// The pinned offset is in layout units (pixels in a window), not cells.
	bool pinned_px;
	bool keep_inside;
	bool wraps;
	sz line_gap;
	// A popup follows an earlier sibling or one of its descendants.
	Node* anchor;
	bool match_anchor_width;

	// The shape a zstack child keeps, w:h, when nonzero (see aspect()).
	sz aspect_w, aspect_h;

	// Displacement applied *after* placement, whether that placement came
	// from justify/align or from a pin (see offset()). Unlike padding it does
	// not change the node's size, so shifting a node does not stretch its
	// background — which is what makes it the right primitive for animating
	// position.
	double shift_x, shift_y;

	// Milliseconds until this node wants to be painted again, or 0 for
	// "never on my account". paint collects the smallest non-zero value in
	// the tree so the runtime can schedule one repaint for all of them.
	sz repaint_ms;

	Rect computed_rect;
	Rect* bounds_out;
	LayoutMetrics layout_metrics;

	// Mouse hit-testing, collected into Program.click_targets after solve()
	// (see xray::collect_click_targets / milktea's draw_in). Each hook keeps
	// its own ctx — a node that sets both (a button that also wants to know
	// about clicks elsewhere) would otherwise have the second call silently
	// clobber the first's context.
	//
	// What the node is called, from outside and to its callbacks (see id,
	// key, role and type_name), and its private context (see ref): the
	// callbacks receive both, as id_str and id_ptr.
	String id_str;
	void* id_ptr;
	String key_str;
	sz item_index;
	Role role_value;
	String type_name;
	ClickFn on_click_fn;
	ClickFn on_click_outside_fn;
	ClickFn on_hover_in_fn;
	ClickFn on_hover_out_fn;
	ClickFn on_drag_fn;
	ClickFn on_release_fn, on_activate_fn, on_scroll_fn, context_fn;
	any drag_payload;
	Node* drag_preview;
	Node* drag_slot;
	DropFn drop_fn;
	StatePaint* pressed_paint;
	StatePaint* disabled_paint;
	bool is_disabled;
	// What the mouse pointer looks like over this node, in a window.
	PointerShape pointer_shape;

	// Marks this node's area as a place to drag the OS window from, the way
	// a title bar is. Collected after solve() alongside the click targets
	// (see collect_drag_regions); a terminal build has no window to move and
	// ignores it.
	bool window_drag_area;

	// The node covers what is beneath it for the pointer, as a modal does:
	// clicks inside it stop at it, and nodes painted before it get no hover
	// while the pointer is over it. See block_pointer.
	bool blocks_pointer;

	// A vector background emitted before this node's glyphs and children in
	// the GUI paint stream. Terminal cell backgrounds are unchanged.
	Decoration decoration;
}

fn Node* new_node(NodeDirection dir) @local {
	Node* n = mem::tnew(Node);
	n.alpha_value = 255; // opaque is the default; 0 means fully invisible
	n.size_w = { .kind = ConstraintKind.CAUTO };
	n.size_h = { .kind = ConstraintKind.CAUTO };
	n.direction = dir;
	n.justify = JustifyContent.JUSTIFY_START;
	n.align = AlignItems.ALIGN_STRETCH;
	return n;
}

// vstack stacks its children top to bottom.
fn Node* vstack() => new_node(NodeDirection.COLUMN);

// hstack places its children left to right.
fn Node* hstack() => new_node(NodeDirection.ROW);

// A flow of natural-width children. Both gaps are in cells.
fn Node* wrap(sz gap = 1, sz line_gap = 0) {
	Node* row = hstack().with_gap(gap);
	row.wraps = true;
	row.line_gap = line_gap;
	return row;
}

// zstack gives every child the parent's whole rect. Later children paint over
// earlier ones.
fn Node* zstack() => new_node(NodeDirection.STACK);

// root is the mandatory outermost node: a zstack covering the screen. Having
// it always present means draw sees one shape, and a child added to it — a
// modal, a toast — has a defined place to land without the base layout
// knowing about it.
fn Node* root() => new_node(NodeDirection.STACK);

// content_node wraps content as a leaf. Callers normally reach this through a
// higher-level constructor such as milktea::text. It is a macro so the node
// can record the content's type name (see type_name), which is gone once the
// content is an interface value.
macro Node* content_node(c) => content_node_typed(c, @content_type_name(c));

macro String @content_type_name(c) @private {
	$if $defined(*c):
		return $Typeof(*c)::name;
	$else
		return $Typeof(c)::name;
	$endif
}

fn Node* content_node_typed(Content c, String type_name) {
	Node* n = new_node(NodeDirection.COLUMN);
	n.content = c;
	n.type_name = type_name;
	return n;
}

// add appends a child and returns this node, so the chained and statement
// forms are the same call.
//
// A null child is ignored, which lets content that is sometimes hidden return
// null from its node() and be added unconditionally.
//
// Adding a child to a leaf, such as a text node, is a programming error. Put
// the text and the child in a vstack instead, and style the vstack if it
// should have a background or border.
fn Node* Node.add(&self, Node* child) {
	assert(child == null || !self.leaf, "a leaf node, such as text(), cannot hold children");
	if (child == null) return self;
	if (self.child_count == self.children.len) {
		sz cap = self.children.len == 0 ? NODE_CHILDREN_INITIAL : self.children.len * 2;
		Node*[] grown = mem::talloc_array(Node*, cap);
		grown[:self.child_count] = self.children[:self.child_count];
		self.children = grown;
	}
	self.children[self.child_count++] = child;
	return self;
}

// add_content is add() for anything implementing Content, so a component can
// go straight into a tree: parent.add_content(&self.list).
fn Node* Node.add_content(&self, Content c) {
	return self.add(content_node(c));
}

// Sizing. width and height both set a real axis rather than a main/cross one,
// so a caller does not have to remember which is which for the container it
// is in. In a column, height is the main axis and width the cross axis; in a
// row it is the other way around.
//
// A node with neither set follows CSS flexbox: in a row or column it is as
// big as its content along the main axis and stretches across the other, and
// in a stack it fills the whole layer.
fn Node* Node.width(&self, Constraint c) {
	self.size_w = self.own_measure(c, true);
	return self;
}

fn Node* Node.height(&self, Constraint c) {
	self.size_h = self.own_measure(c, false);
	return self;
}

// own_measure points a fit() constraint, which carries no measure of its own,
// at this node, so it measures the node's content.
fn Constraint Node.own_measure(&self, Constraint c, bool width) {
	if (c.kind == ConstraintKind.CFIT && c.measure == null) {
		c.measure = width ? &node_measure_w : &node_measure_h;
		c.ctx = self;
	}
	return c;
}

// fit sizes this node to its content on both axes: the opposite of fill.
fn Node* Node.fit(&self) {
	self.size_w = measured(&node_measure_w, self);
	self.size_h = measured(&node_measure_h, self);
	return self;
}

// min_width sets a floor that still grows for content wider than it — the
// axis measures this node's own children/content (same machinery .center()
// uses) and only falls back to n when that comes out smaller. Meant for a
// panel whose natural size should usually win but that would look cramped
// below some width — a modal with a one-word body, say.
//
// On a node already fitted to its content with bounds — a milktea::text whose
// style set a max_width, say — it replaces only the floor and keeps the cap.
fn Node* Node.min_width(&self, sz n) {
	self.size_w = bounded_fit(self.size_w, n, -1, &node_measure_w, self);
	return self;
}

fn Node* Node.min_height(&self, sz n) {
	self.size_h = bounded_fit(self.size_h, n, -1, &node_measure_h, self);
	return self;
}

// max_width is the mirror of min_width: the node hugs its content but never
// grows past n — a modal that should not stretch across the whole window.
// Like min_width, it keeps a floor already set and replaces only the cap.
fn Node* Node.max_width(&self, sz n) {
	self.size_w = bounded_fit(self.size_w, -1, n, &node_measure_w, self);
	return self;
}

fn Node* Node.max_height(&self, sz n) {
	self.size_h = bounded_fit(self.size_h, -1, n, &node_measure_h, self);
	return self;
}

// fit_width and fit_height size one axis to the node's content, the way a CSS
// block's height is auto: a paragraph in a column takes the lines it needs
// rather than a share of the column's leftover space.
fn Node* Node.fit_width(&self) {
	self.size_w = measured(&node_measure_w, self);
	return self;
}

fn Node* Node.fit_height(&self) {
	self.size_h = measured(&node_measure_h, self);
	return self;
}

// bounded_fit fits an axis to its content, setting whichever of lo and hi is
// not -1 and keeping the other from c when c already fits to content.
fn Constraint bounded_fit(Constraint c, sz lo, sz hi, MeasureFn measure, Node* n) @local {
	if (c.kind != ConstraintKind.CFIT) c = measured(measure, n);
	if (lo >= 0) c.fit_min = lo;
	if (hi >= 0) c.fit_max = hi;
	return c;
}

// fill gives this node a share of whatever space is left over on its parent's
// main axis, weighted against its siblings. Which axis that is depends on the
// parent, so it sets both and the parent uses the one it lays out along.
fn Node* Node.fill(&self, sz weight) {
	self.size_w = fill(weight);
	self.size_h = fill(weight);
	return self;
}

fn Node* Node.with_justify(&self, JustifyContent j) {
	self.justify = j;
	return self;
}

fn Node* Node.with_align(&self, AlignItems a) {
	self.align = a;
	return self;
}

fn Node* Node.with_gap(&self, sz g) {
	self.gap = g;
	return self;
}

fn Node* Node.with_padding(&self, sz top, sz right, sz bottom, sz left) {
	self.pad_top = top;
	self.pad_right = right;
	self.pad_bottom = bottom;
	self.pad_left = left;
	return self;
}

// with_box gives this node a background, a border and padding, taken from a
// Box: bg, bg_gradient, border, border_color, border_gradient, corner_color,
// border_bg, border_animation, anim_speed_ms and pad_*. The node's text
// colour is a separate field (fg) because it is not part of a Box — see
// milktea's Node.style, which is what most views call and sets fg too; it
// converts a glaze::Style to a Box and to fg/hover_fg/focus_fg, then calls
// this. The node is sized with width() and height().
//
// A translucent bg tints what is beneath the node and keeps its glyphs.
//
// Content and children go inside the border and then inside the padding. The
// box's padding adds to whatever with_padding sets. A field the box leaves
// unset is kept from an earlier with_box() call, so two calls can build one
// box; padding adds up across calls, so set it in only one of them.
//
// hover is laid over the box while the pointer is over the node, and not
// covered there by a node that blocks the pointer (see block_pointer). Only
// its colours and border animation apply: padding, borders and sizes are
// ignored, so a node keeps its shape under the pointer. A child with a bg of
// its own still covers the hover bg beneath it.
//
// focus works the same way while the node has keyboard focus (see
// focusable()). When a node is both focused and hovered, hover goes on top.
fn Node* Node.with_box(&self, Box b, Box hover = {}, Box focus = {}) {
	Box* box = &self.box;
	merge_box_paint(box, b);
	if (b.border.top.len > 0 || b.border.bottom.len > 0 || b.border.left.len > 0 || b.border.right.len > 0) {
		box.border = b.border;
	}
	box.pad_top    += b.pad_top;
	box.pad_right  += b.pad_right;
	box.pad_bottom += b.pad_bottom;
	box.pad_left   += b.pad_left;
	merge_box_paint(&self.hover_box, hover);
	merge_box_paint(&self.focus_box, focus);
	return self;
}

// scroll_shift draws the node's content px layout units higher than its
// place, clipped to the node, for content that scrolls by less than a row:
// the content is asked for one row more than fits, and the rows at both
// edges show in part. Only a pixel layout (a window) draws it; a terminal
// scrolls by whole rows and ignores it. px is taken modulo a row.
fn Node* Node.scroll_shift(&self, sz px) {
	self.scroll_shift_px = px;
	return self;
}

// scroll_shift_x draws the node's content px layout units further left than
// its place, clipped to the node, for content that scrolls sideways by less
// than a column. The content is asked for one column more than fits. The
// columns fixed_cols names at either edge stay where they are, so a gutter
// or a scrollbar drawn in the same rows does not move with the text. Only a
// pixel layout draws it; px is taken modulo a column.
fn Node* Node.scroll_shift_x(&self, sz px) {
	self.scroll_shift_x_px = px;
	return self;
}

// fixed_cols keeps left columns at the start of each row and right columns at
// its end in place while the rest scrolls sideways (see scroll_shift_x).
fn Node* Node.fixed_cols(&self, sz left, sz right) {
	self.fixed_left_cols = left;
	self.fixed_right_cols = right;
	return self;
}

// focusable lets the node take keyboard focus. Its ref, or failing that its
// id, is what the runtime remembers as focused, so it needs one. Tab and
// Shift-Tab move focus between focusable nodes in paint order, a click
// focuses the one under the pointer, and while a node that blocks the
// pointer (see block_pointer) is on screen, only the focusable nodes inside
// it and after it take part, so focus cannot leave a modal.
//
// Read and set focus with milktea::is_focused, milktea::focus and
// milktea::blur.
fn Node* Node.focusable(&self, bool on = true) {
	self.can_focus = on;
	if (on) use_focus();
	return self;
}

// has_focus_style reports whether the node changes anything while focused.
fn bool Node.has_focus_style(&self) {
	Box h = self.focus_box;
	return self.focus_fg.kind != dye::ColorKind.NONE || h.bg.kind != dye::ColorKind.NONE
		|| h.bg_gradient.kind != dye::ColorKind.NONE || h.border_color.kind != dye::ColorKind.NONE
		|| h.corner_color.kind != dye::ColorKind.NONE || h.border_bg.kind != dye::ColorKind.NONE
		|| h.border_gradient.kind != dye::ColorKind.NONE || h.border_animation != BorderAnimation.NONE;
}

// has_hover reports whether the node changes anything under the pointer.
fn bool Node.has_hover(&self) {
	Box h = self.hover_box;
	return self.hover_fg.kind != dye::ColorKind.NONE || h.bg.kind != dye::ColorKind.NONE
		|| h.bg_gradient.kind != dye::ColorKind.NONE || h.border_color.kind != dye::ColorKind.NONE
		|| h.corner_color.kind != dye::ColorKind.NONE || h.border_bg.kind != dye::ColorKind.NONE
		|| h.border_gradient.kind != dye::ColorKind.NONE || h.border_animation != BorderAnimation.NONE;
}

// has_box reports whether the node's box paints anything: a background or a
// border. Box padding alone takes space but leaves it unpainted.
fn bool Node.has_box(&self) => box_paints(self.box);

// place centres or aligns this node inside its parent's rect on both axes at
// once, and sizes it to its content. It is meant for a child of a zstack —
// a modal over the base layout — where the parent's rect is the whole screen
// and the child should occupy only as much of it as it needs.
fn Node* Node.place(&self, JustifyContent j, AlignItems a) {
	self.justify = j;
	self.align = a;
	// Fit only the axes the caller has not already sized, so .width(30) before
	// .center() survives and only the height is measured.
	if (self.size_w.kind == ConstraintKind.CAUTO) self.size_w = measured(&node_measure_w, self);
	if (self.size_h.kind == ConstraintKind.CAUTO) self.size_h = measured(&node_measure_h, self);
	return self;
}

// at pins this node to a fixed offset inside its parent, sized to its content
// unless a width or height was given. It is for content whose position is
// known rather than solved — a dropdown under the menu title that opened it,
// a tooltip beside its anchor.
//
// x and y are in cells, or with PX in layout units: pixels in a window,
// still cells in a terminal. PX is for something drawn between the cells,
// like a text caret following content that scrolls by the pixel.
//
// Only meaningful in a stack, where every child gets the parent's whole rect
// to place itself in; a row or column decides its children's offsets itself.
fn Node* Node.at(&self, sz x, sz y, Unit unit = CELLS) {
	self.offset_x = x;
	self.offset_y = y;
	self.pinned = true;
	self.pinned_px = unit == PX;
	if (self.size_w.kind == ConstraintKind.CAUTO) self.size_w = measured(&node_measure_w, self);
	if (self.size_h.kind == ConstraintKind.CAUTO) self.size_h = measured(&node_measure_h, self);
	return self;
}

// at_point places a popup at a pointer position and keeps it inside the stack.
fn Node* Node.at_point(&self, sz x, sz y) {
	self.keep_inside = true;
	return self.at(x, y, PX);
}

// below positions a stack child against a node solved earlier in the same
// frame. Prefer the bottom edge, flipping above when there is more room.
fn Node* Node.below(&self, Node* trigger, bool match_width = false) {
	self.anchor = trigger;
	self.match_anchor_width = match_width;
	return self.at(0, 0);
}

// track writes the final bounds in layout units to model-owned storage.
// Useful for dragging and scrolling, where a cell coordinate loses precision.
fn Node* Node.track(&self, Rect* bounds) {
	self.bounds_out = bounds;
	return self;
}

// Unit is what a position is counted in: text cells, or layout units (PX),
// which are pixels in a window and cells in a terminal.
enum Unit : char {
	CELLS,
	PX,
}

// aspect keeps this node at the shape w:h when it is a child of a zstack: as
// large as fits in the size its constraints settle on, centred in the rest.
// Give it fill(1) to fit it to the whole stack, as CSS object-fit: contain
// does; then what is stacked inside it lines up with, say, an image's edges.
fn Node* Node.aspect(&self, sz w, sz h) {
	self.aspect_w = w;
	self.aspect_h = h;
	return self;
}

// center places this node in the middle of its parent, sized to its content.
fn Node* Node.center(&self) {
	return self.place(JustifyContent.JUSTIFY_CENTER, AlignItems.ALIGN_CENTER);
}

// offset displaces this node by (dx, dy) from wherever it was placed, without
// resizing it. It composes with placement rather than replacing it, so a node
// can stay centred on one axis while being displaced on the other:
//
//     panel.center().offset(0, -4)   // centred, then lifted four rows
//
// That is the difference from at(), which names an absolute position and
// discards justify/align entirely, and from padding, which grows the node so
// its background paints over the displaced area. Sliding a node is a matter of
// animating this, which is what milktea's Node.transition does.
//
// The displacement is applied after the child's rect is solved, so it can push
// a node past its parent's edge; the painter clips whatever lands outside.
fn Node* Node.offset(&self, sz dx, sz dy) {
	self.shift_x = (double)dx;
	self.shift_y = (double)dy;
	return self;
}

fn Node* Node.shadow(&self, Shadow s) {
	self.layer_style.shadow = s;
	self.layer_style.shadow.enabled = true;
	return self;
}

fn Node* Node.with_inner_shadow(&self, InnerShadow s) {
	self.layer_style.inner_shadow = s;
	self.layer_style.inner_shadow.enabled = true;
	return self;
}

// alpha blends this node's colors over what is already painted beneath it.
// 255 is opaque (the default); 1-254 blend; 0 skips painting entirely, which
// is how a completed fade-out leaves no trace on screen.
fn Node* Node.alpha(&self, char a) {
	self.alpha_value = a;
	return self;
}

// animate marks this node's content as changing over time, fps times a
// second, so the runtime keeps painting it for as long as it is on screen.
// Content that animates on its own — a spinner, a border cycling colors —
// calls this so the app does not have to run a timer for it. fps <= 0 stops.
fn Node* Node.animate(&self, sz fps = 60) {
	if (fps <= 0) {
		self.repaint_ms = 0;
		return self;
	}
	self.repaint_ms = fps < 1000 ? 1000 / fps : 1;
	return self;
}

// id names the node for anything outside it: a selector picks it by this
// name, and the click and hover callbacks receive it as id_str, so a small
// static layout can switch on it without a slot table. It need not be
// unique: many rows can be "file", told apart by key. The string is copied
// on tmem, which lasts as long as the frame's tree.
fn Node* Node.id(&self, String name) {
	self.id_str = name.tcopy();
	return self;
}

// key says which one of several nodes with the same id this is, by what a
// person would recognise: a path, a label, a title. A selector matches it as
// [key="src/"]. Copied on tmem, like id.
fn Node* Node.key(&self, String k) {
	self.key_str = k.tcopy();
	return self;
}

// role says what kind of thing the node is, for selectors and, later,
// accessibility.
fn Node* Node.role(&self, Role r) {
	self.role_value = r;
	return self;
}

// ref attaches private context the callbacks receive as id_ptr: an app-side
// struct, cast back on the way in. It is not visible from outside, and it is
// what focus is remembered by when set.
fn Node* Node.ref(&self, void* p) {
	self.id_ptr = p;
	return self;
}

// with_index keeps an item's position alongside its model ref and public key.
// Read it with event_index() in a click or drag handler.
fn Node* Node.with_index(&self, sz index) {
	self.item_index = index;
	return self;
}

// ref_index is ref holding a number, for a row of a static list: the
// callbacks get it back as a void* the app turns into a number with
// (sz)(uptr).
fn Node* Node.ref_index(&self, sz i) => self.ref((void*)(uptr)i);

fn Node* Node.disabled(&self, bool off = true) {
	self.is_disabled = off;
	return self;
}

// Release follows the press, including outside. Activation requires a
// release over the same control, or Enter/Space while focused.
fn Node* Node.on_release(&self, ClickFn handler) {
	self.on_release_fn = handler;
	return self;
}

fn Node* Node.on_activate(&self, ClickFn handler) {
	self.on_activate_fn = handler;
	return self.focusable();
}

// A context callback receives absolute layout coordinates for positioning
// an overlay in the window or terminal.
fn Node* Node.on_context(&self, ClickFn handler) {
	self.context_fn = handler;
	return self;
}

// The model owns the payload throughout the gesture.
fn Node* Node.drag_source(&self, any payload, Node* preview = null) {
	self.drag_payload = payload;
	self.drag_preview = preview;
	if (self.pointer_shape == DEFAULT) self.pointer_shape = GRAB;
	return self;
}

// Keep the full source as the floating preview. This node fills the exact
// space it vacates, without affecting measurement or pointer targets.
fn Node* Node.drag_placeholder(&self, Node* slot) {
	self.drag_slot = slot;
	return self;
}

fn Node* Node.on_drop(&self, DropFn handler) {
	self.drop_fn = handler;
	return self;
}

fn Node* Node.on_scroll(&self, ClickFn handler) {
	self.on_scroll_fn = handler;
	return self;
}

// on_click fires fn(id, id_str, col, row) when a mouse press lands inside this
// node's solved rect. Hit-testing picks the topmost (last-painted) node whose
// rect contains the click, so a button inside a dialog gets the click rather
// than the dialog panel behind it.
fn Node* Node.on_click(&self, ClickFn handler) {
	self.on_click_fn = handler;
	return self;
}

// on_click_outside fires handler(id, id_str, col, row) when a mouse press
// lands anywhere outside this node's solved rect — the standard "dismiss on
// outside click" behavior for a dropdown or modal backdrop.
fn Node* Node.on_click_outside(&self, ClickFn handler) {
	self.on_click_outside_fn = handler;
	return self;
}

// on_hover_in fires when the pointer enters this node's rect. The framework
// only fires it on a real edge crossing — moving the mouse while it is
// already inside does not re-fire it. The dedicated handler means a hover
// effect (highlight, tooltip) can be wired without sharing a callback with
// click and getting it called on every press.
fn Node* Node.on_hover_in(&self, ClickFn handler) {
	self.on_hover_in_fn = handler;
	return self;
}

// on_hover_out fires when the pointer leaves this node's rect after having
// been inside (see on_hover_in).
fn Node* Node.on_hover_out(&self, ClickFn handler) {
	self.on_hover_out_fn = handler;
	return self;
}

// on_drag fires handler(id, id_str, col, row) for every move of the pointer
// with the button held after a press landed on this node, until the button
// comes up. col and row are local to the node, as on_click's are, and go
// negative or past its size when the pointer leaves it: a drag that selects
// text keeps going above, below and beside the view. For finer positions
// than cells (drawing, dragging in a window), read xray::event_px() and
// event_py() in the handler.
fn Node* Node.on_drag(&self, ClickFn handler) {
	self.on_drag_fn = handler;
	return self;
}

// PointerShape is what the mouse pointer looks like over a node. A terminal
// has no say in its pointer and ignores it.
enum PointerShape : char {
	DEFAULT,
	ARROW,
	TEXT,  // an I-beam, over text that can be edited or selected
	HAND,  // over a link or something else to press
	RESIZE_EW, // left-right arrows, for a horizontal slider or divider
	RESIZE_NS,
	GRAB,
	GRABBING,
	NOT_ALLOWED,
}

// pointer sets the mouse pointer's look over this node. The topmost node
// under the pointer decides, so a menu or dialog over text that set TEXT
// shows the arrow.
fn Node* Node.pointer(&self, PointerShape shape) {
	self.pointer_shape = shape;
	return self;
}

// window_drag marks this node as a drag handle for the OS window: a press
// inside its solved rect that then moves drags the window, the way a title
// bar does. The press still reaches the node's own on_click, so a node can be
// both a drag handle and clickable. Only a GUI build acts on it.
fn Node* Node.window_drag(&self, bool on = true) {
	self.window_drag_area = on;
	return self;
}

// block_pointer makes the node cover what is beneath it for the pointer: a
// click inside it never reaches a node painted before it, and those nodes do
// not hover while the pointer is over it. A modal's backdrop is the use: the
// panel takes the clicks, and the screen behind it stops reacting.
fn Node* Node.block_pointer(&self, bool on = true) {
	self.blocks_pointer = on;
	return self;
}

// decorate gives this node a vector background for a GUI build to paint (see
// xray::Decoration): rounded corners, a gradient fill, a border, a drop shadow.
// A terminal build ignores it and the node's cells paint as they always did, so
// the same view renders in both — only the GUI shows the decoration.
//
// It extends the style: solid() without a colour fills the shape with the
// node's background, so `.style(s, hover: { .bg = h }).decorate(solid().round(4))`
// is a rounded s.bg that turns h under the pointer. Give solid() a colour, or
// use a gradient, to paint something other than the style's bg.
fn Node* Node.decorate(&self, Decoration d) {
	self.decoration = d;
	return self;
}

fn Rect Node.rect(&self) => self.computed_rect;

fn Rect Node.child_rect(&self, sz idx) {
	if (idx < 0 || idx >= self.child_count) return { };
	return self.children[idx].computed_rect;
}

fn sz Node.count(&self) => self.child_count;
