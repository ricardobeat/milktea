// platform_linux.c
//
// The Linux pieces of milktea's GUI that are not drawing: glyphs from
// FreeType, found through fontconfig; the window's chrome, dragging,
// stacking, minimise and zoom through X11 and the window manager's EWMH
// hints; the clipboard through sokol_app. The counterpart of
// platform_macos.m, bound from gui/types.c3 (fonts) and gui/backend.c3.
//
// X11 without a compositor has no transparent windows, so rounded corners are
// cut with the Shape extension: a one-bit mask, redone when the size changes.
#if defined(__linux__)

#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/shape.h>
#include <fontconfig/fontconfig.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_MULTIPLE_MASTERS_H
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "sokol_app.h"

// ---- fonts ------------------------------------------------------------------

typedef struct {
	int w, h;     // bitmap size; 0 for a glyph with nothing to draw
	int off_x;    // bitmap left, from the pen position
	int off_y;    // bitmap top, from the top of the line
	int advance;
} MtGlyphInfo;

enum { MAX_FALLBACKS = 16 };

typedef struct {
	FT_Face face;
	int ascent;  // device pixels, truncated as the macOS backend does
	FT_F26Dot6 char_size; // the size every face of this font is set to
	// Faces fontconfig found for codepoints the main face lacks, by file.
	FT_Face fallback[MAX_FALLBACKS];
	char *fallback_path[MAX_FALLBACKS];
	int fallback_index[MAX_FALLBACKS];
	int nfallback;
} MtFont;

static FT_Library g_ft;

static int ft_ready(void) {
	if (g_ft) return 1;
	if (FT_Init_FreeType(&g_ft) != 0) {
		g_ft = NULL;
		return 0;
	}
	FcInit();
	return 1;
}

// match asks fontconfig for the file of a pattern ("JetBrains Mono",
// "monospace"). With family set, a match of another family does not count:
// fontconfig always answers with something.
static char *match(const char *pattern, int *index, const char *family) {
	FcPattern *p = FcNameParse((const FcChar8 *)pattern);
	if (!p) return NULL;
	FcConfigSubstitute(NULL, p, FcMatchPattern);
	FcDefaultSubstitute(p);
	FcResult res;
	FcPattern *m = FcFontMatch(NULL, p, &res);
	FcPatternDestroy(p);
	if (!m) return NULL;
	char *path = NULL;
	FcChar8 *file = NULL, *fam = NULL;
	if (FcPatternGetString(m, FC_FILE, 0, &file) == FcResultMatch && file) {
		int ok = 1;
		if (family) {
			ok = FcPatternGetString(m, FC_FAMILY, 0, &fam) == FcResultMatch && fam
				&& strcasecmp((const char *)fam, family) == 0;
		}
		if (ok) {
			path = strdup((const char *)file);
			if (FcPatternGetInteger(m, FC_INDEX, 0, index) != FcResultMatch) *index = 0;
		}
	}
	FcPatternDestroy(m);
	return path;
}

// A raw variable file may default to a light master. Keep other axes at
// their defaults and leave explicitly named instances alone.
static void regular_weight(FT_Face face) {
	FT_MM_Var *axes;
	if (!FT_HAS_MULTIPLE_MASTERS(face) || FT_IS_NAMED_INSTANCE(face) ||
			FT_Get_MM_Var(face, &axes) != 0) return;
	for (FT_UInt i = 0; i < axes->num_axis; i++) {
		FT_Var_Axis axis = axes->axis[i];
		if (axis.tag != FT_MAKE_TAG('w', 'g', 'h', 't')) continue;
		FT_Fixed *coords = calloc(axes->num_axis, sizeof(*coords));
		if (!coords) break;
		for (FT_UInt j = 0; j < axes->num_axis; j++) coords[j] = axes->axis[j].def;
		FT_Fixed weight = 400L << 16;
		coords[i] = weight < axis.minimum ? axis.minimum : weight > axis.maximum ? axis.maximum : weight;
		FT_Set_Var_Design_Coordinates(face, axes->num_axis, coords);
		free(coords);
		break;
	}
	FT_Done_MM_Var(g_ft, axes);
}

