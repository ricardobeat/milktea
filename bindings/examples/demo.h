#pragma once
#include "milktea_embed.h"

MtSurface *counter_create(void);

static MtSurface *ui;
static MtFrame frame;
static uint32_t uploaded;
static float scale;
static int width, height;

static bool redraw(int w, int h, float dpi) {
    if (w <= 0 || h <= 0) return false;
    if (width != w || height != h || scale != dpi) {
        width = w;
        height = h;
        scale = dpi;
        mt_embed_resize(ui, w, h, dpi);
    }
    return mt_embed_dirty(ui) && mt_embed_draw(ui, &frame);
}

static void mouse(int x, int y, int button, int action) {
    mt_embed_mouse(ui, x, y, button, action, 0, 0, 0);
}
