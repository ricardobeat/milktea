module boba::controls;

import boba @norecurse;
import xray;
import milktea;
import glaze;
import std::math;
import std::core::mem;
import std::core::string;

// Arrays, labels and check flags are borrowed. IDs stay stable through filtering.
struct Action {
	String label;
	sz id;
	String shortcut;
	bool disabled, separator;
	bool* checked;
	Action[] children;
}

struct ActionLevel {
	Action[] items;
	sz cursor, first;
}

struct ActionMenu {
	Action[] actions;
	ActionLevel[8] levels;
	sz depth;
	Dialog popup;
	bool searchable;
	boba::TextInput filter;
	sz picked, primary, x, y;
	PickFn on_pick;
	void* ctx;
}

const sz ACTION_ROWS @local = 8;

fn ActionMenu action_menu(Action[] actions) => { .actions = actions, .picked = -1 };
fn ActionMenu command_palette(Action[] actions) => {
	.actions = actions, .picked = -1, .searchable = true,
	.filter = boba::new_text_input().with_placeholder("Search commands…")
};

fn void ActionMenu.emit(&self, sz id) {
	self.picked = id;
	if (self.on_pick) self.on_pick(self.ctx, id);
}

fn sz ActionMenu.take(&self) {
	sz id = self.picked;
	self.picked = -1;
	return id;
}

fn bool fuzzy(String query, String label) @local {
	if (!query.len) return true;
	sz matched = 0;
	foreach (c : label.to_lower_tcopy()) {
		if (c == query[matched] && ++matched == query.len) return true;
	}
	return false;
}

// A palette searches leaf commands at every level, including nested groups.
fn sz collect_actions(Action[] items, String query, Action*[] out, sz depth) @local {
	sz count = 0;
	foreach (&a : items) {
		if (a.disabled || a.separator) continue;
		if (a.children.len) {
			if (depth > 1) count += collect_actions(a.children, query, out.len ? out[count..] : out, depth - 1);
		} else if (fuzzy(query, a.label)) {
			if (out.len) out[count] = a;
			count++;
		}
	}
	return count;
}

fn Action*[] ActionMenu.rows(&self) {
	Action[] items = self.levels[self.depth].items;
	if (self.searchable) {
		Action*[] hits = mem::talloc_array(Action*, collect_actions(items, "", {}, self.levels.len));
		sz n = collect_actions(items, self.filter.text().to_lower_tcopy(), hits, self.levels.len);
		return hits[:n];
	}
	Action*[] rows = mem::talloc_array(Action*, items.len);
	foreach (i, &a : items) rows[i] = a;
	return rows;
}

fn void ActionMenu.move_to(&self, sz pos, sz step) {
	ActionLevel* level = &self.levels[self.depth];
	Action*[] rows = self.rows();
	for (sz i = 0; i < rows.len; i++) {
		if (pos < 0) pos = rows.len - 1;
		if (pos >= rows.len) pos = 0;
		if (!rows[pos].disabled && !rows[pos].separator) {
			level.cursor = pos;
			level.first = math::clamp(level.first, pos - ACTION_ROWS + 1, pos);
			return;
		}
		pos += step;
	}
	level.cursor = -1;
	level.first = 0;
}

fn void ActionMenu.show(&self) {
	self.popup.show();
	self.depth = 0;
	self.levels[0] = { .items = self.actions };
	self.filter.clear();
	if (self.searchable) milktea::focus(&self.filter);
	self.move_to(0, 1);
}

fn void ActionMenu.choose(&self, sz index, bool descend_only = false) {
	Action*[] rows = self.rows();
	if (index < 0 || index >= rows.len) return;
	Action* a = rows[index];
	if (a.disabled || a.separator) return;
	if (a.children.len) {
		if (self.depth + 1 == self.levels.len) return;
		self.levels[self.depth++].cursor = index;
		self.levels[self.depth] = { .items = a.children };
		self.move_to(0, 1);
	} else if (!descend_only) {
		if (a.checked) *a.checked = !*a.checked;
		self.popup.finish(ACCEPTED);
		self.emit(a.id);
	}
}

fn bool ActionMenu.update(&self, milktea::Msg msg) {
	if (!self.popup.open) return false;
	ActionLevel* level = &self.levels[self.depth];
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE) {
		switch (msg.key.code) {
			case UP: self.move_to(level.cursor - 1, -1); return true;
			case DOWN: self.move_to(level.cursor + 1, 1); return true;
			case HOME: if (!self.searchable) { self.move_to(0, 1); return true; }
			case END: if (!self.searchable) { self.move_to(-1, -1); return true; }
			case ENTER: self.choose(level.cursor); return true;
			case ESC: self.popup.finish(); return true;
			case RIGHT: if (!self.searchable) self.choose(level.cursor, true);
			case LEFT: if (self.depth) self.depth--;
			default:
		}
	}
	if (self.searchable && edit_key(&self.filter, null, msg)) self.move_to(0, 1);
	return msg.kind == KEY || msg.kind == PASTE;
}

fn void menu_click(void* ctx, String id, sz x, sz y) @local {
	ActionMenu* menu = ctx;
	sz index = xray::event_index();
	switch (index) {
		case -4: menu.emit(menu.primary);
		case -3: menu.show();
		case -2: menu.popup.finish();
		case -1: if (menu.depth) menu.depth--;
		default: menu.choose(index);
	}
}

