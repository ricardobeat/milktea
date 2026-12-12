module boba::controls;

import boba @norecurse;
import xray;
import milktea;
import glaze;
import std::math;
import std::core::dstring;
import std::core::string;
import std::core::mem;

// One line per row. The formatter can return a frame-local string.
// No row strings, nodes or hit targets survive a frame.
alias RowFn = fn String(void* ctx, sz index);
alias PickFn = fn void(void* ctx, sz index);

struct VirtualList (xray::Content) {
	sz count, cursor;
	RowFn row;
	PickFn pick;
	void* ctx;
	boba::Scroller scroll;
	Theme theme;
	bool read_only;
	float drag_from;
}

fn VirtualList virtual_list(sz count, RowFn row, void* ctx = null) {
	return { .count = count, .row = row, .ctx = ctx, .theme = current_theme() };
}

fn void VirtualList.move_to(&self, sz index) {
	self.cursor = math::clamp(index, 0, math::max((sz)0, self.count - 1));
	sz page = math::max((sz)1, self.scroll.visible);
	self.scroll.set_content(self.count, page);
	self.scroll.scroll_to_row(math::clamp(self.scroll.top_row(), self.cursor - page + 1, self.cursor));
}

fn bool VirtualList.update(&self, milktea::Msg msg) {
	if (!milktea::is_focused(self) || msg.kind != KEY || msg.key.action == KEY_RELEASE) return false;
	sz pos = self.read_only ? self.scroll.top_row() : self.cursor;
	switch (msg.key.code) {
		case UP: pos--;
		case DOWN: pos++;
		case PAGE_UP: pos -= self.scroll.visible;
		case PAGE_DOWN: pos += self.scroll.visible;
		case HOME: pos = 0;
		case END: pos = self.count - 1;
		case ENTER:
			if (!self.pick || !self.count) return false;
			self.pick(self.ctx, self.cursor);
			return true;
		default: return false;
	}
	if (self.read_only) { self.scroll.scroll_to_row(pos); }
	else { self.move_to(pos); }
	return true;
}

fn String VirtualList.render(&self, xray::Rect r) @dynamic {
	if (r.w <= 0 || r.h <= 0) return "";
	sz page = r.h - (self.scroll.shift() > 0 ? 1 : 0);
	if (milktea::layout_metrics().pixels && self.scroll.visible != page) milktea::request_redraw();
	self.scroll.set_content(self.count, page);
	if (self.scroll.pos_px > self.scroll.max_px()) self.scroll.scroll_to_row(self.count);
	if (self.cursor >= self.count) self.cursor = math::max((sz)0, self.count - 1);
	sz first = self.scroll.top_row();
	sz last = math::min(self.count, first + r.h);
	bool guide = self.count > page && r.w > 1;
	sz width = r.w - (guide ? 1 : 0);
	sz thumb = guide ? math::max((sz)1, page * page / self.count) : 0;
	sz top = guide ? (first * (page - thumb) + (self.count - page) / 2) / (self.count - page) : 0;
	DString out = dstring::temp();
	for (sz i = first; i < last; i++) {
		if (i != first) out.append_char('\n');
		bool active = !self.read_only && i == self.cursor;
		glaze::Style style = { .fg = active ? self.theme.ink : self.theme.text };
		if (active) style.bg = self.theme.accent;
		String line = glaze::truncate_to_width(self.row(self.ctx, i), width);
		out.append_string(style.with_width(width).render(line));
		if (guide && !milktea::layout_metrics().pixels) {
			bool on = i - first >= top && i - first < top + thumb;
			out.append_string(glaze::style().foreground(on ? self.theme.accent : self.theme.edge).render(on ? "┃" : "│"));
		}
	}
	return out.str_view();
}

fn void list_click(void* ctx, String id, sz x, sz y) @local {
	VirtualList* list = ctx;
	if (list.read_only) return;
	sz pos = list.scroll.top_row() + (xray::event_py() + list.scroll.shift()) / milktea::layout_metrics().unit_h();
	if (pos < 0 || pos >= list.count) return;
	list.cursor = pos;
	if (list.pick) list.pick(list.ctx, pos);
}

fn void list_scroll(void* ctx, String id, sz x, sz y) @local {
	VirtualList* list = ctx;
	milktea::MouseMsg mouse = milktea::scroll_event();
	if (!list.scroll.handle(mouse) && mouse.action != MOUSE_SCROLL_PHASE) list.scroll.scroll_to_row(list.scroll.top_row() + wheel_step());
}

fn boba::ScrollbarStyle VirtualList.bar_style(&self) {
	return { .width = 5, .hit_width = 10, .min_thumb = 24, .track = self.theme.edge, .thumb = self.theme.accent,
		.ref = self, .on_thumb = &hold_thumb, .on_drag = &slide_thumb, .on_track = &jump_track };
}

fn void hold_thumb(void* ctx, String id, sz x, sz y) @local {
	VirtualList* list = ctx;
	list.drag_from = list.scroll.pos_px;
}

fn void slide_thumb(void* ctx, String id, sz x, sz y) @local {
	VirtualList* list = ctx;
	sz h = list.scroll.visible * milktea::layout_metrics().unit_h();
	list.scroll.drag_thumb(list.drag_from, (float)xray::drag_dy(), h, list.bar_style());
}

