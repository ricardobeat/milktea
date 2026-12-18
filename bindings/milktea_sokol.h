// Draws milktea_embed frames with the host's own sokol_gfx, inside a render
// pass the host already began. The C counterpart of sokol/painter.c3.
//
// Include sokol_gfx.h first. In one C file, define MT_SOKOL_IMPL before
// including this header:
//
//     MtSokol *painter = mt_sokol_create();
//     if (mt_embed_dirty(ui)) mt_embed_draw(ui, &frame);
//     sg_begin_pass(...); ... the game ...
//     mt_sokol_paint(painter, ui, &frame, (MtSokolTarget){ .width = w, .height = h });
//     sg_end_pass();
//
// The pipelines take sokol's environment defaults (pixel format, depth,
// samples). Metal and GL core backends only.
#pragma once
#include "milktea_embed.h"

typedef struct MtSokol MtSokol;

// Where a frame goes, in the pass's device pixels.
typedef struct {
    int x, y;          // the surface's top left corner
    int width, height; // the pass, to put the viewport and scissor back after
    // The exponent the pass's colours take: 2.2 for a linear-light target,
    // 0 or 1 for sRGB. milktea's colours are sRGB-coded.
    float gamma;
} MtSokolTarget;

MtSokol *mt_sokol_create(void);
// Call every frame the pass is drawn, with the same frame until the surface
// needs a new one. Uploads the frame's images and acknowledges them to ui.
void mt_sokol_paint(MtSokol *, MtSurface *ui, MtFrame *frame, MtSokolTarget to);
void mt_sokol_destroy(MtSokol *);

#ifdef MT_SOKOL_IMPL
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "../sokol/shaders.c"

typedef struct { uint32_t id; sg_image image; sg_view view; } MtSokolTexture;

struct MtSokol {
    sg_shader quad_shader, decor_shader;
    sg_pipeline quads, decors;
    sg_sampler nearest, linear;
    sg_buffer vertices, indices;
    ptrdiff_t capacity; // quads
    sg_image atlas, blank;
    sg_view atlas_view, blank_view;
    int atlas_w, atlas_h;
    uint32_t atlas_version;
    MtSokolTexture *textures;
    int texture_count;
    MtVertex *graded; // vertices and decorations with gamma applied
    MtDecor *graded_decor;
    ptrdiff_t graded_cap, graded_decor_cap;
    float table_gamma;
    uint8_t table[256];
};

static bool mt__metal(void) {
    sg_backend b = sg_query_backend();
    return b == SG_BACKEND_METAL_MACOS || b == SG_BACKEND_METAL_IOS || b == SG_BACKEND_METAL_SIMULATOR;
}

static sg_shader mt__shader(const char *vs, const char *fs, uint32_t vs_ub, uint32_t fs_ub) {
    sg_shader_desc d = { .vertex_func.source = vs, .fragment_func.source = fs };
    if (mt__metal()) d.vertex_func.entry = d.fragment_func.entry = "_main";
    d.uniform_blocks[0] = (sg_shader_uniform_block){ .stage = SG_SHADERSTAGE_VERTEX, .size = vs_ub };
    d.uniform_blocks[0].glsl_uniforms[0] = (sg_glsl_shader_uniform){ .type = SG_UNIFORMTYPE_FLOAT4,
        .array_count = (uint16_t)(vs_ub / 16), .glsl_name = "vs_params" };
    if (fs_ub) {
        d.uniform_blocks[1] = (sg_shader_uniform_block){ .stage = SG_SHADERSTAGE_FRAGMENT, .size = fs_ub };
        d.uniform_blocks[1].glsl_uniforms[0] = (sg_glsl_shader_uniform){ .type = SG_UNIFORMTYPE_FLOAT4,
            .array_count = (uint16_t)(fs_ub / 16), .glsl_name = "fs_params" };
    }
    d.views[0].texture = (sg_shader_texture_view){ .stage = SG_SHADERSTAGE_FRAGMENT,
        .image_type = SG_IMAGETYPE_2D, .sample_type = SG_IMAGESAMPLETYPE_FLOAT };
    d.samplers[0] = (sg_shader_sampler){ .stage = SG_SHADERSTAGE_FRAGMENT, .sampler_type = SG_SAMPLERTYPE_FILTERING };
    d.texture_sampler_pairs[0] = (sg_shader_texture_sampler_pair){ .stage = SG_SHADERSTAGE_FRAGMENT,
        .view_slot = 0, .sampler_slot = 0, .glsl_name = "tex" };
    return sg_make_shader(&d);
}

