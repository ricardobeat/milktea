module controls_gui;

import milktea;
import xray;
import boba;
import boba::controls;
import std::core::string;

// Lists borrowed by selects must outlive the components.
String[4] channels = { "Direct mentions", "All messages", "Daily digest", "Off" };
String[4] topics = { "Design", "Engineering", "Research", "Releases" };
String[9] cities = { "Amsterdam", "Barcelona", "Berlin", "Kyoto", "Lisbon", "London", "Oslo", "Paris", "Porto" };

struct Choices {
	controls::Select frequency, interests, city;
	bool[4] topics_on;
	sz privacy;
	bool receipts;
}

fn void Choices.init(&self) {
	self.topics_on = { true, false, false, true };
	self.frequency = controls::select(channels[..]);
	self.interests = controls::multi_select(topics[..], self.topics_on[..]);
	self.city = controls::combobox(cities[..]);
	self.receipts = true;
}

fn void Choices.dismiss(&self) {
	self.frequency.dismiss();
	self.interests.dismiss();
	self.city.dismiss();
}

fn bool Choices.update(&self, milktea::Msg msg) {
	return self.frequency.update(msg) || self.interests.update(msg) || self.city.update(msg);
}

fn xray::Node* Choices.view(&self, xray::Node* layer) {
	xray::Node* privacy = xray::hstack().fit_height().with_gap(3)
		.add(controls::radio("Everyone", &self.privacy, 0))
		.add(controls::radio("Team", &self.privacy, 1))
		.add(controls::radio("Only me", &self.privacy, 2));
	return xray::vstack().fill(1)
		.add(controls::label("Notify me", self.frequency.node(layer).id("frequency")))
		.add(gap(22))
		.add(controls::label("Topics", self.interests.node(layer).id("topics")))
		.add(gap(22))
		.add(controls::label("Home city", self.city.node(layer).id("city")))
		.add(gap(22))
		.add(controls::label("Profile visibility", privacy))
		.add(gap(26))
		.add(controls::checkbox("Send read receipts", &self.receipts).id("receipts"));
}

struct Forms {
	boba::TextInput handle, domain;
	boba::Textarea bio;
}

fn void Forms.init(&self) {
	self.handle = boba::new_text_input().with_placeholder("yourname");
	self.domain = boba::new_text_input().with_placeholder("studio");
	self.bio = boba::new_textarea(40, 6).with_placeholder("Write a short introduction");
	self.bio.show_line_numbers = false;
}

fn bool Forms.update(&self, milktea::Msg msg) {
	return controls::update_input(&self.handle, msg) || controls::update_input(&self.domain, msg)
		|| controls::update_textarea(&self.bio, msg);
}

fn xray::Node* Forms.view(&self) {
	return xray::vstack().fill(1)
		.add(controls::label("Username", controls::input(&self.handle, "@").id("handle")))
		.add(gap(22))
		.add(controls::label("Website", controls::input(&self.domain, "https://", ".example.org").id("domain")))
		.add(gap(22))
		.add(controls::label("About you", controls::textarea(&self.bio, 6).id("bio")))
		.add(gap(8))
		.add(milktea::text(string::tformat("%d / %d bytes", self.bio.len, self.bio.buf.len - 1), { .fg = DIM }));
}

struct Actions {
	sz align;
	bool[3] emphasis;
	bool starred, tip, more, compact;
}

fn void star_clicked(void* ctx, String id, sz col, sz row) @local {
	Actions* a = ctx;
	a.starred = !a.starred;
}

fn bool Actions.update(&self, milktea::Msg msg) {
	if (!self.more || msg.kind != KEY || msg.key.code != ESC) return false;
	self.more = false;
	return true;
}

fn xray::Node* Actions.view(&self, xray::Node* layer) {
	xray::Node* star = controls::icon_button(self.starred ? "★" : "☆", "Favorite")
		.id("favorite").ref(self).on_click(&star_clicked);
	xray::Node* more = controls::icon_button("…", "More").id("more");
	xray::Node* buttons = xray::hstack().fit_height().with_gap(1)
		.add(controls::tooltip(layer, &self.tip, star, self.starred ? "Remove favorite" : "Add favorite"))
		.add(controls::popover(layer, &self.more, more, controls::checkbox("Compact preview", &self.compact)));
	xray::Node* preview = xray::hstack().fit_height()
		.with_justify(self.align == 0 ? JUSTIFY_START : self.align == 1 ? JUSTIFY_CENTER : JUSTIFY_END)
		.decorate(xray::solid(INK).round(6).padding(self.compact ? 6 : 18, 12, self.compact ? 6 : 18, 12))
		.add(milktea::text(self.starred ? "★  Design notes" : "Design notes", {
			.fg = TEXT, .bold = self.emphasis[0], .italic = self.emphasis[1], .underline = self.emphasis[2] }).fit_width());
	if (!milktea::layout_metrics().pixels) {
		sz pad = self.compact ? 0 : 1;
		preview.style({ .bg = INK }).with_padding(pad, 2, pad, 2);
	}
	return xray::vstack().fill(1)
		.add(controls::label("Alignment", controls::button_group({ "Left", "Center", "Right" }, &self.align)))
		.add(gap(22))
		.add(controls::label("Formatting", controls::toggle_group({ "Bold", "Italic", "Underline" }, self.emphasis[..])))
		.add(gap(22))
		.add(controls::label("Quick actions", buttons))
		.add(gap(30))
		.add(controls::label("Preview", preview));
}

