// backend.m
//
// The GPU half of milktea's GUI: sokol_app for the window and its events,
// sokol_gfx on Metal for drawing. It is the only file that includes sokol,
// and it keeps the API it offers C3 small and flat (gui/backend.c3 and gui/types.c3 bind it),
// so no sokol struct has to be mirrored on the C3 side.
//
// A frame is drawn into an offscreen image at the window's device
// resolution, then composited onto the window, cutting rounded corners on
// the way when the window has them. Frames where nothing changed only
// composite again. The same offscreen image is what a screenshot reads back,
// and a screenshot run draws it with no window at all (mt_headless_begin).
//
// Three pipelines draw everything:
//   quad       glyphs and solid rects, one vertex stream, coverage from the
//              glyph atlas (solid rects sample a white block in it)
//   decor      one rounded rect per draw, its fill, border and shadows
//              worked out per pixel from the rect (no rasterising on the CPU)
//   composite  the offscreen image onto the window
#ifdef __APPLE__

#define SOKOL_IMPL
#define SOKOL_METAL
#define SOKOL_NO_ENTRY
#import <QuartzCore/CAMetalLayer.h>
#include "sokol_gfx.h"
#include "sokol_app.h"
#include "sokol_glue.h"
#include "sokol_log.h"

#import <Metal/Metal.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

// ---- shaders ----------------------------------------------------------------

static const char *QUAD_VS =
	"#include <metal_stdlib>\n"
	"using namespace metal;\n"
	"struct vs_in { float2 pos [[attribute(0)]]; float2 uv [[attribute(1)]]; float4 color [[attribute(2)]]; };\n"
	"struct vs_out { float4 pos [[position]]; float2 uv; float4 color; float2 px; };\n"
	"struct params { float2 size; float2 atlas; };\n"
	"vertex vs_out _main(vs_in in [[stage_in]], constant params& p [[buffer(0)]]) {\n"
	"  vs_out o;\n"
	"  o.pos = float4(in.pos.x / p.size.x * 2.0 - 1.0, 1.0 - in.pos.y / p.size.y * 2.0, 0.0, 1.0);\n"
	"  o.uv = in.uv / max(p.atlas, float2(1.0)); o.color = in.color; o.px = in.pos;\n"
	"  return o;\n"
	"}\n";

static const char *QUAD_FS =
	"#include <metal_stdlib>\n"
	"using namespace metal;\n"
	"struct vs_out { float4 pos [[position]]; float2 uv; float4 color; float2 px; };\n"
	"fragment float4 _main(vs_out in [[stage_in]], texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]]) {\n"
	"  float a = in.color.a * tex.sample(smp, in.uv).r;\n"
	"  return float4(in.color.rgb * a, a);\n"
	"}\n";

