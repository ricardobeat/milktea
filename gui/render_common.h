// render_common.h
//
// The drawing half of milktea's GUI that is the same on every platform: the
// types gui/backend.c3 shares, sokol_gfx state, the three pipelines, the
// glyph atlas, image textures and mt_render. A backend (backend.m on macOS,
// backend_linux.c on Linux) includes sokol for its graphics API, defines
// QUAD_VS, QUAD_FS, DECOR_FS, COMP_VS and COMP_FS in that API's shading
// language, and includes this file; it adds presenting, reading a frame
// back, the window and its events. See backend.m for how a frame is drawn.
//
// Shaders take their uniforms as float4 arrays: vs_params (slot 0) and
// fs_params (slot 1) on GL, buffer(0) on Metal; the texture is "tex".
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// ---- shared with gui/backend.c3 -------------------------------------------

typedef struct {
	float x, y; // device pixels
	float u, v; // atlas pixels
	uint32_t color; // RGBA8, straight alpha
} MtVertex;

enum { MT_CMD_QUADS = 0, MT_CMD_DECOR = 1, MT_CMD_CLIP = 2 };

typedef struct {
	int kind;
	int first_quad;
	int quad_count;
	int decor; // index into the decor array, for MT_CMD_DECOR
	int clip[4]; // MT_CMD_CLIP: x, y, w, h in device pixels; w <= 0 clips to the whole target
	int image; // MT_CMD_DECOR: the image the decoration samples, 0 for none
} MtCmd;

// Per-decoration parameters, as the decor fragment shader reads them: eleven
// float4s, all geometry in device pixels and colours straight RGBA 0..1.
typedef struct {
	float rect[4];   // x, y, w, h
	float misc[4];   // radius, kind (1 solid, 2 linear, 3 radial, 4 image), border width, flags (1 shadow, 2 inner)
	float c1[4];
	float c2[4];
	float bc[4];     // border colour
	float grad[4];   // linear: x1 y1 x2 y2; radial: cx cy fx fy; image: x y w h it is drawn at
	float grad2[4];  // radial: outer radius
	float sh[4];     // shadow dx dy sigma spread
	float shc[4];
	float in[4];     // inner shadow dx dy sigma spread
	float inc[4];
} MtDecor;

typedef struct {
	int type; // MT_EV_*
	int key;
	uint32_t ch;
	int repeat;
	uint32_t mods;
	int button;
	float x, y; // points
	float scroll_y;
	float scroll_x;
	int precise;   // MT_EV_SCROLL: a trackpad or other precise device
	int phase;     // MT_EV_SCROLL: milktea::ScrollPhase
} MtEvent;

enum {
	MT_EV_NONE, MT_EV_KEY_DOWN, MT_EV_KEY_UP, MT_EV_CHAR, MT_EV_MOUSE_DOWN, MT_EV_MOUSE_UP,
	MT_EV_MOUSE_MOVE, MT_EV_MOUSE_LEAVE, MT_EV_SCROLL, MT_EV_RESIZED, MT_EV_QUIT_REQUESTED,
	MT_EV_FOCUSED, MT_EV_UNFOCUSED,
};

typedef void (*MtVoidFn)(void);
typedef void (*MtEventFn)(const MtEvent *);

// ---- state ------------------------------------------------------------------

static struct {
	bool ready;
	bool headless;
	sg_pipeline quad_pip, decor_pip, comp_pip;
	sg_sampler nearest, linear;
	sg_buffer vbuf, ibuf;
	int quad_cap;
	sg_image atlas;
	sg_view atlas_view;
	sg_image blank;
	sg_view blank_view;
	int atlas_w, atlas_h;
	sg_image target;
	sg_view target_att, target_tex;
	int target_w, target_h;
	MtVoidFn init_fn, frame_fn, cleanup_fn;
	MtEventFn event_fn;
} g;

