module boba::controls;

import boba @norecurse;
import xray;
import milktea;
import dye;
import std::math;
import std::core::dstring;
import std::core::mem;
import std::core::string;

enum DialogResult : char { PENDING, ACCEPTED, CANCELLED }

struct Dialog {
	bool open;
	DialogResult result;
	xray::FocusBookmark previous;
	milktea::Motion motion;
	milktea::Tween progress;
}

// A zero-initialized Dialog opens and closes immediately.
fn Dialog dialog(milktea::Motion motion = milktea::fade_in(), sz duration_ms = 160) => {
	.motion = motion, .progress = milktea::tween(0, duration_ms)
};

fn bool Dialog.showing(&self) => self.open || (self.progress.duration_ms > 0 && self.progress.showing());

fn void Dialog.show(&self) {
	if (self.open) return;
	self.previous = xray::save_focus();
	self.result = PENDING;
	self.open = true;
	if (self.progress.duration_ms > 0) self.progress.update(1);
	milktea::blur();
}

fn void Dialog.finish(&self, DialogResult result = CANCELLED) {
	if (!self.open) return;
	self.open = false;
	if (self.progress.duration_ms > 0) self.progress.update(0);
	self.result = result;
	self.previous.restore();
}

fn DialogResult Dialog.take(&self) {
	DialogResult result = self.result;
	self.result = PENDING;
	return result;
}

fn bool Dialog.update(&self, milktea::Msg msg) {
	if (!self.open) return false;
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE) {
		if (msg.key.code == ESC) self.finish();
		if (msg.key.code == ENTER) self.finish(ACCEPTED);
	}
	return msg.kind == KEY || msg.kind == PASTE;
}

fn void dismiss_dialog(void* ctx, String id, sz x, sz y) @local {
	Dialog* dialog = ctx;
	dialog.finish();
}

fn void accept_dialog(void* ctx, String id, sz x, sz y) @local {
	Dialog* dialog = ctx;
	dialog.finish(ACCEPTED);
}

fn void Dialog.present(&self, String title, xray::Node* body, String confirm = "OK",
		String cancel = "Cancel", sz width = 42, Theme t = current_theme(), xray::Node* layer = null) {
	if (!self.showing()) return;
	xray::Node* box = popup_box(xray::vstack(), t).width(xray::cells(width)).fit_height().center()
		.decorate(popup_shape(t).padding(16, 16, 14, 16))
		.block_pointer().ref(self).focusable().role(DIALOG).key(title)
		.add(milktea::text(title, { .fg = t.text, .bold = true }).height(xray::cells(1)).width(xray::fill(1)))
		.add(gap(12)).add(body.width(xray::fill(1)));
	if (confirm.len || cancel.len) {
		xray::Node* actions = xray::hstack().width(xray::fill(1)).fit_height().with_gap(1).with_justify(JUSTIFY_END);
		if (cancel.len) actions.add(button(cancel, t: t).ref(self).with_index(1).on_activate(&dismiss_dialog));
		if (confirm.len) actions.add(button(confirm, t.accent, t.ink, t).ref(self).with_index(2).on_activate(&accept_dialog));
		box.add(gap(14)).add(actions);
	}
	xray::Node* backdrop = xray::zstack().block_pointer().ref(self).on_click(&dismiss_dialog)
		.style({ .bg = dye::color_rgba(0, 0, 0, 105) }).decorate(xray::solid(dye::color_rgba(0, 0, 0, 105)));
	if (self.progress.duration_ms > 0) {
		milktea::Motion slide = self.motion;
		slide.fades = false;
		box.transition(slide, self.progress);
		if (self.motion.fades) {
			backdrop.transition(milktea::fade_in(), self.progress);
			if (self.open && !backdrop.alpha_value) backdrop.alpha(1);
		}
	}
	milktea::overlay(backdrop.disabled(!self.open).add(box), layer);
}

struct FileInput {
	boba::FilePicker picker;
	Dialog dialog;
	DString selection;
	bool native;
}

fn FileInput file_input(String start = ".", bool native = false) {
	FileInput input = { .native = native, .picker = boba::new_file_picker(start) };
	input.picker.height = 7;
	return input;
}

fn String FileInput.path(&self) => self.selection.str_view();

fn void FileInput.free(&self) {
	self.selection.free();
	self.picker.dir_buf.free();
}