static const char *DECOR_FS =
	"#include <metal_stdlib>\n"
	"using namespace metal;\n"
	"struct vs_out { float4 pos [[position]]; float2 uv; float4 color; float2 px; };\n"
	"struct decor { float4 rect; float4 misc; float4 c1; float4 c2; float4 bc; float4 grad; float4 grad2;\n"
	"  float4 sh; float4 shc; float4 inn; float4 inc; };\n"
	// Signed distance to a rounded rect spanning lo..hi.
	"static float sd_round(float2 p, float2 lo, float2 hi, float r) {\n"
	"  float2 c = (lo + hi) * 0.5; float2 h = max((hi - lo) * 0.5, float2(0.0));\n"
	"  r = min(r, min(h.x, h.y));\n"
	"  float2 q = abs(p - c) - h + r;\n"
	"  return length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - r;\n"
	"}\n"
	"static float cover(float d) { return clamp(0.5 - d, 0.0, 1.0); }\n"
	// A Gaussian-blurred rounded rect, in closed form along x and sampled
	// along y (Evan Wallace, 'Fast rounded rectangle shadows').
	"static float gauss(float x, float s) { return exp(-(x * x) / (2.0 * s * s)) / (2.5066283 * s); }\n"
	"static float2 erf2(float2 x) { float2 s = sign(x); float2 a = abs(x);\n"
	"  x = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a; x *= x; return s - s / (x * x); }\n"
	"static float shadow_x(float x, float y, float s, float r, float2 h) {\n"
	"  float d = min(h.y - r - abs(y), 0.0);\n"
	"  float curved = h.x - r + sqrt(max(0.0, r * r - d * d));\n"
	"  float2 i = 0.5 + 0.5 * erf2((x + float2(-curved, curved)) * (0.70710678 / s));\n"
	"  return i.y - i.x;\n"
	"}\n"
	"static float blurred(float2 p, float2 lo, float2 hi, float r, float s) {\n"
	"  if (s < 0.25) return cover(sd_round(p, lo, hi, r));\n"
	"  float2 c = (lo + hi) * 0.5; float2 h = max((hi - lo) * 0.5, float2(0.0)); p -= c;\n"
	"  r = min(r, min(h.x, h.y));\n"
	"  float lo_y = p.y - h.y; float hi_y = p.y + h.y;\n"
	"  float st = clamp(-3.0 * s, lo_y, hi_y); float en = clamp(3.0 * s, lo_y, hi_y);\n"
	"  float step = (en - st) / 6.0; float y = st + step * 0.5; float v = 0.0;\n"
	"  for (int i = 0; i < 6; i++) { v += shadow_x(p.x, p.y - y, s, r, h) * gauss(y, s) * step; y += step; }\n"
	"  return v;\n"
	"}\n"
	"static float4 over(float4 dst, float3 rgb, float a) { return float4(rgb * a, a) + dst * (1.0 - a); }\n"
	"fragment float4 _main(vs_out in [[stage_in]], constant decor& d [[buffer(0)]],\n"
	"    texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]]) {\n"
	"  float2 p = in.px;\n"
	"  float2 lo = d.rect.xy; float2 hi = d.rect.xy + d.rect.zw; float r = d.misc.x;\n"
	"  int kind = int(d.misc.y + 0.5); int flags = int(d.misc.w + 0.5);\n"
	"  float4 o = float4(0.0);\n"
	"  if ((flags & 1) != 0) {\n"
	"    float sp = d.sh.w; float2 off = d.sh.xy;\n"
	"    float a = blurred(p, lo + off - sp, hi + off + sp, r + sp, d.sh.z);\n"
	"    o = over(o, d.shc.rgb, d.shc.a * a);\n"
	"  }\n"
	"  float body = cover(sd_round(p, lo, hi, r));\n"
	"  float4 f = d.c1;\n"
	"  if (kind == 2) {\n"
	"    float2 a = d.grad.xy; float2 b = d.grad.zw; float2 ab = b - a;\n"
	"    float t = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);\n"
	"    f = mix(d.c1, d.c2, t);\n"
	"  } else if (kind == 3) {\n"
	// Two-point conical gradient with the focal circle at radius 0: find t
	// with |p - f - t (c - f)| = t R.
	"    float2 cd = d.grad.xy - d.grad.zw; float2 pd = p - d.grad.zw; float R = max(d.grad2.x, 1e-3);\n"
	"    float qa = dot(cd, cd) - R * R; float qb = dot(pd, cd); float qc = dot(pd, pd);\n"
	"    float t;\n"
	"    if (abs(qa) < 1e-4) t = qb > 0.0 ? qc / (2.0 * qb) : 1.0;\n"
	"    else t = (qb - sqrt(max(qb * qb - qa * qc, 0.0))) / qa;\n"
	"    f = mix(d.c1, d.c2, clamp(t, 0.0, 1.0));\n"
	"  } else if (kind == 4) {\n"
	"    float2 uv = (p - d.grad.xy) / max(d.grad.zw, float2(1e-3));\n"
	"    bool inside = all(uv >= float2(0.0)) && all(uv <= float2(1.0));\n"
	"    f = inside ? tex.sample(smp, uv) : float4(0.0);\n"
	"  }\n"
	"  if (kind > 0) o = over(o, f.rgb, f.a * body);\n"
	"  if ((flags & 2) != 0) {\n"
	"    float sp = d.inn.w; float2 off = d.inn.xy;\n"
	"    float m = blurred(p, lo + off + sp, hi + off - sp, max(r - sp, 0.0), d.inn.z);\n"
	"    o = over(o, d.inc.rgb, d.inc.a * (1.0 - m) * body);\n"
	"  }\n"
	"  float bw = d.misc.z;\n"
	"  if (bw > 0.0) {\n"
	"    float ring = clamp(body - cover(sd_round(p, lo + bw, hi - bw, max(r - bw, 0.0))), 0.0, 1.0);\n"
	"    o = over(o, d.bc.rgb, d.bc.a * ring);\n"
	"  }\n"
	"  return o;\n"
	"}\n";

static const char *COMP_VS =
	"#include <metal_stdlib>\n"
	"using namespace metal;\n"
	"struct out_t { float4 pos [[position]]; float2 uv; };\n"
	"vertex out_t _main(uint vid [[vertex_id]]) {\n"
	"  float2 uv = float2((vid << 1) & 2, vid & 2);\n"
	"  out_t o; o.pos = float4(uv * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0); o.uv = uv;\n"
	"  return o;\n"
	"}\n";