// face_from opens spec as a font file, else as a font name; an empty spec
// is the platform's monospace font, JetBrains Mono when installed (the font
// milktea prefers on macOS too).
static FT_Face face_from(const char *spec) {
	FT_Face face = NULL;
	if (spec && spec[0]) {
		if (FT_New_Face(g_ft, spec, 0, &face) == 0) {
			regular_weight(face);
			return face;
		}
		if (strchr(spec, '/')) return NULL;
		int index = 0;
		char *path = match(spec, &index, NULL);
		if (path) {
			if (FT_New_Face(g_ft, path, index, &face) != 0) face = NULL;
			free(path);
		}
		if (face && !strchr(spec, ':')) regular_weight(face);
		return face;
	}
	int index = 0;
	char *path = match("JetBrains Mono:style=Regular", &index, "JetBrains Mono");
	if (!path) path = match("monospace", &index, NULL);
	if (path) {
		if (FT_New_Face(g_ft, path, index, &face) != 0) face = NULL;
		free(path);
	}
	return face;
}

// mt_font_open loads a font from a file path, or by name, sized so its
// ascent-to-descent span is pixel_height pixels, as on macOS. With no usable
// spec it falls back to the platform's monospace font.
void *mt_font_open(const char *spec, float pixel_height, int smooth) {
	(void)smooth;
	if (pixel_height <= 0 || !ft_ready()) return NULL;
	FT_Face face = face_from(spec);
	if (!face && spec && spec[0]) face = face_from("");
	if (!face) return NULL;
	double span = (double)face->ascender - (double)face->descender;
	if (span <= 0 || face->units_per_EM == 0) {
		FT_Done_Face(face);
		return NULL;
	}
	double scale = pixel_height / span; // pixels per font unit
	FT_F26Dot6 size = (FT_F26Dot6)lround(scale * face->units_per_EM * 64.0);
	if (FT_Set_Char_Size(face, 0, size, 72, 72) != 0) {
		FT_Done_Face(face);
		return NULL;
	}
	MtFont *f = calloc(1, sizeof(MtFont));
	f->face = face;
	f->char_size = size;
	f->ascent = (int)(face->ascender * scale);
	return f;
}

void mt_font_close(void *handle) {
	MtFont *f = handle;
	if (!f) return;
	for (int i = 0; i < f->nfallback; i++) {
		FT_Done_Face(f->fallback[i]);
		free(f->fallback_path[i]);
	}
	FT_Done_Face(f->face);
	free(f);
}

int mt_font_ascent(void *handle) { return handle ? ((MtFont *)handle)->ascent : 0; }

// fallback_for finds a face that has cp, through fontconfig, and keeps it
// for the next codepoint it covers. NULL when nothing installed has it.
static FT_Face fallback_for(MtFont *f, uint32_t cp, FT_UInt *glyph) {
	for (int i = 0; i < f->nfallback; i++) {
		FT_UInt gi = FT_Get_Char_Index(f->fallback[i], cp);
		if (gi) {
			*glyph = gi;
			return f->fallback[i];
		}
	}
	FcPattern *p = FcPatternCreate();
	FcCharSet *cs = FcCharSetCreate();
	FcCharSetAddChar(cs, cp);
	FcPatternAddCharSet(p, FC_CHARSET, cs);
	FcPatternAddString(p, FC_FAMILY, (const FcChar8 *)"monospace");
	FcConfigSubstitute(NULL, p, FcMatchPattern);
	FcDefaultSubstitute(p);
	FcResult res;
	FcPattern *m = FcFontMatch(NULL, p, &res);
	FcPatternDestroy(p);
	FcCharSetDestroy(cs);
	if (!m) return NULL;
	FT_Face face = NULL;
	FcChar8 *file = NULL;
	int index = 0;
	if (FcPatternGetString(m, FC_FILE, 0, &file) == FcResultMatch && file) {
		if (FcPatternGetInteger(m, FC_INDEX, 0, &index) != FcResultMatch) index = 0;
		for (int i = 0; i < f->nfallback; i++) {
			if (f->fallback_index[i] == index && strcmp(f->fallback_path[i], (const char *)file) == 0) {
				FcPatternDestroy(m);
				return NULL; // a face already tried: it does not have cp
			}
		}
		if (f->nfallback < MAX_FALLBACKS && FT_New_Face(g_ft, (const char *)file, index, &face) == 0) {
			FT_Set_Char_Size(face, 0, f->char_size, 72, 72);
			f->fallback[f->nfallback] = face;
			f->fallback_path[f->nfallback] = strdup((const char *)file);
			f->fallback_index[f->nfallback] = index;
			f->nfallback++;
		} else {
			face = NULL;
		}
	}
	FcPatternDestroy(m);
	if (!face) return NULL;
	FT_UInt gi = FT_Get_Char_Index(face, cp);
	if (!gi) return NULL;
	*glyph = gi;
	return face;
}

