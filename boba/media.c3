module boba::controls;

import milktea;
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
	HighlightFn highlight;
	bool numbers;
}

fn CodeBlock code_block(String source, bool numbers = true, HighlightFn highlight = null) {
	String[] lines = source.split(mem, "\n");
	CodeBlock code = { .source = source, .lines = lines, .numbers = numbers, .highlight = highlight,
		.list = virtual_list(lines.len, &code_line) };
	code.list.read_only = true;
	return code;
}

fn void CodeBlock.free(&self) => mem::free(self.lines);
fn bool CodeBlock.update(&self, milktea::Msg msg) => self.list.update(msg);

fn String code_line(void* ctx, sz index) @local {
	CodeBlock* code = ctx;
	Theme t = code.list.theme;
	DString text = dstring::temp();
	foreach (c : code.lines[index]) {
		if (c == '\t') { text.append_string("    "); }
		else if (c >= ' ' && c != 127) { text.append_char(c); }
	}
	String line = text.str_view();
	if (code.highlight) line = code.highlight(line, t);
	if (!code.numbers) return line;
	return string::tformat("%s %s", glaze::style().foreground(t.muted).render(string::tformat("%3d │", index + 1)), line);
}

fn void copy_source(void* ctx, String id, sz x, sz y) @local {
	CodeBlock* code = ctx;
	milktea::set_clipboard(code.source);
}

fn xray::Node* CodeBlock.node(&self, String title = "Code", Theme t = current_theme()) {
	self.list.ctx = self;
	xray::Node* header = xray::hstack().fit_height().with_align(ALIGN_CENTER)
		.add(milktea::text(title, { .fg = t.accent }).width(xray::fill(1)))
		.add(button("Copy", t: t).ref(self).on_activate(&copy_source));
	return xray::vstack().style({ .bg = t.ink }).with_padding(0, 1, 0, 1)
		.decorate(xray::solid().round(t.panel_radius).padding(10, 12, 10, 12))
		.add(header).add(gap(8)).add(self.list.node(t).fill(1));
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
	float max_x = (float)self.bounds.w * (self.zoom - 1) / 2;
	float max_y = (float)self.bounds.h * (self.zoom - 1) / 2;
	self.x = math::clamp(x, -max_x, max_x);
	self.y = math::clamp(y, -max_y, max_y);
}

fn void ImageView.magnify(&self, float factor) {
	float old = self.zoom;
	self.zoom = math::clamp(old * factor, 1.0f, 16.0f);
	self.pan(self.x * self.zoom / old, self.y * self.zoom / old);
}

fn void zoom_image(void* ctx, String id, sz x, sz y) @local {
	ImageView* view = ctx;
	milktea::MouseMsg mouse = milktea::scroll_event();
	float factor = mouse.scroll_precise ? 1.03f : 1.2f;
	view.magnify(wheel_step() < 0 ? factor : 1 / factor);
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
		.ref(self).focusable().track(&self.bounds).pointer(HAND)
		.on_click(&grab_image).on_drag(&drag_image).on_scroll(&zoom_image);
}
