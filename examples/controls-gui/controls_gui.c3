// Each page is an ordinary struct. The active page builds its nodes and
// queues any popups on the overlay stack for this frame.
module controls_gui;

import milktea;
import boba;
import boba::controls;
import xray;
import glaze;
import dye;
import std::core::string;

const sz CELL_H = 18;
const sz TITLE_PAD_Y = 7;
const sz CONTROL_PAD_Y = 6;
const sz SECTION_GAP = 24;

const sz NAV_WIDTH = 18;
const String[13] PAGES = {
	"General", "Choices", "Forms", "Actions", "Messages", "Data",
	"Inputs", "Values", "Commands", "Explorer", "Media", "Arrange", "Native"
};
const String PAGE_KEYS = "123456789xmr";
const sz HELP_PAGE = PAGES.len;
const sz NATIVE_PAGE = PAGES.len - 1;
const sz TUI_PAGES = PAGES.len - 1; // Native is window-only.

fn sz page_count() => milktea::layout_metrics().pixels ? PAGES.len : TUI_PAGES;

struct Model {
	sz page;
	boba::MenuBar menu;
	General general;
	Choices choices;
	Forms forms;
	Actions actions;
	Messages messages;
	Data data;
	Inputs inputs;
	Values values;
	Commands commands;
	Explorer explorer;
	Media media;
	Arrange arrange;
	Native native;
}

fn milktea::Cmd Model.init(&self) @dynamic {
	self.general.init();
	self.choices.init();
	self.forms.init();
	self.messages.draft = boba::new_text_input().with_placeholder("Reply to Maya");
	if (milktea::layout_metrics().pixels) self.native.init();
	self.data.init();
	self.inputs.init();
	self.values.init();
	self.commands.init();
	self.explorer.init();
	self.media.init();
	self.arrange.init();
	boba::MenuItem[PAGES.len] items;
	foreach (i, label : PAGES) items[i] = boba::item(label, i < 9 ? (uint)('1' + i) : 0, (int)i);
	self.menu = boba::menu_bar({
		boba::menu(" View ", items[:page_count()]),
		boba::menu(" Help ", { boba::item("Keyboard shortcuts", '/', (int)HELP_PAGE) }),
	});
	if (!milktea::layout_metrics().pixels) {
		self.menu.panel_style.border = glaze::ROUNDED;
	}
	return null;
}

fn void Model.on_destroy(&self) @dynamic {
	self.menu.free();
	self.data.log.free();
	self.inputs.file.free();
	self.explorer.tree.free();
	self.media.free();
}

fn void Model.visit(&self, sz index) {
	if (self.page == index) return;
	self.choices.dismiss();
	self.commands.dismiss();
	self.inputs.file.dialog.finish();
	self.arrange.dialog.finish();
	self.actions.tip = self.actions.more = false;
	self.native.region.dismiss();
	self.page = index;
	milktea::blur();
}

fn void page_clicked(void* ctx, String id, sz col, sz row) @local {
	Model* m = ctx;
	m.visit(xray::event_index());
}

fn milktea::Cmd Model.update(&self, milktea::Msg msg) @dynamic {
	if (self.inputs.file.dialog.open && self.inputs.file.update(msg)) return null;
	if (self.commands.active() && self.commands.update(msg)) return null;
	if (self.arrange.dialog.open && self.arrange.dialog.update(msg)) return null;
	if (msg.kind == KEY && msg.key.code == F10) milktea::blur();
	boba::MenuEvent event = self.menu.update(msg);
	if (event.kind == PICKED) self.visit(event.id);
	if (event.kind != NONE) return null;
	switch (self.page) {
		case 0: if (self.general.update(msg)) return null;
		case 1: if (self.choices.update(msg)) return null;
		case 2: if (self.forms.update(msg)) return null;
		case 3: if (self.actions.update(msg)) return null;
		case 4: if (self.messages.update(msg)) return null;
		case 5: if (self.data.update(msg)) return null;
		case 6: if (self.inputs.update(msg)) return null;
		case 7: if (self.values.range.update(msg)) return null;
		case 8: if (!self.commands.active() && self.commands.update(msg)) return null;
		case 9: if (self.explorer.update(msg)) return null;
		case 10: if (self.media.update(msg)) return null;
		case NATIVE_PAGE: if (self.native.update(msg)) return null;
		default:
	}
	if (msg.kind != KEY || msg.key.action == KEY_RELEASE) return null;
	if (!milktea::layout_metrics().pixels && msg.key.code == RUNE && !msg.key.ctrl && !msg.key.alt) {
		uint k = msg.key.rune;
		foreach (i, shortcut : PAGE_KEYS) {
			if (k != shortcut) continue;
			self.visit(i);
			return null;
		}
		if (k == '?') {
			self.visit(HELP_PAGE);
			return null;
		}
	}
	if (msg.key.code == ESC && self.page == HELP_PAGE) {
		self.visit(0);
		return null;
	}
	if (msg.key.code == CTRL_C || msg.key.code == ESC || (msg.key.code == RUNE && msg.key.rune == 'q')) return milktea::quit();
	return null;
}