static const char *COMP_FS =
	"#include <metal_stdlib>\n"
	"using namespace metal;\n"
	"struct out_t { float4 pos [[position]]; float2 uv; };\n"
	"struct params { float2 size; float radius; float pad; };\n"
	"fragment float4 _main(out_t in [[stage_in]], constant params& p [[buffer(0)]],\n"
	"    texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]]) {\n"
	"  float4 c = tex.sample(smp, in.uv);\n"
	"  if (p.radius > 0.0) {\n"
	"    float2 q = in.uv * p.size;\n"
	"    float2 corner = clamp(q, float2(p.radius), p.size - float2(p.radius));\n"
	"    c *= 1.0 - smoothstep(p.radius - 1.0, p.radius + 1.0, length(q - corner));\n"
	"  }\n"
	"  return c;\n"
	"}\n";

#include "render_common.h"


static void lat_present(void);

// mt_present composites the offscreen target onto the window and ends the
// frame. radius is the window's corner radius in device pixels, 0 for none.
void mt_present(float radius) {
	if (!g.ready || g.headless) return;
	NSWindow *win = _sapp.macos.window;
	// A transparent window (borderless) keeps a clear window background, or
	// macOS would draw its rounded frame; with square corners the layer can
	// still carry the colour. Rounded corners must stay clear.
	if (radius <= 0 && memcmp(g_window_bg, g_clear, sizeof(g_clear)) != 0) {
		memcpy(g_window_bg, g_clear, sizeof(g_clear));
		NSColor *bg = [NSColor colorWithSRGBRed:g_clear[0] green:g_clear[1] blue:g_clear[2] alpha:1.0];
		if (win.isOpaque) win.backgroundColor = bg;
		_sapp.mtl.layer.backgroundColor = bg.CGColor;
	}
	// During a live resize the frame is presented in the same Core Animation
	// transaction as the window's new size, so the two change together
	// instead of the content trailing the frame. It costs a wait for the GPU
	// to schedule the frame, which is why it is only on while resizing.
	// Round the layers as well as the pixels, so the window server knows the
	// window's shape: the screenshot tool's highlight follows it.
	if (radius > 0) {
		CGFloat r = radius / (CGFloat)sapp_dpi_scale();
		for (CALayer *l in @[ _sapp.mtl.layer, win.contentView.layer ?: _sapp.mtl.layer ]) {
			if (l.cornerRadius != r) { l.cornerRadius = r; l.masksToBounds = YES; }
		}
	}
	bool sync = win.inLiveResize;
	_sapp.mtl.layer.presentsWithTransaction = sync;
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
	// The pass's own drawable: end_pass lets go of it, so it is taken first.
	id<CAMetalDrawable> drawable = _sg.mtl.cur_drawable;
	sg_end_pass();
	id<MTLCommandBuffer> cb = _sg.mtl.cmd_buffer;
	lat_present();
	sg_commit();
	if (sync && cb != nil && drawable != nil) {
		[cb waitUntilScheduled];
		[drawable present];
	}
}

// mt_commit ends a frame that drew offscreen only (a screenshot run).
void mt_commit(void) {
	if (g.ready) sg_commit();
}

// mt_write_png reads the offscreen target back and writes it to path as a
// PNG. The copy goes through sokol's own command queue, so it runs after the
// frame that drew the target. Returns 0 on success.
int mt_write_png(const char *path) {
	if (!g.ready || !g.target.id) return -1;
	@autoreleasepool {
		sg_mtl_image_info info = sg_mtl_query_image_info(g.target);
		id<MTLTexture> tex = (__bridge id<MTLTexture>)info.tex[info.active_slot];
		id<MTLCommandQueue> queue = (__bridge id<MTLCommandQueue>)sg_mtl_command_queue();
		id<MTLDevice> dev = (__bridge id<MTLDevice>)sg_mtl_device();
		if (!tex || !queue || !dev) return -1;
		NSUInteger w = tex.width, h = tex.height, stride = w * 4;
		id<MTLBuffer> buf = [dev newBufferWithLength:stride * h options:MTLResourceStorageModeShared];
		id<MTLCommandBuffer> cb = [queue commandBuffer];
		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		[blit copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
			sourceSize:MTLSizeMake(w, h, 1) toBuffer:buf destinationOffset:0
			destinationBytesPerRow:stride destinationBytesPerImage:stride * h];
		[blit endEncoding];
		[cb commit];
		[cb waitUntilCompleted];
		CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
		CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, buf.contents, stride * h, NULL);
		CGImageRef img = CGImageCreate(w, h, 8, 32, stride, cs,
			(CGBitmapInfo)kCGImageAlphaPremultipliedLast, dp, NULL, false, kCGRenderingIntentDefault);
		CFStringRef cfpath = CFStringCreateWithCString(NULL, path, kCFStringEncodingUTF8);
		CFURLRef url = CFURLCreateWithFileSystemPath(NULL, cfpath, kCFURLPOSIXPathStyle, false);
		CGImageDestinationRef dest = CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL);
		int rc = -1;
		if (dest) {
			CGImageDestinationAddImage(dest, img, NULL);
			rc = CGImageDestinationFinalize(dest) ? 0 : -1;
			CFRelease(dest);
		}
		CFRelease(url);
		CFRelease(cfpath);
		CGImageRelease(img);
		CGDataProviderRelease(dp);
		CGColorSpaceRelease(cs);
		[buf release];
		return rc;
	}
}

