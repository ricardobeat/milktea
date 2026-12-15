// The glyph atlas: one byte of coverage per pixel, filled the first time each
// glyph is drawn. Glyphs come from the platform's rasteriser (CoreText on
// macOS) at the window's device resolution, so they reach the screen 1:1.
// gui/gpu.c3 uploads it to the window's GPU; embed.c3 hands it to a host.
//
// Rows are packed into shelves left to right. When the atlas fills it grows
// downward; packed glyphs keep their pixel position, and texture coordinates
// are worked out from the atlas's current size whenever a glyph is drawn.
module milktea_gui @link(env::LINUX, "freetype", "fontconfig");

import std::collections::map;
import std::core::mem;
import std::io;
import std::math;
import xray;

const int ATLAS_WIDTH = 1024;
const int ATLAS_MAX_HEIGHT = 8192;
// A block of solid coverage in the corner, where every flat rect samples.
const int WHITE_SIZE = 4;

struct Glyph {
	int x;
	int y;
	int w;
	int h;
	int off_x;
	int off_y;
	int advance;
	bool missing; // no installed font has it
}

// The faces a frame draws with: the text face, and the face box-drawing
// rules use when the cell is taller than the text (see Gui.rule_split).
enum Face : char {
	TEXT,
	RULE,
	LABEL,
}

// Fill width * height bytes of coverage, one row at a time. Return 1 on
// success, 0 for a missing glyph or the negative buffer size to retry.
alias RasterizeFn = fn int(void* data, Face face, uint cp, int pixel_height, MtGlyphInfo* info, char[] pixels);

struct Atlas {
	char[] pixels;
	int w;
	int h;
	int shelf_x;
	int shelf_y;
	int shelf_h;
	bool dirty;
	// Goes up whenever the pixels change, for a host that uploads the atlas
	// itself (embed.c3) and keeps its own idea of what it has.
	uint version;
	HashMap{ulong, Glyph} glyphs;
	void*[3] faces;
	RasterizeFn rasterize;
	void* font_data;
	int text_height, rule_height;
	char[] scratch;
}

Atlas g_atlas @private;

fn void atlas_reset() @private {
	if (g_atlas.pixels.ptr) mem::free(g_atlas.pixels);
	g_atlas.w = ATLAS_WIDTH;
	g_atlas.h = 512;
	g_atlas.pixels = mem::new_array(char, (sz)g_atlas.w * g_atlas.h);
	for (int y = 0; y < WHITE_SIZE; y++) {
		for (int x = 0; x < WHITE_SIZE; x++) g_atlas.pixels[(sz)y * g_atlas.w + x] = 255;
	}
	g_atlas.shelf_x = WHITE_SIZE + 2;
	g_atlas.shelf_y = 0;
	g_atlas.shelf_h = WHITE_SIZE;
	if (!g_atlas.glyphs.is_initialized()) g_atlas.glyphs.init(mem);
	g_atlas.glyphs.clear();
	g_atlas.dirty = true;
	g_atlas.version++;
}

// atlas_set_faces swaps the fonts in. Every glyph cached so far belongs to
// the old ones, so the atlas starts again.
fn void atlas_set_faces(void* text, void* rule, void* label = null) @private {
	if (g_atlas.faces[2]) mt_font_close(g_atlas.faces[2]);
	void* a = g_atlas.faces[0];
	void* b = g_atlas.faces[1];
	if (a != null && a != text && a != rule) mt_font_close(a);
	if (b != null && b != a && b != text && b != rule) mt_font_close(b);
	g_atlas.faces[0] = text;
	g_atlas.faces[1] = rule;
	g_atlas.faces[2] = label;
	atlas_reset();
}

fn void atlas_free() @private {
	if (g_atlas.faces[2]) mt_font_close(g_atlas.faces[2]);
	void* a = g_atlas.faces[0];
	void* b = g_atlas.faces[1];
	if (a != null) mt_font_close(a);
	if (b != null && b != a) mt_font_close(b);
	g_atlas.faces = {};
	g_atlas.rasterize = null;
	g_atlas.font_data = null;
	if (g_atlas.pixels.ptr) mem::free(g_atlas.pixels);
	g_atlas.pixels = {};
	if (g_atlas.scratch.ptr) mem::free(g_atlas.scratch);
	g_atlas.scratch = {};
	if (g_atlas.glyphs.is_initialized()) g_atlas.glyphs.free();
}

// atlas_place finds room for a w x h glyph, growing the atlas if it has to.
// Returns false when even the largest atlas is full; the caller then starts
// the atlas again, since everything in it will be re-rasterised on demand.
fn bool atlas_place(int w, int h, int* x, int* y) @private {
	if (w > g_atlas.w) return false;
	if (g_atlas.shelf_x + w > g_atlas.w) {
		g_atlas.shelf_y += g_atlas.shelf_h + 1;
		g_atlas.shelf_x = 0;
		g_atlas.shelf_h = 0;
	}
	while (g_atlas.shelf_y + h > g_atlas.h) {
		if (g_atlas.h * 2 > ATLAS_MAX_HEIGHT) return false;
		int nh = g_atlas.h * 2;
		char[] next = mem::new_array(char, (sz)g_atlas.w * nh);
		next[:g_atlas.pixels.len] = g_atlas.pixels[..];
		mem::free(g_atlas.pixels);
		g_atlas.pixels = next;
		g_atlas.h = nh;
	}
	*x = g_atlas.shelf_x;
	*y = g_atlas.shelf_y;
	g_atlas.shelf_x += w + 1;
	if (h > g_atlas.shelf_h) g_atlas.shelf_h = h;
	return true;
}