fn void jump_track(void* ctx, String id, sz x, sz y) @local {
	VirtualList* list = ctx;
	sz h = list.scroll.visible * milktea::layout_metrics().unit_h();
	float dy = (float)xray::event_py() - list.scroll.thumb_mid(h, list.bar_style());
	list.scroll.drag_thumb(list.scroll.pos_px, dy, h, list.bar_style());
}

fn xray::Node* VirtualList.node(&self, Theme t = current_theme()) {
	self.theme = t;
	self.scroll.set_content(self.count, self.scroll.visible);
	if (self.scroll.pos_px > self.scroll.max_px()) self.scroll.scroll_to_row(self.count);
	xray::Node* rows = xray::content_node(self).scroll_shift(self.scroll.shift());
	sz height = self.scroll.visible * milktea::layout_metrics().unit_h();
	xray::Node* bar = self.scroll.scrollbar(height, self.bar_style());
	xray::Node* frame = bar ? xray::zstack().add(rows).add(bar.with_justify(JUSTIFY_END)) : rows;
	return frame.role(LIST).ref(self).focusable().on_click(&list_click)
		.on_scroll(&list_scroll).pointer(self.read_only ? DEFAULT : HAND);
}

// A preorder slice represents the hierarchy. The visible index is rebuilt
// on expansion, so rendering and keyboard movement skip collapsed subtrees.
struct Branch {
	String label;
	sz depth;
	bool expanded;
}

// Indexed by visible row. Guides remain available when ancestors scroll away.
struct TreeLink {
	sz parent;
	bool more;
}

struct TreeView {
	TreeLink[] links;
	Branch[] branches;
	sz[] visible;
	VirtualList list;
}

fn TreeView tree_view(Branch[] branches) {
	TreeView tree = { .branches = branches, .visible = mem::new_array(sz, branches.len),
		.links = mem::new_array(TreeLink, branches.len), .list = virtual_list(0, &tree_row) };
	tree.list.pick = &tree_pick;
	tree.rebuild();
	return tree;
}

fn void TreeView.free(&self) {
	mem::free(self.visible);
	mem::free(self.links);
}

fn sz TreeView.selected(&self) => self.list.count ? self.visible[self.list.cursor] : -1;

fn void TreeView.rebuild(&self) {
	sz n = 0;
	sz depth = 0;
	sz ancestor = -1;
	foreach (i, b : self.branches) {
		if (b.depth > depth) continue;
		// Pop completed subtrees. A peer continues the previous sibling's line.
		while (ancestor >= 0) {
			sz level = self.branches[self.visible[ancestor]].depth;
			if (level < b.depth) break;
			if (level == b.depth) self.links[ancestor].more = true;
			ancestor = self.links[ancestor].parent;
		}
		self.links[n] = { .parent = ancestor };
		ancestor = n;
		self.visible[n++] = i;
		depth = b.depth + (b.expanded ? 1 : 0);
	}
	self.list.count = n;
	self.list.move_to(self.list.cursor);
}

fn bool TreeView.parent(&self, sz i) => i + 1 < self.branches.len && self.branches[i + 1].depth > self.branches[i].depth;

fn String tree_row(void* ctx, sz index) @local {
	TreeView* tree = ctx;
	sz i = tree.visible[index];
	Branch b = tree.branches[i];
	DString out = dstring::temp();
	if (b.depth > 0) {
		String[] guides = mem::talloc_array(String, b.depth - 1);
		sz ancestor = tree.links[index].parent;
		for (sz j = guides.len; j > 0; j--) {
			guides[j - 1] = tree.links[ancestor].more ? "│ " : "  ";
			ancestor = tree.links[ancestor].parent;
		}
		foreach (guide : guides) out.append_string(guide);
		out.append_string(tree.links[index].more ? "├─" : "└─");
	}
	out.append_string(tree.parent(i) ? (b.expanded ? "⊟ " : "⊞ ") : b.depth ? "─ " : "• ");
	out.append_string(b.label);
	return out.str_view();
}

fn void tree_pick(void* ctx, sz index) @local {
	TreeView* tree = ctx;
	sz i = tree.visible[index];
	if (!tree.parent(i)) return;
	tree.branches[i].expanded = !tree.branches[i].expanded;
	tree.rebuild();
}

fn bool TreeView.update(&self, milktea::Msg msg) {
	self.list.ctx = self;
	if (!milktea::is_focused(&self.list) || !self.list.count) return false;
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE && (msg.key.code == RIGHT || msg.key.code == LEFT)) {
		sz i = self.selected();
		Branch b = self.branches[i];
		bool right = msg.key.code == RIGHT;
		if (self.parent(i) && b.expanded != right) {
			tree_pick(self, self.list.cursor);
		} else if (right && self.parent(i)) {
			self.list.move_to(self.list.cursor + 1);
		} else if (!right && b.depth) {
			self.list.move_to(self.links[self.list.cursor].parent);
		}
		return true;
	}
	return self.list.update(msg);
}

fn xray::Node* TreeView.node(&self, Theme t = current_theme()) {
	self.list.ctx = self;
	return self.list.node(t);
}
