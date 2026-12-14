// backend_linux.c
//
// The GPU half of milktea's GUI on Linux: sokol_app on X11 (GLX) for the
// window and its events, sokol_gfx on OpenGL 3.3 core for drawing. The
// drawing itself is render_common.h, shared with backend.m; this file has the
// GLSL shaders, presenting, reading a frame back, and a screenshot run on an
// EGL context with no window at all (mt_headless_begin).
//
// GL keeps an offscreen image upside down compared to Metal: its first row is
// the bottom of the frame. The composite shader flips it back when it draws
// the frame onto the window, and mt_write_png flips the rows it reads.
#if defined(__linux__)

#define SOKOL_IMPL
#define SOKOL_GLCORE
#define SOKOL_NO_ENTRY
#include "sokol_gfx.h"
#include "sokol_app.h"
#include "sokol_glue.h"
#include "sokol_log.h"

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <X11/Xlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define STB_IMAGE_WRITE_STATIC
#define STB_IMAGE_WRITE_IMPLEMENTATION
#include "stb_image_write.h"

// ---- shaders ----------------------------------------------------------------

#include "shaders_glsl.h"
#include "render_common.h"

// In platform_linux.c: cuts the window's corners (X11 has no transparent
// window without a compositor), and what a press that drags the window owes.
void mt_linux_window_shape(int w, int h, float radius);
int mt_linux_drag_ended(void);

// ---- present ------------------------------------------------------------------

// mt_present composites the offscreen target onto the window and ends the
// frame. radius is the window's corner radius in device pixels, 0 for none.
void mt_present(float radius) {
	if (!g.ready || g.headless) return;
	mt_linux_window_shape(sapp_width(), sapp_height(), radius);
	sg_begin_pass(&(sg_pass){
		.action = { .colors[0] = { .load_action = SG_LOADACTION_CLEAR, .clear_value = { 0, 0, 0, 0 } } },
		.swapchain = sglue_swapchain(),
	});
	if (g.target.id) {
		float p[4] = { (float)sapp_width(), (float)sapp_height(), radius, 0 };
		sg_apply_pipeline(g.comp_pip);
		sg_apply_bindings(&(sg_bindings){ .views[0] = g.target_tex, .samplers[0] = g.linear });
		sg_apply_uniforms(1, &(sg_range){ p, sizeof(p) });
		sg_draw(0, 3, 1);
	}
	sg_end_pass();
	sg_commit();
}

// mt_commit ends a frame that drew offscreen only (a screenshot run).
void mt_commit(void) {
	if (g.ready) sg_commit();
}

// mt_write_png reads the offscreen target back and writes it to path as a
// PNG, straight alpha as the Metal backend writes it. Returns 0 on success.
int mt_write_png(const char *path) {
	if (!g.ready || !g.target.id) return -1;
	sg_gl_image_info info = sg_gl_query_image_info(g.target);
	GLuint tex = info.tex[info.active_slot];
	if (!tex) return -1;
	int w = g.target_w, h = g.target_h;
	size_t stride = (size_t)w * 4;
	uint8_t *px = malloc(stride * (size_t)h);
	uint8_t *out = malloc(stride * (size_t)h);
	if (!px || !out) {
		free(px);
		free(out);
		return -1;
	}
	GLint prev_fb = 0;
	glGetIntegerv(GL_FRAMEBUFFER_BINDING, &prev_fb);
	GLuint fb = 0;
	glGenFramebuffers(1, &fb);
	glBindFramebuffer(GL_FRAMEBUFFER, fb);
	glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
	glPixelStorei(GL_PACK_ALIGNMENT, 1);
	glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, px);
	glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)prev_fb);
	glDeleteFramebuffers(1, &fb);
	// Bottom row first in GL; premultiplied in the target.
	for (int y = 0; y < h; y++) {
		const uint8_t *s = px + (size_t)(h - 1 - y) * stride;
		uint8_t *d = out + (size_t)y * stride;
		for (int x = 0; x < w; x++, s += 4, d += 4) {
			unsigned a = s[3];
			if (a == 0) {
				d[0] = d[1] = d[2] = d[3] = 0;
			} else if (a == 255) {
				memcpy(d, s, 4);
			} else {
				for (int c = 0; c < 3; c++) {
					unsigned v = (s[c] * 255u + a / 2) / a;
					d[c] = (uint8_t)(v > 255 ? 255 : v);
				}
				d[3] = (uint8_t)a;
			}
		}
	}
	int ok = stbi_write_png(path, w, h, 4, out, (int)stride);
	free(px);
	free(out);
	return ok ? 0 : -1;
}

