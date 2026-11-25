module tgp;
// xray images over kitty graphics. Session.enable_images installs xray's
// image hooks, so xray::image() nodes and image_fill() decorations show as
// real pictures in a terminal that speaks the protocol:
//
//   image()       placeholder cells (U+10EEEE): the picture lives in the cell
//                 grid, so it clips, scrolls and diffs like text
//   image_fill()  a placement under the text layer (Z_UNDER_TEXT), so the
//                 node's own text draws over it
//
// Each picture is transmitted already fitted to the cells it covers (cover,
// contain or stretch, at the terminal's cell size), and cached until its
// image changes, its size changes, or it goes unshown for a while.
import milktea;
import xray;
import std::core::mem;
import std::core::dstring;

const sz IMAGE_SLOTS = 16;
// Placeholder cells encode their row and column in diacritics; past this the
// encoding outgrows a cell, and the image falls back to half blocks.
const sz IMAGE_MAX_CELLS = 100;
// The longest side a fitted picture is transmitted at, in pixels.
const sz IMAGE_MAX_PX = 2048;
// Frames a picture may go unshown before its slot is released.
const sz IMAGE_KEEP_FRAMES = 120;

struct ImageSlot {
	bool used;
	uint img_id;
	uint version;
	xray::ImageFit fit;
	sz cols;
	sz rows;
	bool under;  // an image_fill() placement rather than placeholder cells
	Glyph glyph;
	InstId inst; // under only: the placement, or NO_INSTANCE
	sz seen;     // the frame it was last drawn in
}

Session* g_image_session;
ImageSlot[IMAGE_SLOTS] g_image_slots;
sz g_image_frame;

// enable_images makes this session draw xray images (see the top of this
// file). The session must stay put while it does: keep it in the model.
fn void Session.enable_images(&self) {
	g_image_session = self;
	xray::image_hooks = {
		.paint = &paint_image,
		.decoration = &decorate_image,
		.begin = &images_begin,
		.end = &images_end,
		.release = &release_image,
	};
}

fn bool images_ready() @private {
	return g_image_session != null && supported() && milktea::in_alt_screen();
}

fn void free_slot(ImageSlot* s) @private {
	if (s.inst != NO_INSTANCE) g_image_session.remove(s.inst);
	g_image_session.release(s.glyph);
	*s = { .inst = NO_INSTANCE };
}

// slot_for finds the transmitted picture of img at cols x rows, or transmits
// one, evicting the stalest slot not drawn this frame when the table is full.
fn ImageSlot*? slot_for(xray::Image* img, xray::ImageFit fit, sz cols, sz rows, bool under) @private {
	ImageSlot* free;
	ImageSlot* stale;
	foreach (&s : g_image_slots) {
		if (!s.used) {
			if (!free) free = s;
			continue;
		}
		if (s.img_id == img.id && s.fit == fit && s.cols == cols && s.rows == rows && s.under == under) {
			if (s.version == img.version) return s;
			free_slot(s);
			if (!free) free = s;
			continue;
		}
		if (s.seen != g_image_frame && (!stale || s.seen < stale.seen)) stale = s;
	}
	if (!free) {
		if (!stale) return SESSION_FULL~;
		free_slot(stale);
		free = stale;
	}

	sz cw = milktea::cell_size_known() ? milktea::cell_width_px() : 10;
	sz ch = milktea::cell_size_known() ? milktea::cell_height_px() : 20;
	sz w = cols * cw;
	sz h = rows * ch;
	sz longest = w > h ? w : h;
	if (longest > IMAGE_MAX_PX) {
		w = w * IMAGE_MAX_PX / longest;
		h = h * IMAGE_MAX_PX / longest;
	}
	if (w < 1) w = 1;
	if (h < 1) h = 1;
	char[] px = mem::new_array(char, w * h * 4);
	defer mem::free(px);
	img.fit_into(px, w, h, fit);
	Glyph g = g_image_session.register({
		.frames = px, .count = 1, .width = w, .height = h, .cols = cols, .rows = rows,
	})!;
	// Transmit now, while the pixels are still here.
	g_image_session.flush();
	*free = {
		.used = true, .img_id = img.id, .version = img.version, .fit = fit,
		.cols = cols, .rows = rows, .under = under, .glyph = g, .inst = NO_INSTANCE,
	};
	return free;
}

fn bool paint_image(xray::Image* img, xray::ImageFit fit, xray::ScreenBuffer* dst, xray::Rect r) @private {
	if (!images_ready() || r.w > IMAGE_MAX_CELLS || r.h > IMAGE_MAX_CELLS) return false;
	ImageSlot* s = slot_for(img, fit, r.w, r.h, false) ?? null;
	if (!s) return false;
	s.seen = g_image_frame;
	// The image id rides in the foreground colour.
	uint id = s.glyph.base_id;
	xray::Style style = { .fg = xray::color_rgb((char)(id >> 16), (char)(id >> 8), (char)id) };
	for (sz row = 0; row < r.h; row++) {
		for (sz col = 0; col < r.w; col++) {
			DString d = dstring::temp();
			append_placeholder_cell(&d, row, col);
			xray::Cell c = xray::new_cell(d.str_view(), 1, style);
			dst.put_raw_cell(r.x + col, r.y + row, c);
		}
	}
	return true;
}

fn void decorate_image(xray::Image* img, xray::ImageFit fit, xray::ScreenBuffer* dst, xray::Rect r) @private {
	if (!images_ready() || r.w <= 0 || r.h <= 0) return;
	ImageSlot* s = slot_for(img, fit, r.w, r.h, true) ?? null;
	if (!s) return;
	s.seen = g_image_frame;
	if (s.inst == NO_INSTANCE) {
		s.inst = g_image_session.place(s.glyph, r.x, r.y, Z_UNDER_TEXT, r.w, r.h);
	} else {
		g_image_session.move(s.inst, r.x, r.y);
	}
}

fn void images_begin(xray::ScreenBuffer* dst) @private {
	g_image_frame++;
}

// images_end takes down placements this frame did not draw, lets go of
// pictures long unshown, and brings the terminal up to date.
fn void images_end(xray::ScreenBuffer* dst) @private {
	if (!images_ready()) return;
	foreach (&s : g_image_slots) {
		if (!s.used || s.seen == g_image_frame) continue;
		if (s.inst != NO_INSTANCE) {
			g_image_session.remove(s.inst);
			s.inst = NO_INSTANCE;
		}
		if (g_image_frame - s.seen > IMAGE_KEEP_FRAMES) free_slot(s);
	}
	g_image_session.sync();
}

fn void release_image(xray::Image* img) @private {
	if (g_image_session == null) return;
	foreach (&s : g_image_slots) {
		if (s.used && s.img_id == img.id) free_slot(s);
	}
	g_image_session.sync();
}
