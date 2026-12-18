// A sokol_app host. milktea_sokol.h draws each frame into the swapchain pass,
// the way a game would draw its UI over the scene it just rendered.
#define SOKOL_IMPL
#ifdef __APPLE__
#define SOKOL_METAL
#else
#define SOKOL_GLCORE
#endif
#include "sokol_gfx.h"
#include "sokol_app.h"
#include "sokol_glue.h"
#include "sokol_log.h"
#define MT_SOKOL_IMPL
#include "milktea_sokol.h"
#include "demo.h"

static MtSokol *painter;

static void init(void) {
    sg_setup(&(sg_desc){ .environment = sglue_environment(), .logger.func = slog_func });
    painter = mt_sokol_create();
    ui = counter_create();
}

static int mods(uint32_t m) {
    return (m & SAPP_MODIFIER_CTRL ? MT_CTRL : 0) | (m & SAPP_MODIFIER_ALT ? MT_ALT : 0) |
           (m & SAPP_MODIFIER_SHIFT ? MT_SHIFT : 0) | (m & SAPP_MODIFIER_SUPER ? MT_SUPER : 0);
}

static int keycode(sapp_keycode k) {
    switch (k) {
        case SAPP_KEYCODE_ENTER: return MT_ENTER;
        case SAPP_KEYCODE_BACKSPACE: return MT_BACKSPACE;
        case SAPP_KEYCODE_ESCAPE: return MT_ESC;
        case SAPP_KEYCODE_TAB: return MT_TAB;
        case SAPP_KEYCODE_UP: return MT_UP;
        case SAPP_KEYCODE_DOWN: return MT_DOWN;
        case SAPP_KEYCODE_LEFT: return MT_KEY_LEFT;
        case SAPP_KEYCODE_RIGHT: return MT_KEY_RIGHT;
        case SAPP_KEYCODE_HOME: return MT_HOME;
        case SAPP_KEYCODE_END: return MT_END;
        case SAPP_KEYCODE_DELETE: return MT_DELETE;
        case SAPP_KEYCODE_PAGE_UP: return MT_PAGE_UP;
        case SAPP_KEYCODE_PAGE_DOWN: return MT_PAGE_DOWN;
        default: return MT_KEY_NONE;
    }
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
        case SAPP_EVENTTYPE_KEY_DOWN:
        case SAPP_EVENTTYPE_KEY_UP:
            key(keycode(e->key_code), mods(e->modifiers), e->type == SAPP_EVENTTYPE_KEY_DOWN, e->key_repeat);
            break;
        case SAPP_EVENTTYPE_CHAR: mt_embed_key(ui, MT_RUNE, e->char_code, 0, MT_KEY_PRESS); break;
        default: break;
    }
}

static void render(void) {
    float dpi = sapp_dpi_scale();
    redraw(sapp_width() / dpi, sapp_height() / dpi, dpi);
    sg_begin_pass(&(sg_pass){ .swapchain = sglue_swapchain(),
        .action.colors[0] = { .load_action = SG_LOADACTION_CLEAR, .clear_value = {.09f, .12f, .2f, 1} } });
    mt_sokol_paint(painter, ui, &frame, (MtSokolTarget){ .width = sapp_width(), .height = sapp_height() });
    sg_end_pass();
    sg_commit();
}

static void cleanup(void) {
    mt_sokol_destroy(painter);
    mt_embed_destroy(ui);
    sg_shutdown();
}

sapp_desc sokol_main(int argc, char **argv) {
    return (sapp_desc){ .init_cb = init, .frame_cb = render, .cleanup_cb = cleanup,
        .event_cb = event, .width = 480, .height = 260, .high_dpi = true,
        .window_title = "Milktea / Sokol", .logger.func = slog_func };
}