// ---- headless -----------------------------------------------------------------
//
// A screenshot run needs a GL context but no window or X server: EGL on
// Mesa's surfaceless platform when there is one, else EGL's default display.

static EGLDisplay g_egl_dpy = EGL_NO_DISPLAY;
static EGLContext g_egl_ctx = EGL_NO_CONTEXT;

int mt_headless_begin(void) {
	PFNEGLGETPLATFORMDISPLAYEXTPROC get_display =
		(PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
	EGLDisplay dpy = EGL_NO_DISPLAY;
	if (get_display) dpy = get_display(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
	if (dpy == EGL_NO_DISPLAY) dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
	if (dpy == EGL_NO_DISPLAY || !eglInitialize(dpy, NULL, NULL)) return -1;
	if (!eglBindAPI(EGL_OPENGL_API)) {
		eglTerminate(dpy);
		return -1;
	}
	const EGLint cfg_attrs[] = { EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT, EGL_NONE };
	EGLConfig cfg = NULL;
	EGLint n = 0;
	if (!eglChooseConfig(dpy, cfg_attrs, &cfg, 1, &n) || n < 1) cfg = NULL;
	const EGLint ctx_attrs[] = {
		EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 3,
		EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,
		EGL_NONE,
	};
	EGLContext ctx = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, ctx_attrs);
	if (ctx == EGL_NO_CONTEXT || !eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, ctx)) {
		if (ctx != EGL_NO_CONTEXT) eglDestroyContext(dpy, ctx);
		eglTerminate(dpy);
		return -1;
	}
	g_egl_dpy = dpy;
	g_egl_ctx = ctx;
	g.headless = true;
	sg_setup(&(sg_desc){
		.environment = {
			.defaults = { .color_format = SG_PIXELFORMAT_RGBA8, .depth_format = SG_PIXELFORMAT_NONE, .sample_count = 1 },
		},
		.logger.func = slog_func,
	});
	gfx_init();
	return 0;
}