// panel is a floating box: rounded fill, hairline border, a soft drop shadow
// and a highlight along the inside of its top edge.
fn xray::Node* panel(xray::Node* n, sz pad_x, sz pad_y) {
	controls::Theme t = controls::current_theme();
	if (!milktea::layout_metrics().pixels) {
		n.style({ .bg = t.panel, .fg = t.text, .border = glaze::ROUNDED,
			.border_color = t.edge }).with_padding(0, 1, 0, 1);
		if (!t.flat) n.shadow(milktea::shadow(1, 1, 64, half_blocks: true));
		return n;
	}
	return n.decorate(xray::solid(t.panel)
		.round(t.panel_radius)
		.with_border(1.0f, t.edge)
		.with_shadow(0.0f, 4.0f, 14.0f, t.shadow_color(74))
		.with_inner_shadow(0.0f, 1.0f, 0.0f, dye::color_rgba(255, 255, 255, 18))
		.padding(pad_y, pad_x, pad_y, pad_x));
}

fn xray::Node* sidebar(Model* m) {
	controls::Theme t = controls::current_theme();
	bool terminal = !milktea::layout_metrics().pixels;
	xray::Node* list = xray::vstack().width(milktea::cells(terminal ? NAV_WIDTH : 20));
	if (terminal && milktea::screen_height() >= 18) list.add(milktea::text(" PAGES", { .fg = t.muted, .bold = true }).height(xray::cells(1))).add(gap(16));
	foreach (i, label : PAGES[:page_count()]) {
		if (!terminal && i > 0) list.add(gap(3));
		bool sel = i == m.page;
		xray::Node* item = milktea::text(string::tformat(" %s", label), { .fg = sel ? t.ink : t.text });
		if (terminal) {
			item = xray::hstack()
				.add(milktea::text(string::tformat(" %s ", PAGE_KEYS[i:1]), { .fg = sel ? t.ink : t.emphasis(), .bold = true }).fit_width())
				.add(item.fill(1));
		}
		list.add(item
			.style({ .bg = sel ? t.accent : t.panel }, hover: { .bg = sel ? t.accent : t.face })
			.height(milktea::cells(1))
			.id(label).ref(m).with_index(i).on_click(&page_clicked).pointer(HAND)
			.decorate(xray::solid().round(t.button.radius).label_padding(t, CONTROL_PAD_Y, t.labels.title)));
	}
	if (terminal && milktea::screen_height() >= 26) {
		list.add(xray::vstack().fill(1))
			.add(milktea::text(" F10  Menu", { .fg = t.muted }).height(xray::cells(1)))
			.add(milktea::text(" Tab  Focus", { .fg = t.muted }).height(xray::cells(1)));
	}
	return panel(list, 10, 10);
}

fn xray::Node* Model.body(&self) {
	controls::Theme t = controls::current_theme();
	switch (self.page) {
		case 0: return self.general.view();
		case 1: return self.choices.view();
		case 2: return self.forms.view();
		case 3: return self.actions.view();
		case 4: return self.messages.view();
		case 5: return self.data.view();
		case 6: return self.inputs.view();
		case 7: return self.values.view();
		case 8: return self.commands.view();
		case 9: return self.explorer.view();
		case 10: return self.media.view();
		case 11: return self.arrange.view();
		case NATIVE_PAGE: return self.native.view(!self.menu.open);
		default: return milktea::text("Tab       Next field\nShift-Tab Previous field\nF10       Menu bar\nArrows    Navigate a list or slider\nEnter     Choose an item\nEsc       Dismiss or leave the field\nq         Quit outside a field", { .fg = t.text });
	}
}

