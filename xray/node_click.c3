module xray;

import std::io;
import xray::vec;

// ClickTarget is one node's mouse hooks plus its solved rect, extracted from
// a tree after solve() so the hooks can be fired against a later mouse event
// without keeping the tree itself alive — see collect_click_targets.
//
// id_str and id_ptr are what the node was tagged with via .id(...); one of
// them is meaningful per the way the node was built, and the framework
// forwards both to the callback.
struct ClickTarget {
	Rect rect;
	LayoutMetrics metrics;
	sz inset_x, inset_y;
	sz item_index;
	String id_str;
	void* id_ptr;
	ClickFn on_click;
	ClickFn on_click_outside;
	ClickFn on_hover_in;
	ClickFn on_hover_out;
	ClickFn on_drag;
	ClickFn on_release, on_activate, on_scroll, context;
	any payload;
	DropFn drop;
	bool press_style;
	PointerShape pointer;
	// The node blocks the pointer for everything collected before it.
	bool blocks;
	// The node paints differently under the pointer (see Node.style's hover).
	bool hover_style;
}

// collect_click_targets walks a solved tree and appends one ClickTarget per
// node that set any mouse hook, in paint order (parent before children,
// earlier siblings before later ones) — the same order paint() uses, so the
// last entry for any overlapping rect is the topmost one.
//
// out is caller-owned (Program keeps one across frames) and is appended to;
// it grows as needed, so a busy screen never loses targets.
fn void collect_click_targets(Node* n, Vec{ClickTarget}* out) {
	if (n == null || n.alpha_value == 0) return;
	if (n.is_disabled) {
		out.push({ .rect = n.computed_rect, .blocks = true });
		return;
	}
	if (n.context_fn || n.drag_payload.ptr || n.drop_fn || n.on_activate_fn || n.on_release_fn || n.on_scroll_fn || n.pressed_paint || n.on_click_fn != null || n.on_click_outside_fn != null
		|| n.on_hover_in_fn != null || n.on_hover_out_fn != null || n.on_drag_fn != null
		|| n.pointer_shape != PointerShape.DEFAULT || n.blocks_pointer || n.has_hover()) {
		out.push({
			.rect = n.computed_rect,
			.metrics = n.layout_metrics,
			.inset_x = n.layout_metrics.pixels ? n.decoration.pad_left : 0,
			.inset_y = n.layout_metrics.pixels ? n.decoration.pad_top : 0,
			.id_str = n.id_str,
			.id_ptr = n.id_ptr,
			.item_index = n.item_index,
			.on_click = n.on_click_fn,
			.on_click_outside = n.on_click_outside_fn,
			.on_hover_in = n.on_hover_in_fn,
			.on_hover_out = n.on_hover_out_fn,
			.on_drag = n.on_drag_fn,
			.on_release = n.on_release_fn,
			.on_activate = n.on_activate_fn,
			.on_scroll = n.on_scroll_fn,
			.context = n.context_fn,
			.payload = n.drag_payload,
			.drop = n.drop_fn,
			.press_style = n.pressed_paint != null,
			.pointer = n.pointer_shape,
			.blocks = n.blocks_pointer,
			.hover_style = n.has_hover() || n.pressed_paint != null,
		});
	}
	for (sz i = 0; i < n.child_count; i++) {
		collect_click_targets(n.children[i], out);
	}
}

// pointer_floor is the index of the topmost blocking target over (col, row):
// targets before it are covered there. 0 when nothing blocks the point.
fn sz pointer_floor(ClickTarget[] targets, sz col, sz row) @local {
	for (sz i = (sz)targets.len - 1; i >= 0; i--) {
		if (targets[i].blocks && targets[i].rect.contains(col, row)) return i;
	}
	return 0;
}