fn void FileInput.show(&self) {
	if (self.native && milktea::has_native_file_picker()) {
		String path = milktea::open_file_panel(self.picker.current_dir);
		if (path.len) {
			self.selection.free();
			self.selection = dstring::new(mem, path);
			self.dialog.result = ACCEPTED;
		} else {
			self.dialog.result = CANCELLED;
		}
		return;
	}
	self.picker.load_dir(self.picker.current_dir);
	self.dialog.show();
}

fn void FileInput.choose(&self) {
	boba::FilePicker* p = &self.picker;
	if (p.cursor < p.count && p.is_dirs[p.cursor] && (String)p.names[p.cursor][:p.name_lens[p.cursor]] == "..") {
		self.parent();
		return;
	}
	p.handle_key({ .code = ENTER });
	if (!p.selected_name.len) return;
	self.selection.free();
	self.selection = dstring::new(mem, string::tformat("%s/%s", p.current_dir, p.selected_name));
	self.dialog.finish(ACCEPTED);
}

fn void FileInput.parent(&self) {
	boba::FilePicker* p = &self.picker;
	String path = p.current_dir;
	if (path == "/") return;
	if (path == "." || path == ".." || path.ends_with("/..")) {
		p.load_dir(string::tformat("%s/..", path));
	} else if (!path.contains("/")) {
		p.load_dir(".");
	} else {
		p.handle_key({ .code = LEFT });
	}
}

fn bool FileInput.update(&self, milktea::Msg msg) {
	if (!self.dialog.open) return false;
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE) {
		boba::FilePicker* p = &self.picker;
		switch (msg.key.code) {
			case ENTER: self.choose();
			case LEFT:
			case BACKSPACE: self.parent();
			case ESC: self.dialog.finish();
			default:
				if (p.handle_key(msg.key)) p.scroll = math::clamp(p.scroll, p.cursor - p.height + 1, p.cursor);
		}
	}
	return msg.kind == KEY || msg.kind == PASTE;
}

fn void file_action(void* ctx, String id, sz x, sz y) @local {
	FileInput* file = ctx;
	switch (xray::event_index()) {
		case -2: file.selection.free();
		case -1: file.show();
		default:
			file.picker.cursor = xray::event_index();
			file.choose();
	}
}

fn sz wheel_step() @private => milktea::scroll_event().button == MOUSE_WHEEL_UP ? -1 : 1;

fn void file_scroll(void* ctx, String id, sz x, sz y) @local {
	FileInput* file = ctx;
	boba::FilePicker* p = &file.picker;
	p.scroll = math::clamp(p.scroll + wheel_step(), 0, math::max((sz)0, p.count - p.height));
}

fn xray::Node* FileInput.node(&self, Theme t = current_theme(), xray::Node* layer = null) {
	boba::FilePicker* p = &self.picker;
	if (self.dialog.showing()) {
		xray::Node* rows = xray::vstack().fit_height().ref(self).on_scroll(&file_scroll)
			.add(milktea::text(p.current_dir, { .fg = t.muted, .nowrap = true }).height(xray::cells(1)));
		if (!p.count) rows.add(milktea::text("No files", { .fg = t.muted }));
		for (sz i = p.scroll; i < math::min(p.count, p.scroll + p.height); i++) {
			String name = (String)p.names[i][:p.name_lens[i]];
			rows.add(option_row(string::tformat("%s %s", p.is_dirs[i] ? "›" : " ", name), i == p.cursor, t)
				.ref(self).with_index(i).on_click(&file_action));
		}
		self.dialog.present("Choose file", rows, "", t: t, layer: layer);
	}
	xray::Node* row = xray::hstack().fit_height().with_gap(1).with_align(ALIGN_CENTER)
		.add(button("Browse…", t: t).ref(self).with_index(-1).on_activate(&file_action))
		.add(milktea::text(self.path().len ? self.path() : "No file selected", { .fg = t.muted, .nowrap = true })
			.width(xray::fill(1)).height(xray::cells(1)));
	if (self.path().len) row.add(icon_button("×", "Clear file", t).ref(self).with_index(-2).on_activate(&file_action));
	return row;
}

fn xray::Node* option_row(String label, bool active, Theme t) @private {
	return milktea::text(label).style({ .fg = active ? t.ink : t.text, .bg = active ? t.accent : t.panel, .nowrap = true },
		hover: { .bg = active ? t.accent : t.face })
		.height(xray::cells(1)).pointer(HAND).role(MENU_ITEM)
		.decorate(xray::solid().round(t.button.radius).label_padding(t, 4, t.labels.row));
}