// make_shader builds one of the three shaders from its two sources. Each has
// at most one uniform block per stage (slot 0 vertex, 1 fragment), passed as
// float4s, and at most one texture and sampler for the fragment stage.
static sg_shader make_shader(const char *vs, const char *fs, int vs_ub, int fs_ub, bool texture) {
	sg_shader_desc d = {0};
	d.vertex_func.source = vs;
	d.fragment_func.source = fs;
#if defined(SOKOL_METAL)
	d.vertex_func.entry = "_main";
	d.fragment_func.entry = "_main";
#endif
	if (vs_ub > 0) {
		d.uniform_blocks[0].stage = SG_SHADERSTAGE_VERTEX;
		d.uniform_blocks[0].size = (uint32_t)vs_ub;
#if defined(SOKOL_METAL)
		d.uniform_blocks[0].msl_buffer_n = 0;
#else
		d.uniform_blocks[0].glsl_uniforms[0] = (sg_glsl_shader_uniform){
			.type = SG_UNIFORMTYPE_FLOAT4, .array_count = (uint16_t)(vs_ub / 16), .glsl_name = "vs_params" };
#endif
	}
	if (fs_ub > 0) {
		d.uniform_blocks[1].stage = SG_SHADERSTAGE_FRAGMENT;
		d.uniform_blocks[1].size = (uint32_t)fs_ub;
#if defined(SOKOL_METAL)
		d.uniform_blocks[1].msl_buffer_n = 0;
#else
		d.uniform_blocks[1].glsl_uniforms[0] = (sg_glsl_shader_uniform){
			.type = SG_UNIFORMTYPE_FLOAT4, .array_count = (uint16_t)(fs_ub / 16), .glsl_name = "fs_params" };
#endif
	}
	if (texture) {
		d.views[0].texture.stage = SG_SHADERSTAGE_FRAGMENT;
		d.views[0].texture.image_type = SG_IMAGETYPE_2D;
		d.views[0].texture.sample_type = SG_IMAGESAMPLETYPE_FLOAT;
		d.samplers[0].stage = SG_SHADERSTAGE_FRAGMENT;
		d.samplers[0].sampler_type = SG_SAMPLERTYPE_FILTERING;
		d.texture_sampler_pairs[0].stage = SG_SHADERSTAGE_FRAGMENT;
		d.texture_sampler_pairs[0].view_slot = 0;
		d.texture_sampler_pairs[0].sampler_slot = 0;
#if defined(SOKOL_METAL)
		d.views[0].texture.msl_texture_n = 0;
		d.samplers[0].msl_sampler_n = 0;
#else
		d.texture_sampler_pairs[0].glsl_name = "tex";
#endif
	}
	return sg_make_shader(&d);
}

static sg_pipeline make_quad_pipeline(sg_shader shd) {
	sg_pipeline_desc p = {0};
	p.shader = shd;
	p.layout.attrs[0].format = SG_VERTEXFORMAT_FLOAT2;
	p.layout.attrs[1].format = SG_VERTEXFORMAT_FLOAT2;
	p.layout.attrs[2].format = SG_VERTEXFORMAT_UBYTE4N;
	p.index_type = SG_INDEXTYPE_UINT32;
	p.colors[0].pixel_format = SG_PIXELFORMAT_RGBA8;
	p.colors[0].blend.enabled = true;
	p.colors[0].blend.src_factor_rgb = SG_BLENDFACTOR_ONE;
	p.colors[0].blend.dst_factor_rgb = SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
	p.colors[0].blend.src_factor_alpha = SG_BLENDFACTOR_ONE;
	p.colors[0].blend.dst_factor_alpha = SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
	p.depth.pixel_format = SG_PIXELFORMAT_NONE;
	p.sample_count = 1;
	return sg_make_pipeline(&p);
}

static void gfx_init(void) {
	sg_shader quad = make_shader(QUAD_VS, QUAD_FS, 16, 0, true);
	sg_shader decor = make_shader(QUAD_VS, DECOR_FS, 16, (int)sizeof(MtDecor), true);
	sg_shader comp = make_shader(COMP_VS, COMP_FS, 0, 16, true);
	g.quad_pip = make_quad_pipeline(quad);
	g.decor_pip = make_quad_pipeline(decor);
	sg_pipeline_desc cp = {0};
	cp.shader = comp;
	cp.sample_count = 1;
	if (g.headless) {
		cp.colors[0].pixel_format = SG_PIXELFORMAT_RGBA8;
		cp.depth.pixel_format = SG_PIXELFORMAT_NONE;
	}
	g.comp_pip = sg_make_pipeline(&cp);
	g.nearest = sg_make_sampler(&(sg_sampler_desc){
		.min_filter = SG_FILTER_NEAREST, .mag_filter = SG_FILTER_NEAREST,
		.wrap_u = SG_WRAP_CLAMP_TO_EDGE, .wrap_v = SG_WRAP_CLAMP_TO_EDGE,
	});
	g.linear = sg_make_sampler(&(sg_sampler_desc){
		.min_filter = SG_FILTER_LINEAR, .mag_filter = SG_FILTER_LINEAR,
		.wrap_u = SG_WRAP_CLAMP_TO_EDGE, .wrap_v = SG_WRAP_CLAMP_TO_EDGE,
	});
	// What a decoration that shows no image samples: one opaque white pixel.
	static const uint8_t white[4] = { 255, 255, 255, 255 };
	g.blank = sg_make_image(&(sg_image_desc){ .width = 1, .height = 1,
		.pixel_format = SG_PIXELFORMAT_RGBA8, .data.mip_levels[0] = SG_RANGE(white) });
	g.blank_view = sg_make_view(&(sg_view_desc){ .texture.image = g.blank });
	g.ready = true;
}

