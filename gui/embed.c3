// embed.c3: milktea inside another program, drawn by that program.
//
// The GUI's window draws a frame in two steps: the painter turns a laid-out
// tree into draw data (paint.c3), then gui/gpu.c3 hands that data to sokol.
// Embedded, milktea does the first step and the host does the second, with
// whatever it draws with. Nothing here touches a window or a GPU.
//
//   milktea_gui::embed_setup({ .font_size = 14, .cell_w = 8, .cell_h = 17, .scale = 2 });
//   // each frame:
//   EmbedFrame f = milktea_gui::embed_draw(view_node, 320, 120);   // points
//   EmbedAtlas a = milktea_gui::embed_atlas();
//   if (a.version != uploaded_version) { upload a.pixels; uploaded_version = a.version; }
//   foreach (img : f.uploads) upload img.rgba as texture img.id;
//   draw f (see below) into a f.width x f.height pixel area
//
// What a frame is: quads, four vertices each (corners top-left, top-right,
// bottom-left, bottom-right: indices 0 1 2, 2 1 3), positions in device
// pixels from the top left, and commands run in order:
//
//   CMD_QUADS  quads first_quad .. first_quad + quad_count: each samples the
//              atlas (one byte of coverage; uv in atlas pixels, so divide by
//              its size) and multiplies the vertex colour (RGBA8, straight
//              alpha) by it. Flat rects sample the solid block in the atlas's
//              top-left corner, so one shader draws text and rects.
//   CMD_DECOR  one quad, drawn with decors[decor]: a rounded rect's fill,
//              gradient or image (image: an xray::Image id, 0 for none),
//              border and shadows, worked out per pixel. Its quad covers all
//              the decoration can touch, shadows included.
//   CMD_CLIP   a scissor rect for what follows, device pixels from the top
//              left; w <= 0 lifts it.
//
// The shaders milktea's own window uses for both kinds are in gui/shaders_metal.h
// (Metal) and gui/shaders_glsl.h (GLSL): QUAD_VS, QUAD_FS and DECOR_FS. A
// host can take them as they are. They write premultiplied alpha, and what a
// frame leaves untouched stays clear, so a frame composites over the host's
// picture with (ONE, ONE_MINUS_SRC_ALPHA).
//
// The compatibility API treats returned uploads as consumed. For explicit
// acknowledgments and model-driven input, use an Embed per surface.
module milktea_gui;

import milktea;
import xray;
import std::core::mem;
import std::collections::map;
import utf8;
import std::math;
import std::os::env;

// EmbedOptions sizes the text. Zero fields take the defaults shown.
struct EmbedOptions {
	String font;   // optional proportional UI face
	int font_size; // points (14)
	int cell_w;    // a text cell, points (8)
	int cell_h;    // (17)
	float scale;   // device pixels per point (1)
	String mono_font; // grid face, defaults to $MILKTEA_FONT or system monospace
	milktea::ClipboardWriteFn write;
	milktea::ClipboardReadFn read;
	RasterizeFn rasterize; // optional grid font, also used for labels unless .font is set
	void* font_data; // borrowed by rasterize until reconfiguration or free
}

// Fixed-width, one-bit glyphs in codepoint order. Each row starts on a byte
// boundary with the leftmost pixel in the high bit. Keep the font and rows
// alive for as long as an Embed uses its options.
struct BitmapFont {
	char[] rows;
	uint first;
	int width, height;
}

fn EmbedOptions BitmapFont.options(&self) {
	assert(self.width > 0 && self.height > 0);
	return { .cell_w = self.width, .cell_h = self.height, .font_size = self.height,
		.rasterize = &bitmap_glyph, .font_data = self };
}

fn int bitmap_glyph(void* data, Face face, uint cp, int height, MtGlyphInfo* info, char[] pixels) @local {
	BitmapFont* font = data;
	sz stride = ((sz)font.width + 7) / 8;
	sz bytes = stride * font.height;
	sz count = font.rows.len / bytes;
	sz index = (sz)cp - font.first;
	if (index < 0 || index >= count) index = (sz)'?' - font.first;
	if (index < 0 || index >= count || height < 1 || height > ATLAS_MAX_HEIGHT) return 0;
	sz width = math::max((sz)1, ((sz)font.width * height + font.height / 2) / font.height);
	if (width > ATLAS_WIDTH) return 0;
	if (pixels.len < width * height) return -(int)(width * height);
	char[] rows = font.rows[index * bytes : bytes];
	for (sz y = 0; y < height; y++) {
		sz row = (y * font.height / height) * stride;
		for (sz x = 0; x < width; x++) {
			sz bit = x * font.width / width;
			pixels[y * width + x] = rows[row + bit / 8] & (0x80 >> (bit % 8)) ? 255 : 0;
		}
	}
	*info = { .w = (int)width, .h = height, .advance = (int)width };
	return 1;
}