struct Messages {
	boba::TextInput draft;
	char[512] sent;
	sz len;
}

fn void send_message(void* ctx, String id, sz col, sz row) @local {
	Messages* m = ctx;
	if (!m.draft.len) return;
	m.len = m.draft.len;
	m.sent[:m.len] = m.draft.buf[:m.len];
	m.draft.clear();
}

fn bool Messages.update(&self, milktea::Msg msg) {
	if (milktea::is_focused(&self.draft) && msg.kind == KEY && msg.key.code == ENTER) {
		send_message(self, "", 0, 0);
		return true;
	}
	return controls::update_input(&self.draft, msg);
}

fn xray::Node* Messages.view(&self) {
	xray::Node* person = xray::hstack().fit_height().with_gap(1).with_align(ALIGN_CENTER)
		.add(controls::avatar("MK"))
		.add(milktea::text("Maya Kim", { .fg = TEXT, .bold = true }).fit_width())
		.add(controls::badge("Online"));
	xray::Node* reply = xray::hstack().fit_height().with_gap(1).with_align(ALIGN_CENTER)
		.add(controls::input(&self.draft).id("reply").width(xray::fill(1)))
		.add(controls::icon_button("↑", "Send").ref(self).on_click(&send_message));
	return xray::vstack().fill(1).add(person).add(gap(22))
		.add(controls::chat_bubble("How did the review go?"))
		.add(gap(10)).add(controls::chat_bubble("We can ship on Friday.", true))
		.add(gap(10)).add(controls::chat_bubble("Great! Can I try the new build?"))
		.add(gap(10))
		.add(self.len ? controls::chat_bubble((String)self.sent[:self.len], true) : null)
		.add(xray::vstack().fill(1)).add(reply);
}

struct Data {
	boba::Table table;
	boba::Viewport log;
	controls::Split split;
	sz tab;
	controls::TabMotion underline;
}

fn void Data.init(&self) {
	self.split = controls::split(0.52, vertical: true, min_ratio: 0.25);
	self.table = boba::new_table();
	self.table.add_column("Location", 16);
	self.table.add_column("Workstream", 14);
	self.table.add_column("Alerts", 8);
	self.log = boba::new_viewport(40, 8).with_mouse_wheel();
	self.log.show_scrollbar = true;
	foreach (i, city : cities) {
		self.table.add_row3(city, topics[i % topics.len], i % 2 == 0 ? "On" : "Off");
		self.log.add_line(city);
		self.log.add_line(milktea::layout_metrics().pixels ? "  Sync started" : "  ├─ Sync started");
		self.log.add_line(milktea::layout_metrics().pixels ? "  Documents up to date" : "  ├─ Documents up to date");
		self.log.add_line(milktea::layout_metrics().pixels ? "  Sync complete" : "  ╰─ Sync complete");
	}
}

// Leave two separators and a short status column, then share the rest.
fn void Data.fit_columns(&self, sz width) {
	if (width < 12) return;
	sz names = width - 10;
	self.table.columns[0].width = names / 2;
	self.table.columns[1].width = names - names / 2;
}

fn bool Data.update(&self, milktea::Msg msg) {
	if (self.tab != 2 && controls::update_table(&self.table, msg)) return true;
	return self.tab != 1 && controls::update_viewport(&self.log, msg);
}

fn xray::Node* Data.view(&self) {
	xray::Node* content;
	switch (self.tab) {
		case 1: content = controls::table(&self.table);
		case 2: content = controls::viewport(&self.log);
		default: content = self.split.node(controls::table(&self.table), controls::viewport(&self.log));
	}
	return xray::vstack().fill(1)
		.add(controls::tabs({ "Split", "Table", "Activity" }, &self.tab, motion: &self.underline))
		.add(gap(18)).add(content.fill(1))
		.add(gap(10)).add(milktea::text(self.tab == 0 ? "Drag the divider to resize both panes." :
			"Scroll or use the arrow keys.", { .fg = DIM }).height(xray::cells(1)));
}

struct Native {
	boba::TextInput name;
	controls::Select region;
	bool system_only;
}

fn void Native.init(&self) {
	self.name = boba::new_text_input().with_placeholder("Display name");
	self.region = controls::select(cities[..]);
}

fn bool Native.update(&self, milktea::Msg msg) {
	return controls::update_input(&self.name, msg) || self.region.update(msg);
}

fn xray::Node* Native.view(&self, xray::Node* layer, bool show_fields) {
	bool native = show_fields && native_available();
	xray::Node* name = native ? name_field(self) : controls::input(&self.name);
	xray::Node* city = native ? city_field(self, layer) : self.region.node(layer);
	String summary = string::tformat("%s · %s", self.name.len ? self.name.text() : "Guest", self.region.caption());
	return xray::vstack().fill(1)
		.add(controls::label("Name", name.id("name")))
		.add(gap(22)).add(controls::label("Location", city.id("region")))
		.add(gap(22)).add(controls::label("Preview", milktea::text(summary, { .fg = TEXT })))
		.add(gap(30))
		.add(milktea::has_native_menus() ? controls::checkbox("Use only the macOS menu bar", &self.system_only)
			: milktea::text("System menus require a macOS window.", { .fg = DIM }))
		.add(gap(18)).add(controls::badge(native_available() ? "AppKit" : "Drawn controls"));
}