// Premultiplied alpha over what the pass holds.
static sg_pipeline mt__pipeline(sg_shader shader) {
    sg_pipeline_desc p = { .shader = shader, .index_type = SG_INDEXTYPE_UINT32 };
    p.layout.attrs[0].format = SG_VERTEXFORMAT_FLOAT2;
    p.layout.attrs[1].format = SG_VERTEXFORMAT_FLOAT2;
    p.layout.attrs[2].format = SG_VERTEXFORMAT_UBYTE4N;
    p.colors[0].blend = (sg_blend_state){ .enabled = true,
        .src_factor_rgb = SG_BLENDFACTOR_ONE, .dst_factor_rgb = SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA,
        .src_factor_alpha = SG_BLENDFACTOR_ONE, .dst_factor_alpha = SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA };
    return sg_make_pipeline(&p);
}

static sg_sampler mt__sampler(sg_filter f) {
    return sg_make_sampler(&(sg_sampler_desc){ .min_filter = f, .mag_filter = f,
        .wrap_u = SG_WRAP_CLAMP_TO_EDGE, .wrap_v = SG_WRAP_CLAMP_TO_EDGE });
}

MtSokol *mt_sokol_create(void) {
    sg_backend b = sg_query_backend();
    if (!mt__metal() && b != SG_BACKEND_GLCORE) return NULL;
    MtSokol *p = calloc(1, sizeof *p);
    if (!p) return NULL;
    int metal = mt__metal();
    const char *vs = mt_shader_source(metal, 0);
    p->quad_shader = mt__shader(vs, mt_shader_source(metal, 1), 16, 0);
    p->decor_shader = mt__shader(vs, mt_shader_source(metal, 2), 16, sizeof(MtDecor));
    p->quads = mt__pipeline(p->quad_shader);
    p->decors = mt__pipeline(p->decor_shader);
    p->nearest = mt__sampler(SG_FILTER_NEAREST);
    p->linear = mt__sampler(SG_FILTER_LINEAR);
    // What a decoration that shows no image samples: one opaque white pixel.
    static const uint8_t white[4] = {255, 255, 255, 255};
    p->blank = sg_make_image(&(sg_image_desc){ .width = 1, .height = 1,
        .pixel_format = SG_PIXELFORMAT_RGBA8, .data.mip_levels[0] = SG_RANGE(white) });
    p->blank_view = sg_make_view(&(sg_view_desc){ .texture.image = p->blank });
    return p;
}

// Index and vertex buffers for at least n quads. Vertices are written each frame.
static void mt__reserve(MtSokol *p, ptrdiff_t n) {
    if (n <= p->capacity) return;
    ptrdiff_t cap = p->capacity ? p->capacity : 1024;
    while (cap < n) cap *= 2;
    if (p->vertices.id) sg_destroy_buffer(p->vertices);
    if (p->indices.id) sg_destroy_buffer(p->indices);
    p->vertices = sg_make_buffer(&(sg_buffer_desc){ .size = (size_t)cap * 4 * sizeof(MtVertex),
        .usage = { .vertex_buffer = true, .write_transient = true } });
    uint32_t *idx = malloc((size_t)cap * 6 * sizeof *idx);
    for (ptrdiff_t q = 0; q < cap; q++) {
        uint32_t b = (uint32_t)q * 4;
        uint32_t quad[6] = { b, b + 1, b + 2, b + 2, b + 1, b + 3 };
        memcpy(idx + q * 6, quad, sizeof quad);
    }
    p->indices = sg_make_buffer(&(sg_buffer_desc){ .usage = { .index_buffer = true },
        .data = { idx, (size_t)cap * 6 * sizeof *idx } });
    free(idx);
    p->capacity = cap;
}