// EmbedFrame is one drawn frame. It points into the painter's lists and is
// good until the next embed_draw.
struct EmbedFrame {
	MtVertex[] vertices;    // four per quad
	MtCmd[] commands;
	MtDecor[] decorations;
	xray::Image*[] uploads; // images whose pixels to upload before drawing
	int width;              // the area drawn, device pixels
	int height;
	sz repaint_ms;          // draw again within this long for an animation; 0 when nothing moves
}

// EmbedAtlas is the glyph atlas: width x height bytes of coverage, rows top
// to bottom. version goes up whenever its pixels change; its size can change
// with them.
struct EmbedAtlas {
	char[] pixels;
	int width;
	int height;
	uint version;
}

// Owns one surface. Keep at a stable address and serialize calls on the UI thread.
struct Embed {
	milktea::Program* program;
	milktea::Model model;
	EmbedOptions opts;
	xray::FocusState focus;
	Painter painter;
	Atlas atlas;
	HashMap{uint, uint} uploaded;
	char[] target_names;
	bool attached;
	bool dirty;
	bool quit;
	sz deadline;
}

// The existing painter and focus APIs resolve the current UI context implicitly.
// Restore the outer context even when a host nests draws of different surfaces.
macro Embed.@active(&self; @body()) {
	milktea::Program* previous = milktea::g_program;
	Atlas atlas = g_atlas;
	Painter painter = g_paint;
	milktea::ClipboardWriteFn writer = milktea::clipboard_writer;
	milktea::ClipboardReadFn reader = milktea::clipboard_reader;
	milktea::g_program = self.program;
	milktea::use_clipboard(self.opts.write, self.opts.read);
	g_atlas = self.atlas;
	g_paint = self.painter;
	defer {
		self.atlas = g_atlas;
		self.painter = g_paint;
		g_atlas = atlas;
		g_paint = painter;
		milktea::g_program = previous;
		milktea::use_clipboard(writer, reader);
	}
	xray::@with_focus_state(&self.focus) {
		@pool() { @body(); };
	};
}

fn xray::Rect embed_area(xray::Node* root, bool alt) @local {
	root.set_layout_metrics(milktea::layout_metrics());
	return milktea::layout_area();
}

fn double embed_advance(uint cp) @local => (double)atlas_glyph(Face.LABEL, cp).advance / (double)g_paint.scale;

fn void Embed.init(&self, EmbedOptions o = {}) {
	xray::enable_paint_recording();
	assert(!self.program);
	self.program = mem::new(milktea::Program);
	self.program.record_paint = true;
	self.program.pixel_area = &embed_area;
	self.program.send_mu.init()!!;
	self.program.send_accepting.store(true);
	self.uploaded.init(mem);
	self.configure(o);
}

// Change fonts or backing scale without losing the model or input state.
fn void Embed.configure(&self, EmbedOptions o) {
	configure_fonts(self, o);
	set_size(self, self.program.layout_area.w, self.program.layout_area.h);
}