void mt_headless_end(void) {
	if (g.ready) sg_shutdown();
	memset(&g, 0, sizeof(g));
	if (g_egl_dpy != EGL_NO_DISPLAY) {
		eglMakeCurrent(g_egl_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
		if (g_egl_ctx != EGL_NO_CONTEXT) eglDestroyContext(g_egl_dpy, g_egl_ctx);
		eglTerminate(g_egl_dpy);
	}
	g_egl_dpy = EGL_NO_DISPLAY;
	g_egl_ctx = EGL_NO_CONTEXT;
}

// ---- windowed -----------------------------------------------------------------

static float g_last_x, g_last_y; // the pointer, in points, for a drag's release

static void emit_drag_release(void) {
	if (!mt_linux_drag_ended() || !g.event_fn) return;
	MtEvent m = {0};
	m.type = MT_EV_MOUSE_UP;
	m.button = 0;
	m.x = g_last_x;
	m.y = g_last_y;
	g.event_fn(&m);
}

static void app_init(void) {
	sg_setup(&(sg_desc){ .environment = sglue_environment(), .logger.func = slog_func });
	gfx_init();
	if (g.init_fn) g.init_fn();
}

static void app_frame(void) {
	emit_drag_release();
	if (g.frame_fn) g.frame_fn();
}

static void app_cleanup(void) {
	if (g.cleanup_fn) g.cleanup_fn();
	sg_shutdown();
	memset(&g, 0, sizeof(g));
}

static void app_event(const sapp_event *e) {
	if (!g.event_fn) return;
	MtEvent m = {0};
	float s = sapp_dpi_scale();
	if (s <= 0) s = 1;
	m.mods = e->modifiers;
	m.x = e->mouse_x / s;
	m.y = e->mouse_y / s;
	switch (e->type) {
		case SAPP_EVENTTYPE_KEY_DOWN: m.type = MT_EV_KEY_DOWN; break;
		case SAPP_EVENTTYPE_KEY_UP: m.type = MT_EV_KEY_UP; break;
		case SAPP_EVENTTYPE_CHAR: m.type = MT_EV_CHAR; break;
		case SAPP_EVENTTYPE_MOUSE_DOWN: m.type = MT_EV_MOUSE_DOWN; break;
		case SAPP_EVENTTYPE_MOUSE_UP: m.type = MT_EV_MOUSE_UP; break;
		case SAPP_EVENTTYPE_MOUSE_MOVE: m.type = MT_EV_MOUSE_MOVE; break;
		case SAPP_EVENTTYPE_MOUSE_LEAVE: m.type = MT_EV_MOUSE_LEAVE; break;
		case SAPP_EVENTTYPE_MOUSE_SCROLL:
			// A wheel: one step per notch, as a mouse's lines are on macOS.
			m.type = MT_EV_SCROLL;
			m.scroll_x = e->scroll_x;
			m.scroll_y = e->scroll_y;
			break;
		case SAPP_EVENTTYPE_RESIZED: m.type = MT_EV_RESIZED; break;
		case SAPP_EVENTTYPE_QUIT_REQUESTED: m.type = MT_EV_QUIT_REQUESTED; break;
		case SAPP_EVENTTYPE_FOCUSED: m.type = MT_EV_FOCUSED; break;
		case SAPP_EVENTTYPE_UNFOCUSED: m.type = MT_EV_UNFOCUSED; break;
		default: return;
	}
	if (e->type != SAPP_EVENTTYPE_MOUSE_LEAVE) {
		g_last_x = m.x;
		g_last_y = m.y;
	}
	m.key = (int)e->key_code;
	m.ch = e->char_code;
	m.repeat = e->key_repeat ? 1 : 0;
	m.button = (int)e->mouse_button;
	g.event_fn(&m);
}

// mt_run opens the window and runs until it closes. width and height are in
// points. The callbacks are C3's: init once the window and GPU are up, frame
// once per display refresh, event for each input event, cleanup before the
// GPU goes away.
void mt_run(const char *title, int width, int height, MtVoidFn init, MtVoidFn frame,
	MtEventFn event, MtVoidFn cleanup) {
	g.init_fn = init;
	g.frame_fn = frame;
	g.event_fn = event;
	g.cleanup_fn = cleanup;
	sapp_run(&(sapp_desc){
		.init_cb = app_init,
		.frame_cb = app_frame,
		.cleanup_cb = app_cleanup,
		.event_cb = app_event,
		.width = width,
		.height = height,
		.sample_count = 1,
		.high_dpi = true,
		.window_title = title,
		.enable_clipboard = true,
		.clipboard_size = 1 << 16,
		.logger.func = slog_func,
	});
}

// mt_set_pointer sets the mouse pointer: xray's PointerShape, in order.
void mt_set_pointer(int shape) {
	switch (shape) {
		case 1: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_ARROW); break;
		case 2: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_IBEAM); break;
		case 3: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_POINTING_HAND); break;
		case 4: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_RESIZE_EW); break;
		case 5: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_RESIZE_NS); break;
		case 6: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_POINTING_HAND); break;
		case 7: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_RESIZE_ALL); break;
		case 8: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_NOT_ALLOWED); break;
		default: sapp_set_mouse_cursor(SAPP_MOUSECURSOR_DEFAULT); break;
	}
}

void mt_quit(void) { sapp_quit(); }
void mt_cancel_quit(void) { sapp_cancel_quit(); }
float mt_dpi_scale(void) { return sapp_dpi_scale(); }
int mt_fb_width(void) { return sapp_width(); }
int mt_fb_height(void) { return sapp_height(); }

#endif
