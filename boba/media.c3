module boba::controls;

import milktea;
import utf8;
import boba @norecurse;
import xray;
import glaze;
import std::math;
import std::core::dstring;
import std::core::mem;
import std::core::string;

// CodeBlock borrows the source, owning only an index of line slices.
// A custom highlighter receives one plain line and returns Glaze text.
alias HighlightFn = fn String(String line, Theme theme);
struct CodeBlock {
	String source;
	String[] lines;
	VirtualList list;
	boba::TextSelection selection;
	sz[] offsets;
	HighlightFn highlight;
	bool numbers;
}

fn CodeBlock code_block(String source, bool numbers = true, HighlightFn highlight = null) {
	String[] lines = source.split(mem, "\n");
	CodeBlock code = { .source = source, .lines = lines, .numbers = numbers, .highlight = highlight,
		.list = virtual_list(lines.len, &code_line) };
	code.offsets = mem::new_array(sz, lines.len);
	sz offset = 0;
	foreach (i, line : lines) {
		code.offsets[i] = offset;
		offset += line.len + 1;
	}
	code.list.read_only = true;
	return code;
}

fn void CodeBlock.free(&self) {
	mem::free(self.lines);
	mem::free(self.offsets);
}

fn String CodeBlock.selected_text(&self) => self.selection.text(self.source);

fn bool CodeBlock.update(&self, milktea::Msg msg) {
	if (!milktea::is_focused(&self.list)) return false;
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE) {
		if (shortcut_pressed(msg, 'a')) {
			self.selection.anchor = 0;
			self.selection.end = self.source.len;
			return true;
		}
		if (self.selection.active() && (shortcut_pressed(msg, 'c') || msg.key.code == CTRL_C)) {
			milktea::set_clipboard(self.selected_text());
			return true;
		}
		if (msg.key.code == ESC && self.selection.active()) {
			self.selection.begin(0);
			return true;
		}
	}
	return self.list.update(msg);
}

fn String code_gutter(sz index) @local => string::tformat("%3d │ ", index + 1);

fn sz CodeBlock.offset_at(&self, sz index, sz col) {
	if (index < 0) return 0;
	if (index >= self.lines.len) return self.source.len;
	if (self.numbers) col -= glaze::string_width(code_gutter(index));
	String line = self.lines[index];
	sz i = 0;
	while (col > 0 && i < line.len) {
		uint cp;
		sz n = utf8::decode(line[i..], &cp);
		col -= cp == '	' ? 4 : cp < 32 || cp == 127 ? 0 : utf8::width(cp);
		if (col < 0) break;
		i += n;
	}
	return self.offsets[index] + i;
}

fn void mark_code(void* ctx, String id, sz x, sz y) @local {
	VirtualList* list = ctx;
	CodeBlock* code = list.ctx;
	sz row = (xray::event_py() + list.scroll.shift()) / milktea::layout_metrics().unit_h();
	code.selection.end = code.offset_at(list.scroll.top_row() + row, x);
}

fn void begin_code(void* ctx, String id, sz x, sz y) @local {
	VirtualList* list = ctx;
	CodeBlock* code = list.ctx;
	mark_code(ctx, id, x, y);
	code.selection.anchor = code.selection.end;
}

fn String code_line(void* ctx, sz index) @local {
	CodeBlock* code = ctx;
	Theme t = code.list.theme;
	DString text = dstring::temp();
	boba::TextSelection span = { .fg = t.ink, .bg = t.accent };
	foreach (j, c : code.lines[index]) {
		sz pos = code.offsets[index] + j;
		if (c == '\t') { text.append_string("    "); }
		else if (c >= ' ' && c != 127) { text.append_char(c); }
		if (pos < code.selection.start()) span.anchor = text.len();
		if (pos < code.selection.stop()) span.end = text.len();
	}
	String line = text.str_view();
	if (span.active()) { line = span.paint(line, 0); }
	else if (code.highlight) { line = code.highlight(line, t); }
	if (!code.numbers) return line;
	return string::tformat("%s%s", glaze::style().foreground(t.muted).render(code_gutter(index)), line);
}

fn void copy_source(void* ctx, String id, sz x, sz y) @local {
	CodeBlock* code = ctx;
	milktea::set_clipboard(code.source);
}

