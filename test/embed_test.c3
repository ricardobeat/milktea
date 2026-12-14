module embed_test @feat(EMBED_TEST);
import milktea;
import milktea_gui;
import xray;

struct Counter (milktea::Model) {
	sz clicks, keys, ticks;
	milktea::Tween transition;
	bool animate, destroyed, empty;
}

fn milktea::Cmd Counter.init(&self) @dynamic {
	assert(milktea::layout_metrics().pixels);
	return null;
}

fn milktea::Cmd Counter.update(&self, milktea::Msg msg) @dynamic {
	if (msg.kind == KEY) self.keys++;
	if (msg.kind == TICK) self.ticks++;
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

fn void main() {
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
	assert(b.draw().width == 200);
	assert(a.glyphs().pixels.ptr != b.glyphs().pixels.ptr);
	a.event({ .kind = MOUSE, .mouse = { .button = MOUSE_LEFT, .action = MOUSE_PRESS, .px = 2, .py = 2 } });
	a.text_input("éβ");
	assert(first.clicks == 1 && first.keys == 2 && !second.clicks);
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
	a.event({ .kind = MOUSE, .mouse = { .button = MOUSE_LEFT, .action = MOUSE_PRESS, .px = 2, .py = 2 } });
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
	a.reset_textures();
	assert(a.draw(&picture, img).uploads.len == 1);
	a.free();
	img.destroy();
}
