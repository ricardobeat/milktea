#pragma once
#include <stdbool.h>
#include <stddef.h>
#include "../gui/draw_data.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MtSurface MtSurface;
typedef struct MtNode MtNode;
typedef MtNode *(*MtBuild)(void *data);
typedef struct { void (*click)(void *); void *data; } MtAction;
typedef struct {
    const MtVertex *vertices;
    const MtCmd *commands;
    const MtDecor *decorations;
    const uint8_t *atlas;
    ptrdiff_t vertex_count, command_count, decoration_count, upload_count;
    int width, height, atlas_width, atlas_height;
    uint32_t atlas_version;
    ptrdiff_t repaint_ms;
} MtFrame;

enum { MT_LEFT, MT_MIDDLE, MT_RIGHT, MT_NO_BUTTON, MT_WHEEL_UP, MT_WHEEL_DOWN };
enum { MT_PRESS, MT_RELEASE, MT_MOVE, MT_SCROLL_PHASE };
enum { MT_CTRL = 1, MT_ALT = 2, MT_SHIFT = 4, MT_SUPER = 8 };
enum { MT_KEY_PRESS, MT_KEY_REPEAT, MT_KEY_RELEASE };
enum {
    MT_KEY_NONE, MT_RUNE, MT_ENTER, MT_BACKSPACE, MT_ESC, MT_TAB, MT_UP, MT_DOWN,
    MT_KEY_LEFT, MT_KEY_RIGHT, MT_HOME, MT_END, MT_DELETE, MT_PAGE_UP, MT_PAGE_DOWN,
    MT_INSERT, MT_F1, MT_F2, MT_F3, MT_F4, MT_F5, MT_F6, MT_F7, MT_F8, MT_F9,
    MT_F10, MT_F11, MT_F12, MT_CTRL_C
};
enum { MT_DEFAULT, MT_ARROW, MT_TEXT, MT_HAND, MT_RESIZE_EW, MT_RESIZE_NS,
       MT_GRAB, MT_GRABBING, MT_NOT_ALLOWED };

// Serialize calls on the UI thread. Resize in points before the first draw.
MtSurface *mt_embed_create(MtBuild build, void *data);
void mt_embed_destroy(MtSurface *);
void mt_embed_resize(MtSurface *, int width, int height, float scale);
bool mt_embed_dirty(MtSurface *);
bool mt_embed_quit(MtSurface *);
void mt_embed_invalidate(MtSurface *);
int mt_embed_pointer(MtSurface *);
bool mt_embed_wants_text(MtSurface *);
// Frame memory is borrowed until the next draw, reconfiguration or destruction.
// repaint_ms == 0 means wait for input. Upload the atlas when its version changes.
bool mt_embed_draw(MtSurface *, MtFrame *);
const uint8_t *mt_embed_image(MtSurface *, ptrdiff_t index, uint32_t *id,
                              uint32_t *version, int *width, int *height);
void mt_embed_ack(MtSurface *, uint32_t id, uint32_t version);
void mt_embed_forget(MtSurface *, uint32_t id);
void mt_embed_reset_textures(MtSurface *);
// Input returns true when handled by this surface.
bool mt_embed_mouse(MtSurface *, int x, int y, int button, int action,
                    float scroll_x, float scroll_y, int mods);
bool mt_embed_key(MtSurface *, int code, uint32_t rune, int mods, int action);
bool mt_embed_text(MtSurface *, const char *utf8);
bool mt_embed_focus(MtSurface *, bool focused);

// Nodes last for one build. The host owns actions through the next draw.
MtNode *mt_embed_text_node(const char *utf8);
MtNode *mt_embed_stack(bool horizontal);
void mt_embed_add(MtNode *parent, MtNode *child);
void mt_embed_action(MtNode *, MtAction *);

#ifdef __cplusplus
}
#endif