fn void configure_fonts(Embed* self, EmbedOptions o) @local {
	if (o.font_size < 1) o.font_size = 14;
	if (o.cell_w < 1) o.cell_w = 8;
	if (o.cell_h < 1) o.cell_h = 17;
	if (o.scale <= 0) o.scale = 1;
	// Hosts may reconfigure from their previous options, including borrowed strings.
	if (o.font.len) o.font = o.font.copy(mem);
	if (o.mono_font.len) o.mono_font = o.mono_font.copy(mem);
	if (self.opts.font.len) mem::free(self.opts.font.ptr);
	if (self.opts.mono_font.len) mem::free(self.opts.mono_font.ptr);
	self.opts = o;
	self.@active() {
		float size = math::round((float)o.font_size * o.scale);
		float rule_size = (float)o.cell_h * o.scale;
		bool split = o.font_size != o.cell_h;
		void* text, rule;
		if (!o.rasterize) {
			String spec = o.mono_font;
			if (!spec.len) spec = env::tget_var("MILKTEA_FONT") ?? "";
			ZString z = spec.zstr_tcopy();
			text = mt_font_open(z, size, 0);
			rule = split ? mt_font_open(z, rule_size, 0) : text;
		}
		void* label = o.font.len ? mt_font_open(o.font.zstr_tcopy(), size, 0) : null;
		atlas_set_faces(text, rule, label);
		g_atlas.rasterize = o.rasterize;
		g_atlas.font_data = o.font_data;
		g_atlas.text_height = (int)size;
		g_atlas.rule_height = (int)math::round(rule_size);
		g_paint.scale = o.scale;
		g_paint.cell_w = o.cell_w;
		g_paint.cell_h = o.cell_h;
		g_paint.rule_split = split;
		g_paint.clear_bg = true;
		g_paint.host_textures = true;
		g_paint.text_fit = embed_fit(o, Face.TEXT, o.font_size);
		g_paint.rule_fit = split ? embed_fit(o, Face.RULE, o.cell_h) : g_paint.text_fit;
		self.program.layout_metrics = xray::pixel_metrics(o.cell_w, o.cell_h);
		if (label) self.program.layout_metrics.label_advance = &embed_advance;
	};
}

fn CellFit embed_fit(EmbedOptions o, Face face, int font_size) @local {
	float advance = atlas_glyph(face, 'M').advance / o.scale;
	CellFit fit = {
		(int)(((float)o.cell_w - advance) * 0.5f + 0.5f),
		(int)((float)(o.cell_h - font_size) * 0.5f),
	};
	if (fit.dx < 0) fit.dx = 0;
	if (fit.dy < 0) fit.dy = 0;
	return fit;
}

// A host can supply the current size and backing scale every frame. Change
// them together so the model only receives the final window size.
fn void Embed.resize(&self, sz width, sz height, float scale = 0) {
	if (scale > 0 && scale != self.opts.scale) {
		EmbedOptions opts = self.opts;
		opts.scale = scale;
		configure_fonts(self, opts);
	} else if (width == self.program.layout_area.w && height == self.program.layout_area.h) {
		return;
	}
	set_size(self, width, height);
}

fn void set_size(Embed* self, sz width, sz height) @local {
	milktea::Program* p = self.program;
	p.layout_area = xray::new_rect(0, 0, math::max(width, (sz)0), math::max(height, (sz)0));
	p.cached_ws.ws_col = (ushort)math::max(width / self.opts.cell_w, (sz)1);
	p.cached_ws.ws_row = (ushort)math::max(height / self.opts.cell_h, (sz)1);
	self.dirty = true;
	if (self.attached) self.event({ .kind = WINDOW_SIZE, .window_size = { p.cached_ws.ws_col, p.cached_ws.ws_row } });
}

fn void Embed.attach(&self, milktea::Model model) {
	assert(!self.attached);
	self.model = model;
	self.attached = true;
	self.@active() {
		self.program.stamp_now();
		if (&model.init) self.commands(model.init());
		if (!self.quit && &model.on_mount) model.on_mount();
	};
	set_size(self, self.program.layout_area.w, self.program.layout_area.h);
}

fn void Embed.commands(&self, milktea::Cmd cmd) {
	for (int i = 0; cmd && i < milktea::MAX_BATCH; i++) {
		milktea::Msg msg = cmd();
		if (msg.kind == NONE) break;
		if (msg.kind == QUIT) {
			self.quit = true;
			break;
		}
		self.program.stamp_now();
		cmd = self.model.update(msg);
	}
}

// Query the last drawn tree. Bare text and empty space let the pointer through.
fn bool Embed.hit_test(&self, sz x, sz y) {
	foreach (t : self.program.click_targets.array_view()) if (t.rect.contains(x, y)) return true;
	foreach (t : self.focus.targets.array_view()) if (t.rect.contains(x, y)) return true;
	return false;
}

