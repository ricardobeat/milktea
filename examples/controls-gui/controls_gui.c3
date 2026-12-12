// Each page is an ordinary struct. The active page builds its nodes and
// contributes its popups to the overlay stack for this frame.
module controls_gui;

import milktea;
import boba;
import boba::controls;
import xray;
import glaze;
import dye;
import std::core::string;

// ── Palette ────────────────────────────────────────────────────────────────

const glaze::Color BG = { .kind = TRUECOLOR, .r = 0x1e, .g = 0x1e, .b = 0x2e };
const glaze::Color PANEL = controls::DARK.panel;
const glaze::Color FACE = controls::DARK.face;
const glaze::Color BORDER = controls::DARK.edge;
const glaze::Color TEXT = controls::DARK.text;
const glaze::Color DIM = controls::DARK.muted;
const glaze::Color ACCENT = controls::DARK.accent;
const glaze::Color DANGER = { .kind = TRUECOLOR, .r = 0xf3, .g = 0x8b, .b = 0xa8 };
const glaze::Color INK = controls::DARK.ink;

const float PANEL_RADIUS = 8.0f;
const float CONTROL_RADIUS = 5.0f;
const sz CELL_H = 18;
const sz TITLE_PAD_Y = 7;
const sz CONTROL_PAD_Y = 6;
const sz SECTION_GAP = 24;

const sz NAV_WIDTH = 18;
const String[7] PAGES = { "General", "Choices", "Forms", "Actions", "Messages", "Data", "Native" };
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
	Native native;
}

fn milktea::Cmd Model.init(&self) @dynamic {
	self.general.init();
	self.choices.init();
	self.forms.init();
	self.messages.draft = boba::new_text_input().with_placeholder("Reply to Maya");
	if (milktea::layout_metrics().pixels) self.native.init();
	self.data.init();
	glaze::Style base = { .fg = TEXT, .bg = PANEL };
	glaze::Style active = { .fg = INK, .bg = ACCENT };
	boba::MenuItem[PAGES.len] items;
	foreach (i, label : PAGES) items[i] = boba::item(label, (uint)('1' + i), (int)i);
	self.menu = boba::menu_bar({
		boba::menu(" View ", items[:page_count()]),
		boba::menu(" Help ", { boba::item("Keyboard shortcuts", '/', 7) }),
	}).with_styles(base, base, { .bg = FACE }, active)
		.with_panel_styles(base, base, active, { .fg = DIM })
		.with_shapes(xray::solid().with_inner_shadow(0, -1, 0, BORDER).padding(TITLE_PAD_Y, 8, TITLE_PAD_Y, 8),
			xray::solid().round(4), xray::solid().round(4).padding(4, 0, 4, 0),
			xray::solid().round(7).with_border(1, BORDER).padding(5, 5, 5, 5)
				.with_shadow(0, 5, 16, dye::color_rgba(0,0,0,110)));
	if (!milktea::layout_metrics().pixels) {
		self.menu.panel_style = { .fg = TEXT, .bg = PANEL, .border = glaze::ROUNDED,
			.border_color = ACCENT, .border_bg = PANEL };
		self.menu.panel_shadow = milktea::shadow(1, 1, 145, half_blocks: true);
	}
	return null;
}

fn void Model.on_destroy(&self) @dynamic {
	self.menu.free();
	self.data.log.free();
}

fn void Model.visit(&self, sz index) {
	if (self.page == index) return;
	self.general.buttons = {};
	self.choices.dismiss();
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
		case 6: if (self.native.update(msg)) return null;
		default:
	}
	if (msg.kind != KEY || msg.key.action == KEY_RELEASE) return null;
	if (!milktea::layout_metrics().pixels && msg.key.code == RUNE && !msg.key.ctrl && !msg.key.alt) {
		uint k = msg.key.rune;
		if (k >= '1' && k < '1' + TUI_PAGES) {
			self.visit((sz)k - '1');
			return null;
		}
		if (k == '?') {
			self.visit(7);
			return null;
		}
	}
	if (msg.key.code == ESC && self.page == 7) {
		self.visit(0);
		return null;
	}
	if (msg.key.code == CTRL_C || msg.key.code == ESC || (msg.key.code == RUNE && msg.key.rune == 'q')) return milktea::quit();
	return null;
}

// panel is a floating box: rounded fill, hairline border, a soft drop shadow
// and a highlight along the inside of its top edge.
fn xray::Node* panel(xray::Node* n, sz pad_x, sz pad_y) {
	if (!milktea::layout_metrics().pixels) {
		return n.style({ .bg = PANEL, .fg = TEXT, .border = glaze::ROUNDED,
			.border_color = BORDER }).with_padding(0, 1, 0, 1)
			.shadow(milktea::shadow(1, 1, 64, half_blocks: true));
	}
	return n.decorate(xray::solid(PANEL)
		.round(PANEL_RADIUS)
		.with_border(1.0f, BORDER)
		.with_shadow(0.0f, 4.0f, 14.0f, dye::color_rgba(0, 0, 0, 74))
		.with_inner_shadow(0.0f, 1.0f, 0.0f, dye::color_rgba(255, 255, 255, 18))
		.padding(pad_y, pad_x, pad_y, pad_x));
}

