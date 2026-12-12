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
	self.scroll.set_content(self.count, page);
	if (self.scroll.pos_px > self.scroll.max_px()) self.scroll.scroll_to_row(self.count);
	if (self.cursor >= self.count) self.cursor = math::max((sz)0, self.count - 1);
	sz first = self.scroll.top_row();
	sz last = math::min(self.count, first + r.h);
	bool guide = self.count > page && r.w > 1;
	sz width = r.w - (guide ? 1 : 0);
	sz thumb = guide ? math::max((sz)1, page * page / self.count) : 0;
	sz top = guide ? first * (page - thumb) / (self.count - page) : 0;
	DString out = dstring::temp();
	for (sz i = first; i < last; i++) {
		if (i != first) out.append_char('\n');
		bool active = !self.read_only && i == self.cursor;
		glaze::Style style = { .fg = active ? self.theme.ink : self.theme.text };
		if (active) style.bg = self.theme.accent;
		String line = glaze::truncate_to_width(self.row(self.ctx, i), width);
		out.append_string(style.with_width(width).render(line));
		if (guide) {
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
	if (!list.scroll.handle(milktea::scroll_event())) list.scroll.scroll_to_row(list.scroll.top_row() + wheel_step());
}

fn xray::Node* VirtualList.node(&self, Theme t = current_theme()) {
	self.theme = t;
	return xray::content_node(self).role(LIST).ref(self).focusable().on_click(&list_click)
		.on_scroll(&list_scroll).pointer(self.read_only ? DEFAULT : HAND).scroll_shift(self.scroll.shift());
}

// A preorder slice represents the hierarchy. The visible index is rebuilt
// on expansion, so rendering and keyboard movement skip collapsed subtrees.
struct Branch {
	String label;
	sz depth;
	bool expanded;
}

struct TreeView {
	Branch[] branches;
	sz[] visible;
	VirtualList list;
}

fn TreeView tree_view(Branch[] branches) {
	TreeView tree = { .branches = branches, .visible = mem::new_array(sz, branches.len),
		.list = virtual_list(0, &tree_row) };
	tree.list.pick = &tree_pick;
	tree.rebuild();
	return tree;
}

fn void TreeView.free(&self) => mem::free(self.visible);

fn sz TreeView.selected(&self) => self.list.count ? self.visible[self.list.cursor] : -1;

fn void TreeView.rebuild(&self) {
	sz n = 0;
	sz depth = 0;
	foreach (i, b : self.branches) {
		if (b.depth > depth) continue;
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
	for (sz j = 0; j < b.depth; j++) out.append_string("  ");
	out.append_string(tree.parent(i) ? (b.expanded ? "▾ " : "▸ ") : "· ");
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
			sz pos = self.list.cursor;
			while (pos && self.branches[self.visible[pos]].depth >= b.depth) pos--;
			self.list.move_to(pos);
		}
		return true;
	}
	return self.list.update(msg);
}

fn xray::Node* TreeView.node(&self, Theme t = current_theme()) {
	self.list.ctx = self;
	return self.list.node(t);
}