fn bool Embed.dispatch(&self, milktea::Msg msg) {
	if (self.quit) return false;
	bool previous = self.program.event_consumed;
	defer self.program.event_consumed = previous;
	self.program.event_consumed = false;
	self.dirty = true;
	self.program.stamp_now();
	switch (msg.kind) {
		case QUIT:
			self.quit = true;
			return true;
		case KEY:
			if (milktea::dispatch_focus_key(msg.key)) return true;
		case MOUSE:
			milktea::MouseMsg* m = &msg.mouse;
			if (self.program.pressing || self.hit_test(m.px, m.py)) milktea::consume_event();
			m.col = xray::floor_cell(m.px, self.opts.cell_w);
			m.row = xray::floor_cell(m.py, self.opts.cell_h);
			milktea::dispatch_hover(m.px, m.py);
			if (m.action == MOUSE_PRESS) {
				if (m.button == MOUSE_LEFT) milktea::dispatch_click(m.px, m.py);
				if (m.button == MOUSE_RIGHT) milktea::dispatch_context(m.px, m.py);
			}
			if (m.action == MOUSE_RELEASE && m.button == MOUSE_LEFT) milktea::dispatch_release(m.px, m.py);
			if (m.action == MOUSE_MOTION && self.program.pressing) milktea::dispatch_drag(m.px, m.py);
			if (milktea::dispatch_scroll(*m)) return true;
		case BLUR:
			self.program.cancel_press();
			milktea::dispatch_hover(-1, -1);
			if (self.attached && &self.model.on_blur) self.model.on_blur();
		case FOCUS:
			if (self.attached && &self.model.on_focus) self.model.on_focus();
		default:
	}
	if (self.attached) self.commands(self.model.update(msg));
	return self.program.event_consumed || self.quit;
}

// Mouse coordinates are local points. Pass (-1,-1) for pointer leave.
// True if the tree or model took this event. Otherwise the host can use it.
fn bool Embed.event(&self, milktea::Msg msg) {
	bool consumed;
	self.@active() { consumed = self.dispatch(msg); };
	return consumed;
}

// Deliver every codepoint, even after the first handled one.
fn bool Embed.text_input(&self, String text) {
	bool consumed;
	self.@active() {
		for (sz i = 0; i < text.len;) {
			uint cp;
			sz n = utf8::decode(text[i..], &cp);
			if (n < 1) break;
			if (self.dispatch({ .kind = KEY, .key = { .code = RUNE, .rune = cp } })) consumed = true;
			i += n;
		}
	};
	return consumed;
}

fn xray::PointerShape Embed.pointer(&self) {
	xray::PointerShape shape;
	self.@active() { shape = milktea::pointer_at(self.program.hover_prev_col, self.program.hover_prev_row); };
	return shape;
}

// A host that receives physical keys before committed text can reserve those
// keys for the focused editor without synthesizing characters from key codes.
fn bool Embed.wants_text(&self) {
	bool wants;
	self.@active() { wants = xray::focused_role() == TEXT_FIELD; };
	return wants;
}

// Pump queued messages and timers before deciding whether to build a view.
fn bool Embed.needs_redraw(&self) {
	milktea::Program* p = self.program;
	self.@active() {
		milktea::Msg msg;
		while (!self.quit && p.send_recv(&msg)) self.dispatch(msg);
		foreach (&timer : p.timers) {
			if (self.quit || !timer.active || timer.deadline_ms > milktea::time_ms()) continue;
			timer.active = false;
			void* owner = timer.owner;
			msg = timer.callback();
			msg.owner = owner;
			self.dirty = true;
			if (msg.kind != NONE) self.dispatch(msg);
		}
	};
	return !self.quit && (self.dirty || p.redraw_wanted || (self.deadline > 0 && milktea::time_ms() >= self.deadline));
}

fn sz Embed.delay(&self) {
	sz next = self.deadline;
	foreach (timer : self.program.timers) {
		if (timer.active && (!next || timer.deadline_ms < next)) next = timer.deadline_ms;
	}
	if (self.dirty || self.program.redraw_wanted) return 1;
	return next ? math::max(next - milktea::time_ms(), (sz)1) : 0;
}

fn void Embed.ack_upload(&self, uint id, uint version) => self.uploaded.set(id, version);

// The host evicted one texture. Request its pixels again when it reappears.
fn void Embed.forget_upload(&self, uint id) {
	self.uploaded.remove(id);
	self.dirty = true;
}

fn void Embed.reset_textures(&self) {
	self.uploaded.clear();
	self.atlas.version++;
	self.dirty = true;
}

// Direct mode builds inside the same context as an attached Model.
alias EmbedBuilder = fn milktea::Node*(void* data);