// ---- headless ---------------------------------------------------------------

// mt_headless_begin sets sokol_gfx up on the default Metal device with no
// window, for a screenshot run. Returns 0 on success.
int mt_headless_begin(void) {
	id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
	if (!dev) return -1;
	g.headless = true;
	sg_setup(&(sg_desc){
		.environment = {
			.defaults = { .color_format = SG_PIXELFORMAT_RGBA8, .depth_format = SG_PIXELFORMAT_NONE, .sample_count = 1 },
			.metal = { .device = (__bridge const void *)dev },
		},
		.logger.func = slog_func,
	});
	gfx_init();
	return 0;
}

void mt_headless_end(void) {
	if (g.ready) sg_shutdown();
	memset(&g, 0, sizeof(g));
}

// ---- latency probe ------------------------------------------------------------
//
// MILKTEA_DEBUG_LATENCY=1 times each mouse move from the system event to the
// GPU finishing the frame that reacts to it. Times are seconds on the host
// clock NSEvent.timestamp and MTLCommandBuffer.GPUEndTime both use.
//
// Stages: input (event made → app handles it), wait (→ next frame starts),
// cpu (→ frame committed to the GPU), gpu (→ GPU done). What follows GPU
// completion — WindowServer compositing the window and scan-out — cannot be
// timed from inside a windowed app: CAMetalDrawable.presentedTime reads 0
// here. It is usually one more refresh.
//
// A summary goes to stderr every 200 samples, on exit and on SIGTERM.

#import <QuartzCore/QuartzCore.h>
#import <AppKit/AppKit.h>
#include <stdio.h>

#define LAT_MAX 4096
typedef struct { double ev, seen, start, commit, gpu_done, target, newest; } LatSample;
static struct {
	int on;
	int pending;          // 1: a move is waiting for a frame; 2: this frame has it
	LatSample cur;
	LatSample s[LAT_MAX];
	volatile int n;       // completed samples, written from the GPU completion handler
	int reported;
	double last_start;
	double newest_ev;     // timestamp of the latest move handled so far
	int frames, renders;  // display-link frames, and those that drew anything new
	double refresh_sum;
	int refresh_n;
} lat;

static int cmp_double(const void *a, const void *b) {
	double x = *(const double *)a, y = *(const double *)b;
	return x < y ? -1 : x > y;
}

static void lat_row(const char *name, double *v, int n) {
	qsort(v, n, sizeof(double), cmp_double);
	double sum = 0;
	for (int i = 0; i < n; i++) sum += v[i];
	fprintf(stderr, "  %-14s mean %6.2f  p50 %6.2f  p90 %6.2f  p99 %6.2f  max %6.2f ms\n", name,
		sum / n * 1000, v[n / 2] * 1000, v[(int)(n * 0.9)] * 1000, v[(int)(n * 0.99)] * 1000, v[n - 1] * 1000);
}

static void lat_report(void) {
	int n = lat.n;
	if (!lat.on || n == 0 || n == lat.reported) return;
	lat.reported = n;
	static double v[LAT_MAX];
	double refresh = lat.refresh_n > 0 ? lat.refresh_sum / lat.refresh_n : 0;
	fprintf(stderr, "milktea latency: %d mouse moves, frame interval %.2f ms, redrew %d of %d frames\n",
		n, refresh * 1000, lat.renders, lat.frames);
	for (int i = 0; i < n; i++) v[i] = lat.s[i].seen - lat.s[i].ev;
	lat_row("input", v, n);
	for (int i = 0; i < n; i++) v[i] = lat.s[i].start - lat.s[i].seen;
	lat_row("wait", v, n);
	for (int i = 0; i < n; i++) v[i] = lat.s[i].commit - lat.s[i].start;
	lat_row("cpu", v, n);
	for (int i = 0; i < n; i++) v[i] = lat.s[i].gpu_done - lat.s[i].commit;
	lat_row("gpu", v, n);
	for (int i = 0; i < n; i++) v[i] = lat.s[i].gpu_done - lat.s[i].ev;
	lat_row("event→gpu done", v, n);
	int late = 0;
	for (int i = 0; i < n; i++) {
		v[i] = lat.s[i].target - lat.s[i].gpu_done;
		if (v[i] < 0) late++;
	}
	lat_row("slack", v, n);
	for (int i = 0; i < n; i++) v[i] = lat.s[i].target - lat.s[i].ev;
	lat_row("oldest→target", v, n);
	for (int i = 0; i < n; i++) v[i] = lat.s[i].target - lat.s[i].newest;
	lat_row("newest→target", v, n);
	fprintf(stderr, "  slack is display-link target minus GPU done; %d of %d frames finished after it\n", late, n);
	fprintf(stderr, "  →target is the move's age when the frame is due on screen (display link\n"
		"  targetTimestamp); scan-out adds a little more, not measurable here\n");
}