static void mt__replace(sg_image *image, sg_view *view, const uint8_t *pixels, size_t size,
                        int w, int h, sg_pixel_format format) {
    if (image->id) {
        sg_destroy_view(*view);
        sg_destroy_image(*image);
    }
    *image = sg_make_image(&(sg_image_desc){ .width = w, .height = h, .pixel_format = format,
        .data.mip_levels[0] = { pixels, size } });
    *view = sg_make_view(&(sg_view_desc){ .texture.image = *image });
}

static MtSokolTexture *mt__texture(MtSokol *p, uint32_t id) {
    for (int i = 0; i < p->texture_count; i++) if (p->textures[i].id == id) return &p->textures[i];
    return NULL;
}

static void mt__upload(MtSokol *p, MtSurface *ui, MtFrame *frame) {
    if (frame->atlas_width > 0 && (!p->atlas.id || frame->atlas_version != p->atlas_version)) {
        mt__replace(&p->atlas, &p->atlas_view, frame->atlas,
                    (size_t)frame->atlas_width * frame->atlas_height,
                    frame->atlas_width, frame->atlas_height, SG_PIXELFORMAT_R8);
        p->atlas_w = frame->atlas_width;
        p->atlas_h = frame->atlas_height;
        p->atlas_version = frame->atlas_version;
    }
    for (ptrdiff_t i = 0; i < frame->upload_count; i++) {
        uint32_t id, version;
        int w, h;
        const uint8_t *rgba = mt_embed_image(ui, i, &id, &version, &w, &h);
        if (!rgba) continue;
        MtSokolTexture *t = mt__texture(p, id);
        if (!t) {
            MtSokolTexture *grown = realloc(p->textures, (p->texture_count + 1) * sizeof *grown);
            if (!grown) continue;
            p->textures = grown;
            t = &p->textures[p->texture_count++];
            *t = (MtSokolTexture){ .id = id };
        }
        mt__replace(&t->image, &t->view, rgba, (size_t)w * h * 4, w, h, SG_PIXELFORMAT_RGBA8);
        mt_embed_ack(ui, id, version);
    }
    frame->upload_count = 0;
}

// Raise sRGB-coded colours to the target's gamma, into copies: a frame is
// painted again unchanged until the surface redraws.
static void mt__grade(MtSokol *p, const MtFrame *f, float gamma,
                      const MtVertex **vertices, const MtDecor **decorations) {
    *vertices = f->vertices;
    *decorations = f->decorations;
    if (gamma == 1 || gamma <= 0) return;
    if (p->table_gamma != gamma) {
        for (int i = 0; i < 256; i++) p->table[i] = (uint8_t)lroundf(powf(i / 255.0f, gamma) * 255);
        p->table_gamma = gamma;
    }
    if (p->graded_cap < f->vertex_count) {
        free(p->graded);
        p->graded = malloc(f->vertex_count * sizeof *p->graded);
        p->graded_cap = p->graded ? f->vertex_count : 0;
    }
    if (p->graded_decor_cap < f->decoration_count) {
        free(p->graded_decor);
        p->graded_decor = malloc(f->decoration_count * sizeof *p->graded_decor);
        p->graded_decor_cap = p->graded_decor ? f->decoration_count : 0;
    }
    if (!p->graded || (f->decoration_count && !p->graded_decor)) return;
    for (ptrdiff_t i = 0; i < f->vertex_count; i++) {
        MtVertex v = f->vertices[i];
        uint8_t *c = (uint8_t *)&v.color;
        for (int k = 0; k < 3; k++) c[k] = p->table[c[k]];
        p->graded[i] = v;
    }
    for (ptrdiff_t i = 0; i < f->decoration_count; i++) {
        MtDecor d = f->decorations[i];
        float *colors[] = { d.c1, d.c2, d.bc, d.shc, d.inc };
        for (int c = 0; c < 5; c++)
            for (int k = 0; k < 3; k++) colors[c][k] = powf(colors[c][k], gamma);
        p->graded_decor[i] = d;
    }
    *vertices = p->graded;
    *decorations = p->graded_decor;
}

