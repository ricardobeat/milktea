module embed_test_feature;

<* Builds the embed test, which needs milktea_gui linked in. *>
$featdef EMBED_TEST;

module embed_test @feat(EMBED_TEST);
import milktea;
import milktea_gui;
import xray;

struct Counter (milktea::Model) {
	sz clicks, keys, ticks, resizes;
	milktea::Tween transition;
	bool animate, destroyed, empty;
}

fn milktea::Cmd Counter.init(&self) @dynamic {
	assert(milktea::layout_metrics().pixels);
	return null;
}

fn milktea::Cmd Counter.update(&self, milktea::Msg msg) @dynamic {
	if (msg.kind == KEY) {
		self.keys++;
		if (msg.key.rune == 'é') milktea::consume_event();
	}
	if (msg.kind == TICK) self.ticks++;
	if (msg.kind == WINDOW_SIZE) self.resizes++;
	if (msg.kind == FOCUS) return milktea::tick(0);
	return null;
}

fn void Counter.on_destroy(&self) @dynamic { self.destroyed = true; }

fn void click(void* data, String id, sz x, sz y) {
	assert(id == "counter");
	Counter* counter = data;
	counter.clicks++;
	milktea::focus(data);
}

fn xray::Node* Counter.view(&self) @dynamic {
	assert(milktea::layout_metrics().pixels);
	assert(milktea::layout_area().w == 200);
	if (self.empty) return null;
	if (self.clicks) assert(milktea::is_focused(self));
	xray::Node* node = milktea::text("Press").id("counter").ref(self).focusable().on_click(&click);
	if (self.animate) node.animate(30);
	self.transition.value();
	return node;
}

fn xray::Node* picture(void* data) => xray::image((xray::Image*)data);

fn xray::Node* letter(void* data) => milktea::text("M").block_pointer();

fn xray::Node* field(void* data) => milktea::text("edit").role(TEXT_FIELD).focusable().id("edit");

fn void bitmap() {
	char[2] rows = { 0x80, 0x40 };
	milktea_gui::BitmapFont font = { .rows = rows[..], .first = 'M', .width = 2, .height = 2 };
	milktea_gui::Embed ui;
	ui.init(font.options());
	defer ui.free();
	ui.resize(10, 10);
	milktea_gui::EmbedFrame frame = ui.draw(&letter);
	assert(frame.vertices.len == 4 && ui.hit_test(1, 1));
	assert(ui.event({ .kind = MOUSE, .mouse = { .button = MOUSE_LEFT, .px = 0, .py = 0 } }));
	milktea_gui::EmbedAtlas atlas = ui.glyphs();
	milktea_gui::MtVertex v = frame.vertices[0];
	sz offset = (sz)v.v * atlas.width + (sz)v.u;
	assert(atlas.pixels[offset] == 255 && !atlas.pixels[offset + 1]);
	assert(!atlas.pixels[offset + atlas.width] && atlas.pixels[offset + atlas.width + 1] == 255);
	// Force a scratch-buffer retry at high DPI, then switch back to native fonts.
	milktea_gui::EmbedOptions opts = ui.opts;
	opts.scale = 40;
	ui.configure(opts);
	frame = ui.draw(&letter);
	assert(frame.width == 400 && frame.vertices[1].x - frame.vertices[0].x == 80);
	assert(ui.glyphs().version > atlas.version);
	ui.configure({});
	ui.resize(100, 100);
	assert(ui.draw(&letter).vertices.len > 0);
	assert(!ui.wants_text());
	ui.draw(&field);
	assert(ui.event({ .kind = KEY, .key = { .code = TAB } }));
	assert(ui.wants_text());
}

fn void main() {
	bitmap();
	milktea_gui::Embed a, b;
	Counter first, second;
	a.init({ .scale = 2, .font = "Helvetica" });
	b.init();
	a.resize(200, 80);
	b.resize(200, 80);
	a.attach(&first);
	b.attach(&second);
	milktea_gui::EmbedFrame frame = a.draw();
	assert(frame.width == 400 && frame.vertices.len > 0);
	assert(!a.needs_redraw());
	a.resize(200, 80, 2);
	assert(!a.needs_redraw() && first.resizes == 1);
	a.resize(200, 100, 1.5);
	assert(first.resizes == 2 && a.draw().height == 150);
	assert(b.draw().width == 200);
	assert(a.glyphs().pixels.ptr != b.glyphs().pixels.ptr);
	assert(a.event({ .kind = MOUSE, .mouse = { .button = MOUSE_LEFT, .action = MOUSE_PRESS, .px = 2, .py = 2 } }));
	assert(a.event({ .kind = KEY, .key = { .code = TAB } }));
	assert(a.text_input("éβ"));
	assert(!b.text_input("β"));
	assert(first.clicks == 1 && first.keys == 2 && !second.clicks);
	assert(!a.event({ .kind = KEY, .key = { .code = F1 } }));
	assert(second.keys == 1 && first.keys == 3);
	first.animate = true;
	assert(a.draw().repaint_ms > 0);
	assert(!b.draw().repaint_ms);
	first.animate = false;
	assert(!a.draw().repaint_ms);
	assert(!milktea::layout_metrics().pixels);
	first.transition = milktea::tween(0, 1000);
	first.transition.update(1);
	assert(a.draw().repaint_ms > 0);
	first.transition.set(1);
	assert(!a.draw().repaint_ms);
	a.event({ .kind = FOCUS });
	assert(a.needs_redraw() && first.ticks == 1 && !second.ticks);
	first.empty = true;
	assert(!a.draw().vertices.len);
	assert(!a.event({ .kind = MOUSE, .mouse = { .button = MOUSE_LEFT, .action = MOUSE_PRESS, .px = 2, .py = 2 } }));
	assert(first.clicks == 1);
	a.free();
	b.free();
	assert(first.destroyed && second.destroyed);

	char[4] pixel = { 255, 0, 0, 255 };
	xray::Image* img = xray::new_image(pixel[..], 1, 1);
	a.init();
	a.resize(100, 100);
	assert(a.draw(&picture, img).uploads.len == 1);
	assert(a.draw(&picture, img).uploads.len == 1);
	a.ack_upload(img.id, img.version);
	assert(!a.draw(&picture, img).uploads.len);
	a.forget_upload(img.id);
	assert(a.needs_redraw() && a.draw(&picture, img).uploads.len == 1);
	a.ack_upload(img.id, img.version);
	a.reset_textures();
	assert(a.draw(&picture, img).uploads.len == 1);
	a.free();
	img.destroy();
}