static void lat_event(const sapp_event *e) {
	if (!lat.on || e->type != SAPP_EVENTTYPE_MOUSE_MOVE) return;
	NSEvent *ev = [NSApp currentEvent];
	lat.newest_ev = ev ? ev.timestamp : CACurrentMediaTime();
	if (lat.pending) return;
	lat.cur.seen = CACurrentMediaTime();
	lat.cur.ev = ev ? ev.timestamp : lat.cur.seen;
	lat.pending = 1;
}

static void lat_count_render(void) { lat.renders++; }

static void lat_frame_start(void) {
	if (!lat.on) return;
	lat.frames++;
	double now = CACurrentMediaTime();
	lat.cur.target = _sapp.mtl.display_link ? _sapp.mtl.display_link.targetTimestamp : 0;
	if (lat.last_start > 0 && now - lat.last_start < 0.05) {
		lat.refresh_sum += now - lat.last_start;
		lat.refresh_n++;
	}
	lat.last_start = now;
	if (lat.pending == 1) {
		lat.cur.start = now;
		lat.pending = 2;
	}
}

// ---- late latching ---------------------------------------------------------
//
// The display link fires right after a vsync and the frame it draws is shown
// at targetTimestamp, a whole refresh later. Drawing at once leaves most of
// that refresh idle, and input that lands in it waits for the next frame.
// So the frame callback keeps handling events until LATE_LATCH_DEFAULT_MS
// before the target and only then draws, so the frame carries input up to
// that point. The budget has to cover the frame's CPU and GPU work plus the
// compositor's margin, or frames miss their vsync. MILKTEA_LATE_LATCH_MS=<n>
// sets another budget, and 0 draws as soon as the display link fires.

#define LATE_LATCH_DEFAULT_MS 5.0
static double late_latch_sec;

static void late_latch_wait(void) {
	if (late_latch_sec <= 0 || _sapp.mtl.display_link == nil) return;
	// A live resize wants the frame now, at the window's new size.
	if (_sapp.macos.window.inLiveResize) return;
	// Inside one of AppKit's own loops (tracking a click on a button, a
	// drag, a menu) the events belong to that loop: one taken here, such as
	// the mouse-up a button is waiting for, never reaches it and the loop
	// waits forever. Only the normal run loop's frames wait for input.
	if (![[[NSRunLoop currentRunLoop] currentMode] isEqualToString:NSDefaultRunLoopMode]) return;
	double deadline = _sapp.mtl.display_link.targetTimestamp - late_latch_sec;
	for (;;) {
		double now = CACurrentMediaTime();
		if (now >= deadline) break;
		NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny
			untilDate:[NSDate dateWithTimeIntervalSinceNow:deadline - now]
			inMode:NSDefaultRunLoopMode dequeue:YES];
		if (e == nil) continue;
		// Button events are AppKit's: a press can start one of its tracking
		// loops (a live resize, a window drag, a button), and those loops
		// wait for the matching drag and release events. Put them back, draw
		// now, and they are handled after the frame by whoever wants them.
		switch (e.type) {
			case NSEventTypeLeftMouseDown:
			case NSEventTypeRightMouseDown:
			case NSEventTypeOtherMouseDown:
			case NSEventTypeLeftMouseUp:
			case NSEventTypeRightMouseUp:
			case NSEventTypeOtherMouseUp:
			case NSEventTypeLeftMouseDragged:
			case NSEventTypeRightMouseDragged:
			case NSEventTypeOtherMouseDragged:
				[NSApp postEvent:e atStart:YES];
				return;
			default:
				[NSApp sendEvent:e];
		}
	}
}

// lat_present runs just before sg_commit and times the frame's command
// buffer when the frame carries a move.
static void lat_present(void) {
	if (!lat.on || lat.pending != 2 || _sg.mtl.cmd_buffer == nil) return;
	LatSample smp = lat.cur;
	smp.commit = CACurrentMediaTime();
	smp.newest = lat.newest_ev;
	lat.pending = 0;
	[_sg.mtl.cmd_buffer addCompletedHandler:^(id<MTLCommandBuffer> cb) {
		if (lat.n >= LAT_MAX) return;
		double done = cb.GPUEndTime > 0 ? cb.GPUEndTime : CACurrentMediaTime();
		lat.s[lat.n] = smp;
		lat.s[lat.n].gpu_done = done;
		lat.n++;
	}];
}