// dispatch_click fires the hooks in `targets` for a press at (col, row):
// on_click for the topmost (last-collected) target whose rect contains the
// point, and on_click_outside for every target whose rect does not — run in
// that order so a click that both hits one target and falls outside others
// (the common case: click a button, dismiss everything behind it) reaches
// the click handler first.
//
// col and row passed to the callbacks are local to the hit target's rect
// after removing GUI decoration padding, so a widget that cares where the
// press landed inside it can read the position as a 0-based cell within its
// own content area rather than subtracting its own origin by hand.
//
// Returns the index of the target the press landed on, or -1: a target with
// on_drag counts as hit even without on_click, so the caller can hold on to
// it for the drag that may follow (see ClickTarget.drag).
fn sz dispatch_click(ClickTarget[] targets, sz col, sz row) {
	sz hit = hit_target(targets, col, row);
	if (hit >= 0) targets[hit].fire(targets[hit].on_click, col, row);
	foreach (i, t : targets) {
		if (t.on_click_outside != null && !t.rect.contains(col, row)) {
			t.on_click_outside(t.id_ptr, t.id_str, floor_cell(col, t.metrics.unit_w()), floor_cell(row, t.metrics.unit_h()));
		}
	}
	return hit;
}

fn sz hit_target(ClickTarget[] targets, sz col, sz row, bool wheel = false) {
	for (sz i = targets.len - 1; i >= 0; i--) {
		ClickTarget* t = &targets[i];
		if (!t.rect.contains(col, row)) continue;
		if (wheel ? t.on_scroll != null : (t.payload.ptr || t.on_click || t.on_drag || t.on_activate || t.on_release)) return i;
		if (t.blocks) break;
	}
	return -1;
}

fn void ClickTarget.fire(&self, ClickFn handler, sz col, sz row) {
	if (!handler) return;
	sz x, y;
	self.local(col, row, &x, &y);
	handler(self.id_ptr, self.id_str, x, y);
}

// pointer_at is the pointer shape at (col, row): the topmost target's there.
fn PointerShape pointer_at(ClickTarget[] targets, sz col, sz row) {
	for (sz i = (sz)targets.len - 1; i >= 0; i--) {
		if (targets[i].rect.contains(col, row)) return targets[i].pointer;
	}
	return PointerShape.DEFAULT;
}

// The position of the event a mouse hook is handling, local to the
// target's content in layout units, before local() rounds it to a cell.
sz g_event_px @local;
sz g_event_py @local;
sz g_event_index @local;
sz g_drag_dx @local;
sz g_drag_dy @local;

// Total displacement since the press in layout units, during on_drag.
fn sz drag_dx() => g_drag_dx;
fn sz drag_dy() => g_drag_dy;

// The position set by Node.with_index on the target of a click or drag.
fn sz event_index() => g_event_index;

// event_px and event_py are, inside an on_click or on_drag handler, the
// pointer's position local to the node's content in layout units: points in
// a window, as MouseMsg's px and py are, where col and row are whole text
// cells. In a terminal a layout unit is a cell, so they equal col and row.
// Like col and row they go negative or past the node's size during a drag.
fn sz event_px() => g_event_px;
fn sz event_py() => g_event_py;

// local turns a point in layout units into a cell of the target's content,
// and records it unrounded for event_px and event_py.
fn void ClickTarget.local(&self, sz col, sz row, sz* lc, sz* lr) {
	g_event_index = self.item_index;
	g_event_px = col - self.rect.x - self.inset_x;
	g_event_py = row - self.rect.y - self.inset_y;
	*lc = floor_cell(g_event_px, self.metrics.unit_w());
	*lr = floor_cell(g_event_py, self.metrics.unit_h());
}

// drag fires the target's on_drag for the pointer at (col, row), in local
// cells, wherever the pointer is.
fn void ClickTarget.drag(&self, sz col, sz row, sz dx = 0, sz dy = 0) {
	if (self.on_drag == null) return;
	sz lc;
	sz lr;
	self.local(col, row, &lc, &lr);
	g_drag_dx = dx;
	g_drag_dy = dy;
	self.on_drag(self.id_ptr, self.id_str, lc, lr);
}

