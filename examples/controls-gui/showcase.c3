module controls_gui;

import milktea;
import xray;
import glaze;
import dye;
import boba;
import boba::controls;
import std::core::string;
import std::math;
import std::core::mem;

fn xray::Node* hint(String s) @local {
	return milktea::text(s, { .fg = controls::current_theme().muted }).fit_height();
}

struct Inputs {
	controls::OtpInput code;
	controls::TagsInput tags;
	controls::FileInput file;
}

fn void Inputs.init(&self) {
	self.code = controls::otp_input();
	self.tags = controls::tags_input();
	self.tags.add("Design");
	self.tags.add("Engineering");
	self.file = controls::file_input(native: milktea::has_native_file_picker());
}

fn bool Inputs.update(&self, milktea::Msg msg) => self.code.update(msg) || self.tags.update(msg);

fn xray::Node* Inputs.view(&self) {
	xray::Node* fields = xray::vstack().fit_height()
		.add(controls::label(self.code.complete() ? "Code complete" : "Verification code", self.code.node().id("code")))
		.add(gap(22)).add(controls::label("Attachment", self.file.node()));
	if (milktea::has_native_file_picker()) {
		fields.add(gap(14)).add(controls::checkbox("Use system file picker", &self.file.native));
	}
	return xray::vstack().fill(1).add(controls::fieldset("Access request", fields))
		.add(gap(24)).add(controls::label("Teams", self.tags.node()))
		.add(gap(10)).add(hint("Press Enter or comma to add a team."));
}

struct Values {
	controls::RangeSlider range;
	controls::CheckGroup channels;
	sz stars;
	bool[3] enabled;
}

fn void Values.init(&self) {
	self.range = controls::range_slider(0.2, 0.75);
	self.stars = 4;
	self.enabled = { true, false, true };
	self.channels.flags = self.enabled[..];
}

fn xray::Node* Values.view(&self) {
	xray::Node* choices = xray::vstack().fit_height()
		.add(self.channels.node("All channels"))
		.add(gap(10));
	String[3] names = { "Email", "Desktop", "Mobile" };
	foreach (i, label : names) {
		choices.add(controls::checkbox(label, &self.enabled[i]));
		if (i < 2) choices.add(gap(8));
	}
	String range = string::tformat("Price range    €%d – €%d", (sz)math::round(self.range.low * 100), (sz)math::round(self.range.high * 100));
	return xray::vstack().fill(1).add(controls::label(range, self.range.node()))
		.add(gap(12)).add(hint("↑ ↓  Choose a handle     ← →  Adjust"))
		.add(gap(22)).add(controls::label("Rating", controls::rating(&self.stars)))
		.add(gap(24)).add(controls::separator()).add(gap(22)).add(choices);
}

struct Commands {
	controls::Action[6] actions;
	controls::Action[2] formats;
	controls::ActionMenu dropdown, split, context, palette;
	controls::Toasts notices;
	bool pinned;
}

fn void run_command(void* ctx, sz id) @local {
	Commands* page = ctx;
	String[6] results = { "Draft saved", "Draft duplicated", "Draft unpinned", "PDF selected", "Text selected", "Draft pinned" };
	page.notices.push(results[id == 2 && page.pinned ? 5 : id], SUCCESS);
}

fn void Commands.init(&self) {
	self.formats = { { .label = "PDF", .id = 3 }, { .label = "Plain text", .id = 4 } };
	self.actions = {
		{ .label = "Save draft", .id = 0, .shortcut = milktea::has_native_menus() ? "⌘S" : "Ctrl+S" },
		{ .label = "Duplicate", .id = 1 },
		{ .label = "Export as", .children = self.formats[..] },
		{ .separator = true },
		{ .label = "Pin draft", .checked = &self.pinned, .id = 2 },
		{ .label = "Publish", .disabled = true },
	};
	self.notices = controls::toasts(milktea::slide_up(2).fade());
	self.dropdown = controls::action_menu(self.actions[..]);
	self.dropdown.on_pick = &run_command;
	self.dropdown.ctx = self;
	self.context = self.dropdown;
	self.split = self.dropdown;
	self.split.actions = self.actions[1..];
	self.palette = controls::command_palette(self.actions[..]);
	self.palette.ctx = self;
	self.palette.popup = controls::dialog(milktea::slide_down(1).fade());
	self.palette.on_pick = &run_command;
}

fn bool Commands.active(&self) => self.dropdown.popup.open || self.split.popup.open || self.context.popup.open || self.palette.popup.open;