// ensure_quads makes the vertex and index buffers big enough for n quads.
// The vertex buffer is write-transient: it is filled and drawn in the same
// frame, which is the only way the frame uses it.
static void ensure_quads(int n) {
	if (n <= g.quad_cap) return;
	int cap = g.quad_cap > 0 ? g.quad_cap : 4096;
	while (cap < n) cap *= 2;
	if (g.vbuf.id) sg_destroy_buffer(g.vbuf);
	if (g.ibuf.id) sg_destroy_buffer(g.ibuf);
	g.vbuf = sg_make_buffer(&(sg_buffer_desc){
		.size = (size_t)cap * 4 * sizeof(MtVertex),
		.usage = { .vertex_buffer = true, .write_transient = true },
	});
	uint32_t *idx = malloc((size_t)cap * 6 * sizeof(uint32_t));
	for (int q = 0; q < cap; q++) {
		uint32_t b = (uint32_t)q * 4;
		uint32_t *o = idx + q * 6;
		o[0] = b; o[1] = b + 1; o[2] = b + 2; o[3] = b + 2; o[4] = b + 1; o[5] = b + 3;
	}
	g.ibuf = sg_make_buffer(&(sg_buffer_desc){
		.usage = { .index_buffer = true },
		.data = { idx, (size_t)cap * 6 * sizeof(uint32_t) },
	});
	free(idx);
	g.quad_cap = cap;
}

static void ensure_target(int w, int h) {
	if (g.target.id && g.target_w == w && g.target_h == h) return;
	if (g.target.id) {
		sg_destroy_view(g.target_att);
		sg_destroy_view(g.target_tex);
		sg_destroy_image(g.target);
	}
	g.target = sg_make_image(&(sg_image_desc){
		.usage = { .color_attachment = true },
		.width = w, .height = h,
		.pixel_format = SG_PIXELFORMAT_RGBA8,
		.sample_count = 1,
	});
	g.target_att = sg_make_view(&(sg_view_desc){ .color_attachment.image = g.target });
	g.target_tex = sg_make_view(&(sg_view_desc){ .texture.image = g.target });
	g.target_w = w;
	g.target_h = h;
}

// ---- API --------------------------------------------------------------------

// mt_atlas_upload replaces the glyph atlas: one byte of coverage per pixel.
// A same-sized atlas is updated in place; a new size makes a new image.
void mt_atlas_upload(const uint8_t *pixels, int w, int h) {
	if (!g.ready) return;
	if (!g.atlas.id || g.atlas_w != w || g.atlas_h != h) {
		if (g.atlas.id) {
			sg_destroy_view(g.atlas_view);
			sg_destroy_image(g.atlas);
		}
		g.atlas = sg_make_image(&(sg_image_desc){
			.usage = { .dynamic_update = true },
			.width = w, .height = h,
			.pixel_format = SG_PIXELFORMAT_R8,
		});
		g.atlas_view = sg_make_view(&(sg_view_desc){ .texture.image = g.atlas });
		g.atlas_w = w;
		g.atlas_h = h;
	}
	sg_image_data data = {0};
	data.mip_levels[0] = (sg_range){ pixels, (size_t)w * (size_t)h };
	sg_update_image(g.atlas, &data);
}

// ---- images -----------------------------------------------------------------

// Textures for the images decorations show, keyed by xray's image id. A view
// shows a handful at a time, so a linear table is plenty.
typedef struct { uint32_t id; sg_image img; sg_view view; int w, h; } MtTexture;
static MtTexture *g_tex;
static int g_tex_len, g_tex_cap;

static MtTexture *find_texture(uint32_t id) {
	for (int i = 0; i < g_tex_len; i++) if (g_tex[i].id == id) return &g_tex[i];
	return NULL;
}