// mt_font_glyph rasterises cp into buf as one byte of coverage per pixel,
// w x h, and describes where it goes. Returns 1 when info is filled in (a
// space has w == 0 and only an advance), 0 when no font has the codepoint,
// and -n when buf is smaller than the n bytes the glyph needs.
int mt_font_glyph(void *handle, uint32_t cp, MtGlyphInfo *info, uint8_t *buf, int cap) {
	MtFont *f = handle;
	if (!f) return 0;
	memset(info, 0, sizeof(*info));
	FT_Face face = f->face;
	FT_UInt gi = FT_Get_Char_Index(face, cp);
	if (!gi) face = fallback_for(f, cp, &gi);
	if (!face) return 0;
	if (FT_Load_Glyph(face, gi, FT_LOAD_DEFAULT | FT_LOAD_TARGET_LIGHT) != 0) return 0;
	FT_GlyphSlot slot = face->glyph;
	info->advance = (int)lround(slot->advance.x / 64.0);
	if (slot->format != FT_GLYPH_FORMAT_BITMAP && FT_Render_Glyph(slot, FT_RENDER_MODE_NORMAL) != 0) return 0;
	FT_Bitmap *bm = &slot->bitmap;
	if (bm->width == 0 || bm->rows == 0) return 1;
	// One pixel of margin round the ink, so neighbours in the atlas never meet.
	int w = (int)bm->width + 2;
	int h = (int)bm->rows + 2;
	if (w * h > cap) return -(w * h);
	memset(buf, 0, (size_t)(w * h));
	for (int y = 0; y < (int)bm->rows; y++) {
		const uint8_t *src = bm->buffer + (ptrdiff_t)y * bm->pitch;
		uint8_t *dst = buf + (size_t)(y + 1) * (size_t)w + 1;
		if (bm->pixel_mode == FT_PIXEL_MODE_MONO) {
			for (int x = 0; x < (int)bm->width; x++) dst[x] = (src[x >> 3] & (0x80 >> (x & 7))) ? 255 : 0;
		} else {
			memcpy(dst, src, bm->width);
		}
	}
	info->w = w;
	info->h = h;
	info->off_x = slot->bitmap_left - 1;
	info->off_y = f->ascent - slot->bitmap_top - 1;
	return 1;
}

// mt_screen_scale is the scale for a screenshot run, which has no window to
// ask: MILKTEA_SCALE, else 1.
float mt_screen_scale(void) {
	const char *s = getenv("MILKTEA_SCALE");
	float v = s && s[0] ? (float)atof(s) : 1.0f;
	return v >= 1.0f ? v : 1.0f;
}

// ---- window -----------------------------------------------------------------

static Display *dpy(void) { return (Display *)sapp_x11_get_display(); }
static Window win(void) { return (Window)(uintptr_t)sapp_x11_get_window(); }

// state sends the window manager an EWMH _NET_WM_STATE change: action 0
// removes, 1 adds, 2 toggles; b may be None.
static void state(long action, const char *a, const char *b) {
	Display *d = dpy();
	if (!d || !win()) return;
	XEvent e = {0};
	e.xclient.type = ClientMessage;
	e.xclient.window = win();
	e.xclient.message_type = XInternAtom(d, "_NET_WM_STATE", False);
	e.xclient.format = 32;
	e.xclient.data.l[0] = action;
	e.xclient.data.l[1] = (long)XInternAtom(d, a, False);
	e.xclient.data.l[2] = b ? (long)XInternAtom(d, b, False) : 0;
	e.xclient.data.l[3] = 1; // from a normal application
	XSendEvent(d, DefaultRootWindow(d), False, SubstructureRedirectMask | SubstructureNotifyMask, &e);
	XFlush(d);
}

