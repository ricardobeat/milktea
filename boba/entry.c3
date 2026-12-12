module boba::controls;

import boba @norecurse;
import milktea;
import xray;
import std::core::string;
import std::math;

struct OtpInput {
	char[12] digits;
	sz size, len, cursor;
}

fn OtpInput otp_input(sz size = 6) => { .size = math::clamp(size, 1, 12) };
fn String OtpInput.text(&self) => (String)self.digits[:self.len];
fn bool OtpInput.complete(&self) => self.len == self.size;

fn void OtpInput.write(&self, char c) {
	if (c < '0' || c > '9' || self.cursor >= self.size) return;
	self.digits[self.cursor++] = c;
	if (self.cursor > self.len) self.len = self.cursor;
}

fn bool OtpInput.update(&self, milktea::Msg msg) {
	if (!milktea::is_focused(self)) return false;
	String paste;
	if (msg.kind == PASTE) {
		paste = msg.paste;
	} else {
		if (msg.kind != KEY || msg.key.action == KEY_RELEASE) return false;
		switch (msg.key.code) {
			case ESC:
			case ENTER: milktea::blur();
			case HOME: self.cursor = 0;
			case END: self.cursor = self.len;
			case LEFT: if (self.cursor) self.cursor--;
			case RIGHT: if (self.cursor < self.len) self.cursor++;
			case BACKSPACE:
			case DELETE:
				if (msg.key.code == BACKSPACE) {
					if (!self.cursor) return true;
					self.cursor--;
				}
				if (self.cursor < self.len) {
					self.len--;
					for (sz i = self.cursor; i < self.len; i++) self.digits[i] = self.digits[i + 1];
				}
			case RUNE:
				if ((msg.key.ctrl || msg.key.super) && msg.key.rune == 'v') { paste = milktea::clipboard() ?? ""; }
				else if (msg.key.rune < 128) { self.write((char)msg.key.rune); }
			default: return false;
		}
	}
	foreach (c : paste) self.write(c);
	return true;
}

fn void digit_clicked(void* ctx, String id, sz col, sz row) @local {
	OtpInput* otp = ctx;
	otp.cursor = math::min(xray::event_index(), otp.len);
}

fn xray::Node* OtpInput.node(&self, Theme t = current_theme()) {
	xray::Node* row = xray::hstack().fit_height().fit_width().with_gap(1).ref(self).focusable().role(TEXT_FIELD);
	for (sz i = 0; i < self.size; i++) {
		bool active = milktea::is_focused(self) && i == math::min(self.cursor, self.size - 1);
		String digit = i < self.len ? (String)self.digits[i:1] : "·";
		row.add(milktea::text(digit).with_padding(0, 1, 0, 1)
			.style({ .fg = active ? t.ink : t.text, .bg = active ? t.highlight() : t.well() })
			.decorate(xray::solid().round(t.field.radius).label_padding(t, 6, t.labels.regular))
			.fit_width().height(xray::cells(1)).ref(self).with_index(i).on_click(&digit_clicked).pointer(TEXT));
	}
	return row;
}

struct TagsInput {
	boba::TextInput draft;
	char[128][16] values;
	sz[16] lengths;
	sz count;
}

fn TagsInput tags_input() => { .draft = boba::new_text_input().with_placeholder("Add a tag") };

fn String TagsInput.tag(&self, sz index) => (String)self.values[index][:self.lengths[index]];

fn bool TagsInput.add(&self, String value) {
	value = value.trim();
	if (!value.len || value.len > self.values[0].len || self.count == self.values.len) return false;
	for (sz i = 0; i < self.count; i++) if (self.tag(i) == value) return false;
	self.values[self.count][:value.len] = value[..];
	self.lengths[self.count++] = value.len;
	return true;
}

fn void TagsInput.remove(&self, sz index) {
	if (index < 0 || index >= self.count) return;
	self.count--;
	for (sz i = index; i < self.count; i++) {
		self.values[i] = self.values[i + 1];
		self.lengths[i] = self.lengths[i + 1];
	}
}

fn bool TagsInput.update(&self, milktea::Msg msg) {
	if (!milktea::is_focused(&self.draft)) return false;
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE) {
		if (msg.key.code == ENTER || (msg.key.code == RUNE && msg.key.rune == ',' && !msg.key.ctrl && !msg.key.super)) {
			if (self.add(self.draft.text()) || !self.draft.text().trim().len) self.draft.clear();
			return true;
		}
		if (msg.key.code == BACKSPACE && !self.draft.len) {
			self.remove(self.count - 1);
			return true;
		}
	}
	return update_input(&self.draft, msg);
}

fn void remove_tag(void* ctx, String id, sz col, sz row) @local {
	TagsInput* tags = ctx;
	tags.remove(xray::event_index() - 1);
	milktea::focus(&tags.draft);
}

fn xray::Node* TagsInput.node(&self, Theme t = current_theme()) {
	xray::Decoration spacing;
	spacing = spacing.gap(8);
	xray::Node* tags = xray::wrap(line_gap: 1).fit_height().decorate(spacing);
	for (sz i = 0; i < self.count; i++) {
		tags.add(button(string::tformat("%s ×", self.tag(i)), t: t)
			.id("tag").ref(self).with_index(i + 1).on_activate(&remove_tag));
	}
	return xray::vstack().fit_height().decorate(spacing).add(self.count ? tags : null)
		.add(input(&self.draft, t: t));
}