#include <signal.h>
#include <unistd.h>
static void lat_sigterm(int sig) { (void)sig; lat_report(); _exit(0); }

// ---- fake input -------------------------------------------------------------
//
// MILKTEA_FAKE_INPUT runs a script of mouse input against the window without
// touching the real pointer. Each step becomes an NSEvent posted to the app's
// own queue, so it goes through AppKit, sokol and milktea the way a real one
// does; only the WindowServer leg is skipped. Steps, separated by ';', in
// points from the window's top-left corner:
//
//   wait <ms>                              pause
//   move <x> <y>                           one move
//   sweep <y> <x0> <x1> <ms> [hz=120]      back and forth along a row
//   down / up                              left button at the current point
//   click <x> <y>                          move, down, up
//   resize <w> <h>                         set the window's content size
//   scroll <dy> [phase]                    a trackpad scroll of dy points at the pointer;
//                                          phase 1 began, 2 changed, 3 ended, 4 momentum, 5 momentum ended
//   quit                                   ask the app to quit
//
// e.g. MILKTEA_FAKE_INPUT="wait 300; sweep 8 5 235 4000; quit"

typedef enum { FK_WAIT, FK_MOVE, FK_SWEEP, FK_DOWN, FK_UP, FK_CLICK, FK_RESIZE, FK_SCROLL, FK_QUIT } FakeKind;
typedef struct { FakeKind kind; double a, b, c, d, e; } FakeStep;

#define FAKE_MAX 1024
static struct {
	FakeStep steps[FAKE_MAX];
	int count;
	int at;            // current step
	double step_t0;    // when it started
	int sent;          // moves sent in the current sweep
	double x, y;
	int down;
} fake;

static int fake_parse(const char *src) {
	static char buf[32768];
	strncpy(buf, src, sizeof(buf) - 1);
	buf[sizeof(buf) - 1] = 0;
	for (char *save = NULL, *tok = strtok_r(buf, ";", &save); tok && fake.count < FAKE_MAX;
			tok = strtok_r(NULL, ";", &save)) {
		char name[16] = {0};
		FakeStep st = { .e = 120 };
		int n = sscanf(tok, " %15s %lf %lf %lf %lf %lf", name, &st.a, &st.b, &st.c, &st.d, &st.e);
		if (n < 1) continue;
		if (!strcmp(name, "wait") && n >= 2) st.kind = FK_WAIT;
		else if (!strcmp(name, "move") && n >= 3) st.kind = FK_MOVE;
		else if (!strcmp(name, "sweep") && n >= 5) st.kind = FK_SWEEP;
		else if (!strcmp(name, "down")) st.kind = FK_DOWN;
		else if (!strcmp(name, "up")) st.kind = FK_UP;
		else if (!strcmp(name, "click") && n >= 3) st.kind = FK_CLICK;
		else if (!strcmp(name, "resize") && n >= 3) st.kind = FK_RESIZE;
		else if (!strcmp(name, "scroll") && n >= 2) st.kind = FK_SCROLL;
		else if (!strcmp(name, "quit")) st.kind = FK_QUIT;
		else {
			fprintf(stderr, "milktea fake input: cannot read step '%s'\n", tok);
			return 0;
		}
		fake.steps[fake.count++] = st;
	}
	return fake.count > 0;
}

static void fake_post(NSEventType type, double x, double y) {
	NSWindow *win = _sapp.macos.window;
	if (win == nil) return;
	fake.x = x;
	fake.y = y;
	NSRect content = [win contentRectForFrameRect:win.frame];
	NSPoint p = NSMakePoint(x, content.size.height - y);
	NSEvent *e = [NSEvent mouseEventWithType:type location:p modifierFlags:0
		timestamp:[NSProcessInfo processInfo].systemUptime windowNumber:win.windowNumber
		context:nil eventNumber:0 clickCount:1 pressure:fake.down ? 1.0f : 0.0f];
	[NSApp postEvent:e atStart:NO];
}

static void fake_move(double x, double y) {
	fake_post(fake.down ? NSEventTypeLeftMouseDragged : NSEventTypeMouseMoved, x, y);
}