fn EmbedFrame Embed.draw(&self, EmbedBuilder build = null, void* data = null) {
	self.needs_redraw();
	milktea::Program* p = self.program;
	xray::Rect area = p.layout_area;
	if (self.quit || area.w < 1 || area.h < 1) return {};
	EmbedFrame frame;
	self.@active() {
		self.dirty = false;
		p.redraw_wanted = false;
		p.frame_no++;
		milktea::View v;
		if (build) {
			p.stamp_now();
			p.motion_frame = false;
			p.frame_overlays = null;
			v = milktea::draw(build(data));
			p.frame_overlays = null;
		} else {
			assert(self.attached);
			v = p.draw_model(self.model);
		}
		if (!v.cells.ptr) {
			p.click_targets.clear();
			p.cancel_press();
			if (xray::g_focus_runtime) xray::g_focus_runtime.free();
		}
		// Target ids are allocated from the view pool, but input arrives later.
		xray::ClickTarget[] targets = p.click_targets.array_view();
		sz needed = 0;
		foreach (target : targets) needed += target.id_str.len;
		if (needed > self.target_names.len) {
			if (self.target_names.len) mem::free(self.target_names);
			self.target_names = mem::new_array(char, needed);
		}
		sz offset = 0;
		foreach (&target : targets) {
			if (!target.id_str.len) continue;
			char[] name = self.target_names[offset:target.id_str.len];
			name[..] = target.id_str[..];
			target.id_str = (String)name;
			offset += name.len;
		}
		g_paint.paint_view(v);
		sz delay = v.repaint_ms;
		if ((p.motion_frame || p.frames_until_ms > p.now_ms) && (!delay || delay > 16)) delay = 16;
		self.deadline = delay ? p.now_ms + delay : 0;
		xray::Image*[] images = g_paint.uploads.array_view();
		sz count = 0;
		foreach (image : images) {
			if ((self.uploaded.get(image.id) ?? 0) != image.version) images[count++] = image;
		}
		frame = {
			.vertices = g_paint.verts.array_view(),
			.commands = g_paint.cmds.array_view(),
			.decorations = g_paint.decors.array_view(),
			.uploads = images[:count],
			.width = (int)math::ceil((float)area.w * self.opts.scale),
			.height = (int)math::ceil((float)area.h * self.opts.scale),
			.repaint_ms = self.delay(),
		};
	};
	return frame;
}

fn EmbedAtlas Embed.glyphs(&self) => { self.atlas.pixels, self.atlas.w, self.atlas.h, self.atlas.version };

fn void Embed.free(&self) {
	milktea::Program* p = self.program;
	if (!p) return;
	self.@active() {
		if (self.attached && &self.model.on_destroy) self.model.on_destroy();
		p.cancel_press();
		if (p.click_targets.is_initialized()) p.click_targets.free();
		if (xray::g_focus_runtime) xray::g_focus_runtime.free();
		if (p.draw_buf) {
			p.draw_buf.destroy();
			mem::free(p.draw_buf);
		}
		if (p.draw_scratch) {
			p.draw_scratch.destroy();
			mem::free(p.draw_scratch);
		}
		g_paint.free();
		atlas_free();
		p.close_send();
	};
	if (self.target_names.len) mem::free(self.target_names);
	if (self.opts.font.len) mem::free(self.opts.font.ptr);
	if (self.opts.mono_font.len) mem::free(self.opts.mono_font.ptr);
	self.uploaded.free();
	mem::free(p);
	*self = {};
}

Embed default_embed @local;

fn void embed_setup(EmbedOptions o = {}) {
	// Preserve the original single-font API.
	if (!o.mono_font.len) o.mono_font = o.font;
	if (default_embed.program) {
		default_embed.configure(o);
	} else {
		default_embed.init(o);
	}
}

fn milktea::Node* existing_node(void* data) @local => (milktea::Node*)data;

fn EmbedFrame embed_draw(milktea::Node* root, sz width, sz height) {
	if (!default_embed.program) embed_setup();
	if (!root || width < 1 || height < 1) return {};
	default_embed.resize(width, height);
	EmbedFrame frame = default_embed.draw(&existing_node, root);
	foreach (img : frame.uploads) default_embed.ack_upload(img.id, img.version);
	return frame;
}

fn EmbedAtlas embed_atlas() => default_embed.glyphs();
fn void embed_free() => default_embed.free();