fn void menu_context(void* ctx, String id, sz x, sz y) @local {
	ActionMenu* menu = ctx;
	menu.x = x;
	menu.y = y;
	menu.show();
}

fn void menu_hover(void* ctx, String id, sz x, sz y) @local {
	ActionMenu* menu = ctx;
	menu.levels[menu.depth].cursor = xray::event_index();
}

fn void menu_scroll(void* ctx, String id, sz x, sz y) @local {
	ActionMenu* menu = ctx;
	ActionLevel* level = &menu.levels[menu.depth];
	level.first = math::clamp(level.first + wheel_step(), 0, math::max((sz)0, menu.rows().len - ACTION_ROWS));
}

fn xray::Node* ActionMenu.list(&self, Theme t) {
	ActionLevel* level = &self.levels[self.depth];
	Action*[] rows = self.rows();
	xray::Node* list = xray::vstack().fit_height().ref(self).on_scroll(&menu_scroll);
	if (self.depth) {
		ActionLevel* parent = &self.levels[self.depth - 1];
		list.add(option_row(string::tformat(" ‹ %s", parent.items[parent.cursor].label), false, t)
			.ref(self).with_index(-1).on_click(&menu_click));
	}
	if (!rows.len) list.add(milktea::text("  No matches", { .fg = t.muted }).height(xray::cells(1)));
	for (sz i = level.first; i < math::min(rows.len, level.first + ACTION_ROWS); i++) {
		Action* a = rows[i];
		if (a.separator) {
			list.add(separator(t: t));
			continue;
		}
		bool active = level.cursor == i;
		String label = string::tformat("%s %s", a.checked && *a.checked ? "✓" : " ", a.label);
		xray::Node* row = xray::hstack().with_gap(1).height(xray::cells(1)).role(MENU_ITEM).key(a.label)
			.style({ .fg = a.disabled ? t.muted : active ? t.ink : t.text, .bg = active ? t.accent : t.panel },
				hover: { .bg = active ? t.accent : t.face })
			.with_padding(0, 1, 0, 0).decorate(xray::solid().round(t.button.radius).padding(5, t.label_pad_x(t.labels.compact), 5, t.label_pad_x(t.labels.title)))
			.add(milktea::text(label, { .nowrap = true }).width(xray::fill(1)))
			.add(a.children.len && milktea::layout_metrics().pixels
				? chevron(CHEVRON_RIGHT, active ? t.ink : t.muted).height(xray::cells(1))
				: milktea::text(a.children.len ? "›" : a.shortcut, { .fg = active ? t.ink : t.muted }).fit_width());
		if (!a.disabled) row.pointer(HAND).ref(self).with_index(i).on_hover_in(&menu_hover).on_click(&menu_click);
		list.add(row);
	}
	return list;
}

fn void ActionMenu.present(&self, Theme t = current_theme(), xray::Node* layer = null, xray::Node* anchor = null) {
	if (!self.popup.showing()) return;
	if (self.searchable) {
		xray::Node* body = xray::vstack().fit_height().add(input(&self.filter, t: t)).add(gap(8)).add(self.list(t));
		self.popup.present("Commands", body, "", "", 48, t, layer);
		return;
	}
	xray::Node* box = popup_box(self.list(t), t, true).role(MENU).width(xray::cells(30)).block_pointer();
	if (anchor) { box.below(anchor); }
	else { box.at_point(self.x, self.y); }
	milktea::overlay(xray::zstack().block_pointer().ref(self).with_index(-2).on_click(&menu_click).add(box), layer);
}

fn xray::Node* ActionMenu.dropdown(&self, String title, Theme t = current_theme(), xray::Node* layer = null) {
	xray::Node* trigger = milktea::layout_metrics().pixels
		? button_face(title, t.face, t.text, t: t, trailing: chevron(self.popup.open ? CHEVRON_UP : CHEVRON_DOWN, t.text))
		: button(string::tformat("%s  ▾", title), t: t);
	trigger.id(title).ref(self).with_index(-3).on_activate(&menu_click);
	self.present(t, layer, trigger);
	return trigger;
}

fn xray::Node* ActionMenu.split_button(&self, String title, sz primary, Theme t = current_theme(), xray::Node* layer = null) {
	self.primary = primary;
	xray::Node* row = xray::hstack().fit_width().fit_height().role(GROUP)
		.add(button_face(title, t.accent, t.ink, join_right: true, t: t).ref(self).with_index(-4).on_activate(&menu_click))
		.add(button_face(milktea::layout_metrics().pixels ? "" : "▾", t.face, t.text, icon: true, join_left: true, t: t,
			trailing: milktea::layout_metrics().pixels ? chevron(self.popup.open ? CHEVRON_UP : CHEVRON_DOWN, t.text) : null)
			.key("More actions").ref(self).with_index(-3).on_activate(&menu_click));
	self.present(t, layer, row);
	return row;
}

fn xray::Node* ActionMenu.context(&self, xray::Node* child, Theme t = current_theme(), xray::Node* layer = null) {
	self.present(t, layer);
	return xray::vstack().fit_height().ref(self).on_context(&menu_context).add(child);
}