// rect contains (col, row) but did NOT contain the previous pointer position,
// and on_hover_out for any whose rect did contain it but no longer does.
// Targets that contained the pointer on both frames, or neither, are left
// alone — hover is an edge event, not a per-frame broadcast.
//
// targets is the click-target list as of the most recent draw. last_targets
// and last_count are what was hovered on the previous pointer event (same
// list, but filtered to hover-out-able targets). prev_col, prev_row are the
// previous pointer position; first call should pass (-1, -1) so everything
// that contains the new position fires on_hover_in.
//
// col and row passed to the callbacks are local to the hit target's rect,
// matching dispatch_click.
//
// Returns whether anything that reacts to the pointer — a hover callback or
// a hover style — went in or out, which is when the screen needs redrawing.
fn bool dispatch_hover(ClickTarget[] targets, sz col, sz row,
		ClickTarget[] prev, sz prev_count, sz prev_col, sz prev_row) {
	if (col == prev_col && row == prev_row) return false;
	bool changed = false;
	// A target under a blocking one is not hovered while the pointer is over
	// the blocker, so moving onto a modal reads as leaving what it covers.
	sz floor_now = pointer_floor(targets, col, row);
	sz floor_prev = pointer_floor(targets, prev_col, prev_row);
	foreach (i, t : targets) {
		if (t.on_hover_in == null && t.on_hover_out == null && !t.hover_style) continue;
		bool inside_now = (sz)i >= floor_now && t.rect.contains(col, row);
		bool inside_prev = (sz)i >= floor_prev && t.rect.contains(prev_col, prev_row);
		if (inside_now != inside_prev) {
			changed = true;
			g_event_index = t.item_index;
		}
		if (inside_now && !inside_prev && t.on_hover_in != null) {
			t.on_hover_in(t.id_ptr, t.id_str, floor_cell(col - t.rect.x - t.inset_x, t.metrics.unit_w()),
				floor_cell(row - t.rect.y - t.inset_y, t.metrics.unit_h()));
		} else if (!inside_now && inside_prev && t.on_hover_out != null) {
			t.on_hover_out(t.id_ptr, t.id_str, floor_cell(col - t.rect.x - t.inset_x, t.metrics.unit_w()),
				floor_cell(row - t.rect.y - t.inset_y, t.metrics.unit_h()));
		}
	}
	(void)prev; (void)prev_count;
	return changed;
}

// collect_drag_regions walks a solved tree and appends the rect of every node
// that set window_drag, in the same paint order as collect_click_targets.
// Order does not matter here the way it does for clicks — a point either
// falls in some drag region or it does not — but keeping the two walks alike
// keeps them easy to read together.
//
// out is caller-owned and appended to.
fn void collect_drag_regions(Node* n, Vec{Rect}* out) {
	if (n == null) return;
	if (n.window_drag_area) out.push(n.computed_rect);
	for (sz i = 0; i < n.child_count; i++) {
		collect_drag_regions(n.children[i], out);
	}
}

fn void dispatch_context(ClickTarget[] targets, sz x, sz y) {
	for (sz i = targets.len - 1; i >= 0; i--) {
		ClickTarget* t = &targets[i];
		if (!t.rect.contains(x, y)) continue;
		if (t.context) {
			g_event_index = t.item_index;
			t.context(t.id_ptr, t.id_str, x, y);
			return;
		}
		if (t.blocks) return;
	}
}

fn ClickTarget* drop_target(ClickTarget[] targets, sz x, sz y) {
	for (sz i = targets.len - 1; i >= 0; i--) {
		ClickTarget* t = &targets[i];
		if (!t.rect.contains(x, y)) continue;
		if (t.drop) return t;
		if (t.blocks) break;
	}
	return null;
}

fn bool dispatch_drop(ClickTarget[] targets, any payload, sz x, sz y) {
	ClickTarget* t = drop_target(targets, x, y);
	if (!t) return false;
	sz col, row;
	t.local(x, y, &col, &row);
	t.drop(t.id_ptr, payload, col, row);
	return true;
}
