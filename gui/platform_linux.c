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

#include "fonts_linux.c"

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