// fake_tick runs from a timer: it finishes whatever steps are due and
// returns, leaving a timed step (wait, sweep) for a later tick.
static void fake_tick(void) {
	double now = CACurrentMediaTime();
	while (fake.at < fake.count) {
		FakeStep *st = &fake.steps[fake.at];
		double t = (now - fake.step_t0) * 1000.0;
		switch (st->kind) {
			case FK_WAIT:
				if (t < st->a) return;
				break;
			case FK_MOVE:
				fake_move(st->a, st->b);
				break;
			case FK_SWEEP: {
				// a=y b=x0 c=x1 d=ms e=hz; a triangle wave, one leg per second.
				int due = (int)(t / 1000.0 * st->e);
				int total = (int)(st->d / 1000.0 * st->e);
				if (due > total) due = total;
				for (; fake.sent < due; fake.sent++) {
					double ph = fmod((double)fake.sent / st->e, 2.0);
					double f = ph < 1.0 ? ph : 2.0 - ph;
					fake_move(st->b + (st->c - st->b) * f, st->a);
				}
				if (t < st->d) return;
				break;
			}
			case FK_DOWN:
				fake.down = 1;
				fake_post(NSEventTypeLeftMouseDown, fake.x, fake.y);
				break;
			case FK_UP:
				fake.down = 0;
				fake_post(NSEventTypeLeftMouseUp, fake.x, fake.y);
				break;
			case FK_CLICK:
				fake_move(st->a, st->b);
				fake.down = 1;
				fake_post(NSEventTypeLeftMouseDown, st->a, st->b);
				fake.down = 0;
				fake_post(NSEventTypeLeftMouseUp, st->a, st->b);
				break;
			case FK_SCROLL: {
				// A pixel-unit scroll is a precise one, as a trackpad's is.
				CGEventRef ce = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 1, (int32_t)st->a, 0, 0);
				int ph = (int)st->b;
				if (ph >= 1 && ph <= 3) {
					int64_t p = ph == 1 ? kCGScrollPhaseBegan : ph == 2 ? kCGScrollPhaseChanged : kCGScrollPhaseEnded;
					CGEventSetIntegerValueField(ce, kCGScrollWheelEventScrollPhase, p);
				} else if (ph == 4 || ph == 5) {
					CGEventSetIntegerValueField(ce, kCGScrollWheelEventMomentumPhase,
						ph == 4 ? kCGMomentumScrollPhaseContinue : kCGMomentumScrollPhaseEnd);
				}
				NSWindow *win = _sapp.macos.window;
				NSRect content = [win contentRectForFrameRect:win.frame];
				CGEventSetLocation(ce, CGPointMake(content.origin.x + fake.x,
					NSScreen.screens[0].frame.size.height - (content.origin.y + content.size.height - fake.y)));
				NSEvent *e = [NSEvent eventWithCGEvent:ce];
				CFRelease(ce);
				if (e) [NSApp postEvent:e atStart:NO];
				break;
			}
			case FK_RESIZE:
				[_sapp.macos.window setContentSize:NSMakeSize(st->a, st->b)];
				break;
			case FK_QUIT:
				sapp_request_quit();
				break;
		}
		fake.at++;
		fake.step_t0 = now;
		fake.sent = 0;
	}
}

@interface MtFakeInputTimer : NSObject
- (void)tick:(NSTimer *)timer;
@end
@implementation MtFakeInputTimer
- (void)tick:(NSTimer *)timer {
	fake_tick();
	if (fake.at >= fake.count) [timer invalidate];
}
@end