// has_state says whether the window's _NET_WM_STATE lists atom a.
static int has_state(const char *a) {
	Display *d = dpy();
	if (!d || !win()) return 0;
	Atom want = XInternAtom(d, a, False);
	Atom type;
	int format;
	unsigned long n = 0, after = 0;
	unsigned char *data = NULL;
	int found = 0;
	if (XGetWindowProperty(d, win(), XInternAtom(d, "_NET_WM_STATE", False), 0, 64, False, XA_ATOM,
			&type, &format, &n, &after, &data) == Success && data) {
		Atom *atoms = (Atom *)data;
		for (unsigned long i = 0; i < n; i++) if (atoms[i] == want) found = 1;
		XFree(data);
	}
	return found;
}

static int g_borderless;

// mt_window_setup applies the style a GUI run asked for, once the window
// exists. borderless asks the window manager for no decorations (Motif's
// hints, which every common window manager reads). transparent has no
// effect: without a compositor a window cannot be, and the corners are cut
// instead (mt_linux_window_shape).
void mt_window_setup(int borderless, int transparent, int min_w, int min_h) {
	(void)transparent;
	Display *d = dpy();
	if (!d || !win()) return;
	if (borderless) {
		g_borderless = 1;
		long hints[5] = { 2, 0, 0, 0, 0 }; // flags: decorations; decorations: none
		Atom motif = XInternAtom(d, "_MOTIF_WM_HINTS", False);
		XChangeProperty(d, win(), motif, motif, 32, PropModeReplace, (unsigned char *)hints, 5);
	}
	if (min_w > 0 && min_h > 0) {
		float s = sapp_dpi_scale();
		if (s <= 0) s = 1;
		XSizeHints *sh = XAllocSizeHints();
		if (sh) {
			long supplied = 0;
			XGetWMNormalHints(d, win(), sh, &supplied);
			sh->flags |= PMinSize;
			sh->min_width = (int)(min_w * s);
			sh->min_height = (int)(min_h * s);
			XSetWMNormalHints(d, win(), sh);
			XFree(sh);
		}
	}
	XFlush(d);
}

// The size and radius the window's shape was last cut for.
static int g_shape_w, g_shape_h;
static float g_shape_r = -1;

// mt_linux_window_shape cuts a borderless window's corners round, radius
// device pixels, when its size or radius changed since the last cut.
void mt_linux_window_shape(int w, int h, float radius) {
	if (!g_borderless || w < 1 || h < 1) return;
	if (w == g_shape_w && h == g_shape_h && radius == g_shape_r) return;
	Display *d = dpy();
	int ev, err;
	if (!d || !win() || !XShapeQueryExtension(d, &ev, &err)) return;
	g_shape_w = w;
	g_shape_h = h;
	g_shape_r = radius;
	if (radius <= 0) {
		XShapeCombineMask(d, win(), ShapeBounding, 0, 0, None, ShapeSet);
		XFlush(d);
		return;
	}
	Pixmap mask = XCreatePixmap(d, win(), (unsigned)w, (unsigned)h, 1);
	GC gc = XCreateGC(d, mask, 0, NULL);
	XSetForeground(d, gc, 0);
	XFillRectangle(d, mask, gc, 0, 0, (unsigned)w, (unsigned)h);
	XSetForeground(d, gc, 1);
	int r = (int)lroundf(radius);
	if (r * 2 > w) r = w / 2;
	if (r * 2 > h) r = h / 2;
	int dd = r * 2;
	XFillRectangle(d, mask, gc, r, 0, (unsigned)(w - dd), (unsigned)h);
	XFillRectangle(d, mask, gc, 0, r, (unsigned)w, (unsigned)(h - dd));
	XFillArc(d, mask, gc, 0, 0, (unsigned)dd, (unsigned)dd, 0, 360 * 64);
	XFillArc(d, mask, gc, w - dd - 1, 0, (unsigned)dd, (unsigned)dd, 0, 360 * 64);
	XFillArc(d, mask, gc, 0, h - dd - 1, (unsigned)dd, (unsigned)dd, 0, 360 * 64);
	XFillArc(d, mask, gc, w - dd - 1, h - dd - 1, (unsigned)dd, (unsigned)dd, 0, 360 * 64);
	XShapeCombineMask(d, win(), ShapeBounding, 0, 0, mask, ShapeSet);
	XFreeGC(d, gc);
	XFreePixmap(d, mask);
	XFlush(d);
}