fn void Commands.dismiss(&self) {
	self.dropdown.popup.finish();
	self.split.popup.finish();
	self.context.popup.finish();
	self.palette.popup.finish();
}

fn bool Commands.update(&self, milktea::Msg msg) {
	if (self.dropdown.update(msg) || self.split.update(msg) || self.context.update(msg) || self.palette.update(msg)) return true;
	if (controls::shortcut_pressed(msg, 'k')) {
		self.palette.show();
		return true;
	}
	if (!controls::shortcut_pressed(msg, 's')) return false;
	run_command(self, 0);
	return true;
}

fn void open_palette(void* ctx, String id, sz x, sz y) @local {
	Commands* page = ctx;
	page.palette.show();
}

fn xray::Node* Commands.view(&self) {
	controls::Theme t = controls::current_theme();
	milktea::overlay(self.notices.node());
	self.palette.present();
	xray::Node* toolbar = xray::hstack().fit_height().with_gap(2)
		.add(self.dropdown.dropdown("File").id("file-menu"))
		.add(self.split.split_button("Save", 0));
	xray::Node* draft = xray::hstack().fit_height().with_gap(1).with_align(ALIGN_CENTER)
		.style({ .bg = t.ink }).with_padding(1, 1, 1, 1).decorate(xray::solid().round(t.panel_radius).padding(14, 14, 14, 14))
		.add(milktea::text("Release notes", { .fg = t.text }).width(xray::fill(1)))
		.add(controls::badge(self.pinned ? "Pinned" : "Draft"));
	return xray::vstack().fill(1)
		.add(controls::label("Dropdown and split button", toolbar))
		.add(gap(24)).add(controls::label("Context menu", self.context.context(draft)))
		.add(gap(10)).add(hint("Right-click the draft to see its actions."))
		.add(gap(24)).add(controls::separator()).add(gap(24))
		.add(xray::hstack().with_align(ALIGN_CENTER).fit_height()
			.add(controls::button("Command palette").id("palette").ref(self).on_activate(&open_palette))
			.add(controls::spacer()).add(controls::keycap('k')));
}

struct Explorer {
	controls::Branch[10] files;
	controls::TreeView tree;
	controls::VirtualList list;
	controls::Split split;
}

fn String event_row(void* ctx, sz index) @local {
	String[4] events = { "Updated", "Added", "Moved", "Synced" };
	return string::tformat(" %06d  %s", index + 1, events[index % 4]);
}

fn void Explorer.init(&self) {
	self.files = {
		{ "Project", 0, true }, { "src", 1, true }, { "main.c3", 2, false }, { "model.c3", 2, false },
		{ "views", 2, true }, { "form.c3", 3, false }, { "test", 1, false }, { "app.c3", 2, false },
		{ "README.md", 1, false }, { "Notes", 0, false }
	};
	self.tree = controls::tree_view(self.files[..]);
	self.list = controls::virtual_list(100000, &event_row);
	self.split = controls::split(0.48);
}

fn bool Explorer.update(&self, milktea::Msg msg) => self.tree.update(msg) || self.list.update(msg);

fn xray::Node* Explorer.view(&self) {
	xray::Node* left = xray::vstack().add(hint("Files")).add(gap(10)).add(self.tree.node().fill(1));
	xray::Node* right = xray::vstack().add(hint(string::tformat("%d / 100,000", self.list.scroll.top_row() + 1))).add(gap(10)).add(self.list.node().fill(1));
	return xray::vstack().fill(1).add(self.split.node(left, right).fill(1))
		.add(gap(16)).add(controls::separator()).add(gap(10))
		.add(hint(string::tformat("%s   ·   Event %d", self.files[self.tree.selected()].label, self.list.cursor + 1)));
}

struct Media {
	controls::CodeBlock code;
	controls::ImageView picture;
}

fn String highlight(String line, controls::Theme t) @local {
	if (line.starts_with("//")) return glaze::style().foreground(t.success).render(line);
	if (line.starts_with("fn ")) return string::tformat("%s%s", glaze::style().foreground(t.accent).render("fn"), line[2..]);
	return line;
}

