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

static const char *QUAD_VS =
	"#version 330\n"
	"uniform vec4 vs_params[1];\n"
	"layout(location = 0) in vec2 pos;\n"
	"layout(location = 1) in vec2 uv;\n"
	"layout(location = 2) in vec4 color;\n"
	"out vec2 v_uv; out vec4 v_color; out vec2 v_px;\n"
	"void main() {\n"
	"  vec2 size = vs_params[0].xy; vec2 atlas = vs_params[0].zw;\n"
	"  gl_Position = vec4(pos.x / size.x * 2.0 - 1.0, 1.0 - pos.y / size.y * 2.0, 0.0, 1.0);\n"
	"  v_uv = uv / max(atlas, vec2(1.0)); v_color = color; v_px = pos;\n"
	"}\n";

static const char *QUAD_FS =
	"#version 330\n"
	"uniform sampler2D tex;\n"
	"in vec2 v_uv; in vec4 v_color; in vec2 v_px;\n"
	"out vec4 frag;\n"
	"void main() {\n"
	"  float a = v_color.a * texture(tex, v_uv).r;\n"
	"  frag = vec4(v_color.rgb * a, a);\n"
	"}\n";

// The decor fragment shader of backend.m, in GLSL: see there for the maths.
// fs_params holds MtDecor's eleven float4s in order.
static const char *DECOR_FS =
	"#version 330\n"
	"uniform vec4 fs_params[11];\n"
	"uniform sampler2D tex;\n"
	"in vec2 v_uv; in vec4 v_color; in vec2 v_px;\n"
	"out vec4 frag;\n"
	"float sd_round(vec2 p, vec2 lo, vec2 hi, float r) {\n"
	"  vec2 c = (lo + hi) * 0.5; vec2 h = max((hi - lo) * 0.5, vec2(0.0));\n"
	"  r = min(r, min(h.x, h.y));\n"
	"  vec2 q = abs(p - c) - h + r;\n"
	"  return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;\n"
	"}\n"
	"float cover(float d) { return clamp(0.5 - d, 0.0, 1.0); }\n"
	"float gauss(float x, float s) { return exp(-(x * x) / (2.0 * s * s)) / (2.5066283 * s); }\n"
	"vec2 erf2(vec2 x) { vec2 s = sign(x); vec2 a = abs(x);\n"
	"  x = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a; x *= x; return s - s / (x * x); }\n"
	"float shadow_x(float x, float y, float s, float r, vec2 h) {\n"
	"  float d = min(h.y - r - abs(y), 0.0);\n"
	"  float curved = h.x - r + sqrt(max(0.0, r * r - d * d));\n"
	"  vec2 i = 0.5 + 0.5 * erf2((x + vec2(-curved, curved)) * (0.70710678 / s));\n"
	"  return i.y - i.x;\n"
	"}\n"
	"float blurred(vec2 p, vec2 lo, vec2 hi, float r, float s) {\n"
	"  if (s < 0.25) return cover(sd_round(p, lo, hi, r));\n"
	"  vec2 c = (lo + hi) * 0.5; vec2 h = max((hi - lo) * 0.5, vec2(0.0)); p -= c;\n"
	"  r = min(r, min(h.x, h.y));\n"
	"  float lo_y = p.y - h.y; float hi_y = p.y + h.y;\n"
	"  float st = clamp(-3.0 * s, lo_y, hi_y); float en = clamp(3.0 * s, lo_y, hi_y);\n"
	"  float step = (en - st) / 6.0; float y = st + step * 0.5; float v = 0.0;\n"
	"  for (int i = 0; i < 6; i++) { v += shadow_x(p.x, p.y - y, s, r, h) * gauss(y, s) * step; y += step; }\n"
	"  return v;\n"
	"}\n"
	"vec4 over(vec4 dst, vec3 rgb, float a) { return vec4(rgb * a, a) + dst * (1.0 - a); }\n"
	"void main() {\n"
	"  vec4 rect = fs_params[0]; vec4 misc = fs_params[1]; vec4 c1 = fs_params[2]; vec4 c2 = fs_params[3];\n"
	"  vec4 bc = fs_params[4]; vec4 grad = fs_params[5]; vec4 grad2 = fs_params[6]; vec4 sh = fs_params[7];\n"
	"  vec4 shc = fs_params[8]; vec4 inn = fs_params[9]; vec4 inc = fs_params[10];\n"
	"  vec2 p = v_px;\n"
	"  vec2 lo = rect.xy; vec2 hi = rect.xy + rect.zw; float r = misc.x;\n"
	"  int kind = int(misc.y + 0.5); int flags = int(misc.w + 0.5);\n"
	"  vec4 o = vec4(0.0);\n"
	"  if ((flags & 1) != 0) {\n"
	"    float sp = sh.w; vec2 off = sh.xy;\n"
	"    float a = blurred(p, lo + off - sp, hi + off + sp, r + sp, sh.z);\n"
	"    o = over(o, shc.rgb, shc.a * a);\n"
	"  }\n"
	"  float body = cover(sd_round(p, lo, hi, r));\n"
	"  vec4 f = c1;\n"
	"  if (kind == 2) {\n"
	"    vec2 a = grad.xy; vec2 b = grad.zw; vec2 ab = b - a;\n"
	"    float t = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);\n"
	"    f = mix(c1, c2, t);\n"
	"  } else if (kind == 3) {\n"
	"    vec2 cd = grad.xy - grad.zw; vec2 pd = p - grad.zw; float R = max(grad2.x, 1e-3);\n"
	"    float qa = dot(cd, cd) - R * R; float qb = dot(pd, cd); float qc = dot(pd, pd);\n"
	"    float t;\n"
	"    if (abs(qa) < 1e-4) t = qb > 0.0 ? qc / (2.0 * qb) : 1.0;\n"
	"    else t = (qb - sqrt(max(qb * qb - qa * qc, 0.0))) / qa;\n"
	"    f = mix(c1, c2, clamp(t, 0.0, 1.0));\n"
	"  } else if (kind == 4) {\n"
	"    vec2 uv = (p - grad.xy) / max(grad.zw, vec2(1e-3));\n"
	"    bool inside = all(greaterThanEqual(uv, vec2(0.0))) && all(lessThanEqual(uv, vec2(1.0)));\n"
	"    f = inside ? texture(tex, uv) : vec4(0.0);\n"
	"  }\n"
	"  if (kind > 0) o = over(o, f.rgb, f.a * body);\n"
	"  if ((flags & 2) != 0) {\n"
	"    float sp = inn.w; vec2 off = inn.xy;\n"
	"    float m = blurred(p, lo + off + sp, hi + off - sp, max(r - sp, 0.0), inn.z);\n"
	"    o = over(o, inc.rgb, inc.a * (1.0 - m) * body);\n"
	"  }\n"
	"  float bw = misc.z;\n"
	"  if (bw > 0.0) {\n"
	"    float ring = clamp(body - cover(sd_round(p, lo + bw, hi - bw, max(r - bw, 0.0))), 0.0, 1.0);\n"
	"    o = over(o, bc.rgb, bc.a * ring);\n"
	"  }\n"
	"  frag = o;\n"
	"}\n";