void mt_sokol_paint(MtSokol *p, MtSurface *ui, MtFrame *frame, MtSokolTarget to) {
    if (!p) return;
    mt__upload(p, ui, frame);
    ptrdiff_t quads = frame->vertex_count / 4;
    if (!quads || frame->width < 1 || frame->height < 1) return;
    const MtVertex *vertices;
    const MtDecor *decorations;
    mt__grade(p, frame, to.gamma, &vertices, &decorations);
    mt__reserve(p, quads);
    size_t bytes = (size_t)frame->vertex_count * sizeof *vertices;
    sg_write_buffer_transient(&(sg_write_buffer_desc){
        .src.data = { vertices, bytes }, .dst.buffer = p->vertices, .size = bytes });
    sg_apply_viewport(to.x, to.y, frame->width, frame->height, true);
    sg_apply_scissor_rect(to.x, to.y, frame->width, frame->height, true);
    // Texture coordinates arrive in atlas pixels; the shader divides by its size.
    float size[4] = { frame->width, frame->height, p->atlas_w, p->atlas_h };
    int bound = -1, bound_image = -1; // bound: 0 quads, 1 decorations
    for (ptrdiff_t i = 0; i < frame->command_count; i++) {
        const MtCmd *c = &frame->commands[i];
        if (c->kind == MT_CMD_CLIP) {
            if (c->clip[2] > 0 && c->clip[3] > 0)
                sg_apply_scissor_rect(to.x + c->clip[0], to.y + c->clip[1], c->clip[2], c->clip[3], true);
            else
                sg_apply_scissor_rect(to.x, to.y, frame->width, frame->height, true);
            continue;
        }
        if (c->quad_count < 1) continue;
        if (c->kind == MT_CMD_QUADS) {
            if (!p->atlas.id) continue;
            if (bound != 0) {
                sg_apply_pipeline(p->quads);
                sg_bindings b = { .index_buffer = p->indices, .vertex_buffers[0] = p->vertices,
                                  .views[0] = p->atlas_view, .samplers[0] = p->nearest };
                sg_apply_bindings(&b);
                sg_apply_uniforms(0, &SG_RANGE(size));
                bound = 0;
            }
        } else {
            if (bound != 1) {
                sg_apply_pipeline(p->decors);
                sg_apply_uniforms(0, &SG_RANGE(size));
                bound = 1;
                bound_image = -1;
            }
            if (bound_image != c->image) {
                MtSokolTexture *t = c->image ? mt__texture(p, (uint32_t)c->image) : NULL;
                sg_bindings b = { .index_buffer = p->indices, .vertex_buffers[0] = p->vertices,
                                  .views[0] = t ? t->view : p->blank_view, .samplers[0] = p->linear };
                sg_apply_bindings(&b);
                bound_image = c->image;
            }
            sg_apply_uniforms(1, &(sg_range){ &decorations[c->decor], sizeof(MtDecor) });
        }
        sg_draw(c->first_quad * 6, c->quad_count * 6, 1);
    }
    if (to.width > 0 && to.height > 0) {
        sg_apply_viewport(0, 0, to.width, to.height, true);
        sg_apply_scissor_rect(0, 0, to.width, to.height, true);
    }
}

void mt_sokol_destroy(MtSokol *p) {
    if (!p) return;
    for (int i = 0; i < p->texture_count; i++) {
        sg_destroy_view(p->textures[i].view);
        sg_destroy_image(p->textures[i].image);
    }
    free(p->textures);
    free(p->graded);
    free(p->graded_decor);
    if (p->atlas.id) {
        sg_destroy_view(p->atlas_view);
        sg_destroy_image(p->atlas);
    }
    sg_destroy_view(p->blank_view);
    sg_destroy_image(p->blank);
    if (p->vertices.id) sg_destroy_buffer(p->vertices);
    if (p->indices.id) sg_destroy_buffer(p->indices);
    sg_destroy_sampler(p->nearest);
    sg_destroy_sampler(p->linear);
    sg_destroy_pipeline(p->quads);
    sg_destroy_pipeline(p->decors);
    sg_destroy_shader(p->quad_shader);
    sg_destroy_shader(p->decor_shader);
    free(p);
}
#endif
