#include "milktea_embed.h"
#include <assert.h>

static void clicked(void *count) { ++*(int *)count; }

static MtNode *view(void *context) {
    MtNode *button = mt_embed_text_node("Press");
    mt_embed_action(button, context);
    return button;
}

int main(void) {
    int count = 0;
    MtAction action = { clicked, &count };
    MtSurface *s = mt_embed_create(view, &action);
    mt_embed_resize(s, 200, 80, 2);
    MtFrame frame;
    assert(mt_embed_draw(s, &frame));
    assert(frame.width == 400 && frame.height == 160 && frame.vertex_count > 0);
    assert(frame.atlas && frame.atlas_version && frame.command_count);
    assert(!mt_embed_wants_text(s));
    assert(!mt_embed_mouse(s, -1, -1, MT_LEFT, MT_PRESS, 0, 0, 0));
    assert(mt_embed_mouse(s, 2, 2, MT_LEFT, MT_PRESS, 0, 0, 0));
    assert(mt_embed_mouse(s, -1, -1, MT_LEFT, MT_RELEASE, 0, 0, 0));
    assert(count == 0 && !mt_embed_key(s, MT_F1, 0, 0, MT_KEY_PRESS));
    assert(mt_embed_mouse(s, 2, 2, MT_LEFT, MT_PRESS, 0, 0, 0));
    assert(mt_embed_mouse(s, 2, 2, MT_LEFT, MT_RELEASE, 0, 0, 0));
    assert(count == 1 && mt_embed_dirty(s));
    mt_embed_destroy(s);
}
