module boba::controls;

import boba @norecurse;
import xray;
import milktea;
import glaze;
import std::core::mem;
import std::core::string;
import std::core::dstring;

// Options and optional selection flags are borrowed from the owner.
// selected is an original option index, cursor and first index the filtered list.
struct Select {
	String[] options;
	sz selected;
	bool[] checked;
	bool filterable;
	bool open;
	bool filter_click;
	sz cursor, first;
	boba::TextInput filter;
}

const sz SHOW_ROWS @local = 6;

fn Select select(String[] options, sz selected = 0) => { .options = options, .selected = selected };

fn Select multi_select(String[] options, bool[] checked) {
	assert(options.len == checked.len);
	return { .options = options, .checked = checked };
}

fn Select combobox(String[] options, sz selected = -1) {
	return { .options = options, .selected = selected, .filterable = true,
		.filter = boba::new_text_input().with_placeholder("Type to filter") };
}

fn String Select.caption(&self) {
	if (self.checked.len) {
		DString names = dstring::temp();
		foreach (i, on : self.checked) {
			if (!on) continue;
			if (names.len()) names.append_string(", ");
			names.append_string(self.options[i]);
		}
		return names.len() ? names.str_view() : "Select options";
	}
	if (self.selected >= 0 && self.selected < self.options.len) return self.options[self.selected];
	return self.filterable ? "Search options" : "Choose an option";
}

fn sz[] Select.matches(&self) {
	String query = self.filter.text().to_lower_tcopy();
	sz[] hits = mem::talloc_array(sz, self.options.len);
	sz count = 0;
	foreach (i, name : self.options) {
		if (!query.len || name.to_lower_tcopy().contains(query)) hits[count++] = i;
	}
	return hits[:count];
}

fn void Select.move_to(&self, sz pos, sz count) {
	if (pos >= count) pos = count - 1;
	self.cursor = pos < 0 ? 0 : pos;
	if (self.first > self.cursor) self.first = self.cursor;
	if (self.cursor >= self.first + SHOW_ROWS) self.first = self.cursor - SHOW_ROWS + 1;
}

fn void Select.dismiss(&self) {
	self.open = false;
	self.filter.clear();
	self.first = 0;
}

fn void Select.expand(&self) {
	self.open = true;
	self.move_to(self.selected, self.options.len);
	milktea::focus(self);
}

fn void Select.pick(&self, sz i) {
	if (i < 0 || i >= self.options.len) return;
	if (self.checked.len) {
		self.checked[i] = !self.checked[i];
		self.move_to(i, self.options.len);
	} else {
		self.selected = i;
		self.dismiss();
	}
}

fn void open_list(void* ctx, String id, sz col, sz row) @local {
	Select* s = ctx;
	if (s.open) { s.dismiss(); }
	else { s.expand(); }
}

fn void pick_item(void* ctx, String id, sz col, sz row) @local {
	Select* s = ctx;
	s.pick(xray::event_index());
}

fn void edit_filter(void* ctx, String id, sz col, sz row) @local {
	Select* s = ctx;
	s.filter.move_to_col(col);
	s.filter.selection.begin(s.filter.cursor_pos);
	// The editor sits outside the popup, but is part of the same control.
	s.filter_click = true;
}

fn void drag_filter(void* ctx, String id, sz col, sz row) @local {
	Select* s = ctx;
	s.filter.move_to_col(col);
	s.filter.selection.end = s.filter.cursor_pos;
}

fn void close_list(void* ctx, String id, sz col, sz row) @local {
	Select* s = ctx;
	if (!s.filter_click) s.dismiss();
	s.filter_click = false;
}

fn bool Select.update(&self, milktea::Msg msg) {
	if (!milktea::is_focused(self)) return false;
	if (msg.kind == MOUSE && self.open) {
		if (msg.mouse.button != MOUSE_WHEEL_UP && msg.mouse.button != MOUSE_WHEEL_DOWN) return false;
		if (msg.mouse.button == MOUSE_WHEEL_UP) {
			if (self.first > 0) self.first--;
		} else if (self.first + SHOW_ROWS < self.matches().len) {
			self.first++;
		}
		return true;
	}
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE) {
		milktea::KeyMsg k = msg.key;
		bool accept = k.code == ENTER || (!self.filterable && k.code == RUNE && k.rune == ' ');
		if (!self.open && (accept || k.code == UP || k.code == DOWN)) {
			self.expand();
			return true;
		}
		if (self.open) {
			if (k.code == ESC) {
				self.dismiss();
				return true;
			}
			if (accept || k.code == UP || k.code == DOWN) {
				sz[] hits = self.matches();
				if (accept) {
					if (self.cursor < hits.len) self.pick(hits[self.cursor]);
				} else {
					self.move_to(self.cursor + (k.code == UP ? -1 : 1), hits.len);
				}
				return true;
			}
		}
	}
	if (self.filterable && edit_key(&self.filter, null, msg)) {
		if (!self.open) self.expand();
		self.cursor = self.first = 0;
		return true;
	}
	return false;
}

fn xray::Node* Select.node(&self, xray::Node* layer = null, Theme t = current_theme()) {
	bool editing = self.open && self.filterable;
	xray::Node* value = editing
		? editor(&self.filter, true, t).ref(self).on_click(&edit_filter).on_drag(&drag_filter)
		: milktea::text(self.caption(), { .fg = t.text, .nowrap = true }).fill(1);
	xray::Node* field = xray::hstack().height(xray::cells(1)).ref(self).focusable()
		.role(BUTTON).pointer(HAND).on_click(&open_list);
	field_box(field, milktea::is_focused(self), t).add(value)
		.add(milktea::layout_metrics().pixels
			? chevron(self.open ? CHEVRON_UP : CHEVRON_DOWN, t.text).height(xray::cells(1))
			: milktea::text(self.open ? " ▴" : " ▾", { .fg = t.accent }).fit_width());
	if (!self.open) return field;

	xray::Node* list = popup_box(xray::vstack().style({ .bg = t.panel }), t, list: true).role(LIST).block_pointer().focusable()
		.ref(self).on_click_outside(&close_list).below(field, true);
	sz[] hits = self.matches();
	if (!hits.len) list.add(milktea::text(" No matches", { .fg = t.muted }).height(xray::cells(1)));
	for (sz j = self.first; j < hits.len && j < self.first + SHOW_ROWS; j++) {
		sz i = hits[j];
		bool on = self.checked.len ? self.checked[i] : i == self.selected;
		String title = string::tformat(" %s %s", on ? "✓" : " ", self.options[i]);
		list.add(milktea::text(title).height(xray::cells(1))
			.style({ .fg = on ? t.emphasis() : t.text, .bg = j == self.cursor ? t.face : t.panel }, hover: { .bg = t.edge })
			.decorate(xray::solid().round(t.button.radius).padding(5, t.label_pad_x(t.labels.compact), 5, t.label_pad_x(t.labels.title)))
			.id("option").key(self.options[i]).role(LIST_ITEM).ref(self).with_index(i)
			.on_click(&pick_item).pointer(HAND));
	}
	milktea::overlay(list, layer);
	return field;
}