fn xray::Node* Model.status(&self, String title) {
	controls::Theme t = controls::current_theme();
	String left = "Ready";
	if (self.page == 0 && self.general.last.len) left = string::tformat("Clicked “%s”", self.general.last);
	String right = self.page == 0 ? string::tformat("%s · volume %d%%",
		SEGMENTS[self.general.segment], self.general.volume.position.lerp(0, 100)) : title;
	return controls::status_bar(milktea::text(left, { .fg = t.muted }), milktea::text(right, { .fg = t.muted }));
}

fn xray::Node* Model.terminal_view(&self, String title) {
	controls::Theme t = controls::current_theme();
	sz w = milktea::screen_width();
	sz h = milktea::screen_height();
	bool wide = w >= 66 && h >= 16;
	sz mx = w > 104 ? (w - 104) / 2 : 0;
	sz inset = h >= 24 ? 1 : 0;
	xray::Node* bar = xray::zstack().height(xray::cells(1)).add(self.menu.node());
	if (w >= 44) bar.add(milktea::text("◆ Controls", { .fg = t.emphasis(), .bold = true }).center());
	xray::Node* content = xray::vstack().fill(1)
		.add(milktea::text(string::tformat("▸ %s", title), { .fg = t.text, .bold = true }).height(xray::cells(1)))
		.add(gap(16)).add(self.body());
	xray::Node* main = xray::hstack().fill(1).with_gap(1).with_padding(inset, 1, inset, 1);
	if (wide) main.add(sidebar(self));
	main.add(panel(content, 0, 0));
	xray::Node* footer = self.status(title).style({ .bg = t.panel });
	if (w >= 52) footer.add(milktea::text(wide ? "    ? Help   q Quit" : "   F10 Pages", { .fg = t.emphasis() }).fit_width());
	xray::Node* base = xray::vstack().style({ .bg = t.background }).add(bar).add(main).add(footer);
	if (self.menu.open) milktea::overlay(xray::zstack().with_padding(0, mx, 0, mx).add(self.menu.dropdown()));
	return milktea::root().style({ .bg = t.background }).with_padding(0, mx, 0, mx).add(base);
}

fn xray::Node* Model.view(&self) @dynamic {
	milktea::@with_theme(THEMES[self.general.segment]) {
		return self.gallery();
	};
}

fn xray::Node* Model.gallery(&self) {
	controls::Theme t = controls::current_theme();
	self.menu.apply_theme();
	self.menu.panel_shadow = milktea::shadow(1, 1, t.flat ? 35 : 145, half_blocks: true);
	self.menu = self.menu.with_shapes(
		xray::solid().with_inner_shadow(0, -1, 0, t.edge).padding(TITLE_PAD_Y, 8, TITLE_PAD_Y, 8),
		xray::solid().round(t.button.radius).label_padding(t, 0, t.labels.title),
		xray::solid().round(t.button.radius).label_padding(t, 4, t.labels.compact),
		xray::solid().round(t.popup_radius).with_border(1, t.edge).padding(5, 5, 5, 5)
			.with_shadow(0, 5, 16, t.shadow_color(110)));
	String title = self.page < PAGES.len ? PAGES[self.page] : "Keyboard shortcuts";
	if (!milktea::layout_metrics().pixels) return self.terminal_view(title);
	xray::Node* content = xray::vstack().fill(1)
		.add(milktea::text(title, { .fg = t.text, .bold = true }).height(milktea::cells(1)))
		.add(gap(12))
		.add(xray::vstack().height(xray::pixels(1)).decorate(xray::solid(t.edge)))
		.add(gap(16))
		.add(self.body());
	xray::Decoration margin;
	xray::Node* main = xray::hstack().fill(1).decorate(margin.padding(12, 12, 12, 12))
		.add(sidebar(self)).add(xray::vstack().width(xray::pixels(12, 1)))
		.add(panel(content, 22, 14));
	self.menu.titles_with_native = !self.native.system_only;
	xray::Node* bar = xray::zstack().height(xray::pixels(CELL_H + 2 * TITLE_PAD_Y, 1))
		.add(self.menu.node())
		.add(milktea::text("Controls", { .fg = t.text, .bold = true }).center());
	xray::Node* base = xray::vstack().style({ .bg = t.background }).add(bar).add(main).add(self.status(title));
	milktea::overlay(self.menu.dropdown());
	return base;
}