fn int raster_glyph(Face face, uint cp, MtGlyphInfo* info) @local {
	void* font = g_atlas.faces[(int)face];
	if (font) return mt_font_glyph(font, cp, info, g_atlas.scratch.ptr, (int)g_atlas.scratch.len);
	if (!g_atlas.rasterize) return 0;
	int height = face == RULE ? g_atlas.rule_height : g_atlas.text_height;
	return g_atlas.rasterize(g_atlas.font_data, face, cp, height, info, g_atlas.scratch);
}

// atlas_glyph returns cp in the given face, rasterising it on first use.
fn Glyph atlas_glyph(Face face, uint cp) @private {
	ulong key = (ulong)face << 32 | cp;
	if (try g = g_atlas.glyphs.get(key)) return g;
	Glyph g = { .missing = true };
	if (g_atlas.scratch.len == 0) g_atlas.scratch = mem::new_array(char, 64 * 64);
	MtGlyphInfo info;
	int rc = raster_glyph(face, cp, &info);
	if (rc < 0) {
		if (rc < -(ATLAS_WIDTH * ATLAS_MAX_HEIGHT)) return g;
		mem::free(g_atlas.scratch);
		g_atlas.scratch = mem::new_array(char, (sz)-rc);
		rc = raster_glyph(face, cp, &info);
	}
	if (rc > 0 && info.w >= 0 && info.h >= 0 && (sz)info.w * info.h <= g_atlas.scratch.len) {
		g = { .w = info.w, .h = info.h, .off_x = info.off_x, .off_y = info.off_y, .advance = info.advance };
		if (info.w > 0 && info.h > 0) {
			int x;
			int y;
			if (!atlas_place(info.w, info.h, &x, &y)) {
				io::eprintn("milktea-gui: glyph atlas full, starting it again");
				atlas_reset();
				if (!atlas_place(info.w, info.h, &x, &y)) return { .missing = true };
			}
			for (int r = 0; r < info.h; r++) {
				sz dst = (sz)(y + r) * g_atlas.w + x;
				sz src = (sz)r * info.w;
				g_atlas.pixels[dst : info.w] = g_atlas.scratch[src : info.w];
			}
			g.x = x;
			g.y = y;
			g_atlas.dirty = true;
			g_atlas.version++;
		}
	}
	g_atlas.glyphs.set(key, g);
	return g;
}

// Control symbols are cached by shape and device size alongside font glyphs.
// Sample a normalized path with rounded stroke ends, independently of the font.
fn Glyph atlas_symbol(xray::Symbol shape, int size) @private {
	size = math::clamp(size, 1, 128);
	ulong key = (3UL << 32) | (ulong)shape.ordinal << 16 | (ulong)size;
	if (try cached = g_atlas.glyphs.get(key)) return cached;
	Glyph g = { .w = size, .h = size };
	if (!atlas_place(size, size, &g.x, &g.y)) return { .missing = true };
	bool star = shape == STAR || shape == STAR_OUTLINE;
	float[11] xs = { [0] = -0.32f, [2] = 0.32f };
	float[11] ys = { [0] = -0.16f, [1] = 0.16f, [2] = -0.16f };
	int edges = star ? 10 : 2;
	if (star) {
		for (int i = 0; i <= 10; i++) {
			float radius = i % 2 == 0 ? 0.44f : 0.22f;
			float a = (float)i * 0.62831853f;
			xs[i] = math::sin(a) * radius;
			ys[i] = 0.04f - math::cos(a) * radius;
		}
	}
	float stroke = star ? 0.039f : 0.061f;
	switch (shape) {
		case CHECKMARK:
			xs = { [0] = -0.36f, [1] = -0.11f, [2] = 0.36f };
			ys = { [1] = 0.25f, [2] = -0.25f };
		case CROSS:
			// Mirror a single diagonal into all four quadrants.
			edges = 1;
			xs = ys = { [1] = 0.29f };
		case EXCLAMATION:
			edges = 1;
			xs = {};
			ys = { [0] = -0.34f, [1] = 0.08f };
		case DOT:
			edges = 0;
			stroke = 0.29f;
		default:
	}
	for (int y = 0; y < size; y++) {
		for (int x = 0; x < size; x++) {
			float u = ((float)x + 0.5f) / (float)size - 0.5f;
			float v = ((float)y + 0.5f) / (float)size - 0.5f;
			if (shape == CHEVRON_LEFT || shape == CHEVRON_RIGHT) {
				float tmp = u;
				u = v;
				v = tmp;
			}
			if (shape == CHEVRON_UP || shape == CHEVRON_LEFT) v = -v;
			bool inside = false;
			float distance = 1;
			if (shape == CROSS) { u = math::abs(u); v = math::abs(v); }
			if (shape == DOT) distance = u * u + v * v;
			if (shape == EXCLAMATION) distance = u * u + (v - 0.31f) * (v - 0.31f);
			for (int i = 0; i < edges; i++) {
				float dx = xs[i + 1] - xs[i]; float dy = ys[i + 1] - ys[i];
				float px = u - xs[i]; float py = v - ys[i];
				if ((ys[i] > v) != (ys[i + 1] > v) && px < py * dx / dy) inside = !inside;
				float t = math::clamp((px * dx + py * dy) / (dx * dx + dy * dy), 0.0f, 1.0f);
				px -= dx * t;
				py -= dy * t;
				distance = math::min(distance, px * px + py * py);
			}
			float coverage = inside && shape == STAR ? 1.0f : math::clamp(0.5f + (stroke - math::sqrt(distance)) * (float)size, 0.0f, 1.0f);
			g_atlas.pixels[(sz)(g.y + y) * g_atlas.w + g.x + x] = (char)(coverage * 255);
		}
	}
	g_atlas.dirty = true;
	g_atlas.version++;
	g_atlas.glyphs.set(key, g);
	return g;
}