// fake_start reads MILKTEA_FAKE_INPUT and starts the script once the window
// is up. The timer runs in the common modes, so it keeps firing while a
// frame waits for late input (see late_latch_wait).
static void fake_start(void) {
	const char *src = getenv("MILKTEA_FAKE_INPUT");
	if (src == NULL || src[0] == 0 || !fake_parse(src)) return;
	fake.step_t0 = CACurrentMediaTime();
	static MtFakeInputTimer *target;
	target = [[MtFakeInputTimer alloc] init];
	NSTimer *t = [NSTimer timerWithTimeInterval:1.0 / 1000.0 target:target selector:@selector(tick:)
		userInfo:nil repeats:YES];
	[[NSRunLoop currentRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
}

// A borderless window (see mt_window_setup) cannot take the keyboard unless
// its class says it can.
//
// sokol quits by calling performClose: on every frame until the window goes.
// AppKit's performClose: works by simulating a click on the close button: a
// borderless window has none and only beeps, and on a titled one the click
// can land while the user's own click on that button is still being tracked
// (the frame runs from inside that tracking loop), and the two loops wait on
// each other forever. So it asks the delegate, as a click would, and closes
// the window directly.
@implementation _sapp_macos_window (MilkteaBorderless)
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
- (void)performClose:(id)sender {
	(void)sender;
	id<NSWindowDelegate> d = self.delegate;
	if ([d respondsToSelector:@selector(windowShouldClose:)] && ![d windowShouldClose:self]) return;
	[self close];
}
@end

// ---- scroll -------------------------------------------------------------------
//
// Scroll events come from an AppKit monitor rather than through sokol, which
// scales precise deltas down and drops events that do not move, among them
// the one that ends a trackpad gesture. The monitor sees every one, with its
// deltas in points and its phases, and hands them on as MT_EV_SCROLL.

static id g_scroll_monitor;

static int scroll_phase(NSEvent *e) {
	if (e.momentumPhase != NSEventPhaseNone) {
		return (e.momentumPhase & (NSEventPhaseEnded | NSEventPhaseCancelled)) ? 5 : 4;
	}
	switch (e.phase) {
		case NSEventPhaseBegan:
		case NSEventPhaseMayBegin: return 1;
		case NSEventPhaseChanged: return 2;
		case NSEventPhaseEnded:
		case NSEventPhaseCancelled: return 3;
		default: return 0;
	}
}

static void scroll_monitor_start(void) {
	if (g_scroll_monitor) return;
	g_scroll_monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskScrollWheel
		handler:^NSEvent *(NSEvent *e) {
			// An event for another window is not ours; one with no window
			// (made from a CGEvent, as fake input does) is taken as ours.
			if (g.event_fn == NULL || (e.window != nil && e.window != _sapp.macos.window)) return e;
			NSPoint p = [_sapp.macos.view convertPoint:e.locationInWindow fromView:nil];
			MtEvent m = {0};
			m.type = MT_EV_SCROLL;
			m.x = (float)p.x;
			m.y = (float)(_sapp.macos.view.bounds.size.height - p.y);
			m.scroll_x = (float)e.scrollingDeltaX;
			m.scroll_y = (float)e.scrollingDeltaY;
			m.precise = e.hasPreciseScrollingDeltas ? 1 : 0;
			m.phase = scroll_phase(e);
			m.mods = 0;
			g.event_fn(&m);
			return nil; // handled: sokol would only repeat it, scaled
		}];
	[g_scroll_monitor retain];
}

// ---- windowed ---------------------------------------------------------------

static void app_init(void) {
	sg_setup(&(sg_desc){ .environment = sglue_environment(), .logger.func = slog_func });
	gfx_init();
	if (g.init_fn) g.init_fn();
	scroll_monitor_start();
	// Come to the front now the window and its menus are set up; sokol asks
	// once before that, which the system may not honour for a process that
	// was just made a regular app.
	[NSApp activateIgnoringOtherApps:YES];
	[_sapp.macos.window makeKeyAndOrderFront:nil];
	// The system may refuse the activation, which leaves the window behind
	// the app that launched it: put it above other apps' windows anyway.
	[_sapp.macos.window orderFrontRegardless];
	fake_start();
}

// in_frame guards against the display link firing again while a frame is
// still running, which a tracking loop started from inside it would do. A
// nested frame would rebuild the tree the outer one is still using.
static int in_frame;

static void app_frame(void) {
	if (in_frame) return;
	in_frame = 1;
	late_latch_wait();
	lat_frame_start();
	if (g.frame_fn) g.frame_fn();
	in_frame = 0;
	if (lat.on && lat.n - lat.reported >= 200) lat_report();
}

static void app_cleanup(void) {
	lat_report();
	if (g.cleanup_fn) g.cleanup_fn();
	sg_shutdown();
	memset(&g, 0, sizeof(g));
}

static void app_event(const sapp_event *e) {
	lat_event(e);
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
		case SAPP_EVENTTYPE_MOUSE_SCROLL: return; // see scroll_monitor_start
		case SAPP_EVENTTYPE_RESIZED: m.type = MT_EV_RESIZED; break;
		case SAPP_EVENTTYPE_QUIT_REQUESTED: m.type = MT_EV_QUIT_REQUESTED; break;
		case SAPP_EVENTTYPE_FOCUSED: m.type = MT_EV_FOCUSED; break;
		case SAPP_EVENTTYPE_UNFOCUSED: m.type = MT_EV_UNFOCUSED; break;
		default: return;
	}
	m.key = (int)e->key_code;
	m.ch = e->char_code;
	m.repeat = e->key_repeat ? 1 : 0;
	m.button = (int)e->mouse_button;
	m.scroll_y = e->scroll_y;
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
	const char *ll_env = getenv("MILKTEA_LATE_LATCH_MS");
	late_latch_sec = (ll_env && ll_env[0] ? atof(ll_env) : LATE_LATCH_DEFAULT_MS) / 1000.0;
	const char *lat_env = getenv("MILKTEA_DEBUG_LATENCY");
	lat.on = lat_env != NULL && lat_env[0] != 0 && lat_env[0] != '0';
	// A bare executable started from a terminal is not an app bundle, so it
	// gets no activation policy from an Info.plist and never becomes a real
	// foreground app: no Dock icon, no menu bar, and its window controls do
	// not answer as an active window's do. sokol does not set one; GLFW did.
	[NSApplication sharedApplication];
	[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
	if (lat.on) {
		atexit(lat_report);
		signal(SIGTERM, lat_sigterm);
	}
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
		case 6:
			sapp_set_mouse_cursor(SAPP_MOUSECURSOR_POINTING_HAND);
			[[NSCursor openHandCursor] set];
			break;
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
const void *mt_window(void) { return sapp_macos_get_window(); }

#endif
