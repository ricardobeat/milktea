#define SOKOL_IMPL
#ifdef __APPLE__
#define SOKOL_METAL
#include "shaders_metal.h"
#else
#define SOKOL_GLCORE
#include "shaders_glsl.h"
#endif
#include "sokol_gfx.h"
#include "sokol_app.h"
#include "sokol_glue.h"
#include "sokol_log.h"
#include "render_common.h"
#include "demo.h"

static void lat_count_render(void) {}

static void init(void) {
    sg_setup(&(sg_desc){ .environment = sglue_environment(), .logger.func = slog_func });
    gfx_init();
    ui = counter_create();
}

static void event(const sapp_event *e) {
    float dpi = sapp_dpi_scale();
    int x = e->mouse_x / dpi, y = e->mouse_y / dpi;
    switch (e->type) {
        case SAPP_EVENTTYPE_MOUSE_MOVE: mouse(x, y, MT_NO_BUTTON, MT_MOVE); break;
        case SAPP_EVENTTYPE_MOUSE_DOWN:
        case SAPP_EVENTTYPE_MOUSE_UP:
            if (e->mouse_button == SAPP_MOUSEBUTTON_LEFT)
                mouse(x, y, MT_LEFT, e->type == SAPP_EVENTTYPE_MOUSE_DOWN ? MT_PRESS : MT_RELEASE);
            break;
        case SAPP_EVENTTYPE_CHAR: mt_embed_key(ui, MT_RUNE, e->char_code, 0, MT_KEY_PRESS); break;
        default: break;
    }
}

static void render(void) {
    float dpi = sapp_dpi_scale();
    if (redraw(sapp_width() / dpi, sapp_height() / dpi, dpi)) {
        if (uploaded != frame.atlas_version) {
            mt_atlas_upload(frame.atlas, frame.atlas_width, frame.atlas_height);
            uploaded = frame.atlas_version;
        }
        const float bg[] = {.09f, .12f, .2f, 1};
        mt_render(frame.vertices, frame.vertex_count / 4, frame.commands, frame.command_count,
                  frame.decorations, frame.width, frame.height, bg);
    }
    sg_begin_pass(&(sg_pass){ .swapchain = sglue_swapchain() });
    if (g.target.id) {
        float size[] = {sapp_width(), sapp_height(), 0, 0};
        sg_apply_pipeline(g.comp_pip);
        sg_apply_bindings(&(sg_bindings){ .views[0] = g.target_tex, .samplers[0] = g.linear });
        sg_apply_uniforms(1, &(sg_range){size, sizeof size});
        sg_draw(0, 3, 1);
    }
    sg_end_pass();
    sg_commit();
}

static void cleanup(void) {
    mt_embed_destroy(ui);
    sg_shutdown();
}

sapp_desc sokol_main(int argc, char **argv) {
    return (sapp_desc){ .init_cb = init, .frame_cb = render, .cleanup_cb = cleanup,
        .event_cb = event, .width = 480, .height = 260, .high_dpi = true,
        .window_title = "Milktea / Sokol", .logger.func = slog_func };
}
