module boba;

import milktea;
import glaze;
import utf8;
import std::math;
import std::core::string;

// Anchors and endpoints are byte offsets, including when a drag crosses lines.
struct TextSelection {
	sz anchor, end;
	glaze::Color fg, bg;
}

fn bool TextSelection.active(&self) => self.anchor != self.end;
fn sz TextSelection.start(&self) => math::min(self.anchor, self.end);
fn sz TextSelection.stop(&self) => math::max(self.anchor, self.end);
fn void TextSelection.begin(&self, sz at) { self.anchor = self.end = at; }
fn String TextSelection.text(&self, String source) {
	if (!self.active() || self.start() < 0 || self.stop() > source.len) return "";
	return source[self.start()..self.stop() - 1];
}

fn glaze::Style TextSelection.style(&self) {
	return { .fg = self.fg.kind == NONE ? glaze::color_hex("#14181f") : self.fg,
		.bg = self.bg.kind == NONE ? glaze::color_hex("#8eb8f9") : self.bg };
}

fn String TextSelection.paint(&self, String text, sz offset) {
	sz a = math::clamp(self.start() - offset, 0, text.len);
	sz b = math::clamp(self.stop() - offset, 0, text.len);
	if (a == b) return text;
	return string::tformat("%s%s%s", text[:a], self.style().render(text[a:b - a]), text[b..]);
}

fn void TextInput.seek(&self, sz pos) {
	self.cursor_pos = pos;
}

fn void Textarea.seek(&self, sz pos) {
	self.cursor_pos = pos;
	self.cursor_row = 0;
	for (sz i = 0; i < pos; i++) if (self.buf[i] == '\n') self.cursor_row++;
	self.cursor_col = pos - self.line_start_at(pos);
	self.scroll_to_caret();
}

fn sz word_boundary(String text, sz pos, bool left) @local {
	if (left) {
		while (pos && text[pos - 1] <= ' ') pos--;
		while (pos && text[pos - 1] > ' ') pos--;
	} else {
		while (pos < text.len && text[pos] > ' ') pos++;
		while (pos < text.len && text[pos] <= ' ') pos++;
	}
	return pos;
}

macro bool erase_selection(field) @private {
	TextSelection* sel = &field.selection;
	if (!sel.active() || sel.stop() > field.len) return false;
	sz a = sel.start();
	sz b = sel.stop();
	for (sz i = b; i < field.len; i++) field.buf[a + i - b] = field.buf[i];
	field.len -= b - a;
	field.seek(a);
	sel.begin(a);
	return true;
}

// The same commands apply to single and multiline editors. Reserve Ctrl-C
// for the program when there is no selection.
macro bool editor_key(field, milktea::KeyMsg key) @private {
	if (key.action == KEY_RELEASE) return false;
	TextSelection* sel = &field.selection;
	sz before = field.cursor_pos;
	bool command = key.ctrl || key.super || key.code == CTRL_C;
	if (command && (key.code == RUNE || key.code == CTRL_C)) {
		uint k = key.code == CTRL_C ? 'c' : key.rune;
		switch (k) {
			case 'a':
				sel.anchor = 0;
				sel.end = field.len;
				field.seek(field.len);
				return true;
			case 'c':
			case 'x':
				if (!sel.active()) return false;
				$if $Typeof(field) == TextInput*:
					if (!field.is_password) milktea::set_clipboard(sel.text(field.text()));
				$else
					milktea::set_clipboard(sel.text(field.text()));
				$endif
				if (k == 'x') erase_selection(field);
				return true;
			case 'v':
				if (try paste = milktea::clipboard()) field.handle_paste(paste);
				return true;
			default: return false;
		}
	}
	bool left = key.code == LEFT;
	bool horizontal = left || key.code == RIGHT;
	bool deleting = key.code == BACKSPACE || key.code == DELETE;
	if (horizontal || key.code == UP || key.code == DOWN || key.code == HOME || key.code == END) {
		if (!sel.active()) sel.begin(before);
		if (horizontal && sel.active() && !key.shift && !command && !key.alt) {
			field.seek(left ? sel.start() : sel.stop());
		} else if (horizontal && (key.alt || (key.ctrl && !key.super))) {
			field.seek(word_boundary(field.text(), before, left));
		} else if ((key.super && (key.code == UP || key.code == DOWN)) || (command && (key.code == HOME || key.code == END))) {
			field.seek(key.code == UP || key.code == HOME ? 0 : field.len);
		} else {
			if (horizontal && key.super) key.code = left ? HOME : END;
			if (!field.plain_key(key)) return false;
			// A vertical move onto a shorter line may land on a continuation byte.
			sz pos = field.cursor_pos;
			while (pos > 0 && pos < field.len && (field.buf[pos] & 0xc0) == 0x80) pos--;
			if (pos != field.cursor_pos) field.seek(pos);
		}
		if (key.shift) { sel.end = field.cursor_pos; }
		else { sel.begin(field.cursor_pos); }
		return true;
	}
	if (deleting && !sel.active() && (command || key.alt)) {
		sel.begin(before);
		bool back = key.code == BACKSPACE;
		if (key.super) {
			field.plain_key({ .code = back ? HOME : END });
			sel.end = field.cursor_pos;
		} else {
			sel.end = word_boundary(field.text(), before, back);
		}
		return erase_selection(field);
	}
	if (deleting && erase_selection(field)) return true;
	if (key.code == RUNE || key.code == ENTER || key.code == TAB) erase_selection(field);
	return field.plain_key(key);
}
