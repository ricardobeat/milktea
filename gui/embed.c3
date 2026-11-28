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
// The shaders milktea's own window uses for both kinds are in gui/backend.m
// (Metal) and gui/backend_linux.c (GLSL): QUAD_VS, QUAD_FS and DECOR_FS. A
// host can take them as they are. They write premultiplied alpha, and what a
// frame leaves untouched stays clear, so a frame composites over the host's
// picture with (ONE, ONE_MINUS_SRC_ALPHA).
//
// Images: a decoration showing an xray::Image lists it in uploads the first
// frame it needs its pixels, and again whenever they change. Set
// xray::gpu_image_release to hear when one is destroyed. The window does the
// same, so the GUI and an embedding host cannot both run in one program.
//
// The fonts are the GUI's. A program that only embeds builds with
// lib/milktea_embed.c3l: types, paint, atlas, palette and this file, and
// CoreText from gui/platform_macos.m, without backend.m and its sokol. That
// is macOS only for now: platform_linux.c keeps its fonts in one file with
// the window and the clipboard, which need X11 and sokol_app. The host gives
// no input to milktea here: it builds the tree from its own state and draws
// it.
module milktea_gui;

import milktea;
import xray;
import std::io;
import std::math;
import std::os::env;

// EmbedOptions sizes the text. Zero fields take the defaults shown.
struct EmbedOptions {
	String font;   // a font file or name; "" is $MILKTEA_FONT, then the system's monospace
	int font_size; // points (14)
	int cell_w;    // a text cell, points (8)
	int cell_h;    // (17)
	float scale;   // device pixels per point (1)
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

struct Embed @local {
	bool ready;
	EmbedOptions opts;
	xray::ScreenBuffer* buf;
	xray::ScreenBuffer* scratch;
}

Embed g_embed @local;

// embed_setup opens the fonts. Call it again to change them; the atlas
// starts over.
fn void embed_setup(EmbedOptions o = {}) {
	if (o.font_size < 1) o.font_size = 14;
	if (o.cell_w < 1) o.cell_w = 8;
	if (o.cell_h < 1) o.cell_h = 17;
	if (o.scale <= 0) o.scale = 1;
	String spec = o.font;
	if (spec.len == 0) spec = env::tget_var("MILKTEA_FONT") ?? "";
	ZString z = spec.zstr_tcopy();
	void* text = mt_font_open(z, math::round((float)o.font_size * o.scale), 0);
	bool split = o.font_size != o.cell_h;
	void* rule = split ? mt_font_open(z, (float)o.cell_h * o.scale, 0) : text;
	if (text == null) io::eprintn("milktea embed: no font could be loaded; text will not draw");
	atlas_set_faces(text, rule);
	g_embed.opts = o;
	g_paint.scale = o.scale;
	g_paint.cell_w = o.cell_w;
	g_paint.cell_h = o.cell_h;
	g_paint.rule_split = split;
	g_paint.clear_bg = true;
	g_paint.text_fit = embed_fit(Face.TEXT, o.font_size);
	g_paint.rule_fit = split ? embed_fit(Face.RULE, o.cell_h) : g_paint.text_fit;
	g_embed.ready = true;
}

fn CellFit embed_fit(Face face, int font_size) @local {
	EmbedOptions o = g_embed.opts;
	float advance = atlas_glyph(face, 'M').advance / o.scale;
	CellFit fit = {
		(int)(((float)o.cell_w - advance) * 0.5f + 0.5f),
		(int)((float)(o.cell_h - font_size) * 0.5f),
	};
	if (fit.dx < 0) fit.dx = 0;
	if (fit.dy < 0) fit.dy = 0;
	return fit;
}

// embed_draw lays root out in a width x height area (points) and paints it.
fn EmbedFrame embed_draw(milktea::Node* root, sz width, sz height) {
	if (!g_embed.ready) embed_setup();
	if (root == null || width < 1 || height < 1) return {};
	EmbedOptions o = g_embed.opts;
	xray::LayoutMetrics metrics = xray::pixel_metrics(o.cell_w, o.cell_h);
	sz cols = (width + o.cell_w - 1) / o.cell_w;
	sz rows = (height + o.cell_h - 1) / o.cell_h;
	if (g_embed.buf == null) {
		g_embed.buf = xray::new_screen_buffer(cols, rows);
	} else if (g_embed.buf.width != cols || g_embed.buf.height != rows) {
		g_embed.buf.resize(cols, rows);
	}
	xray::ScreenBuffer* buf = g_embed.buf;
	buf.clear();
	root.set_layout_metrics(metrics);
	root.solve(xray::new_rect(0, 0, width, height), metrics);
	buf.record_paint = true;
	xray::PaintResult res = buf.paint(root, &g_embed.scratch, milktea::frame_ms());
	milktea::View v = {
		.paint_ops = buf.recording() ? buf.paint_ops.array_view() : {},
		.cells = buf.cells,
		.cells_width = cols,
		.cells_height = rows,
	};
	g_paint.paint_view(v);
	foreach (img : g_paint.uploads) img.gpu_version = img.version;
	return {
		.vertices = g_paint.verts.array_view(),
		.commands = g_paint.cmds.array_view(),
		.decorations = g_paint.decors.array_view(),
		.uploads = g_paint.uploads.array_view(),
		.width = (int)math::ceil((float)width * o.scale),
		.height = (int)math::ceil((float)height * o.scale),
		.repaint_ms = res.repaint_ms,
	};
}

// embed_atlas is the glyph atlas as the last embed_draw left it.
fn EmbedAtlas embed_atlas() {
	return { g_atlas.pixels, g_atlas.w, g_atlas.h, g_atlas.version };
}

// embed_free closes the fonts and frees what embedding holds.
fn void embed_free() {
	if (!g_embed.ready) return;
	g_paint.free();
	atlas_free();
	if (g_embed.buf) {
		g_embed.buf.destroy();
		mem::free(g_embed.buf);
	}
	if (g_embed.scratch) {
		g_embed.scratch.destroy();
		mem::free(g_embed.scratch);
	}
	g_embed = {};
}