// mt_window_inline_titlebar would move the window buttons into the app's top
// bar. Linux windows have no buttons of their own once undecorated, so there
// are none to place: 0, how far they reach.
int mt_window_inline_titlebar(int row_height, int hide_buttons) {
	(void)row_height;
	(void)hide_buttons;
	return win() ? 0 : -1;
}

static int g_drag_owed;

// mt_window_drag hands the press now being handled to the window manager to
// move the window by (_NET_WM_MOVERESIZE). The window manager takes the
// pointer, so the press's release never reaches the app:
// mt_linux_drag_ended reports it owed, and the backend sends one.
void mt_window_drag(void) {
	Display *d = dpy();
	if (!d || !win()) return;
	Window root, child;
	int rx, ry, wx, wy;
	unsigned mask;
	if (!XQueryPointer(d, win(), &root, &child, &rx, &ry, &wx, &wy, &mask)) return;
	XUngrabPointer(d, CurrentTime);
	XEvent e = {0};
	e.xclient.type = ClientMessage;
	e.xclient.window = win();
	e.xclient.message_type = XInternAtom(d, "_NET_WM_MOVERESIZE", False);
	e.xclient.format = 32;
	e.xclient.data.l[0] = rx;
	e.xclient.data.l[1] = ry;
	e.xclient.data.l[2] = 8; // _NET_WM_MOVERESIZE_MOVE
	e.xclient.data.l[3] = Button1;
	e.xclient.data.l[4] = 1; // from a normal application
	XSendEvent(d, DefaultRootWindow(d), False, SubstructureRedirectMask | SubstructureNotifyMask, &e);
	XFlush(d);
	g_drag_owed = 1;
}

int mt_linux_drag_ended(void) {
	int owed = g_drag_owed;
	g_drag_owed = 0;
	return owed;
}

void mt_window_minimize(void) {
	Display *d = dpy();
	if (d && win()) XIconifyWindow(d, win(), DefaultScreen(d));
}

// mt_window_set_on_top keeps the window above others (_NET_WM_STATE_ABOVE),
// or puts it back among them.
void mt_window_set_on_top(int on) { state(on ? 1 : 0, "_NET_WM_STATE_ABOVE", NULL); }

void mt_window_zoom(void) { state(2, "_NET_WM_STATE_MAXIMIZED_VERT", "_NET_WM_STATE_MAXIMIZED_HORZ"); }
int mt_window_is_zoomed(void) {
	return has_state("_NET_WM_STATE_MAXIMIZED_VERT") && has_state("_NET_WM_STATE_MAXIMIZED_HORZ");
}

void mt_window_toggle_fullscreen(void) { sapp_toggle_fullscreen(); }
int mt_window_is_fullscreen(void) { return sapp_is_fullscreen() ? 1 : 0; }

void mt_window_set_title(const char *title) {
	if (title) sapp_set_window_title(title);
}

// ---- clipboard --------------------------------------------------------------

void mt_clipboard_write(const char *text, size_t len) {
	char *s = malloc(len + 1);
	if (!s) return;
	memcpy(s, text, len);
	s[len] = 0;
	sapp_set_clipboard_string(s);
	free(s);
}

// mt_clipboard_read returns the clipboard's text as malloc'd UTF-8 (the
// caller frees it with mt_free), or null when it holds none.
char *mt_clipboard_read(void) {
	const char *s = sapp_get_clipboard_string();
	return s && s[0] ? strdup(s) : NULL;
}

void mt_free(void *p) { free(p); }

// ---- menu bar ---------------------------------------------------------------
//
// Linux apps have no global menu bar to fill, so the menu calls do nothing.

typedef void (*MtMenuPickFn)(int id);
void mt_menu_begin(const char *app_name, MtMenuPickFn pick) {
	(void)app_name;
	(void)pick;
}
void mt_menu_add(const char *title) { (void)title; }
void mt_menu_add_item(const char *label, unsigned key, int id) {
	(void)label;
	(void)key;
	(void)id;
}
void mt_menu_add_separator(void) {}
void mt_menu_end(void) {}

#endif