static const char *COMP_VS =
	"#version 330\n"
	"out vec2 v_uv;\n"
	"void main() {\n"
	"  vec2 uv = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);\n"
	"  gl_Position = vec4(uv * vec2(2.0, -2.0) + vec2(-1.0, 1.0), 0.0, 1.0); v_uv = uv;\n"
	"}\n";

// The offscreen image is upside down (see the top of the file), so it is
// sampled at 1 - y; corners are worked out in window coordinates.
static const char *COMP_FS =
	"#version 330\n"
	"uniform vec4 fs_params[1];\n"
	"uniform sampler2D tex;\n"
	"in vec2 v_uv;\n"
	"out vec4 frag;\n"
	"void main() {\n"
	"  vec2 size = fs_params[0].xy; float radius = fs_params[0].z;\n"
	"  vec4 c = texture(tex, vec2(v_uv.x, 1.0 - v_uv.y));\n"
	"  if (radius > 0.0) {\n"
	"    vec2 q = v_uv * size;\n"
	"    vec2 corner = clamp(q, vec2(radius), size - vec2(radius));\n"
	"    c *= 1.0 - smoothstep(radius - 1.0, radius + 1.0, length(q - corner));\n"
	"  }\n"
	"  frag = c;\n"
	"}\n";

static void lat_count_render(void) {}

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
