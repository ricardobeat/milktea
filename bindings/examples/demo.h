// What the three host examples share: one counter surface, and redrawing it
// when its size or content changes.
#pragma once
#include "milktea_embed.h"

MtSurface *counter_create(void);

static MtSurface *ui;
static MtFrame frame;
static float scale;
static int width, height;

// Lay the surface out at w x h points and draw a new frame if anything changed.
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

// Keys that are not text. Typed characters go through mt_embed_key with
// MT_RUNE (or mt_embed_text), from the library's character callback.
static void key(int code, int mods, bool down, bool repeat) {
    if (code == MT_KEY_NONE) return;
    mt_embed_key(ui, code, 0, mods, !down ? MT_KEY_RELEASE : repeat ? MT_KEY_REPEAT : MT_KEY_PRESS);
}

// A decoration's fill and border, for hosts without the decoration shader:
// a flat approximation of what the sokol painter draws.
static const MtDecor *decoration(const MtCmd *cmd) {
    return cmd->kind == MT_CMD_DECOR ? &frame.decorations[cmd->decor] : 0;
}

static uint32_t rgba(const float c[4]) {
    uint32_t out = 0;
    for (int i = 0; i < 4; i++) out |= (uint32_t)(c[i] * 255 + .5f) << (8 * i);
    return out;
}