fn void Media.init(&self) {
	self.code = controls::code_block("// A view returns an ordinary node\nfn Node* view(Model* model) {\n    return controls::rating(&model.stars);\n}", highlight: &highlight);
	char[] pixels = mem::talloc_array(char, 256 * 96 * 4);
	for (sz y = 0; y < 96; y++) {
		for (sz x = 0; x < 256; x++) {
			sz i = (y * 256 + x) * 4;
			char[4] color = { (char)(65 + y * 2), (char)(55 + y), (char)(145 + y / 2), 255 };
			if ((x - 166) * (x - 166) + (y - 40) * (y - 40) <= 23 * 23) color = { 255, 221, 153, 255 };
			if (y > 52 + (sz)(12 * math::sin((double)x / 30))) color = { 135, 85, 151, 255 };
			if (y > 63 + (sz)(9 * math::sin((double)x / 21))) color = { 82, 66, 131, 255 };
			if (y > 78 + (sz)(8 * math::cos((double)x / 23))) color = { 45, 44, 87, 255 };
			pixels[i:4] = color[..];
		}
	}
	self.picture = controls::image_view(xray::new_image(pixels, 256, 96), COVER);
}

fn void Media.free(&self) {
	self.code.free();
	self.picture.image.destroy();
}

fn bool Media.update(&self, milktea::Msg msg) => self.code.update(msg) || self.picture.update(msg);

fn xray::Node* Media.view(&self) {
	return xray::vstack().fill(1).add(self.picture.node().fill(1))
		.add(gap(10)).add(hint(string::tformat("%d%%   Scroll to zoom · Drag to pan · 0 to reset", (sz)(self.picture.zoom * 100))))
		.add(gap(22)).add(self.code.node("stars.c3").fill(1));
}

struct Track {
	String name;
}

struct Arrange {
	Track[4] tracks;
	controls::Dialog dialog;
}

fn void Arrange.init(&self) {
	self.dialog = controls::dialog(milktea::slide_up(1).fade());
	self.tracks = { { "First light" }, { "In transit" }, { "Low tide" }, { "After hours" } };
}

fn void swap_tracks(void* ctx, any payload, sz x, sz y) @local {
	if (payload.type != Track) return;
	Track* a = ctx;
	Track* b = payload.ptr;
	Track old = *a;
	*a = *b;
	*b = old;
}

fn void confirm_order(void* ctx, String id, sz x, sz y) @local {
	Arrange* page = ctx;
	page.dialog.show();
}

fn xray::Node* Arrange.view(&self) {
	controls::Theme t = controls::current_theme();
	xray::Node* tracks = xray::vstack().fit_height();
	foreach (i, &track : self.tracks) {
		if (i) tracks.add(gap(8));
		bool moving = milktea::drag_payload().ptr == track;
		bool target = !moving && milktea::drop_hovered(track);
		xray::Node* preview = milktea::text(string::tformat(" ⠿  %s ", track.name), { .fg = t.ink, .bg = t.accent })
			.fit_width().height(xray::cells(1)).shadow(milktea::shadow(1, 1, 115, half_blocks: true))
			.decorate(xray::solid().round(t.button.radius).with_shadow(0, 4, 12, dye::color_rgba(0,0,0,104)).padding(6, 6, 6, 6));
		String prefix = target ? "⇄" : "⠿";
		tracks.add(milktea::text(string::tformat(" %s  %02d    %s", prefix, i + 1, track.name))
			.height(xray::cells(1)).ref(track).drag_source(track, preview).on_drop(&swap_tracks)
			.style({ .fg = moving ? t.muted : target ? t.ink : t.text, .bg = moving ? t.ink : target ? t.accent : t.face },
				hover: { .bg = target ? t.accent : moving ? t.ink : t.edge })
			.decorate(xray::solid().round(t.button.radius).padding(8, 8, 8, 8)));
	}
	if (self.dialog.showing()) {
		self.dialog.present("Save track order?", milktea::text("Apply this order to the preview?", { .fg = t.text }).fit_height(), "Save");
	}
	xray::Node* tags = milktea::wrap().fit_height();
	String[5] labels = { "Instrumental", "Ambient", "Studio", "2026", "Favorites" };
	foreach (label : labels) tags.add(controls::badge(label));
	return xray::vstack().fill(1).add(hint(milktea::drag_payload().ptr ? "Release to swap · Esc to cancel" : "Drag a track onto another to swap them."))
		.add(gap(16)).add(tracks).add(gap(22)).add(tags).add(gap(24))
		.add(xray::hstack().fit_height().with_align(ALIGN_CENTER)
			.add(hint(self.dialog.result == ACCEPTED ? "Order saved" : "4 tracks").width(xray::fill(1)))
			.add(controls::button("Save order", t.accent, t.ink).ref(self).on_activate(&confirm_order)));
}