fn xray::Node* CodeBlock.node(&self, String title = "Code", Theme t = current_theme()) {
	self.list.ctx = self;
	xray::Node* header = xray::hstack().fit_height().with_align(ALIGN_CENTER)
		.add(milktea::text(title, { .fg = t.emphasis() }).width(xray::fill(1)))
		.add(button("Copy", t: t).ref(self).on_activate(&copy_source));
	return xray::vstack().style({ .bg = t.well() }).with_padding(0, 1, 0, 1)
		.decorate(xray::solid().round(t.panel_radius).padding(10, 12, 10, 12))
		.add(header).add(gap(8)).add(self.list.node(t).fill(1).pointer(TEXT).on_click(&begin_code).on_drag(&mark_code));
}

// The owner keeps the image alive, and can share it between views.
struct ImageView {
	xray::Image* image;
	xray::ImageFit fit;
	float zoom, x, y, start_x, start_y;
	xray::Rect bounds;
}

fn ImageView image_view(xray::Image* image, xray::ImageFit fit = CONTAIN) => {
	.image = image, .fit = fit, .zoom = 1
};

fn void ImageView.reset(&self) {
	self.zoom = 1;
	self.x = self.y = 0;
}

fn void ImageView.pan(&self, float x, float y) {
	float w = (float)self.bounds.w;
	float unit = milktea::layout_metrics().pixels ? 1.0f : 2.0f;
	float h = (float)self.bounds.h * unit;
	float ox, oy, dw, dh;
	self.image.placement(self.fit, w, h, &ox, &oy, &dw, &dh);
	float max_x = math::max(0.0f, (dw * self.zoom - w) / 2);
	float max_y = math::max(0.0f, (dh * self.zoom - h) / (2 * unit));
	self.x = math::clamp(x, -max_x, max_x);
	self.y = math::clamp(y, -max_y, max_y);
}

// Keep the same source pixel underneath the pointer until an edge meets the viewport.
fn void ImageView.zoom_at(&self, float factor, float x, float y) {
	float old = self.zoom;
	self.zoom = math::clamp(old * factor, 1.0f, 16.0f);
	float ratio = self.zoom / old;
	float dx = x - (float)self.bounds.w / 2;
	float dy = y - (float)self.bounds.h / 2;
	self.pan(dx + (self.x - dx) * ratio, dy + (self.y - dy) * ratio);
}

fn void ImageView.magnify(&self, float factor) {
	self.zoom_at(factor, (float)self.bounds.w / 2, (float)self.bounds.h / 2);
}

fn void zoom_image(void* ctx, String id, sz x, sz y) @local {
	ImageView* view = ctx;
	milktea::MouseMsg mouse = milktea::scroll_event();
	if (mouse.button != MOUSE_WHEEL_UP && mouse.button != MOUSE_WHEEL_DOWN) return;
	float factor = mouse.scroll_precise && mouse.scroll_dy != 0
		? math::exp(mouse.scroll_dy * 0.005f) : (mouse.button == MOUSE_WHEEL_UP ? 1.25f : 0.8f);
	view.zoom_at(factor, (float)mouse.px, (float)mouse.py);
}

fn void grab_image(void* ctx, String id, sz x, sz y) @local {
	ImageView* view = ctx;
	view.start_x = view.x;
	view.start_y = view.y;
}

fn void drag_image(void* ctx, String id, sz x, sz y) @local {
	ImageView* view = ctx;
	view.pan(view.start_x + (float)xray::drag_dx(), view.start_y + (float)xray::drag_dy());
}

fn bool ImageView.update(&self, milktea::Msg msg) {
	if (!milktea::is_focused(self) || msg.kind != KEY || msg.key.action == KEY_RELEASE) return false;
	float dx = (float)self.bounds.w / 10;
	float dy = (float)self.bounds.h / 10;
	switch (msg.key.code) {
		case UP: self.pan(self.x, self.y - dy);
		case DOWN: self.pan(self.x, self.y + dy);
		case LEFT: self.pan(self.x - dx, self.y);
		case RIGHT: self.pan(self.x + dx, self.y);
		case RUNE:
			switch (msg.key.rune) {
				case '+':
				case '=': self.magnify(1.25f);
				case '-': self.magnify(0.8f);
				case '0': self.reset();
				default: return false;
			}
		default: return false;
	}
	return true;
}

fn xray::Node* ImageView.node(&self) {
	return xray::image_zoomed(self.image, self.fit, self.zoom, self.x, self.y)
		.ref(self).focusable().track(&self.bounds).pointer(GRAB)
		.on_click(&grab_image).on_drag(&drag_image).on_scroll(&zoom_image);
}