fn xray::Node* sidebar(Model* m) {
	bool terminal = !milktea::layout_metrics().pixels;
	xray::Node* list = xray::vstack().width(milktea::cells(terminal ? NAV_WIDTH : 20));
	if (terminal) list.add(milktea::text(" PAGES", { .fg = DIM, .bold = true }).height(xray::cells(1))).add(gap(16));
	foreach (i, label : PAGES[:page_count()]) {
		if (!terminal && i > 0) list.add(gap(3));
		bool sel = i == m.page;
		glaze::Color hl = dye::color_rgba(255, 255, 255, 14).blend_over(PANEL);
		xray::Node* item = milktea::text(string::tformat(" %s", label), { .fg = sel ? INK : TEXT });
		if (terminal) {
			item = xray::hstack()
				.add(milktea::text(string::tformat(" %d ", i + 1), { .fg = sel ? INK : ACCENT, .bold = true }).fit_width())
				.add(item.fill(1));
		}
		list.add(item
			.style({ .bg = sel ? ACCENT : PANEL }, hover: { .bg = sel ? ACCENT : hl })
			.height(milktea::cells(1))
			.id(label).ref(m).with_index(i).on_click(&page_clicked).pointer(HAND)
			.decorate(xray::solid().round(CONTROL_RADIUS).padding(CONTROL_PAD_Y, 0, CONTROL_PAD_Y, 0)));
	}
	if (terminal && milktea::screen_height() >= 26) {
		list.add(xray::vstack().fill(1))
			.add(milktea::text(" F10  Menu", { .fg = DIM }).height(xray::cells(1)))
			.add(milktea::text(" Tab  Focus", { .fg = DIM }).height(xray::cells(1)));
	}
	return panel(list, 10, 10);
}

fn xray::Node* Model.body(&self, xray::Node* layer) {
	switch (self.page) {
		case 0: return self.general.view();
		case 1: return self.choices.view(layer);
		case 2: return self.forms.view();
		case 3: return self.actions.view(layer);
		case 4: return self.messages.view();
		case 5: return self.data.view();
		case 6: return self.native.view(layer, !self.menu.open);
		default: return milktea::text("Tab       Next field\nShift-Tab Previous field\nF10       Menu bar\nArrows    Navigate a list or slider\nEnter     Choose an item\nEsc       Dismiss or leave the field\nq         Quit outside a field", { .fg = TEXT });
	}
}

fn xray::Node* Model.status(&self, String title) {
	String left = "Ready";
	if (self.page == 0 && self.general.last.len) left = string::tformat("Clicked “%s”", self.general.last);
	String right = self.page == 0 ? string::tformat("%s · volume %d%%",
		SEGMENTS[self.general.segment], self.general.volume.position.lerp(0, 100)) : title;
	return xray::hstack().height(milktea::cells(1)).with_padding(0, 2, 0, 2)
		.decorate(xray::solid(PANEL).with_inner_shadow(0, 1, 0, BORDER).padding(5, 0, 5, 0))
		.add(milktea::text(left, { .fg = DIM }).fill(1))
		.add(milktea::text(right, { .fg = DIM }).fit_width());
}

fn xray::Node* Model.terminal_view(&self, xray::Node* layer, String title) {
	sz w = milktea::screen_width();
	sz h = milktea::screen_height();
	bool wide = w >= 66 && h >= 16;
	sz mx = w > 104 ? (w - 104) / 2 : 0;
	sz inset = h >= 24 ? 1 : 0;
	xray::Node* bar = xray::zstack().height(xray::cells(1)).add(self.menu.node());
	if (w >= 44) bar.add(milktea::text("◆ Controls", { .fg = ACCENT, .bold = true }).center());
	if (self.page == 5) self.data.fit_columns(w - 2 * mx - (wide ? NAV_WIDTH + 1 : 0) - 6);
	xray::Node* content = xray::vstack().fill(1)
		.add(milktea::text(string::tformat("▸ %s", title), { .fg = TEXT, .bold = true }).height(xray::cells(1)))
		.add(gap(16)).add(self.body(layer));
	xray::Node* main = xray::hstack().fill(1).with_gap(1).with_padding(inset, 1, inset, 1);
	if (wide) main.add(sidebar(self));
	main.add(panel(content, 0, 0));
	xray::Node* footer = self.status(title).style({ .bg = PANEL });
	if (w >= 52) footer.add(milktea::text(wide ? "    ? Help   q Quit" : string::tformat("   1–%d Pages", TUI_PAGES), { .fg = ACCENT }).fit_width());
	xray::Node* base = xray::vstack().style({ .bg = BG }).add(bar).add(main).add(footer);
	return milktea::root().style({ .bg = BG }).with_padding(0, mx, 0, mx)
		.add(base).add(layer).add(self.menu.dropdown());
}

fn xray::Node* Model.view(&self) @dynamic {
	xray::Node* layer = milktea::root();
	String title = self.page < PAGES.len ? PAGES[self.page] : "Keyboard shortcuts";
	if (!milktea::layout_metrics().pixels) return self.terminal_view(layer, title);
	xray::Node* content = xray::vstack().fill(1)
		.add(milktea::text(title, { .fg = TEXT, .bold = true }).height(milktea::cells(1)))
		.add(gap(12))
		.add(xray::vstack().height(xray::pixels(1)).decorate(xray::solid(BORDER)))
		.add(gap(16))
		.add(self.body(layer));
	xray::Decoration margin;
	xray::Node* main = xray::hstack().fill(1).decorate(margin.padding(12, 12, 12, 12))
		.add(sidebar(self)).add(xray::vstack().width(xray::pixels(12, 1)))
		.add(panel(content, 22, 14));
	self.menu.titles_with_native = !self.native.system_only;
	xray::Node* bar = xray::zstack().height(xray::pixels(CELL_H + 2 * TITLE_PAD_Y, 1))
		.add(self.menu.node())
		.add(milktea::text("Controls", { .fg = TEXT, .bold = true }).center());
	xray::Node* base = xray::vstack().style({ .bg = BG }).add(bar).add(main).add(self.status(title));
	return milktea::root().add(base).add(layer).add(self.menu.dropdown());
}