// mt_image_upload creates or refreshes the texture for image id from w*h RGBA8
// pixels, straight alpha.
void mt_image_upload(uint32_t id, const uint8_t *rgba, int w, int h) {
	if (!g.ready || w < 1 || h < 1) return;
	MtTexture *t = find_texture(id);
	if (t && (t->w != w || t->h != h)) {
		sg_destroy_view(t->view);
		sg_destroy_image(t->img);
		*t = g_tex[--g_tex_len];
		t = NULL;
	}
	if (!t) {
		if (g_tex_len == g_tex_cap) {
			g_tex_cap = g_tex_cap ? g_tex_cap * 2 : 16;
			g_tex = realloc(g_tex, (size_t)g_tex_cap * sizeof(MtTexture));
		}
		t = &g_tex[g_tex_len++];
		t->id = id;
		t->w = w;
		t->h = h;
		t->img = sg_make_image(&(sg_image_desc){ .usage = { .dynamic_update = true },
			.width = w, .height = h, .pixel_format = SG_PIXELFORMAT_RGBA8 });
		t->view = sg_make_view(&(sg_view_desc){ .texture.image = t->img });
	}
	sg_image_data data = {0};
	data.mip_levels[0] = (sg_range){ rgba, (size_t)w * (size_t)h * 4 };
	sg_update_image(t->img, &data);
}

void mt_image_free(uint32_t id) {
	MtTexture *t = find_texture(id);
	if (!t) return;
	sg_destroy_view(t->view);
	sg_destroy_image(t->img);
	*t = g_tex[--g_tex_len];
}

// mt_render draws one frame into the offscreen target: clear, then each
// command in order. Quads are uploaded once and every command draws a range
// of them, so a decoration between two runs of cells costs a pipeline switch,
// not another upload.
static void lat_count_render(void);

// The colour the last frame was cleared to. While a window is being resized
// AppKit shows the window's own background wherever the last frame does not
// reach yet, so that background is kept the same colour (see mt_present).
static float g_clear[4];
static float g_window_bg[4] = { -1, -1, -1, -1 };

void mt_render(const MtVertex *verts, int nquads, const MtCmd *cmds, int ncmds,
	const MtDecor *decors, int fb_w, int fb_h, const float *clear) {
	lat_count_render();
	if (clear != NULL) memcpy(g_clear, clear, sizeof(g_clear));
	if (!g.ready || fb_w < 1 || fb_h < 1) return;
	ensure_target(fb_w, fb_h);
	if (nquads > 0) {
		ensure_quads(nquads);
		sg_write_buffer_transient(&(sg_write_buffer_desc){
			.src = { .data = { verts, (size_t)nquads * 4 * sizeof(MtVertex) } },
			.dst = { .buffer = g.vbuf },
			.size = (size_t)nquads * 4 * sizeof(MtVertex),
		});
	}
	sg_begin_pass(&(sg_pass){
		.action = { .colors[0] = { .load_action = SG_LOADACTION_CLEAR,
			.clear_value = { clear[0], clear[1], clear[2], clear[3] } } },
		.attachments = { .colors[0] = g.target_att },
	});
	// Texture coordinates arrive in atlas pixels; the shader divides by its size.
	float size[4] = { (float)fb_w, (float)fb_h, (float)g.atlas_w, (float)g.atlas_h };
	int bound = -1; // 0 quad, 1 decor
	int bound_image = -1;
	for (int i = 0; i < ncmds && nquads > 0; i++) {
		const MtCmd *c = &cmds[i];
		if (c->kind == MT_CMD_CLIP) {
			if (c->clip[2] > 0 && c->clip[3] > 0) {
				sg_apply_scissor_rect(c->clip[0], c->clip[1], c->clip[2], c->clip[3], true);
			} else {
				sg_apply_scissor_rect(0, 0, fb_w, fb_h, true);
			}
			continue;
		}
		if (c->quad_count < 1) continue;
		if (c->kind == MT_CMD_QUADS) {
			if (!g.atlas.id) continue;
			if (bound != 0) {
				sg_apply_pipeline(g.quad_pip);
				sg_apply_bindings(&(sg_bindings){
					.vertex_buffers[0] = g.vbuf, .index_buffer = g.ibuf,
					.views[0] = g.atlas_view, .samplers[0] = g.nearest,
				});
				sg_apply_uniforms(0, &(sg_range){ size, sizeof(size) });
				bound = 0;
			}
		} else {
			if (bound != 1) {
				sg_apply_pipeline(g.decor_pip);
				sg_apply_uniforms(0, &(sg_range){ size, sizeof(size) });
				bound = 1;
				bound_image = -1;
			}
			if (bound_image != c->image) {
				MtTexture *t = c->image ? find_texture((uint32_t)c->image) : NULL;
				sg_apply_bindings(&(sg_bindings){
					.vertex_buffers[0] = g.vbuf, .index_buffer = g.ibuf,
					.views[0] = t ? t->view : g.blank_view, .samplers[0] = g.linear,
				});
				bound_image = c->image;
			}
			sg_apply_uniforms(1, &(sg_range){ &decors[c->decor], sizeof(MtDecor) });
		}
		sg_draw(c->first_quad * 6, c->quad_count * 6, 1);
	}
	sg_end_pass();
}
